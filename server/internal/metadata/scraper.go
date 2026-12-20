package metadata

import (
	"context"
	"fmt"
	"log/slog"
	"sync"
	"time"

	"github.com/3055909481/VidNest/server/internal/model"
	"gorm.io/gorm"
)

// ImageCache 图片缓存能力（由 images.Cache 实现，server 注入；可为 nil）
type ImageCache interface {
	Fetch(ctx context.Context, rawURL string) (name string, err error)
}

// Scraper 刮削服务
type Scraper struct {
	db     *gorm.DB
	client *TMDbClient
	log    *slog.Logger
	sem    chan struct{} // 并发限流
	cache  map[string]cacheEntry
	mu     sync.Mutex
	images ImageCache
}

type cacheEntry struct {
	at    time.Time
	items []Candidate
}

func NewScraper(db *gorm.DB, client *TMDbClient, workers int, log *slog.Logger) *Scraper {
	if workers < 1 {
		workers = 4
	}
	return &Scraper{
		db: db, client: client, log: log,
		sem:   make(chan struct{}, workers),
		cache: make(map[string]cacheEntry),
	}
}

// SetImageCache 注入图片缓存：刮削命中后下载海报/背景图到本地并写入 *_local 字段
func (s *Scraper) SetImageCache(c ImageCache) { s.images = c }

// cacheImage 下载图片到缓存并记录本地路径（失败仅告警，不影响刮削结果）
func (s *Scraper) cacheImage(ctx context.Context, meta model.JSONMap, key, imgURL string) {
	if s.images == nil || imgURL == "" {
		return
	}
	ictx, cancel := context.WithTimeout(ctx, 10*time.Second)
	defer cancel()
	name, err := s.images.Fetch(ictx, imgURL)
	if err != nil {
		if s.log != nil {
			s.log.Warn("cache image failed", "key", key, "url", imgURL, "err", err)
		}
		return
	}
	meta[key+"_local"] = "/api/images/" + name
}

// searchCached 带 24h TTL 缓存的搜索
func (s *Scraper) searchCached(ctx context.Context, kind, query string, year int) ([]Candidate, error) {
	key := fmt.Sprintf("%s:%s:%d", kind, normalizeTitle(query), year)
	s.mu.Lock()
	if e, ok := s.cache[key]; ok && time.Since(e.at) < 24*time.Hour {
		s.mu.Unlock()
		return e.items, nil
	}
	s.mu.Unlock()

	s.sem <- struct{}{}
	defer func() { <-s.sem }()

	var (
		candidates []Candidate
		err        error
	)
	if kind == "movie" {
		candidates, err = s.client.SearchMovies(ctx, query, year)
	} else {
		candidates, err = s.client.SearchTV(ctx, query, year)
	}
	if err != nil {
		return nil, err
	}
	s.mu.Lock()
	s.cache[key] = cacheEntry{at: time.Now(), items: candidates}
	s.mu.Unlock()
	return candidates, nil
}

// ScrapeResult 单条刮削结果
type ScrapeResult struct {
	ItemID  string  `json:"item_id"`
	Title   string  `json:"title"`
	Matched bool    `json:"matched"`
	Score   float64 `json:"score"`
	TMDbID  string  `json:"tmdb_id,omitempty"`
	Error   string  `json:"error,omitempty"`
}

// ScrapeItem 刮削单条 item 并写库
func (s *Scraper) ScrapeItem(ctx context.Context, item model.Item) ScrapeResult {
	res := ScrapeResult{ItemID: item.ID.String(), Title: item.Title}
	kind := item.Kind
	if kind != "movie" && kind != "episode" {
		res.Error = "unsupported kind"
		return res
	}
	searchKind := "movie"
	if kind == "episode" {
		searchKind = "tv"
	}
	year := 0
	if item.Year != nil {
		year = *item.Year
	}
	candidates, err := s.searchCached(ctx, searchKind, item.Title, year)
	if err != nil {
		res.Error = err.Error()
		return res
	}
	best := PickBest(item.Title, year, candidates, 0.55)
	if best == nil {
		return res
	}

	res.Matched = true
	res.Score = MatchScore(item.Title, year, *best)
	res.TMDbID = fmt.Sprintf("%d", best.ID)

	meta := model.JSONMap{}
	for k, v := range item.Metadata {
		meta[k] = v
	}
	meta["tmdb_title"] = best.Title
	meta["overview"] = best.Overview
	meta["vote_average"] = best.VoteAverage
	meta["popularity"] = best.Popularity
	meta["poster_url"] = PosterURL(best.PosterPath, "w500")
	meta["backdrop_url"] = PosterURL(best.BackdropPath, "w780")
	meta["matched_score"] = res.Score
	s.cacheImage(ctx, meta, "poster", meta["poster_url"].(string))
	s.cacheImage(ctx, meta, "backdrop", meta["backdrop_url"].(string))

	updates := map[string]any{
		"title":    best.Title,
		"tmdb_id":  res.TMDbID,
		"metadata": meta,
	}
	// 用剧集标题覆盖旧的剧名，使同剧集聚合一致
	if kind == "episode" && item.ShowID != nil {
		if err := s.db.Model(&model.Item{}).Where("show_id = ?", *item.ShowID).
			Update("title", best.Title).Error; err != nil {
			res.Error = err.Error()
		}
	}
	if err := s.db.Model(&model.Item{}).Where("id = ?", item.ID).Updates(updates).Error; err != nil {
		res.Error = err.Error()
	}
	return res
}

// ScrapeAll 刮削所有未匹配的 item（或指定 source）
func (s *Scraper) ScrapeAll(ctx context.Context, sourceID *string) ([]ScrapeResult, error) {
	q := s.db.Where("tmdb_id = '' OR tmdb_id IS NULL")
	if sourceID != nil {
		q = q.Where("source_id = ?", *sourceID)
	}
	var items []model.Item
	if err := q.Find(&items).Error; err != nil {
		return nil, err
	}
	results := make([]ScrapeResult, 0, len(items))
	var wg sync.WaitGroup
	var mu sync.Mutex
	for _, it := range items {
		select {
		case <-ctx.Done():
			return results, ctx.Err()
		default:
		}
		wg.Add(1)
		go func(item model.Item) {
			defer wg.Done()
			r := s.ScrapeItem(ctx, item)
			mu.Lock()
			results = append(results, r)
			mu.Unlock()
		}(it)
	}
	wg.Wait()
	return results, nil
}
