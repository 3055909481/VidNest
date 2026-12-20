package api

import (
	"context"
	"fmt"
	"io"
	"log/slog"
	"net/http"
	"os"
	"path/filepath"
	"sort"
	"strconv"
	"strings"
	"time"

	"github.com/gin-contrib/cors"
	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/3055909481/VidNest/server/internal/config"
	"github.com/3055909481/VidNest/server/internal/media"
	"github.com/3055909481/VidNest/server/internal/metadata"
	"github.com/3055909481/VidNest/server/internal/model"
	"github.com/3055909481/VidNest/server/internal/scanner"
	"github.com/3055909481/VidNest/server/internal/search"
	"github.com/3055909481/VidNest/server/internal/source"
	"gorm.io/gorm"
)

type Server struct {
	db      *gorm.DB
	cfg     *config.Config
	scanner    *scanner.Scanner
	scraper    *metadata.Scraper
	transcoder *media.Transcoder
	indexer    *search.Indexer
	log        *slog.Logger
}

func New(db *gorm.DB, cfg *config.Config, log *slog.Logger) *Server {
	client := metadata.NewTMDbClient(cfg.TMDb.APIKey)
	outputRoot := cfg.Storage.TranscodeDir
	if outputRoot == "" {
		outputRoot = "./data/transcode"
	}
	meiliEnabled := cfg.Meilisearch.URL != ""
	searchClient := search.New(cfg.Meilisearch.URL, cfg.Meilisearch.APIKey, "vidnest_items")
	indexer := search.NewIndexer(db, searchClient, log, meiliEnabled)
	if meiliEnabled {
		if err := indexer.EnsureIndex(context.Background()); err != nil {
			log.Warn("meilisearch init failed, search will use DB fallback", "err", err)
		} else {
			go func() {
				if _, err := indexer.Rebuild(context.Background()); err != nil {
					log.Warn("search index rebuild failed", "err", err)
				}
			}()
		}
	}
	return &Server{
		db: db, cfg: cfg, scanner: scanner.New(db, cfg),
		scraper: metadata.NewScraper(db, client, cfg.TMDb.Workers, log),
		transcoder: media.NewTranscoder(outputRoot, 2),
		indexer: indexer,
		log: log,
	}
}

func (s *Server) Router() *http.Server {
	if s.cfg.Server.Mode == "release" {
		gin.SetMode(gin.ReleaseMode)
	}
	r := gin.New()
	r.Use(gin.Recovery())
	r.Use(cors.New(cors.Config{
		AllowOrigins:     []string{"*"},
		AllowMethods:     []string{"GET", "POST", "PUT", "DELETE", "OPTIONS"},
		AllowHeaders:     []string{"Origin", "Content-Type", "Authorization"},
		AllowCredentials: false,
		MaxAge:           12 * time.Hour,
	}))

	r.GET("/api/health", func(c *gin.Context) {
		c.JSON(http.StatusOK, gin.H{"status": "ok", "service": "vidnest", "ts": time.Now().Unix()})
	})

	sources := r.Group("/api/sources")
	{
		sources.GET("", s.listSources)
		sources.POST("", s.createSource)
		sources.GET("/:id", s.getSource)
		sources.PUT("/:id", s.updateSource)
		sources.DELETE("/:id", s.deleteSource)
		sources.POST("/:id/scan", s.scanSource)
	}

	lib := r.Group("/api/library")
	{
		lib.GET("/movies", s.listMovies)
		lib.GET("/shows", s.listShows)
		lib.GET("/shows/:id/seasons", s.listSeasons)
		lib.GET("/shows/:id/seasons/:season/episodes", s.listEpisodes)
		lib.GET("/shows/:id/missing", s.missingEpisodes)
		lib.GET("/items/:id", s.getItem)
	}

	r.GET("/api/search", s.search)
	r.POST("/api/search/reindex", s.reindex)
	r.GET("/api/stream/:id", s.stream)
	r.GET("/api/stream/:id/direct", s.streamDirect)
	r.GET("/api/stream/:id/probe", s.streamProbe)
	r.POST("/api/stream/:id/transcode", s.startTranscode)
	r.GET("/api/stream/:id/transcode", s.getTranscode)

	// 转码输出静态服务（HLS 分片）
	r.Static("/data/transcode", func() string {
		out := s.cfg.Storage.TranscodeDir
		if out == "" { out = "./data/transcode" }
		return out
	}())

	playback := r.Group("/api/playback")
	{
		playback.GET("/:id/state", s.getState)
		playback.PUT("/:id/state", s.putState)
		playback.GET("/continue", s.continueWatching)
	}

	meta := r.Group("/api/metadata")
	{
		meta.POST("/scrape", s.scrapeAll)
		meta.POST("/scrape/:id", s.scrapeOne)
	}

	return &http.Server{Addr: s.cfg.Addr(), Handler: r, ReadHeaderTimeout: 10 * time.Second}
}

