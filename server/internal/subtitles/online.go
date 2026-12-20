// Package subtitles 提供在线字幕检索与下载（OpenSubtitles REST API v1）。
package subtitles

import (
	"bytes"
	"context"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"path/filepath"
	"strconv"
	"strings"
	"time"

	"github.com/3055909481/VidNest/server/internal/identity"
)

// DefaultBaseURL OpenSubtitles REST API v1 默认地址（BaseURL 可覆盖以便测试 mock）
const DefaultBaseURL = "https://api.opensubtitles.com/api/v1"

// maxSubtitleBytes 下载字幕大小上限（字幕文件通常 < 1MB）
const maxSubtitleBytes = 8 << 20

// Client 在线字幕客户端；APIKey 为空时 Enabled() 为 false
type Client struct {
	BaseURL  string
	APIKey   string
	Username string
	Password string
	HTTP     *http.Client
}

// NewClient 创建客户端；baseURL 为空使用官方地址
func NewClient(apiKey, username, password, baseURL string) *Client {
	if strings.TrimSpace(baseURL) == "" {
		baseURL = DefaultBaseURL
	}
	return &Client{
		BaseURL:  strings.TrimRight(baseURL, "/"),
		APIKey:   strings.TrimSpace(apiKey),
		Username: username,
		Password: password,
		HTTP:     &http.Client{Timeout: 20 * time.Second},
	}
}

// Enabled 是否已配置 API Key
func (c *Client) Enabled() bool {
	return c != nil && strings.TrimSpace(c.APIKey) != ""
}

// Result 单条在线字幕搜索结果
type Result struct {
	FileID          int64  `json:"file_id"`
	Language        string `json:"language"`
	Release         string `json:"release,omitempty"`
	FileName        string `json:"file_name,omitempty"`
	DownloadCount   int    `json:"download_count"`
	HearingImpaired bool   `json:"hearing_impaired"`
	Title           string `json:"title,omitempty"`
}

type osSearchResponse struct {
	Data []struct {
		Attributes struct {
			Language        string `json:"language"`
			Release         string `json:"release"`
			DownloadCount   int    `json:"download_count"`
			HearingImpaired bool   `json:"hearing_impaired"`
			Files           []struct {
				FileID   int64  `json:"file_id"`
				FileName string `json:"file_name"`
			} `json:"files"`
			FeatureDetails struct {
				Title string `json:"title"`
			} `json:"feature_details"`
		} `json:"attributes"`
	} `json:"data"`
}

// normalizeIMDbID 去掉 "tt" 前缀，OpenSubtitles 需要纯数字
func normalizeIMDbID(id string) string {
	id = strings.TrimSpace(id)
	return strings.TrimPrefix(strings.TrimPrefix(id, "tt"), "TT")
}

// Search 搜索字幕：query / imdbID 至少一个；languages 为空默认 zh-cn,zh-tw,en
func (c *Client) Search(ctx context.Context, query, imdbID string, languages []string) ([]Result, error) {
	if !c.Enabled() {
		return nil, fmt.Errorf("opensubtitles not configured")
	}
	q := url.Values{}
	if s := strings.TrimSpace(query); s != "" {
		q.Set("query", s)
	}
	if id := normalizeIMDbID(imdbID); id != "" {
		q.Set("imdb_id", id)
	}
	if q.Get("query") == "" && q.Get("imdb_id") == "" {
		return nil, fmt.Errorf("query or imdb_id required")
	}
	langs := languages
	if len(langs) == 0 {
		langs = []string{"zh-cn", "zh-tw", "en"}
	}
	q.Set("languages", strings.Join(langs, ","))
	u := c.BaseURL + "/subtitles?" + q.Encode()
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, u, nil)
	if err != nil {
		return nil, err
	}
	c.setHeaders(req)
	resp, err := c.HTTP.Do(req)
	if err != nil {
		return nil, fmt.Errorf("opensubtitles search: %w", err)
	}
	defer resp.Body.Close()
	body, err := io.ReadAll(io.LimitReader(resp.Body, 4<<20))
	if err != nil {
		return nil, err
	}
	if resp.StatusCode != http.StatusOK {
		return nil, fmt.Errorf("opensubtitles status %d: %s", resp.StatusCode, snippet(body))
	}
	var parsed osSearchResponse
	if err := json.Unmarshal(body, &parsed); err != nil {
		return nil, fmt.Errorf("opensubtitles parse: %w", err)
	}
	out := make([]Result, 0, len(parsed.Data))
	for _, d := range parsed.Data {
		a := d.Attributes
		for _, f := range a.Files {
			out = append(out, Result{
				FileID: f.FileID, Language: a.Language, Release: a.Release,
				FileName: f.FileName, DownloadCount: a.DownloadCount,
				HearingImpaired: a.HearingImpaired, Title: a.FeatureDetails.Title,
			})
			break // 每条字幕只取主文件
		}
	}
	return out, nil
}

