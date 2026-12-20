package source

import (
	"context"
	"fmt"
	"net"
	"net/http"
	"net/url"
	"strings"
	"time"

	"github.com/3055909481/VidNest/server/internal/identity"
)

// RedirectSource 可选能力：支持客户端 302 直连的源（如 Alist 网盘直链）。
// RedirectMode: proxy（默认，不直连）| auto | redirect（预检可直连时 302）。
type RedirectSource interface {
	RawURL(ctx context.Context, path string) (string, error)
	RedirectMode() string
}

const maxRedirectHops = 5

// IsPublicHTTPURL 判断 URL 是否可交给客户端直连：仅 http/https、无内嵌凭据、
// 主机不是回环/私网/链路本地/未指定 IP，也不是 localhost / .local。
func IsPublicHTTPURL(u *url.URL) bool {
	if u == nil || (u.Scheme != "http" && u.Scheme != "https") {
		return false
	}
	if u.User != nil {
		return false // 带凭据的地址不能交给客户端
	}
	host := strings.ToLower(strings.TrimSuffix(u.Hostname(), "."))
	if host == "" || host == "localhost" || strings.HasSuffix(host, ".local") || strings.HasSuffix(host, ".internal") {
		return false
	}
	if ip := net.ParseIP(host); ip != nil {
		if ip.IsLoopback() || ip.IsPrivate() || ip.IsLinkLocalUnicast() || ip.IsLinkLocalMulticast() ||
			ip.IsUnspecified() || ip.IsMulticast() {
			return false
		}
	}
	return true
}

func isHTTPURL(raw string) bool {
	u, err := url.Parse(raw)
	return err == nil && (u.Scheme == "http" || u.Scheme == "https") && u.Host != ""
}

// ResolveRedirect 预检直链：用 Range: bytes=0-0 跟随最多 5 跳 302，返回最终 URL。
// 仅当最终地址为公网可直连（IsPublicHTTPURL）时 redirectable=true；
// 失败或落到内网/带凭据地址时由调用方回退服务端代理。
func ResolveRedirect(ctx context.Context, client *http.Client, rawURL string) (final string, redirectable bool, err error) {
	if !isHTTPURL(rawURL) {
		return rawURL, false, fmt.Errorf("not an http url")
	}
	var c http.Client
	if client != nil {
		c = *client
	} else {
		c = http.Client{Timeout: 10 * time.Second}
	}
	// 手动跟随重定向，便于限制跳数与逐跳检查
	c.CheckRedirect = func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse }
	cur := rawURL
	for hop := 0; hop <= maxRedirectHops; hop++ {
		req, err := http.NewRequestWithContext(ctx, http.MethodGet, cur, nil)
		if err != nil {
			return cur, false, err
		}
		req.Header.Set("Range", "bytes=0-0")
		identity.Apply(req)
		resp, err := c.Do(req)
		if err != nil {
			return cur, false, err
		}
		loc := resp.Header.Get("Location")
		_, _ = ioDiscardCopy(resp)
		_ = resp.Body.Close()
		if resp.StatusCode >= 300 && resp.StatusCode < 400 && loc != "" {
			if hop == maxRedirectHops {
				return cur, false, fmt.Errorf("too many redirects")
			}
			base := resp.Request.URL
			next, err := base.Parse(loc)
			if err != nil {
				return cur, false, err
			}
			cur = next.String()
			continue
		}
		finalU, err := url.Parse(cur)
		if err != nil {
			return cur, false, err
		}
		return cur, IsPublicHTTPURL(finalU), nil
	}
	return cur, false, fmt.Errorf("too many redirects")
}

func ioDiscardCopy(resp *http.Response) (int64, error) {
	// 仅丢弃最多 4KB 探测响应体，避免大量读取
	buf := make([]byte, 4096)
	n, _ := resp.Body.Read(buf)
	return int64(n), nil
}