// ---------- sources ----------

func (s *Server) listSources(c *gin.Context) {
	var items []model.MediaSource
	if err := s.db.Order("created_at desc").Find(&items).Error; err != nil {
		c.JSON(500, gin.H{"error": err.Error()})
		return
	}
	c.JSON(200, gin.H{"items": items, "total": len(items)})
}

func (s *Server) createSource(c *gin.Context) {
	var req struct {
		Kind   string         `json:"kind" binding:"required"`
		Name   string         `json:"name" binding:"required"`
		Config map[string]any `json:"config" binding:"required"`
	}
	if err := c.ShouldBindJSON(&req); err != nil {
		c.JSON(400, gin.H{"error": err.Error()})
		return
	}
	// 工厂会校验各源的必需配置（local.root / webdav.url / alist.url / smb.host+share）
	if _, err := source.New(req.Kind, req.Config, s.cfg.Scan.VideoExts); err != nil {
		c.JSON(400, gin.H{"error": err.Error()})
		return
	}
	src := model.MediaSource{Kind: req.Kind, Name: req.Name, Config: model.JSONMap(req.Config), Enabled: true}
	if err := s.db.Create(&src).Error; err != nil {
		c.JSON(500, gin.H{"error": err.Error()})
		return
	}
	c.JSON(201, src)
}

func (s *Server) getSource(c *gin.Context) {
	id, err := uuid.Parse(c.Param("id"))
	if err != nil {
		c.JSON(400, gin.H{"error": "invalid id"})
		return
	}
	var src model.MediaSource
	if err := s.db.First(&src, "id = ?", id).Error; err != nil {
		c.JSON(404, gin.H{"error": "not found"})
		return
	}
	c.JSON(200, src)
}

func (s *Server) updateSource(c *gin.Context) {
	id, err := uuid.Parse(c.Param("id"))
	if err != nil {
		c.JSON(400, gin.H{"error": "invalid id"})
		return
	}
	var src model.MediaSource
	if err := s.db.First(&src, "id = ?", id).Error; err != nil {
		c.JSON(404, gin.H{"error": "not found"})
		return
	}
	var req struct {
		Name    *string        `json:"name"`
		Config  map[string]any `json:"config"`
		Enabled *bool          `json:"enabled"`
	}
	if err := c.ShouldBindJSON(&req); err != nil {
		c.JSON(400, gin.H{"error": err.Error()})
		return
	}
	updates := map[string]any{}
	if req.Name != nil {
		updates["name"] = *req.Name
	}
	if req.Config != nil {
		updates["config"] = model.JSONMap(req.Config)
	}
	if req.Enabled != nil {
		updates["enabled"] = *req.Enabled
	}
	if len(updates) > 0 {
		if err := s.db.Model(&model.MediaSource{}).Where("id = ?", id).Updates(updates).Error; err != nil {
			c.JSON(500, gin.H{"error": err.Error()})
			return
		}
	}
	s.db.First(&src, "id = ?", id)
	c.JSON(200, src)
}

