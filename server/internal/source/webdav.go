package source

import (
	"context"
	"encoding/xml"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"path"
	"strconv"
	"strings"
	"time"

	"github.com/3055909481/VidNest/server/internal/identity"
)

// WebDAVSource WebDAV 数据源
type WebDAVSource struct {
	BaseURL   string
	Username  string
	Password  string
	VideoExts map[string]bool
	HTTP      *http.Client
}

func NewWebDAVFromConfig(cfg map[string]any, exts []string) (*WebDAVSource, error) {
	base := ConfigString(cfg, "url")
	if base == "" {
		base = ConfigString(cfg, "endpoint")
	}
	if base == "" {
		return nil, fmt.Errorf("webdav source requires config.url")
	}
	return &WebDAVSource{
		BaseURL:   strings.TrimRight(base, "/"),
		Username:  ConfigString(cfg, "username"),
		Password:  ConfigString(cfg, "password"),
		VideoExts: extMap(exts),
		HTTP:      &http.Client{Timeout: 30 * time.Second},
	}, nil
}

func extMap(exts []string) map[string]bool {
	m := make(map[string]bool, len(exts))
	for _, e := range exts {
		m[strings.ToLower(e)] = true
	}
	return m
}

func (s *WebDAVSource) Kind() string { return "webdav" }
func (s *WebDAVSource) Path(string) (string, error) {
	return "", fmt.Errorf("webdav source does not support direct local path")
}

// escapeDAVPath 按路径段转义（空格/中文/#/? 等直接拼进 URL 会破坏请求或注入 query）
func escapeDAVPath(p string) string {
	segs := strings.Split(strings.TrimLeft(p, "/"), "/")
	for i, seg := range segs {
		segs[i] = url.PathEscape(seg)
	}
	return strings.Join(segs, "/")
}

func (s *WebDAVSource) request(ctx context.Context, method, p string, body io.Reader) (*http.Request, error) {
	u := s.BaseURL + "/" + escapeDAVPath(p)
	req, err := http.NewRequestWithContext(ctx, method, u, body)
	if err != nil {
		return nil, err
	}
	identity.Apply(req)
	if s.Username != "" {
		req.SetBasicAuth(s.Username, s.Password)
	}
	return req, nil
}

// davMultistatus WebDAV PROPFIND 响应结构
type davMultistatus struct {
	XMLName   xml.Name `xml:"multistatus"`
	Responses []struct {
		Href     string `xml:"href"`
		Propstat []struct {
			Prop struct {
				ResourceType struct {
					Collection any `xml:"collection"`
				} `xml:"resourcetype"`
				ContentLength string `xml:"getcontentlength"`
				LastModified  string `xml:"getlastmodified"`
			} `xml:"prop"`
			Status string `xml:"status"`
		} `xml:"propstat"`
	} `xml:"response"`
}

func decodeHref(href, baseURL string) string {
	// href 可能是绝对路径 /webdav/foo 或完整 URL；url.Parse 会做一次路径解码（相对路径也需解码）
	if u, err := url.Parse(href); err == nil && u.Path != "" {
		href = u.Path
	}
	// 去掉 base 的路径前缀
	basePath := ""
	if u, err := url.Parse(baseURL); err == nil {
		basePath = strings.TrimRight(u.Path, "/")
	}
	p := href
	if basePath != "" && (p == basePath || strings.HasPrefix(p, basePath+"/")) {
		p = strings.TrimPrefix(p, basePath)
	}
	p = strings.TrimLeft(p, "/")
	// url.Parse 已对 Path 解码；此处不可再次 PathUnescape，否则文件名里的字面 %xx 会被二次解码
	return strings.TrimSuffix(p, "/")
}

