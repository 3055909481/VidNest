package search

import (
	"bytes"
	"context"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"strings"
	"time"
)

// IndexDoc Meilisearch 索引文档
type IndexDoc struct {
	ID        string `json:"id"`
	SourceID  string `json:"source_id"`
	Title     string `json:"title"`
	OrigTitle string `json:"original_title,omitempty"`
	Path      string `json:"path"`
	Kind      string `json:"kind"`
	Year      int    `json:"year,omitempty"`
	Overview  string `json:"overview,omitempty"`
	ShowTitle string `json:"show_title,omitempty"`
	Genres    string `json:"genres,omitempty"`
}

// Hit 搜索命中（带分数）
type Hit struct {
	ID    string  `json:"id"`
	Title string  `json:"title"`
	Kind  string  `json:"kind"`
	Score float64 `json:"score"`
}

// Client Meilisearch 轻量客户端（只用到索引/搜索/删除）
type Client struct {
	BaseURL string
	APIKey  string
	Index   string
	HTTP    *http.Client
}

func New(baseURL, apiKey, index string) *Client {
	if index == "" {
		index = "vidnest_items"
	}
	return &Client{
		BaseURL: strings.TrimRight(baseURL, "/"), APIKey: apiKey, Index: index,
		HTTP: &http.Client{Timeout: 15 * time.Second},
	}
}

func (c *Client) do(ctx context.Context, method, path string, body any, out any) error {
	var reader io.Reader
	if body != nil {
		b, err := json.Marshal(body)
		if err != nil {
			return err
		}
		reader = bytes.NewReader(b)
	}
	u := c.BaseURL + path
	req, err := http.NewRequestWithContext(ctx, method, u, reader)
	if err != nil {
		return err
	}
	if body != nil {
		req.Header.Set("Content-Type", "application/json")
	}
	if c.APIKey != "" {
		req.Header.Set("Authorization", "Bearer "+c.APIKey)
	}
	resp, err := c.HTTP.Do(req)
	if err != nil {
		return fmt.Errorf("meili request: %w", err)
	}
	defer resp.Body.Close()
	if resp.StatusCode >= 400 {
		b, _ := io.ReadAll(resp.Body)
		return fmt.Errorf("meili status %d: %s", resp.StatusCode, string(b))
	}
	if out != nil {
		return json.NewDecoder(resp.Body).Decode(out)
	}
	io.Copy(io.Discard, resp.Body)
	return nil
}

// EnsureIndex 创建索引（若不存在）并配置 filterableAttributes（delete-filter 依赖 source_id 可过滤）
func (c *Client) EnsureIndex(ctx context.Context) error {
	if err := c.do(ctx, http.MethodPost, "/indexes", map[string]any{
		"uid": c.Index, "primaryKey": "id",
	}, nil); err != nil {
		// 索引已存在时 Meilisearch 返回 400/409，忽略
		if !strings.Contains(err.Error(), "already") && !strings.Contains(err.Error(), "400") && !strings.Contains(err.Error(), "409") {
			return err
		}
	}
	// 未配置 filterable 时 delete-filter 会报 source_id is not filterable，删除源后索引永远残留
	return c.do(ctx, http.MethodPut, "/indexes/"+c.Index+"/settings/filterable-attributes", []string{"source_id"}, nil)
}

// DeleteAllDocuments 清空索引（全量重建前调用，避免已删除条目的陈旧文档残留）
func (c *Client) DeleteAllDocuments(ctx context.Context) error {
	return c.do(ctx, http.MethodDelete, "/indexes/"+c.Index+"/documents", nil, nil)
}

// AddDocuments 批量写入（异步任务）
func (c *Client) AddDocuments(ctx context.Context, docs []IndexDoc) error {
	if len(docs) == 0 {
		return nil
	}
	return c.do(ctx, http.MethodPost, "/indexes/"+c.Index+"/documents", docs, nil)
}

// DeleteDocument 删除单条
func (c *Client) DeleteDocument(ctx context.Context, id string) error {
	return c.do(ctx, http.MethodDelete, "/indexes/"+c.Index+"/documents/"+url.PathEscape(id), nil, nil)
}

// DeleteDocumentsBySource 删除某来源的所有文档（按 filter）
func (c *Client) DeleteDocumentsBySource(ctx context.Context, sourceID string) error {
	return c.do(ctx, http.MethodPost, "/indexes/"+c.Index+"/documents/delete-filter", map[string]any{
		"filter": "source_id = \"" + sourceID + "\"",
	}, nil)
}

type meiliSearchResp struct {
	Hits []struct {
		ID           string  `json:"id"`
		Title        string  `json:"title"`
		Kind         string  `json:"kind"`
		RankingScore float64 `json:"_rankingScore"`
	} `json:"hits"`
}

// Search 搜索，返回命中列表
func (c *Client) Search(ctx context.Context, q string, limit int) ([]Hit, error) {
	if limit < 1 {
		limit = 50
	}
	body := map[string]any{"q": q, "limit": limit, "attributesToRetrieve": []string{"id", "title", "kind"}}
	var res meiliSearchResp
	if err := c.do(ctx, http.MethodPost, "/indexes/"+c.Index+"/search", body, &res); err != nil {
		return nil, err
	}
	out := make([]Hit, 0, len(res.Hits))
	for _, h := range res.Hits {
		out = append(out, Hit{ID: h.ID, Title: h.Title, Kind: h.Kind, Score: h.RankingScore})
	}
	return out, nil
}