func (s *Server) deleteSource(c *gin.Context) {
	id, err := uuid.Parse(c.Param("id"))
	if err != nil {
		c.JSON(400, gin.H{"error": "invalid id"})
		return
	}
	if err := s.db.Transaction(func(tx *gorm.DB) error {
		if err := tx.Where("source_id = ?", id).Delete(&model.Item{}).Error; err != nil {
			return err
		}
		return tx.Delete(&model.MediaSource{}, "id = ?", id).Error
	}); err != nil {
		c.JSON(500, gin.H{"error": err.Error()})
		return
	}
	s.indexer.RemoveBySource(context.Background(), id.String())
	c.JSON(200, gin.H{"deleted": true})
}

func (s *Server) scanSource(c *gin.Context) {
	id, err := uuid.Parse(c.Param("id"))
	if err != nil {
		c.JSON(400, gin.H{"error": "invalid id"})
		return
	}
	var src model.MediaSource
	if err := s.db.First(&src, "id = ?", id).Error; err != nil {
		c.JSON(404, gin.H{"error": "not found"})
		return
	}
	ctx, cancel := context.WithTimeout(c.Request.Context(), 10*time.Minute)
	defer cancel()
	res, err := s.scanner.ScanSource(ctx, src)
	if err != nil {
		c.JSON(500, gin.H{"error": err.Error()})
		return
	}
	// 扫描后异步重建索引（失败不影响扫描结果）
	if s.indexer.Enabled() {
		go s.indexer.Rebuild(context.Background())
	}
	c.JSON(200, res)
}

// ---------- library ----------

func (s *Server) listMovies(c *gin.Context) {
	s.listItems(c, "movie")
}

func (s *Server) listShows(c *gin.Context) {
	rows := make([]struct {
		ShowID uuid.UUID `json:"show_id"`
		Title  string    `json:"title"`
		Count  int64     `json:"episode_count"`
	}, 0)
	if err := s.db.Model(&model.Item{}).
		Select("show_id, title, count(*) as count").
		Where("kind = ? AND show_id IS NOT NULL", "episode").
		Group("show_id, title").
		Order("title asc").
		Scan(&rows).Error; err != nil {
		c.JSON(500, gin.H{"error": err.Error()})
		return
	}
	c.JSON(200, gin.H{"items": rows, "total": len(rows)})
}

// listSeasons 列出某剧集的所有季
func (s *Server) listSeasons(c *gin.Context) {
	showID, err := uuid.Parse(c.Param("id"))
	if err != nil {
		c.JSON(400, gin.H{"error": "invalid id"})
		return
	}
	rows := make([]struct {
		Season int   `json:"season"`
		Count  int64 `json:"episode_count"`
	}, 0)
	if err := s.db.Model(&model.Item{}).
		Select("season, count(*) as count").
		Where("show_id = ? AND kind = ? AND available = ?", showID, "episode", true).
		Group("season").Order("season asc").Scan(&rows).Error; err != nil {
		c.JSON(500, gin.H{"error": err.Error()})
		return
	}
	c.JSON(200, gin.H{"items": rows, "total": len(rows)})
}

// listEpisodes 列出某季的所有集
func (s *Server) listEpisodes(c *gin.Context) {
	showID, err := uuid.Parse(c.Param("id"))
	if err != nil {
		c.JSON(400, gin.H{"error": "invalid id"})
		return
	}
	season, err := strconv.Atoi(c.Param("season"))
	if err != nil {
		c.JSON(400, gin.H{"error": "invalid season"})
		return
	}
	items := make([]model.Item, 0)
	if err := s.db.Where("show_id = ? AND season = ? AND kind = ? AND available = ?", showID, season, "episode", true).
		Order("episode asc").Find(&items).Error; err != nil {
		c.JSON(500, gin.H{"error": err.Error()})
		return
	}
	c.JSON(200, gin.H{"items": items, "total": len(items)})
}

