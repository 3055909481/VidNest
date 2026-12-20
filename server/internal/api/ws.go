package api

import (
	"encoding/json"
	"net/http"
	"sync"
	"time"

	"github.com/3055909481/VidNest/server/internal/auth"
	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/gorilla/websocket"
)

// wsConn 包装连接并串行化写入（gorilla/websocket 不允许并发写）
type wsConn struct {
	conn *websocket.Conn
	mu   sync.Mutex
}

func (w *wsConn) writeMessage(messageType int, data []byte) error {
	w.mu.Lock()
	defer w.mu.Unlock()
	_ = w.conn.SetWriteDeadline(time.Now().Add(5 * time.Second))
	return w.conn.WriteMessage(messageType, data)
}

func (w *wsConn) writeJSON(v any) error {
	data, err := json.Marshal(v)
	if err != nil {
		return err
	}
	return w.writeMessage(websocket.TextMessage, data)
}

// wsHub 连接管理：user_id -> connections
type wsHub struct {
	mu    sync.RWMutex
	conns map[uuid.UUID]map[*wsConn]struct{}
}

func newWSHub() *wsHub {
	return &wsHub{conns: make(map[uuid.UUID]map[*wsConn]struct{})}
}

func (h *wsHub) add(uid uuid.UUID, conn *wsConn) {
	h.mu.Lock()
	defer h.mu.Unlock()
	if h.conns[uid] == nil {
		h.conns[uid] = make(map[*wsConn]struct{})
	}
	h.conns[uid][conn] = struct{}{}
}

func (h *wsHub) remove(uid uuid.UUID, conn *wsConn) {
	h.mu.Lock()
	defer h.mu.Unlock()
	h.removeLocked(uid, conn)
}

func (h *wsHub) removeLocked(uid uuid.UUID, conn *wsConn) {
	if m := h.conns[uid]; m != nil {
		delete(m, conn)
		if len(m) == 0 {
			delete(h.conns, uid)
		}
	}
}

// broadcast 向指定用户所有连接广播 JSON 事件。
// 先在锁内复制连接列表，解锁后再做网络写入，避免慢客户端阻塞整个 hub。
func (h *wsHub) broadcast(uid uuid.UUID, event any) {
	data, err := json.Marshal(event)
	if err != nil {
		return
	}
	h.mu.RLock()
	targets := make([]*wsConn, 0, len(h.conns[uid]))
	for wc := range h.conns[uid] {
		targets = append(targets, wc)
	}
	h.mu.RUnlock()
	for _, wc := range targets {
		if err := wc.writeMessage(websocket.TextMessage, data); err != nil {
			_ = wc.conn.Close()
			h.mu.Lock()
			h.removeLocked(uid, wc)
			h.mu.Unlock()
		}
	}
}

// closeUser 关闭某用户的全部连接（设备吊销时调用，客户端会按新 token 重连）
func (h *wsHub) closeUser(uid uuid.UUID) {
	h.mu.RLock()
	targets := make([]*wsConn, 0, len(h.conns[uid]))
	for wc := range h.conns[uid] {
		targets = append(targets, wc)
	}
	h.mu.RUnlock()
	for _, wc := range targets {
		_ = wc.conn.Close()
	}
}

// count 当前用户连接数（测试用）
func (h *wsHub) count(uid uuid.UUID) int {
	h.mu.RLock()
	defer h.mu.RUnlock()
	return len(h.conns[uid])
}

var upgrader = websocket.Upgrader{
	ReadBufferSize:  1024,
	WriteBufferSize: 1024,
	CheckOrigin:     func(r *http.Request) bool { return true },
}

// wsPingInterval 服务端心跳间隔（变量便于测试覆盖）
var wsPingInterval = 30 * time.Second

// wsSync 实时同步通道：GET /ws/sync?token=<access_token>
func (s *Server) wsSync(c *gin.Context) {
	token := c.Query("token")
	if token == "" {
		token = bearerToken(c.GetHeader("Authorization"))
	}
	if token == "" && s.cfg.Auth.Required {
		c.JSON(http.StatusUnauthorized, gin.H{"error": "token required"})
		return
	}

	uid := demoUserID
	if token != "" {
		claims, err := s.auth.Parse(token, auth.TokenTypeAccess)
		if err != nil {
			c.JSON(http.StatusUnauthorized, gin.H{"error": "invalid token"})
			return
		}
		parsed, err := uuid.Parse(claims.UserID)
		if err != nil {
			c.JSON(http.StatusUnauthorized, gin.H{"error": "invalid token subject"})
			return
		}
		if claims.ID != "" && s.cache.Exists(c.Request.Context(), accessRevokedKeyPrefix+claims.ID) {
			c.JSON(http.StatusUnauthorized, gin.H{"error": "token revoked"})
			return
		}
		if claims.DeviceID != "" && s.cache.Exists(c.Request.Context(), deviceRevokedKeyPrefix+claims.DeviceID) {
			c.JSON(http.StatusUnauthorized, gin.H{"error": "device revoked"})
			return
		}
		uid = parsed
	}

	conn, err := upgrader.Upgrade(c.Writer, c.Request, nil)
	if err != nil {
		return // upgrader 已写错误响应
	}
	wc := &wsConn{conn: conn}
	s.wsHub.add(uid, wc)
	defer func() {
		s.wsHub.remove(uid, wc)
		_ = conn.Close()
	}()

	// 欢迎事件（客户端可据此判断连接就绪）
	_ = wc.writeJSON(gin.H{"type": "hello", "user_id": uid.String()})

	// 读循环：处理 ping/pong 与断开（不处理业务消息）
	conn.SetReadLimit(4096)
	_ = conn.SetReadDeadline(time.Now().Add(120 * time.Second))
	conn.SetPongHandler(func(string) error {
		_ = conn.SetReadDeadline(time.Now().Add(120 * time.Second))
		return nil
	})

	// 心跳：浏览器不会主动发消息，若不周期性下发 Ping，读超时会把连接每 120s 断开一次
	done := make(chan struct{})
	defer close(done)
	go func() {
		ticker := time.NewTicker(wsPingInterval)
		defer ticker.Stop()
		for {
			select {
			case <-done:
				return
			case <-ticker.C:
				// WriteControl 可与其他写方法并发调用
				if err := conn.WriteControl(websocket.PingMessage, nil, time.Now().Add(5*time.Second)); err != nil {
					return
				}
			}
		}
	}()

	for {
		if _, _, err := conn.ReadMessage(); err != nil {
			return
		}
	}
}
