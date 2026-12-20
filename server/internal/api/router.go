package api

import (
	"context"
	"log/slog"
	"net/http"
	"strconv"
	"strings"
	"time"

	"github.com/gin-contrib/cors"
	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/3055909481/VidNest/server/internal/config"
	"github.com/3055909481/VidNest/server/internal/model"
	"github.com/3055909481/VidNest/server/internal/scanner"
	"github.com/3055909481/VidNest/server/internal/source"
	"gorm.io/gorm"
)

type Server struct {
	db      *gorm.DB
	cfg     *config.Config
	scanner *scanner.Scanner
	log     *slog.Logger
}

func New(db *gorm.DB, cfg *config.Config, log *slog.Logger) *Server {
	return &Server{db: db, cfg: cfg, scanner: scanner.New(db, cfg), log: log}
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
		lib.GET("/items/:id", s.getItem)
	}

	r.GET("/api/search", s.search)
	r.GET("/api/stream/:id", s.stream)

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
	if req.Kind != "local" {
		c.JSON(400, gin.H{"error": "only 'local' source is supported in P0"})
		return
	}
	root, ok := req.Config["root"].(string)
	if !ok || root == "" {
		c.JSON(400, gin.H{"error": "config.root is required"})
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
		c.JSON(200, gin.H{"items": []any{}, "total": 0})
		return
	}
	like := "%" + kw + "%"
	items := make([]model.Item, 0)
	if err := s.db.Where("LOWER(title) LIKE LOWER(?) OR LOWER(original_title) LIKE LOWER(?) OR LOWER(path) LIKE LOWER(?)", like, like, like).
		Limit(100).Find(&items).Error; err != nil {
		c.JSON(500, gin.H{"error": err.Error()})
		return
	}
	c.JSON(200, gin.H{"items": items, "total": len(items)})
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
		"note":       "P0 metadata only; direct/HLS streaming lands in P1",
	})
}
