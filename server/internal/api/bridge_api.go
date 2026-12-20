// Package api / bridge_api.go
//
// 浏览器连接桥：Web 客户端直连第三方存储/影视服务器时会被 CORS 与「<video> 不能自定义头」限制。
// 本桥只做按需转发，不保存任何源配置、不扫描、不刮削、不索引：
//   - POST /api/bridge/http   同源转发目录/登录等小请求（响应上限 4MB），需登录
//   - POST /api/bridge/sign   为需要 Authorization 的直链签发短时自包含令牌（需登录）
//   - GET  /api/bridge/stream 用短时令牌转发 Range 媒体流（浏览器 <video> 可直接引用）
//
// 桌面端/移动端使用原生网络栈直连，完全不经过本桥。
package api

import (
	"bytes"
	"context"
	"crypto/aes"
	"crypto/cipher"
	"crypto/rand"
	"crypto/sha256"
	"encoding/base64"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net"
	"net/http"
	"net/url"
	"strings"
	"syscall"
	"time"

	"github.com/3055909481/VidNest/server/internal/identity"
	"github.com/gin-gonic/gin"
)

const (
	bridgeMaxRequestBody  = 1 << 20  // 1MB（PROPFIND/登录请求体）
	bridgeMaxResponseBody = 4 << 20  // 4MB（目录列表）
	bridgeRequestTimeout  = 15 * time.Second
	bridgeStreamTTL       = 2 * time.Hour
	bridgeMaxRedirects    = 3
)

var bridgeAllowedMethods = map[string]bool{
	http.MethodGet: true, http.MethodPost: true, "PROPFIND": true, http.MethodHead: true,
}

var bridgeAllowedHeaders = map[string]bool{
	"authorization": true, "depth": true, "content-type": true, "accept": true,
	"x-application": true, "x-emby-authorization": true, "x-emby-token": true,
	"x-plex-token": true, "x-plex-client-identifier": true, "x-plex-product": true,
	"x-plex-version": true, "x-plex-device": true, "range": true, "if-range": true,
}

var bridgeBlockedHosts = map[string]bool{
	"localhost": true, "localhost.localdomain": true, "metadata": true,
	"metadata.google.internal": true, "instance-data": true,
	"169.254.169.254": true, "100.100.100.200": true, // 云厂商元数据地址
}

type bridgeHTTPRequest struct {
	URL     string            `json:"url"`
	Method  string            `json:"method"`
	Headers map[string]string `json:"headers"`
	Body    string            `json:"body"` // base64，可为空
}

type bridgeHTTPResponse struct {
	Status     int               `json:"status"`
	Headers    map[string]string `json:"headers"`
	BodyBase64 string            `json:"body_base64"`
}

type bridgeTicket struct {
	URL     string            `json:"u"`
	Headers map[string]string `json:"h"`
	Exp     int64             `json:"exp"`
}

// validateBridgeTarget 校验目标地址，阻断回环/链路本地/云元数据等 SSRF 目标。
// IP 层的最终拦截在 dialControl 完成（防 DNS rebinding）。
func validateBridgeTarget(raw string, allowLoopback bool) (*url.URL, error) {
	raw = strings.TrimSpace(raw)
	if raw == "" {
		return nil, errors.New("缺少目标地址")
	}
	u, err := url.Parse(raw)
	if err != nil {
		return nil, fmt.Errorf("目标地址格式错误: %w", err)
	}
	if u.Scheme != "http" && u.Scheme != "https" {
		return nil, errors.New("仅支持 http/https")
	}
	if u.User != nil {
		return nil, errors.New("目标地址不允许内嵌账号密码")
	}
	host := strings.ToLower(u.Hostname())
	if host == "" {
		return nil, errors.New("缺少目标主机")
	}
	if bridgeBlockedHosts[host] {
		return nil, errors.New("目标地址不允许访问本机或元数据服务，请填写 NAS/服务器的局域网 IP")
	}
	if ip := net.ParseIP(host); ip != nil {
		if !allowLoopback && (ip.IsLoopback() || ip.IsLinkLocalUnicast() || ip.IsLinkLocalMulticast() || ip.IsUnspecified() || ip.IsMulticast()) {
			return nil, errors.New("禁止访问回环/链路本地地址；同机部署可开启 bridge.allow_loopback")
		}
	}
	return u, nil
}

func (s *Server) bridgeAllowLoopback() bool { return s.cfg.Bridge.AllowLoopback }

