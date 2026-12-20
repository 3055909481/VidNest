package metadata

import (
	"context"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"strconv"
	"strings"
	"time"

	"github.com/3055909481/VidNest/server/internal/identity"
)

const defaultTMDBBase = "https://api.themoviedb.org/3"

// TMDbClient TMDB API 客户端（BaseURL 可覆盖以便测试 mock）
type TMDbClient struct {
	BaseURL string
	APIKey  string
	HTTP    *http.Client
}

func NewTMDbClient(apiKey string) *TMDbClient {
	return &TMDbClient{
		BaseURL: defaultTMDBBase,
		APIKey:  apiKey,
		HTTP:    &http.Client{Timeout: 15 * time.Second},
	}
}

type tmdbSearchResult struct {
	ID           int     `json:"id"`
	Title        string  `json:"title"` // movie
	Name         string  `json:"name"`  // tv
	ReleaseDate  string  `json:"release_date"`
	FirstAir     string  `json:"first_air_date"`
	Overview     string  `json:"overview"`
	Popularity   float64 `json:"popularity"`
	VoteAverage  float64 `json:"vote_average"`
	PosterPath   string  `json:"poster_path"`
	BackdropPath string  `json:"backdrop_path"`
}

type tmdbSearchResp struct {
	Results []tmdbSearchResult `json:"results"`
}

// Candidate 标准化候选（供匹配打分）
type Candidate struct {
	ID           int
	Title        string
	Year         int
	Overview     string
	VoteAverage  float64
	Popularity   float64
	PosterPath   string
	BackdropPath string
}

func (c *TMDbClient) get(ctx context.Context, path string, params url.Values) ([]byte, error) {
	params.Set("api_key", c.APIKey)
	u := strings.TrimRight(c.BaseURL, "/") + path + "?" + params.Encode()
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, u, nil)
	if err != nil {
		return nil, err
	}
	identity.Apply(req)
	req.Header.Set("Accept", "application/json")
	resp, err := c.HTTP.Do(req)
	if err != nil {
		return nil, fmt.Errorf("tmdb request: %w", err)
	}
	defer resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		return nil, fmt.Errorf("tmdb status %d on %s", resp.StatusCode, path)
	}
	return io.ReadAll(resp.Body)
}

func yearOf(date string) int {
	if len(date) >= 4 {
		if y, err := strconv.Atoi(date[:4]); err == nil {
			return y
		}
	}
	return 0
}

// SearchMovies 搜索电影
func (c *TMDbClient) SearchMovies(ctx context.Context, query string, year int) ([]Candidate, error) {
	params := url.Values{"query": {query}}
	if year > 0 {
		params.Set("year", strconv.Itoa(year))
	}
	body, err := c.get(ctx, "/search/movie", params)
	if err != nil {
		return nil, err
	}
	var r tmdbSearchResp
	if err := json.Unmarshal(body, &r); err != nil {
		return nil, err
	}
	out := make([]Candidate, 0, len(r.Results))
	for _, it := range r.Results {
		out = append(out, Candidate{
			ID: it.ID, Title: it.Title, Year: yearOf(it.ReleaseDate),
			Overview: it.Overview, VoteAverage: it.VoteAverage,
			Popularity: it.Popularity, PosterPath: it.PosterPath, BackdropPath: it.BackdropPath,
		})
	}
	return out, nil
}

// SearchTV 搜索剧集
func (c *TMDbClient) SearchTV(ctx context.Context, query string, year int) ([]Candidate, error) {
	params := url.Values{"query": {query}}
	if year > 0 {
		params.Set("first_air_date_year", strconv.Itoa(year))
	}
	body, err := c.get(ctx, "/search/tv", params)
	if err != nil {
		return nil, err
	}
	var r tmdbSearchResp
	if err := json.Unmarshal(body, &r); err != nil {
		return nil, err
	}
	out := make([]Candidate, 0, len(r.Results))
	for _, it := range r.Results {
		out = append(out, Candidate{
			ID: it.ID, Title: it.Name, Year: yearOf(it.FirstAir),
			Overview: it.Overview, VoteAverage: it.VoteAverage,
			Popularity: it.Popularity, PosterPath: it.PosterPath, BackdropPath: it.BackdropPath,
		})
	}
	return out, nil
}

// PosterURL 生成海报完整 URL
func PosterURL(path string, size string) string {
	if path == "" {
		return ""
	}
	if size == "" {
		size = "w500"
	}
	return "https://image.tmdb.org/t/p/" + size + path
}