func (s *WebDAVSource) listDir(ctx context.Context, dir string, recursive, videosOnly bool) ([]Entry, error) {
	body := `<?xml version="1.0" encoding="utf-8"?>
<d:propfind xmlns:d="DAV:"><d:prop><d:resourcetype/><d:getcontentlength/><d:getlastmodified/></d:prop></d:propfind>`
	depth := "1"
	if recursive {
		depth = "infinity"
	}
	req, err := s.request(ctx, "PROPFIND", dir, strings.NewReader(body))
	if err != nil {
		return nil, err
	}
	req.Header.Set("Depth", depth)
	req.Header.Set("Content-Type", "application/xml; charset=utf-8")

	resp, err := s.HTTP.Do(req)
	if err != nil {
		return nil, fmt.Errorf("webdav PROPFIND: %w", err)
	}
	defer resp.Body.Close()
	if resp.StatusCode != http.StatusMultiStatus {
		return nil, fmt.Errorf("webdav PROPFIND status %d", resp.StatusCode)
	}
	var ms davMultistatus
	if err := xml.NewDecoder(resp.Body).Decode(&ms); err != nil {
		return nil, fmt.Errorf("webdav parse multistatus: %w", err)
	}

	entries := make([]Entry, 0, len(ms.Responses))
	for _, r := range ms.Responses {
		p := decodeHref(r.Href, s.BaseURL)
		if p == "" {
			continue
		}
		var isDir bool
		var size int64
		var mtime int64
		for _, ps := range r.Propstat {
			if !strings.Contains(ps.Status, "200") {
				continue
			}
			isDir = ps.Prop.ResourceType.Collection != nil
			if ps.Prop.ContentLength != "" {
				size, _ = strconv.ParseInt(ps.Prop.ContentLength, 10, 64)
			}
			if lm := ps.Prop.LastModified; lm != "" {
				if t, err := http.ParseTime(lm); err == nil {
					mtime = t.UnixMilli()
				}
			}
		}
		// 跳过被查询目录自身的 collection 条目；文件自身的 PROPFIND 需保留（供 Stat）
		if isDir && p == strings.Trim(dir, "/") {
			continue
		}
		if videosOnly && !isDir && !s.VideoExts[strings.ToLower(path.Ext(p))] {
			continue
		}
		entries = append(entries, Entry{Path: p, Size: size, Mtime: mtime, IsDir: isDir})
	}
	return entries, nil
}

// List 递归列出目录下所有视频文件（WebDAV 用 infinity PROPFIND 一次拿全）
func (s *WebDAVSource) List(ctx context.Context, dir string) ([]Entry, error) {
	return s.listFiltered(ctx, dir, true)
}

// ListAll 列出全部文件（不过滤视频扩展名）
func (s *WebDAVSource) ListAll(ctx context.Context, dir string) ([]Entry, error) {
	return s.listFiltered(ctx, dir, false)
}

func (s *WebDAVSource) listFiltered(ctx context.Context, dir string, videosOnly bool) ([]Entry, error) {
	all, err := s.listDir(ctx, dir, true, videosOnly)
	if err != nil {
		return nil, err
	}
	out := make([]Entry, 0, len(all))
	for _, e := range all {
		if !e.IsDir {
			out = append(out, e)
		}
	}
	return out, nil
}

func (s *WebDAVSource) Stat(ctx context.Context, p string) (Entry, error) {
	all, err := s.listDir(ctx, p, false, false)
	if err != nil {
		return Entry{}, err
	}
	target := strings.Trim(p, "/")
	for _, e := range all {
		if e.Path == target {
			return e, nil
		}
	}
	return Entry{}, fmt.Errorf("webdav path not found: %s", p)
}

func (s *WebDAVSource) Open(ctx context.Context, p string, offset, length int64) (io.ReadCloser, error) {
	req, err := s.request(ctx, http.MethodGet, p, nil)
	if err != nil {
		return nil, err
	}
	if offset > 0 {
		if length > 0 {
			req.Header.Set("Range", fmt.Sprintf("bytes=%d-%d", offset, offset+length-1))
		} else {
			req.Header.Set("Range", fmt.Sprintf("bytes=%d-", offset))
		}
	} else if length > 0 {
		req.Header.Set("Range", fmt.Sprintf("bytes=0-%d", length-1))
	}
	resp, err := s.HTTP.Do(req)
	if err != nil {
		return nil, err
	}
	if resp.StatusCode != http.StatusOK && resp.StatusCode != http.StatusPartialContent {
		resp.Body.Close()
		return nil, fmt.Errorf("webdav GET status %d for %s", resp.StatusCode, p)
	}
	return resp.Body, nil
}
