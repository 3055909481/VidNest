package source

import (
	"bytes"
	"context"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"path"
	"strings"
	"sync"
	"time"

	"github.com/3055909481/VidNest/server/internal/identity"
)

// AlistSource 通过 Alist Open API 聚合网盘（115/阿里/百度/天翼/Google Drive 等）
type AlistSource struct {
	BaseURL   string
	Username  string
	Password  string
	VideoExts map[string]bool
	HTTP      *http.Client
	// Mode 播放模式：proxy（默认，服务端代理）| auto/redirect（预检后可直连时 302 到网盘 CDN）
	Mode string

	mu       sync.Mutex
	token    string
	tokenExp time.Time
}

func NewAlistFromConfig(cfg map[string]any, exts []string) (*AlistSource, error) {
	base := ConfigString(cfg, "url")
	if base == "" {
		base = ConfigString(cfg, "endpoint")
	}
	if base == "" {
		return nil, fmt.Errorf("alist source requires config.url")
	}
	token := ConfigString(cfg, "token") // 允许直接配置 token 跳过登录
	mode := strings.ToLower(ConfigString(cfg, "mode"))
	if mode != "auto" && mode != "redirect" {
		mode = "proxy"
	}
	return &AlistSource{
		BaseURL:   strings.TrimRight(base, "/"),
		Username:  ConfigString(cfg, "username"),
		Password:  ConfigString(cfg, "password"),
		VideoExts: extMap(exts),
		HTTP:      &http.Client{Timeout: 60 * time.Second},
		Mode:      mode,
		token:     token,
	}, nil
}

func (s *AlistSource) Kind() string { return "alist" }
func (s *AlistSource) Path(string) (string, error) {
	return "", fmt.Errorf("alist source does not support direct local path")
}

type alistLoginResp struct {
	Code int    `json:"code"`
	Msg  string `json:"msg"`
	Data struct {
		Token string `json:"token"`
	} `json:"data"`
}

type alistListResp struct {
	Code int    `json:"code"`
	Msg  string `json:"msg"`
	Data struct {
		Files []struct {
			Name  string    `json:"name"`
			Path  string    `json:"path"`
			IsDir bool      `json:"is_dir"`
			Size  int64     `json:"size"`
			Mtime time.Time `json:"modified"`
		} `json:"files"`
	} `json:"data"`
}

type alistGetResp struct {
	Code int    `json:"code"`
	Msg  string `json:"msg"`
	Data struct {
		RawURL string `json:"raw_url"`
		URL    string `json:"url"`
	} `json:"data"`
}

// token 自动登录/刷新
func (s *AlistSource) ensureToken(ctx context.Context) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.token != "" && time.Now().Before(s.tokenExp) {
		return nil
	}
	if s.Username == "" || s.Password == "" {
		if s.token != "" {
			s.tokenExp = time.Now().Add(time.Hour)
			return nil
		}
		return fmt.Errorf("alist needs username/password or token")
	}
	body, _ := json.Marshal(map[string]string{"username": s.Username, "password": s.Password})
	u := s.BaseURL + "/api/auth/login"
	req, err := http.NewRequestWithContext(ctx, http.MethodPost, u, bytes.NewReader(body))
	if err != nil {
		return err
	}
	identity.Apply(req)
	req.Header.Set("Content-Type", "application/json")
	resp, err := s.HTTP.Do(req)
	if err != nil {
		return err
	}
	defer resp.Body.Close()
	var lr alistLoginResp
	if err := json.NewDecoder(resp.Body).Decode(&lr); err != nil {
		return err
	}
	if lr.Code != 200 || lr.Data.Token == "" {
		return fmt.Errorf("alist login failed: code=%d msg=%s", lr.Code, lr.Msg)
	}
	s.token = lr.Data.Token
	s.tokenExp = time.Now().Add(12 * time.Hour)
	return nil
}

func (s *AlistSource) doJSON(ctx context.Context, method, u string, body io.Reader, out any) error {
	req, err := http.NewRequestWithContext(ctx, method, u, body)
	if err != nil {
		return err
	}
	identity.Apply(req)
	req.Header.Set("Authorization", s.token)
	if body != nil {
		req.Header.Set("Content-Type", "application/json")
	}
	resp, err := s.HTTP.Do(req)
	if err != nil {
		return err
	}
	defer resp.Body.Close()
	if err := json.NewDecoder(resp.Body).Decode(out); err != nil {
		return fmt.Errorf("alist decode %s: %w", u, err)
	}
	return nil
}

// alistAbs 规范化为 Alist API 要求的绝对路径（/api/fs/list 与 /api/fs/get 需要以 "/" 开头）
func alistAbs(p string) string {
	p = strings.TrimSpace(p)
	if p == "" || p == "/" {
		return "/"
	}
	return "/" + strings.TrimLeft(p, "/")
}

