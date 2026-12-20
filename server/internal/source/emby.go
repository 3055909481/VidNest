package source

import (
	"context"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"path"
	"regexp"
	"strconv"
	"strings"
	"time"

	"github.com/3055909481/VidNest/server/internal/identity"
)

// EmbySource 聚合 Emby / Jellyfin 媒体库。
// 所有请求使用 VidHub 客户端身份（Client/Device/Version + User-Agent），
// 避免共享库按陌生软件风控封禁账号；DeviceId 由服务端持久化，重启后不换设备。
type EmbySource struct {
	BaseURL   string
	APIKey    string
	UserID    string
	VideoExts map[string]bool
	HTTP      *http.Client
}

func NewEmbyFromConfig(cfg map[string]any, exts []string) (*EmbySource, error) {
	base := strings.TrimRight(ConfigString(cfg, "url"), "/")
	key := ConfigString(cfg, "api_key")
	if key == "" {
		key = ConfigString(cfg, "token")
	}
	if base == "" || key == "" {
		return nil, fmt.Errorf("emby source requires config.url and config.api_key")
	}
	return &EmbySource{
		BaseURL: base, APIKey: key, UserID: ConfigString(cfg, "user_id"),
		VideoExts: extMap(exts), HTTP: &http.Client{Timeout: 60 * time.Second},
	}, nil
}

func (s *EmbySource) Kind() string { return "emby" }

// Path Emby 源无本地路径（ffprobe/ffmpeg 走回环源桥）
func (s *EmbySource) Path(p string) (string, error) {
	return "", fmt.Errorf("emby source has no local path: %s", p)
}

const embyFields = "Path,MediaSources,DateCreated,ProductionYear,SeriesName,ParentIndexNumber,IndexNumber"

type embyItem struct {
	ID                string `json:"Id"`
	Name              string `json:"Name"`
	Type              string `json:"Type"`
	Path              string `json:"Path"`
	SeriesName        string `json:"SeriesName"`
	ProductionYear    int    `json:"ProductionYear"`
	ParentIndexNumber int    `json:"ParentIndexNumber"`
	IndexNumber       int    `json:"IndexNumber"`
	DateCreated       string `json:"DateCreated"`
	MediaSources      []struct {
		Size int64 `json:"Size"`
	} `json:"MediaSources"`
}

type embyItemsResp struct {
	Items            []embyItem `json:"Items"`
	TotalRecordCount int        `json:"TotalRecordCount"`
}

func (s *EmbySource) request(ctx context.Context, pathAndQuery string) (*http.Request, error) {
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, s.BaseURL+pathAndQuery, nil)
	if err != nil {
		return nil, err
	}
	identity.ApplyEmby(req, s.APIKey)
	req.Header.Set("X-Emby-Token", s.APIKey) // 兼容部分只认该头的 Emby 版本
	req.Header.Set("Accept", "application/json")
	return req, nil
}

func (s *EmbySource) getJSON(ctx context.Context, pathAndQuery string, out any) error {
	req, err := s.request(ctx, pathAndQuery)
	if err != nil {
		return err
	}
	resp, err := s.HTTP.Do(req)
	if err != nil {
		return fmt.Errorf("emby request %s: %w", path.Base(pathAndQuery), err)
	}
	defer resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		body, _ := io.ReadAll(io.LimitReader(resp.Body, 2048))
		return fmt.Errorf("emby status %d: %s", resp.StatusCode, strings.TrimSpace(string(body)))
	}
	if err := json.NewDecoder(resp.Body).Decode(out); err != nil {
		return fmt.Errorf("emby decode: %w", err)
	}
	return nil
}

// embyID 解析 "itemId/文件名" 形式的条目路径（拒绝目录穿越）
var embyItemIDRe = regexp.MustCompile(`^[A-Za-z0-9_-]{1,64}$`)

func embyID(p string) (string, error) {
	p = strings.ReplaceAll(p, "\\", "/")
	parts := strings.SplitN(strings.Trim(p, "/"), "/", 2)
	if len(parts) != 2 || parts[1] == "" || !embyItemIDRe.MatchString(parts[0]) {
		return "", fmt.Errorf("invalid emby item path: %s", p)
	}
	return parts[0], nil
}

func sanitizeMediaName(s string) string {
	s = strings.NewReplacer("/", "-", "\\", "-", ":", "-", "?", "-", "*", "-", "\"", "-").Replace(s)
	return strings.TrimSpace(s)
}