func (s *Server) bridgeClient() *http.Client {
	allowLoopback := s.bridgeAllowLoopback()
	transport := &http.Transport{
		Proxy: http.ProxyFromEnvironment,
		DialContext: (&net.Dialer{
			Timeout: 5 * time.Second,
			Control: func(_ string, address string, _ syscall.RawConn) error {
				host, _, err := net.SplitHostPort(address)
				if err != nil {
					return err
				}
				ip := net.ParseIP(host)
				if ip == nil {
					return fmt.Errorf("无法解析目标 IP: %s", host)
				}
				if !allowLoopback && (ip.IsLoopback() || ip.IsLinkLocalUnicast() || ip.IsLinkLocalMulticast() || ip.IsUnspecified() || ip.IsMulticast()) {
					return fmt.Errorf("blocked address: %s", ip)
				}
				return nil
			},
		}).DialContext,
		MaxIdleConns:          32,
		IdleConnTimeout:       60 * time.Second,
		TLSHandshakeTimeout:   10 * time.Second,
		ResponseHeaderTimeout: bridgeRequestTimeout,
	}
	return &http.Client{
		Transport: transport,
		CheckRedirect: func(req *http.Request, via []*http.Request) error {
			if len(via) >= bridgeMaxRedirects {
				return errors.New("重定向次数过多")
			}
			_, err := validateBridgeTarget(req.URL.String(), allowLoopback)
			return err
		},
	}
}

func filterBridgeHeaders(in map[string]string) map[string]string {
	out := map[string]string{}
	for k, v := range in {
		if bridgeAllowedHeaders[strings.ToLower(k)] && strings.TrimSpace(v) != "" {
			out[http.CanonicalHeaderKey(k)] = v
		}
	}
	return out
}

func (s *Server) newBridgeOutbound(method, raw string, headers map[string]string, body io.Reader) (*http.Request, error) {
	if !bridgeAllowedMethods[strings.ToUpper(method)] {
		return nil, fmt.Errorf("不允许的请求方法: %s", method)
	}
	if _, err := validateBridgeTarget(raw, s.bridgeAllowLoopback()); err != nil {
		return nil, err
	}
	req, err := http.NewRequest(strings.ToUpper(method), raw, body)
	if err != nil {
		return nil, err
	}
	for k, v := range filterBridgeHeaders(headers) {
		req.Header.Set(k, v)
	}
	identity.Apply(req) // 统一 VidHub 身份（User-Agent / X-Application）
	return req, nil
}

// bridgeHTTP POST /api/bridge/http
func (s *Server) bridgeHTTP(c *gin.Context) {
	var in bridgeHTTPRequest
	if err := c.ShouldBindJSON(&in); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"error": err.Error()})
		return
	}
	var body io.Reader
	if in.Body != "" {
		decoded, err := base64.StdEncoding.DecodeString(in.Body)
		if err != nil {
			c.JSON(http.StatusBadRequest, gin.H{"error": "body 不是合法的 base64"})
			return
		}
		if len(decoded) > bridgeMaxRequestBody {
			c.JSON(http.StatusBadRequest, gin.H{"error": "请求体过大"})
			return
		}
		body = bytes.NewReader(decoded)
	}
	req, err := s.newBridgeOutbound(in.Method, in.URL, in.Headers, body)
	if err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"error": err.Error()})
		return
	}
	ctx, cancel := context.WithTimeout(c.Request.Context(), bridgeRequestTimeout)
	defer cancel()
	client := s.bridgeClient()
	defer client.CloseIdleConnections()
	res, err := client.Do(req.WithContext(ctx))
	if err != nil {
		c.JSON(http.StatusBadGateway, gin.H{"error": "上游连接失败: " + err.Error()})
		return
	}
	defer res.Body.Close()
	data, err := io.ReadAll(io.LimitReader(res.Body, bridgeMaxResponseBody+1))
	if err != nil {
		c.JSON(http.StatusBadGateway, gin.H{"error": "读取上游响应失败: " + err.Error()})
		return
	}
	if len(data) > bridgeMaxResponseBody {
		c.JSON(http.StatusBadGateway, gin.H{"error": "上游响应超过 4MB，请改用更小的目录范围"})
		return
	}
	h := map[string]string{}
	for k, v := range res.Header {
		if len(v) > 0 {
			h[k] = v[0]
		}
	}
	c.JSON(http.StatusOK, bridgeHTTPResponse{
		Status: res.StatusCode, Headers: h,
		BodyBase64: base64.StdEncoding.EncodeToString(data),
	})
}