// missingEpisodes 检测缺失集数（基于同季已有集的最大集号）
func (s *Server) missingEpisodes(c *gin.Context) {
	showID, err := uuid.Parse(c.Param("id"))
	if err != nil {
		c.JSON(400, gin.H{"error": "invalid id"})
		return
	}
	var items []model.Item
	if err := s.db.Where("show_id = ? AND kind = ? AND available = ?", showID, "episode", true).
		Find(&items).Error; err != nil {
		c.JSON(500, gin.H{"error": err.Error()})
		return
	}
	// 按季分组，找每季缺失的集号
	seasonMax := map[int]int{}
	present := map[int]map[int]bool{}
	for _, it := range items {
		if it.Season == nil || it.Episode == nil {
			continue
		}
		s, e := *it.Season, *it.Episode
		if e > seasonMax[s] {
			seasonMax[s] = e
		}
		if present[s] == nil {
			present[s] = map[int]bool{}
		}
		present[s][e] = true
	}
	type missing struct {
		Season  int   `json:"season"`
		Episode int   `json:"episode"`
	}
	out := make([]missing, 0)
	for s, max := range seasonMax {
		for e := 1; e <= max; e++ {
			if !present[s][e] {
				out = append(out, missing{Season: s, Episode: e})
			}
		}
	}
	sort.Slice(out, func(i, j int) bool {
		if out[i].Season != out[j].Season {
			return out[i].Season < out[j].Season
		}
		return out[i].Episode < out[j].Episode
	})
	c.JSON(200, gin.H{"items": out, "total": len(out)})
}

func (s *Server) listItems(c *gin.Context, kind string) {
	page, _ := strconv.Atoi(c.DefaultQuery("page", "1"))
	limit, _ := strconv.Atoi(c.DefaultQuery("limit", "48"))
	if page < 1 {
		page = 1
	}
	if limit < 1 || limit > 200 {
		limit = 48
	}
	items := make([]model.Item, 0)
	var total int64
	q := s.db.Model(&model.Item{}).Where("kind = ? AND available = ?", kind, true)
	if kw := strings.TrimSpace(c.Query("q")); kw != "" {
		like := "%" + kw + "%"
		q = q.Where("LOWER(title) LIKE LOWER(?) OR LOWER(original_title) LIKE LOWER(?)", like, like)
	}
	q.Count(&total)
	if err := q.Order("title asc").Offset((page - 1) * limit).Limit(limit).Find(&items).Error; err != nil {
		c.JSON(500, gin.H{"error": err.Error()})
		return
	}
	c.JSON(200, gin.H{"items": items, "total": total, "page": page, "limit": limit})
}

func (s *Server) getItem(c *gin.Context) {
	id, err := uuid.Parse(c.Param("id"))
	if err != nil {
		c.JSON(400, gin.H{"error": "invalid id"})
		return
	}
	var item model.Item
	if err := s.db.First(&item, "id = ?", id).Error; err != nil {
		c.JSON(404, gin.H{"error": "not found"})
		return
	}
	c.JSON(200, item)
}

func (s *Server) search(c *gin.Context) {
	kw := strings.TrimSpace(c.Query("q"))
	if kw == "" {
		c.JSON(200, gin.H{"items": []any{}, "total": 0, "engine": "none"})
		return
	}
	limit, _ := strconv.Atoi(c.DefaultQuery("limit", "50"))
	if limit < 1 || limit > 200 {
		limit = 50
	}

	// 优先 Meilisearch：拿有序 ID + 分数
	if s.indexer.Enabled() {
		hits, err := s.indexer.Search(c.Request.Context(), kw, limit)
		if err == nil && len(hits) > 0 {
			ids := make([]string, 0, len(hits))
			scores := make(map[string]float64, len(hits))
			for _, h := range hits {
				ids = append(ids, h.ID)
				scores[h.ID] = h.Score
			}
			items := make([]model.Item, 0, len(ids))
			if err := s.db.Where("id IN ?", ids).Find(&items).Error; err == nil {
				// 按 Meili 分数排序
				sort.Slice(items, func(i, j int) bool {
					return scores[items[i].ID.String()] > scores[items[j].ID.String()]
				})
				c.JSON(200, gin.H{"items": items, "total": len(items), "engine": "meilisearch"})
				return
			}
		}
		// Meili 失败或无结果时回退 DB，不中断请求
	}

	// PG/LIKE 兜底
	like := "%" + kw + "%"
	items := make([]model.Item, 0)
	if err := s.db.Where("LOWER(title) LIKE LOWER(?) OR LOWER(original_title) LIKE LOWER(?) OR LOWER(path) LIKE LOWER(?)", like, like, like).
		Limit(limit).Find(&items).Error; err != nil {
		c.JSON(500, gin.H{"error": err.Error()})
		return
	}
	c.JSON(200, gin.H{"items": items, "total": len(items), "engine": "database"})
}

