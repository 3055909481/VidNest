package api

import (
	"encoding/json"
	"net/http"
	"sync"
	"time"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/gorilla/websocket"
	"github.com/3055909481/VidNest/server/internal/auth"
)

// wsHub 连接管理：user_id -> connections
type wsHub struct {
	mu    sync.RWMutex
	conns map[uuid.UUID]map[*websocket.Conn]struct{}
}

func newWSHub() *wsHub {
	return &wsHub{conns: make(map[uuid.UUID]map[*websocket.Conn]struct{})}
}

func (h *wsHub) add(uid uuid.UUID, conn *websocket.Conn) {
	h.mu.Lock()
	defer h.mu.Unlock()
	if h.conns[uid] == nil {
		h.conns[uid] = make(map[*websocket.Conn]struct{})
	}
	h.conns[uid][conn] = struct{}{}
}

func (h *wsHub) remove(uid uuid.UUID, conn *websocket.Conn) {
	h.mu.Lock()
	defer h.mu.Unlock()
	if m := h.conns[uid]; m != nil {
		delete(m, conn)
		if len(m) == 0 {
			delete(h.conns, uid)
		}
	}
}

// broadcast 向指定用户所有连接广播 JSON 事件
func (h *wsHub) broadcast(uid uuid.UUID, event any) {
	data, err := json.Marshal(event)
	if err != nil {
		return
	}
	h.mu.Lock()
	defer h.mu.Unlock()
	for conn := range h.conns[uid] {
		_ = conn.SetWriteDeadline(time.Now().Add(5 * time.Second))
		if err := conn.WriteMessage(websocket.TextMessage, data); err != nil {
			_ = conn.Close()
			delete(h.conns[uid], conn)
		}
	}
}

// Count 当前用户连接数（测试用）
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
		uid = parsed
	}

	conn, err := upgrader.Upgrade(c.Writer, c.Request, nil)
	if err != nil {
		return // upgrader 已写错误响应
	}
	s.wsHub.add(uid, conn)
	defer func() {
		s.wsHub.remove(uid, conn)
		_ = conn.Close()
	}()

	// 欢迎事件（客户端可据此判断连接就绪）
	_ = conn.SetWriteDeadline(time.Now().Add(5 * time.Second))
	_ = conn.WriteJSON(gin.H{"type": "hello", "user_id": uid.String()})

	// 读循环：处理 ping/pong 与断开（不处理业务消息）
	conn.SetReadLimit(4096)
	_ = conn.SetReadDeadline(time.Now().Add(120 * time.Second))
	conn.SetPongHandler(func(string) error {
		_ = conn.SetReadDeadline(time.Now().Add(120 * time.Second))
		return nil
	})
	for {
		if _, _, err := conn.ReadMessage(); err != nil {
			return
		}
	}
}