// List 递归列出 Alist 路径下所有视频
func (s *AlistSource) List(ctx context.Context, dir string) ([]Entry, error) {
	return s.list(ctx, dir, true)
}

// ListAll 递归列出全部文件（不过滤视频扩展名，用于发现外挂字幕）
func (s *AlistSource) ListAll(ctx context.Context, dir string) ([]Entry, error) {
	return s.list(ctx, dir, false)
}

func (s *AlistSource) list(ctx context.Context, dir string, videosOnly bool) ([]Entry, error) {
	if err := s.ensureToken(ctx); err != nil {
		return nil, err
	}
	out := make([]Entry, 0)
	var walk func(string) error
	walk = func(p string) error {
		p = alistAbs(p)
		body, _ := json.Marshal(map[string]any{
			"path": p, "password": "", "page": 1, "per_page": 0, "refresh": false,
		})
		u := s.BaseURL + "/api/fs/list"
		var lr alistListResp
		if err := s.doJSON(ctx, http.MethodPost, u, bytes.NewReader(body), &lr); err != nil {
			return err
		}
		if lr.Code != 200 {
			return fmt.Errorf("alist list %s failed: code=%d msg=%s", p, lr.Code, lr.Msg)
		}
		for _, f := range lr.Data.Files {
			child := strings.TrimRight(p, "/") + "/" + f.Name
			if f.IsDir {
				if err := walk(child); err != nil {
					return err
				}
				continue
			}
			if videosOnly && !s.VideoExts[strings.ToLower(path.Ext(f.Name))] {
				continue
			}
			out = append(out, Entry{Path: strings.TrimLeft(child, "/"), Size: f.Size, Mtime: f.Mtime.UnixMilli()})
		}
		return nil
	}
	if err := walk(dir); err != nil {
		return nil, err
	}
	return out, nil
}

func (s *AlistSource) Stat(ctx context.Context, p string) (Entry, error) {
	entries, err := s.List(ctx, path.Dir(p))
	if err != nil {
		return Entry{}, err
	}
	for _, e := range entries {
		if e.Path == strings.TrimLeft(p, "/") {
			return e, nil
		}
	}
	return Entry{}, fmt.Errorf("alist path not found: %s", p)
}

// getRawURL 拿到文件直链（带 token 刷新重试）
func (s *AlistSource) getRawURL(ctx context.Context, p string) (string, error) {
	body, _ := json.Marshal(map[string]string{"path": alistAbs(p)})
	u := s.BaseURL + "/api/fs/get"
	var gr alistGetResp
	if err := s.doJSON(ctx, http.MethodPost, u, bytes.NewReader(body), &gr); err != nil {
		return "", err
	}
	if gr.Code != 200 {
		return "", fmt.Errorf("alist get failed: code=%d msg=%s", gr.Code, gr.Msg)
	}
	if gr.Data.RawURL != "" {
		return gr.Data.RawURL, nil
	}
	return gr.Data.URL, nil
}

func (s *AlistSource) Open(ctx context.Context, p string, offset, length int64) (io.ReadCloser, error) {
	rawURL, err := s.getRawURL(ctx, p)
	if err != nil {
		return nil, err
	}
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, rawURL, nil)
	if err != nil {
		return nil, err
	}
	// 网盘直链/代理读取同样使用 VidHub 身份（部分直链按 UA 绑定）
	identity.Apply(req)
	if offset > 0 {
		if length > 0 {
			req.Header.Set("Range", fmt.Sprintf("bytes=%d-%d", offset, offset+length-1))
		} else {
			req.Header.Set("Range", fmt.Sprintf("bytes=%d-", offset))
		}
	}
	resp, err := s.HTTP.Do(req)
	if err != nil {
		return nil, err
	}
	if resp.StatusCode != http.StatusOK && resp.StatusCode != http.StatusPartialContent {
		resp.Body.Close()
		return nil, fmt.Errorf("alist raw GET status %d", resp.StatusCode)
	}
	return resp.Body, nil
}

// RedirectMode 返回直链播放模式（proxy 默认；auto/redirect 允许预检后 302 直连）
func (s *AlistSource) RedirectMode() string {
	if s.Mode == "" {
		return "proxy"
	}
	return s.Mode
}

// RawURL 获取网盘直链（实现 RedirectSource；proxy 模式下返回错误由调用方回退代理）
func (s *AlistSource) RawURL(ctx context.Context, p string) (string, error) {
	if s.RedirectMode() == "proxy" {
		return "", fmt.Errorf("alist proxy mode")
	}
	if err := s.ensureToken(ctx); err != nil {
		return "", err
	}
	return s.getRawURL(ctx, p)
}