// reindex 触发全量索引重建
func (s *Server) reindex(c *gin.Context) {
	if !s.indexer.Enabled() {
		c.JSON(400, gin.H{"error": "meilisearch not configured"})
		return
	}
	ctx, cancel := context.WithTimeout(c.Request.Context(), 10*time.Minute)
	defer cancel()
	n, err := s.indexer.Rebuild(ctx)
	if err != nil {
		c.JSON(500, gin.H{"error": err.Error()})
		return
	}
	c.JSON(200, gin.H{"indexed": n})
}

// stream P0 占位：返回文件元信息，P1 实现 Range 直连与 HLS 转码
func (s *Server) stream(c *gin.Context) {
	id, err := uuid.Parse(c.Param("id"))
	if err != nil {
		c.JSON(400, gin.H{"error": "invalid id"})
		return
	}
	var item model.Item
	if err := s.db.First(&item, "id = ?", id).Error; err != nil {
		c.JSON(404, gin.H{"error": "not found"})
		return
	}
	var src model.MediaSource
	if err := s.db.First(&src, "id = ?", item.SourceID).Error; err != nil {
		c.JSON(404, gin.H{"error": "source not found"})
		return
	}
	root, _ := src.Config["root"].(string)
	impl := source.NewLocal(root, s.cfg.Scan.VideoExts)
	entry, err := impl.Stat(c.Request.Context(), item.Path)
	if err != nil {
		c.JSON(404, gin.H{"error": "file missing: " + err.Error()})
		return
	}
	c.JSON(200, gin.H{
		"item_id": item.ID, "path": item.Path, "size": entry.Size,
		"stream_url": "/api/stream/" + item.ID.String() + "/direct",
		"probe_url":  "/api/stream/" + item.ID.String() + "/probe",
	})
}

// resolveSource 解析 item 所属的数据源
func (s *Server) resolveSource(item model.Item) (source.Source, error) {
	var src model.MediaSource
	if err := s.db.First(&src, "id = ?", item.SourceID).Error; err != nil {
		return nil, fmt.Errorf("source not found: %w", err)
	}
	return source.New(src.Kind, src.Config, s.cfg.Scan.VideoExts)
}

// resolveFilePath 解析 item 的真实磁盘路径（仅 local 源）
func (s *Server) resolveFilePath(item model.Item) (string, error) {
	impl, err := s.resolveSource(item)
	if err != nil {
		return "", err
	}
	return impl.Path(item.Path)
}

// streamRemote 远程源 Range 流式代理
func (s *Server) streamRemote(c *gin.Context, impl source.Source, itemPath string) {
	media.NoCache(c.Writer)
	// 解析 Range 头
	start, end := int64(0), int64(-1)
	if rg := c.GetHeader("Range"); strings.HasPrefix(rg, "bytes=") {
		parts := strings.SplitN(strings.TrimPrefix(rg, "bytes="), "-", 2)
		if len(parts) == 2 {
			if parts[0] != "" {
				start, _ = strconv.ParseInt(parts[0], 10, 64)
			}
			if parts[1] != "" {
				end, _ = strconv.ParseInt(parts[1], 10, 64)
			}
		}
	}
	length := int64(0)
	if end >= start {
		length = end - start + 1
	}
	r, err := impl.Open(c.Request.Context(), itemPath, start, length)
	if err != nil {
		c.JSON(502, gin.H{"error": "remote source open failed: " + err.Error()})
		return
	}
	defer r.Close()
	c.Header("Accept-Ranges", "bytes")
	c.Header("Content-Type", media.GuessContentType(itemPath))
	if end >= start {
		c.Status(http.StatusPartialContent)
		c.Header("Content-Range", fmt.Sprintf("bytes %d-%d/*", start, end))
	}
	if _, err := io.Copy(c.Writer, r); err != nil {
		s.log.Warn("remote stream copy failed", "path", itemPath, "err", err)
	}
}

