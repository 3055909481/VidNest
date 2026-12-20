package media

import (
	"context"
	"crypto/hmac"
	"crypto/rand"
	"crypto/sha256"
	"encoding/hex"
	"fmt"
	"io"
	"log/slog"
	"net"
	"net/http"
	"strconv"
	"strings"
	"sync"
	"time"

	"github.com/3055909481/VidNest/server/internal/source"
)

const bridgeSessionTTL = 30 * time.Minute

// Bridge 本地回环源桥：把远程 Source 暴露为仅监听 127.0.0.1 的 HTTP 源（支持 HEAD/Range），
// 供 ffprobe/ffmpeg 按需读取所需字节，替代整文件下载到临时目录。
type Bridge struct {
	BaseURL string
	secret  []byte
	log     *slog.Logger

	mu        sync.Mutex
	sessions  map[string]*bridgeSession
	ln        net.Listener
	server    *http.Server
	startOnce sync.Once
	startErr  error
	closeOnce sync.Once
	stopCh    chan struct{}
}

type bridgeSession struct {
	impl      source.Source
	itemPath  string
	expiresAt time.Time
}

// NewBridge 构造源桥（惰性监听，首次 Open 时绑定 127.0.0.1 随机端口）
func NewBridge(log *slog.Logger) *Bridge {
	secret := make([]byte, 32)
	_, _ = rand.Read(secret)
	if log == nil {
		log = slog.Default()
	}
	return &Bridge{secret: secret, log: log, sessions: make(map[string]*bridgeSession), stopCh: make(chan struct{})}
}

func (b *Bridge) ensureStarted() {
	b.startOnce.Do(func() {
		ln, err := net.Listen("tcp", "127.0.0.1:0")
		if err != nil {
			b.startErr = err
			return
		}
		b.ln = ln
		b.BaseURL = "http://" + ln.Addr().String()
		mux := http.NewServeMux()
		mux.HandleFunc("/src/", b.handleSource)
		b.server = &http.Server{Handler: mux, ReadHeaderTimeout: 10 * time.Second}
		go func() {
			if err := b.server.Serve(ln); err != nil && err != http.ErrServerClosed {
				b.log.Warn("media bridge stopped", "err", err)
			}
		}()
		go b.janitor()
	})
}

func (b *Bridge) janitor() {
	t := time.NewTicker(time.Minute)
	defer t.Stop()
	for {
		select {
		case <-b.stopCh:
			return
		case <-t.C:
			now := time.Now()
			b.mu.Lock()
			var expired []string
			for sid, s := range b.sessions {
				if now.After(s.expiresAt) {
					expired = append(expired, sid)
				}
			}
			b.mu.Unlock()
			for _, sid := range expired {
				b.CloseSession(sid)
			}
		}
	}
}

func (b *Bridge) sign(sid string, exp int64) string {
	mac := hmac.New(sha256.New, b.secret)
	mac.Write([]byte("bridge|" + sid + "|" + strconv.FormatInt(exp, 10)))
	return hex.EncodeToString(mac.Sum(nil))
}

// Open 登记一个远程读取会话，返回可给 ffprobe/ffmpeg 使用的回环 URL 与 cleanup。
// cleanup 幂等：关闭会话并释放底层 Source（如 SMB 会话）。
func (b *Bridge) Open(impl source.Source, itemPath string) (string, func(), error) {
	b.ensureStarted()
	if b.startErr != nil {
		return "", func() {}, fmt.Errorf("bridge listen: %w", b.startErr)
	}
	sidBytes := make([]byte, 16)
	if _, err := rand.Read(sidBytes); err != nil {
		return "", func() {}, err
	}
	sid := hex.EncodeToString(sidBytes)
	exp := time.Now().Add(bridgeSessionTTL)
	b.mu.Lock()
	b.sessions[sid] = &bridgeSession{impl: impl, itemPath: itemPath, expiresAt: exp}
	b.mu.Unlock()
	url := fmt.Sprintf("%s/src/%s?exp=%d&sig=%s", b.BaseURL, sid, exp.Unix(), b.sign(sid, exp.Unix()))
	var once sync.Once
	cleanup := func() { once.Do(func() { b.CloseSession(sid) }) }
	return url, cleanup, nil
}

// CloseSession 关闭并移除会话，释放底层 Source
func (b *Bridge) CloseSession(sid string) {
	b.mu.Lock()
	s, ok := b.sessions[sid]
	if ok {
		delete(b.sessions, sid)
	}
	b.mu.Unlock()
	if ok && s.impl != nil {
		if c, ok := s.impl.(interface{ Close() error }); ok {
			_ = c.Close()
		}
	}
}

// Close 停止源桥监听并释放全部会话
func (b *Bridge) Close() {
	b.closeOnce.Do(func() {
		close(b.stopCh)
		b.mu.Lock()
		sids := make([]string, 0, len(b.sessions))
		for sid := range b.sessions {
			sids = append(sids, sid)
		}
		b.mu.Unlock()
		for _, sid := range sids {
			b.CloseSession(sid)
		}
		if b.server != nil {
			ctx, cancel := context.WithTimeout(context.Background(), time.Second)
			_ = b.server.Shutdown(ctx)
			cancel()
		}
	})
}

// handleSource 处理 /src/{sid}：校验签名与过期时间，支持 HEAD / GET / 单 Range，按需从源读取。
func (b *Bridge) handleSource(w http.ResponseWriter, r *http.Request) {
	rest := strings.TrimPrefix(r.URL.Path, "/src/")
	if rest == "" || strings.Contains(rest, "/") {
		http.NotFound(w, r)
		return
	}
	sid := rest
	exp, err := strconv.ParseInt(r.URL.Query().Get("exp"), 10, 64)
	sig := r.URL.Query().Get("sig")
	if err != nil || time.Now().Unix() > exp || !hmac.Equal([]byte(sig), []byte(b.sign(sid, exp))) {
		http.Error(w, "forbidden", http.StatusForbidden)
		return
	}
	if r.Method != http.MethodGet && r.Method != http.MethodHead {
		w.WriteHeader(http.StatusMethodNotAllowed)
		return
	}
	b.mu.Lock()
	s := b.sessions[sid]
	if s != nil {
		s.expiresAt = time.Now().Add(bridgeSessionTTL)
	}
	b.mu.Unlock()
	if s == nil {
		http.NotFound(w, r)
		return
	}
	entry, err := s.impl.Stat(r.Context(), s.itemPath)
	if err != nil {
		http.Error(w, "source stat failed", http.StatusBadGateway)
		return
	}
	size := entry.Size
	spec := ParseRange(r.Header.Get("Range"), size)
	w.Header().Set("Accept-Ranges", "bytes")
	w.Header().Set("Content-Type", GuessContentType(s.itemPath))
	status := http.StatusOK
	var length int64
	if spec.Valid {
		status = http.StatusPartialContent
		length = spec.End - spec.Start + 1
		w.Header().Set("Content-Range", ContentRange(spec))
		w.Header().Set("Content-Length", strconv.FormatInt(length, 10))
	} else {
		w.Header().Set("Content-Length", strconv.FormatInt(size, 10))
	}
	if r.Method == http.MethodHead {
		w.WriteHeader(status)
		return
	}
	rc, err := s.impl.Open(r.Context(), s.itemPath, spec.Start, length)
	if err != nil {
		http.Error(w, "source open failed", http.StatusBadGateway)
		return
	}
	defer rc.Close()
	w.WriteHeader(status)
	if spec.Valid {
		_, _ = io.CopyN(w, rc, length)
	} else {
		_, _ = io.Copy(w, rc)
	}
}