// embyEntry 生成文件名友好的条目路径（scanner 用 ParseFilename 解析标题/剧集）
func (s *EmbySource) embyEntry(it embyItem) Entry {
	name := ""
	if it.Path != "" {
		base := path.Base(strings.ReplaceAll(it.Path, "\\", "/"))
		if s.VideoExts[strings.ToLower(path.Ext(base))] {
			name = base
		}
	}
	if name == "" {
		title := sanitizeMediaName(it.Name)
		if it.Type == "Episode" && it.SeriesName != "" {
			title = sanitizeMediaName(it.SeriesName)
			name = fmt.Sprintf("%s.S%02dE%02d.mkv", title, it.ParentIndexNumber, it.IndexNumber)
		} else if it.ProductionYear > 0 {
			name = fmt.Sprintf("%s.%d.mkv", title, it.ProductionYear)
		} else {
			name = title + ".mkv"
		}
	}
	var size int64
	if len(it.MediaSources) > 0 {
		size = it.MediaSources[0].Size
	}
	var mtime int64
	if t, err := time.Parse(time.RFC3339, it.DateCreated); err == nil {
		mtime = t.UnixMilli()
	}
	return Entry{Path: it.ID + "/" + name, Size: size, Mtime: mtime, IsDir: false}
}

// List 列出媒体库中电影/剧集（分页，最多 20 页；忽略 dir，Emby 自带库结构）
func (s *EmbySource) List(ctx context.Context, dir string) ([]Entry, error) {
	out := make([]Entry, 0)
	const pageSize = 500
	for page := 0; page < 20; page++ {
		q := url.Values{}
		q.Set("Recursive", "true")
		q.Set("IncludeItemTypes", "Movie,Episode")
		q.Set("Fields", embyFields)
		q.Set("Limit", strconv.Itoa(pageSize))
		q.Set("StartIndex", strconv.Itoa(page*pageSize))
		if s.UserID != "" {
			q.Set("UserId", s.UserID)
		}
		var resp embyItemsResp
		if err := s.getJSON(ctx, "/Items?"+q.Encode(), &resp); err != nil {
			return nil, err
		}
		for _, it := range resp.Items {
			if it.ID != "" {
				out = append(out, s.embyEntry(it))
			}
		}
		if len(resp.Items) < pageSize || (resp.TotalRecordCount > 0 && len(out) >= resp.TotalRecordCount) {
			break
		}
	}
	return out, nil
}

// Stat 查询单个条目属性
func (s *EmbySource) Stat(ctx context.Context, p string) (Entry, error) {
	id, err := embyID(p)
	if err != nil {
		return Entry{}, err
	}
	q := url.Values{"Fields": {embyFields}}
	if s.UserID != "" {
		q.Set("UserId", s.UserID)
	}
	var it embyItem
	if err := s.getJSON(ctx, "/Items/"+url.PathEscape(id)+"?"+q.Encode(), &it); err != nil {
		return Entry{}, err
	}
	e := s.embyEntry(it)
	e.Path = p
	return e, nil
}

// Open 以 Static 直串流读取媒体（支持 Range，供拖动进度/源桥按需读取）
func (s *EmbySource) Open(ctx context.Context, p string, offset, length int64) (io.ReadCloser, error) {
	id, err := embyID(p)
	if err != nil {
		return nil, err
	}
	q := url.Values{"Static": {"true"}}
	if s.UserID != "" {
		q.Set("UserId", s.UserID)
	}
	req, err := s.request(ctx, "/Videos/"+url.PathEscape(id)+"/stream?"+q.Encode())
	if err != nil {
		return nil, err
	}
	if offset > 0 || length > 0 {
		if length > 0 {
			req.Header.Set("Range", fmt.Sprintf("bytes=%d-%d", offset, offset+length-1))
		} else {
			req.Header.Set("Range", fmt.Sprintf("bytes=%d-", offset))
		}
	}
	resp, err := s.HTTP.Do(req)
	if err != nil {
		return nil, fmt.Errorf("emby stream: %w", err)
	}
	if resp.StatusCode != http.StatusOK && resp.StatusCode != http.StatusPartialContent {
		body, _ := io.ReadAll(io.LimitReader(resp.Body, 2048))
		resp.Body.Close()
		return nil, fmt.Errorf("emby stream status %d: %s", resp.StatusCode, strings.TrimSpace(string(body)))
	}
	return resp.Body, nil
}