// streamDirect HTTP Range 直连播放
func (s *Server) streamDirect(c *gin.Context) {
	id, err := uuid.Parse(c.Param("id"))
	if err != nil {
		c.JSON(400, gin.H{"error": "invalid id"})
		return
	}
	var item model.Item
	if err := s.db.First(&item, "id = ?", id).Error; err != nil {
		c.JSON(404, gin.H{"error": "not found"})
		return
	}
	impl, err := s.resolveSource(item)
	if err != nil {
		c.JSON(400, gin.H{"error": err.Error()})
		return
	}
	if impl.Kind() == "local" {
		path, err := impl.Path(item.Path)
		if err != nil {
			c.JSON(400, gin.H{"error": err.Error()})
			return
		}
		media.NoCache(c.Writer)
		if err := media.ServeFileRange(c.Writer, c.Request, path, media.GuessContentType(path)); err != nil {
			s.log.Warn("stream failed", "item", id, "err", err)
		}
		return
	}
	// WebDAV/SMB/Alist：Range 流式代理
	s.streamRemote(c, impl, item.Path)
}

// materialize 将远程源文件下载到本地临时文件，供 ffprobe/ffmpeg 使用
func (s *Server) materialize(ctx context.Context, impl source.Source, itemPath string) (string, error) {
	if impl.Kind() == "local" {
		return impl.Path(itemPath)
	}
	r, err := impl.Open(ctx, itemPath, 0, 0)
	if err != nil {
		return "", err
	}
	defer r.Close()
	tmpDir := s.cfg.Storage.TranscodeDir
	if tmpDir == "" {
		tmpDir = "./data/transcode"
	}
	os.MkdirAll(tmpDir, 0o755)
	tmp, err := os.CreateTemp(tmpDir, "mat-*"+filepath.Ext(itemPath))
	if err != nil {
		return "", err
	}
	if _, err := io.Copy(tmp, r); err != nil {
		tmp.Close()
		os.Remove(tmp.Name())
		return "", err
	}
	tmp.Close()
	return tmp.Name(), nil
}

// streamProbe ffprobe 探测流信息
func (s *Server) streamProbe(c *gin.Context) {
	id, err := uuid.Parse(c.Param("id"))
	if err != nil {
		c.JSON(400, gin.H{"error": "invalid id"})
		return
	}
	var item model.Item
	if err := s.db.First(&item, "id = ?", id).Error; err != nil {
		c.JSON(404, gin.H{"error": "not found"})
		return
	}
	impl, err := s.resolveSource(item)
	if err != nil {
		c.JSON(400, gin.H{"error": err.Error()})
		return
	}
	path, err := s.materialize(c.Request.Context(), impl, item.Path)
	if err != nil {
		c.JSON(400, gin.H{"error": err.Error()})
		return
	}
	res, err := media.FFprobe(c.Request.Context(), path)
	if err != nil {
		c.JSON(500, gin.H{"error": err.Error()})
		return
	}
	c.JSON(200, res)
}

