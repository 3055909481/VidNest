// Package discovery 实现局域网 UDP 探测应答：手机/TV 广播发现 VidNest 服务端，无需手动输入 IP。
package discovery

import (
	"context"
	"encoding/json"
	"errors"
	"net"
	"strings"
)

const (
	DefaultPort  = 41234
	probePayload = "discover"
)

// Info 服务端向局域网广播的身份信息
type Info struct {
	Name         string
	Version      string
	HTTPPort     int
	Scheme       string
	AuthRequired bool
}

// Responder 监听 UDP 端口并回复发现探测
type Responder struct {
	Port int
	Info Info
}

func New(info Info, port int) *Responder {
	if port <= 0 {
		port = DefaultPort
	}
	if info.Scheme == "" {
		info.Scheme = "http"
	}
	if info.HTTPPort <= 0 {
		info.HTTPPort = 8080
	}
	if strings.TrimSpace(info.Name) == "" {
		info.Name = "VidNest 服务端"
	}
	return &Responder{Port: port, Info: info}
}

type probe struct {
	Vidnest string `json:"vidnest"`
	V       int    `json:"v"`
}

// Reply 处理单个 UDP 探测包：匹配探测格式才返回应答 JSON，否则 nil
func (r *Responder) Reply(data []byte) []byte {
	var p probe
	if err := json.Unmarshal([]byte(strings.TrimSpace(string(data))), &p); err != nil {
		return nil
	}
	if !strings.EqualFold(p.Vidnest, probePayload) {
		return nil
	}
	resp, err := json.Marshal(map[string]any{
		"service":       "vidnest",
		"type":          "discovery_response",
		"v":             1,
		"name":          r.Info.Name,
		"version":       r.Info.Version,
		"http_port":     r.Info.HTTPPort,
		"scheme":        r.Info.Scheme,
		"auth_required": r.Info.AuthRequired,
	})
	if err != nil {
		return nil
	}
	return resp
}

// Serve 绑定 0.0.0.0:Port 并持续响应，直到 ctx 取消
func (r *Responder) Serve(ctx context.Context) error {
	conn, err := net.ListenUDP("udp4", &net.UDPAddr{IP: net.IPv4zero, Port: r.Port})
	if err != nil {
		return err
	}
	return r.ServeConn(ctx, conn)
}

// ServeConn 在已有 UDP 连接上响应（便于测试与复用）
func (r *Responder) ServeConn(ctx context.Context, conn *net.UDPConn) error {
	done := make(chan struct{})
	go func() {
		select {
		case <-ctx.Done():
			_ = conn.Close()
		case <-done:
		}
	}()
	defer close(done)

	buf := make([]byte, 512)
	for {
		n, from, err := conn.ReadFromUDP(buf)
		if err != nil {
			if errors.Is(err, net.ErrClosed) || ctx.Err() != nil {
				return nil
			}
			// 单个包读取错误不终止服务
			continue
		}
		if resp := r.Reply(buf[:n]); resp != nil && from != nil {
			_, _ = conn.WriteToUDP(resp, from)
		}
	}
}