func (s *Server) bridgeGCM() (cipher.AEAD, error) {
	key := sha256.Sum256([]byte(s.cfg.JWT.Secret + "|vidnest-bridge-ticket"))
	block, err := aes.NewCipher(key[:])
	if err != nil {
		return nil, err
	}
	return cipher.NewGCM(block)
}

func (s *Server) sealTicket(t bridgeTicket) (string, error) {
	gcm, err := s.bridgeGCM()
	if err != nil {
		return "", err
	}
	plain, err := json.Marshal(t)
	if err != nil {
		return "", err
	}
	nonce := make([]byte, gcm.NonceSize())
	if _, err := rand.Read(nonce); err != nil {
		return "", err
	}
	return base64.RawURLEncoding.EncodeToString(gcm.Seal(nonce, nonce, plain, nil)), nil
}

func (s *Server) openTicket(token string) (*bridgeTicket, error) {
	gcm, err := s.bridgeGCM()
	if err != nil {
		return nil, err
	}
	raw, err := base64.RawURLEncoding.DecodeString(token)
	if err != nil || len(raw) < gcm.NonceSize()+gcm.Overhead() {
		return nil, errors.New("无效的连接令牌")
	}
	plain, err := gcm.Open(nil, raw[:gcm.NonceSize()], raw[gcm.NonceSize():], nil)
	if err != nil {
		return nil, errors.New("连接令牌校验失败")
	}
	var t bridgeTicket
	if err := json.Unmarshal(plain, &t); err != nil {
		return nil, errors.New("连接令牌内容错误")
	}
	if t.Exp < time.Now().Unix() {
		return nil, errors.New("连接令牌已过期，请重新打开影片")
	}
	return &t, nil
}

// bridgeSign POST /api/bridge/sign：把目标直链与凭据加密进短时令牌，避免在 URL 上暴露 Basic 凭据
func (s *Server) bridgeSign(c *gin.Context) {
	var in struct {
		URL     string            `json:"url"`
		Headers map[string]string `json:"headers"`
	}
	if err := c.ShouldBindJSON(&in); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"error": err.Error()})
		return
	}
	if _, err := validateBridgeTarget(in.URL, s.bridgeAllowLoopback()); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"error": err.Error()})
		return
	}
	t, err := s.sealTicket(bridgeTicket{
		URL: in.URL, Headers: filterBridgeHeaders(in.Headers),
		Exp: time.Now().Add(bridgeStreamTTL).Unix(),
	})
	if err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"error": err.Error()})
		return
	}
	c.JSON(http.StatusOK, gin.H{"path": "/api/bridge/stream?t=" + url.QueryEscape(t), "expires_in": int(bridgeStreamTTL.Seconds())})
}

// bridgeStream GET /api/bridge/stream?t=...：Range 流式转发，供 <video src> 使用
func (s *Server) bridgeStream(c *gin.Context) {
	ticket, err := s.openTicket(c.Query("t"))
	if err != nil {
		c.JSON(http.StatusUnauthorized, gin.H{"error": err.Error()})
		return
	}
	headers := map[string]string{}
	for k, v := range ticket.Headers {
		headers[k] = v
	}
	if r := c.GetHeader("Range"); r != "" {
		headers["Range"] = r
	}
	if p := c.GetHeader("If-Range"); p != "" {
		headers["If-Range"] = p
	}
	req, err := s.newBridgeOutbound(http.MethodGet, ticket.URL, headers, nil)
	if err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"error": err.Error()})
		return
	}
	client := s.bridgeClient()
	client.Timeout = 0 // 流式播放不设整体超时，由请求 context 控制
	defer client.CloseIdleConnections()
	res, err := client.Do(req.WithContext(c.Request.Context()))
	if err != nil {
		c.JSON(http.StatusBadGateway, gin.H{"error": "上游连接失败: " + err.Error()})
		return
	}
	defer res.Body.Close()
	for _, k := range []string{
		"Content-Type", "Content-Length", "Content-Range", "Accept-Ranges", "ETag", "Last-Modified", "Content-Disposition",
	} {
		if v := res.Header.Get(k); v != "" {
			c.Header(k, v)
		}
	}
	c.Status(res.StatusCode)
	if _, err := io.Copy(c.Writer, res.Body); err != nil && !errors.Is(err, io.ErrUnexpectedEOF) {
		s.log.Debug("bridge stream copy ended", "err", err)
	}
}