// startTranscode 启动 HLS 转码
func (s *Server) startTranscode(c *gin.Context) {
	id, err := uuid.Parse(c.Param("id"))
	if err != nil {
		c.JSON(400, gin.H{"error": "invalid id"})
		return
	}
	var item model.Item
	if err := s.db.First(&item, "id = ?", id).Error; err != nil {
		c.JSON(404, gin.H{"error": "not found"})
		return
	}
	impl, err := s.resolveSource(item)
	if err != nil {
		c.JSON(400, gin.H{"error": err.Error()})
		return
	}
	path, err := s.materialize(context.Background(), impl, item.Path)
	if err != nil {
		c.JSON(400, gin.H{"error": err.Error()})
		return
	}
	// 用 item ID 作为 task ID，使 GET 查询可用（每个 item 同时仅一个转码任务）
	taskID := id.String()
	if existing, ok := s.transcoder.GetTask(taskID); ok && existing.Status == "running" {
		c.JSON(200, existing)
		return
	}
	// 转码是异步任务，必须用独立 context；用 request context 会在响应返回后立即取消
	task, err := s.transcoder.Start(context.Background(), taskID, id.String(), path)
	if err != nil {
		c.JSON(500, gin.H{"error": err.Error()})
		return
	}
	task.HLSURL = "/data/transcode/" + taskID + "/index.m3u8"
	c.JSON(202, task)
}

func (s *Server) getTranscode(c *gin.Context) {
	id, err := uuid.Parse(c.Param("id"))
	if err != nil {
		c.JSON(400, gin.H{"error": "invalid id"})
		return
	}
	// task ID 就是 item ID（见 startTranscode）
	if task, ok := s.transcoder.GetTask(id.String()); ok {
		c.JSON(200, task)
		return
	}
	c.JSON(404, gin.H{"error": "no transcode task"})
}

// ---------- metadata ----------

func (s *Server) scrapeAll(c *gin.Context) {
	var req struct {
		SourceID *string `json:"source_id"`
	}
	_ = c.ShouldBindJSON(&req) // body 可为空
	if s.cfg.TMDb.APIKey == "" {
		c.JSON(400, gin.H{"error": "TMDB API key not configured"})
		return
	}
	ctx, cancel := context.WithTimeout(c.Request.Context(), 5*time.Minute)
	defer cancel()
	results, err := s.scraper.ScrapeAll(ctx, req.SourceID)
	if err != nil {
		c.JSON(500, gin.H{"error": err.Error()})
		return
	}
	matched := 0
	for _, r := range results {
		if r.Matched { matched++ }
	}
	c.JSON(200, gin.H{"results": results, "total": len(results), "matched": matched})
}

func (s *Server) scrapeOne(c *gin.Context) {
	id, err := uuid.Parse(c.Param("id"))
	if err != nil {
		c.JSON(400, gin.H{"error": "invalid id"})
		return
	}
	if s.cfg.TMDb.APIKey == "" {
		c.JSON(400, gin.H{"error": "TMDB API key not configured"})
		return
	}
	var item model.Item
	if err := s.db.First(&item, "id = ?", id).Error; err != nil {
		c.JSON(404, gin.H{"error": "not found"})
		return
	}
	ctx, cancel := context.WithTimeout(c.Request.Context(), 30*time.Second)
	defer cancel()
	c.JSON(200, s.scraper.ScrapeItem(ctx, item))
}

// ---------- playback state ----------

// demoUserID P1 阶段无认证，使用固定用户；P4 接入 JWT 后替换为真实 user_id
var demoUserID = uuid.MustParse("00000000-0000-0000-0000-000000000001")

type stateResponse struct {
	ItemID     string `json:"item_id"`
	PositionMs int64  `json:"position_ms"`
	DurationMs int64  `json:"duration_ms"`
	Played     bool   `json:"played"`
	Favorite   bool   `json:"favorite"`
	Version    int64  `json:"version"`
	Progress   float64 `json:"progress"` // 0~1
	UpdatedAt  string `json:"updated_at"`
}

func toStateResponse(st model.UserMediaState) stateResponse {
	progress := 0.0
	if st.DurationMs > 0 {
		progress = float64(st.PositionMs) / float64(st.DurationMs)
		if progress > 1 { progress = 1 }
	}
	return stateResponse{
		ItemID: st.ItemID.String(), PositionMs: st.PositionMs, DurationMs: st.DurationMs,
		Played: st.Played, Favorite: st.Favorite, Version: st.Version,
		Progress: progress, UpdatedAt: st.UpdatedAt.Format(time.RFC3339),
	}
}

