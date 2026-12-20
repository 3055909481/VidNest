// Package images 提供海报/背景图的本地磁盘缓存（替代对象存储角色）。
// 仅允许抓取白名单图片域名，按 URL 的 SHA-1 命名落盘，原子写入，供 /api/images/:name 提供访问。
package images

import (
	"context"
	"crypto/sha1"
	"encoding/hex"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"os"
	"path/filepath"
	"regexp"
	"strings"
	"time"

	"github.com/3055909481/VidNest/server/internal/identity"
)

const maxImageBytes = 10 << 20

// nameRe 只允许 40 位十六进制 SHA-1 + 图片扩展名（防目录穿越）
var nameRe = regexp.MustCompile(`^[a-f0-9]{40}\.(jpg|jpeg|png|webp)$`)

// Cache 图片磁盘缓存
type Cache struct {
	Dir string
	// AllowedHosts 允许抓取的主机名（小写）；为空时仅允许 image.tmdb.org
	AllowedHosts map[string]bool
	HTTP         *http.Client
}

// New 创建缓存；dir 为空使用 ./data/images
func New(dir string) *Cache {
	if strings.TrimSpace(dir) == "" {
		dir = "./data/images"
	}
	return &Cache{
		Dir:          dir,
		AllowedHosts: map[string]bool{"image.tmdb.org": true},
		HTTP:         &http.Client{Timeout: 20 * time.Second},
	}
}

// ValidName 判断文件名是否为合法的缓存图片名
func ValidName(name string) bool { return nameRe.MatchString(name) }

// Path 返回合法缓存图片的磁盘路径；非法名称返回错误
func (c *Cache) Path(name string) (string, error) {
	if !ValidName(name) {
		return "", fmt.Errorf("invalid image name")
	}
	return filepath.Join(c.Dir, name), nil
}

// NameFor 返回 URL 对应的缓存文件名（sha1 + 扩展名）
func NameFor(rawURL string) string {
	ext := ".jpg"
	if u, err := url.Parse(rawURL); err == nil {
		switch strings.ToLower(filepath.Ext(u.Path)) {
		case ".png":
			ext = ".png"
		case ".webp":
			ext = ".webp"
		case ".jpeg":
			ext = ".jpeg"
		}
	}
	sum := sha1.Sum([]byte(rawURL))
	return hex.EncodeToString(sum[:]) + ext
}

func (c *Cache) hostAllowed(host string) bool {
	host = strings.ToLower(host)
	if len(c.AllowedHosts) == 0 {
		return host == "image.tmdb.org"
	}
	return c.AllowedHosts[host]
}

// Fetch 下载并缓存图片，返回缓存文件名；已缓存时直接返回不发起网络请求。
// 仅允许 http/https、白名单主机、无内嵌凭据、响应为图片且不超过 10MB。
func (c *Cache) Fetch(ctx context.Context, rawURL string) (string, error) {
	rawURL = strings.TrimSpace(rawURL)
	if rawURL == "" {
		return "", fmt.Errorf("empty image url")
	}
	u, err := url.Parse(rawURL)
	if err != nil {
		return "", fmt.Errorf("invalid image url: %w", err)
	}
	if u.Scheme != "http" && u.Scheme != "https" {
		return "", fmt.Errorf("unsupported image scheme")
	}
	if u.User != nil {
		return "", fmt.Errorf("image url must not contain credentials")
	}
	if !c.hostAllowed(u.Hostname()) {
		return "", fmt.Errorf("image host not allowed: %s", u.Hostname())
	}
	name := NameFor(rawURL)
	if err := os.MkdirAll(c.Dir, 0o755); err != nil {
		return "", err
	}
	final := filepath.Join(c.Dir, name)
	if info, err := os.Stat(final); err == nil && info.Size() > 0 {
		return name, nil
	}
	client := c.HTTP
	if client == nil {
		client = &http.Client{Timeout: 20 * time.Second}
	}
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, rawURL, nil)
	if err != nil {
		return "", err
	}
	identity.Apply(req)
	resp, err := client.Do(req)
	if err != nil {
		return "", fmt.Errorf("fetch image: %w", err)
	}
	defer resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		return "", fmt.Errorf("image status %d", resp.StatusCode)
	}
	if ct := strings.ToLower(resp.Header.Get("Content-Type")); ct != "" && !strings.HasPrefix(ct, "image/") {
		return "", fmt.Errorf("not an image: %s", ct)
	}
	data, err := io.ReadAll(io.LimitReader(resp.Body, maxImageBytes+1))
	if err != nil {
		return "", err
	}
	if len(data) == 0 {
		return "", fmt.Errorf("empty image body")
	}
	if len(data) > maxImageBytes {
		return "", fmt.Errorf("image too large")
	}
	tmp, err := os.CreateTemp(c.Dir, "tmp-img-*")
	if err != nil {
		return "", err
	}
	tmpPath := tmp.Name()
	if _, err := tmp.Write(data); err != nil {
		tmp.Close()
		os.Remove(tmpPath)
		return "", err
	}
	tmp.Close()
	if err := os.Rename(tmpPath, final); err != nil {
		os.Remove(tmpPath)
		// 并发下载同一图片：已有其他请求生成完成
		if info, serr := os.Stat(final); serr == nil && info.Size() > 0 {
			return name, nil
		}
		return "", err
	}
	return name, nil
}