// Download 下载指定 file_id 的字幕内容（返回字节与建议文件名）
func (c *Client) Download(ctx context.Context, fileID int64) ([]byte, string, error) {
	if !c.Enabled() {
		return nil, "", fmt.Errorf("opensubtitles not configured")
	}
	if fileID <= 0 {
		return nil, "", fmt.Errorf("invalid file id")
	}
	payload, _ := json.Marshal(map[string]any{"file_id": fileID})
	req, err := http.NewRequestWithContext(ctx, http.MethodPost, c.BaseURL+"/download", bytes.NewReader(payload))
	if err != nil {
		return nil, "", err
	}
	c.setHeaders(req)
	req.Header.Set("Content-Type", "application/json")
	resp, err := c.HTTP.Do(req)
	if err != nil {
		return nil, "", fmt.Errorf("opensubtitles download request: %w", err)
	}
	defer resp.Body.Close()
	body, err := io.ReadAll(io.LimitReader(resp.Body, 1<<20))
	if err != nil {
		return nil, "", err
	}
	if resp.StatusCode != http.StatusOK {
		return nil, "", fmt.Errorf("opensubtitles download status %d: %s", resp.StatusCode, snippet(body))
	}
	var dl struct {
		Link     string `json:"link"`
		FileName string `json:"file_name"`
	}
	if err := json.Unmarshal(body, &dl); err != nil {
		return nil, "", fmt.Errorf("opensubtitles download parse: %w", err)
	}
	link := strings.TrimSpace(dl.Link)
	if link == "" {
		return nil, "", fmt.Errorf("opensubtitles download: empty link")
	}
	u, err := url.Parse(link)
	if err != nil || (u.Scheme != "http" && u.Scheme != "https") {
		return nil, "", fmt.Errorf("opensubtitles download: invalid link")
	}
	// 下载阶段不带 Api-Key（链接为预签名对象存储地址）
	freq, err := http.NewRequestWithContext(ctx, http.MethodGet, link, nil)
	if err != nil {
		return nil, "", err
	}
	identity.Apply(freq)
	fresp, err := c.HTTP.Do(freq)
	if err != nil {
		return nil, "", fmt.Errorf("opensubtitles file fetch: %w", err)
	}
	defer fresp.Body.Close()
	if fresp.StatusCode != http.StatusOK {
		return nil, "", fmt.Errorf("opensubtitles file status %d", fresp.StatusCode)
	}
	data, err := io.ReadAll(io.LimitReader(fresp.Body, maxSubtitleBytes+1))
	if err != nil {
		return nil, "", err
	}
	if len(data) > maxSubtitleBytes {
		return nil, "", fmt.Errorf("opensubtitles subtitle too large")
	}
	if len(data) == 0 {
		return nil, "", fmt.Errorf("opensubtitles subtitle empty")
	}
	return data, dl.FileName, nil
}

func (c *Client) setHeaders(req *http.Request) {
	req.Header.Set("Api-Key", c.APIKey)
	req.Header.Set("Accept", "application/json")
	identity.Apply(req)
}

func snippet(b []byte) string {
	s := strings.TrimSpace(string(b))
	if len(s) > 200 {
		s = s[:200]
	}
	return s
}

// DetectFormat 根据文件名与内容推断字幕格式（srt/vtt/ass/ssa），默认 srt
func DetectFormat(fileName string, data []byte) string {
	ext := strings.TrimPrefix(strings.ToLower(filepath.Ext(fileName)), ".")
	switch ext {
	case "srt", "vtt", "ass", "ssa":
		return ext
	}
	trimmed := bytes.TrimSpace(bytes.TrimPrefix(data, []byte{0xEF, 0xBB, 0xBF}))
	if bytes.HasPrefix(trimmed, []byte("WEBVTT")) {
		return "vtt"
	}
	if bytes.HasPrefix(trimmed, []byte("[Script Info]")) || bytes.Contains(trimmed[:minInt(len(trimmed), 512)], []byte("[Events]")) {
		return "ass"
	}
	return "srt"
}

func minInt(a, b int) int {
	if a < b {
		return a
	}
	return b
}

// FileIDString 格式化 file_id（URL 路径片段）
func FileIDString(id int64) string { return strconv.FormatInt(id, 10) }