func (s *Server) getState(c *gin.Context) {
	id, err := uuid.Parse(c.Param("id"))
	if err != nil {
		c.JSON(400, gin.H{"error": "invalid id"})
		return
	}
	var item model.Item
	if err := s.db.First(&item, "id = ?", id).Error; err != nil {
		c.JSON(404, gin.H{"error": "not found"})
		return
	}
	var st model.UserMediaState
	err = s.db.First(&st, "user_id = ? AND item_id = ?", demoUserID, id).Error
	if err != nil {
		// 无记录返回默认空状态
		c.JSON(200, stateResponse{ItemID: id.String()})
		return
	}
	c.JSON(200, toStateResponse(st))
}

// putState 写入进度；支持乐观锁：请求带 version，与服务端不一致返回 409
func (s *Server) putState(c *gin.Context) {
	id, err := uuid.Parse(c.Param("id"))
	if err != nil {
		c.JSON(400, gin.H{"error": "invalid id"})
		return
	}
	var item model.Item
	if err := s.db.First(&item, "id = ?", id).Error; err != nil {
		c.JSON(404, gin.H{"error": "not found"})
		return
	}
	var req struct {
		PositionMs *int64 `json:"position_ms"`
		DurationMs *int64 `json:"duration_ms"`
		Played     *bool  `json:"played"`
		Favorite   *bool  `json:"favorite"`
		Version    *int64 `json:"version"`
		DeviceID   string `json:"device_id"`
	}
	if err := c.ShouldBindJSON(&req); err != nil {
		c.JSON(400, gin.H{"error": err.Error()})
		return
	}

	// Upsert：存在则更新，不存在则创建
	var st model.UserMediaState
	err = s.db.First(&st, "user_id = ? AND item_id = ?", demoUserID, id).Error
	if err == nil && req.Version != nil && *req.Version != st.Version {
		c.JSON(409, gin.H{"error": "version conflict", "current": toStateResponse(st)})
		return
	}
	if err != nil {
		st = model.UserMediaState{UserID: demoUserID, ItemID: id}
	}

	if req.PositionMs != nil {
		if *req.PositionMs < 0 { *req.PositionMs = 0 }
		st.PositionMs = *req.PositionMs
	}
	if req.DurationMs != nil {
		if *req.DurationMs < 0 { *req.DurationMs = 0 }
		st.DurationMs = *req.DurationMs
	}
	// 自动标记已看：进度 >= 95%
	if st.DurationMs > 0 && st.PositionMs >= int64(float64(st.DurationMs)*0.95) {
		st.Played = true
	}
	if req.Played != nil {
		st.Played = *req.Played
	}
	if req.Favorite != nil {
		st.Favorite = *req.Favorite
	}
	if req.DeviceID != "" {
		st.DeviceID = req.DeviceID
	}
	st.Version++
	st.UpdatedAt = time.Now()

	if err := s.db.Save(&st).Error; err != nil {
		c.JSON(500, gin.H{"error": err.Error()})
		return
	}
	c.JSON(200, toStateResponse(st))
}

// continueWatching 返回未看完的最近 N 条
func (s *Server) continueWatching(c *gin.Context) {
	limit, _ := strconv.Atoi(c.DefaultQuery("limit", "20"))
	if limit < 1 || limit > 100 { limit = 20 }
	var states []model.UserMediaState
	if err := s.db.Where("user_id = ? AND played = ? AND position_ms > 0", demoUserID, false).
		Order("updated_at desc").Limit(limit).Find(&states).Error; err != nil {
		c.JSON(500, gin.H{"error": err.Error()})
		return
	}
	type continueItem struct {
		stateResponse
		Title string `json:"title"`
		Path  string `json:"path"`
		Kind  string `json:"kind"`
	}
	out := make([]continueItem, 0, len(states))
	for _, st := range states {
		var item model.Item
		if err := s.db.First(&item, "id = ?", st.ItemID).Error; err == nil {
			out = append(out, continueItem{
				stateResponse: toStateResponse(st),
				Title: item.Title, Path: item.Path, Kind: item.Kind,
			})
		}
	}
	c.JSON(200, gin.H{"items": out, "total": len(out)})
}
