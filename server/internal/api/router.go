package api

import (
	"context"
	"errors"
	"fmt"
	"io"
	"log/slog"
	"net/http"
	"net/url"
	"os"
	"path"
	"path/filepath"
	"sort"
	"strconv"
	"strings"
	"time"

	"github.com/3055909481/VidNest/server/internal/auth"
	"github.com/3055909481/VidNest/server/internal/cache"
	"github.com/3055909481/VidNest/server/internal/config"
	"github.com/3055909481/VidNest/server/internal/identity"
	"github.com/3055909481/VidNest/server/internal/images"
	"github.com/3055909481/VidNest/server/internal/media"
	"github.com/3055909481/VidNest/server/internal/metadata"
	"github.com/3055909481/VidNest/server/internal/model"
	"github.com/3055909481/VidNest/server/internal/scanner"
	"github.com/3055909481/VidNest/server/internal/search"
	"github.com/3055909481/VidNest/server/internal/source"
	"github.com/3055909481/VidNest/server/internal/subtitles"
	"github.com/3055909481/VidNest/server/internal/tasks"
	"github.com/gin-contrib/cors"
	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"gorm.io/gorm"
)

type Server struct {
	db         *gorm.DB
	cfg        *config.Config
	cache      cache.Store
	scanner    *scanner.Scanner
	scraper    *metadata.Scraper
	transcoder *media.Transcoder
	indexer    *search.Indexer
	auth       *auth.Manager
	wsHub      *wsHub
	bridge     *media.Bridge
	scheduler  *tasks.Scheduler
	watchers   *watchManager
	images     *images.Cache
	trickplay  *media.TrickplayManager
	downloads  *media.DownloadManager
	onlineSubs *subtitles.Client
	// 各功能数据目录（New 中确定，保证与配置/转码目录同级）
	imageDir     string
	trickplayDir string
	downloadDir  string
	log          *slog.Logger
}

// BuildVersion 构建版本（由 -ldflags "-X github.com/3055909481/VidNest/server/internal/api.BuildVersion=v1.x.y" 注入）
var BuildVersion = "dev"

func New(db *gorm.DB, cfg *config.Config, log *slog.Logger) *Server {
	client := metadata.NewTMDbClient(cfg.TMDb.APIKey)
	outputRoot := cfg.Storage.TranscodeDir
	if outputRoot == "" {
		outputRoot = "./data/transcode"
	}
	baseDir := filepath.Dir(outputRoot)
	imageDir := cfg.Storage.ImageDir
	if imageDir == "" {
		imageDir = filepath.Join(baseDir, "images")
	}
	trickplayDir := cfg.Storage.TrickplayDir
	if trickplayDir == "" {
		trickplayDir = filepath.Join(baseDir, "trickplay")
	}
	downloadDir := cfg.Storage.DownloadDir
	if downloadDir == "" {
		downloadDir = filepath.Join(baseDir, "downloads")
	}
	// 统一出站客户端身份（Emby/Jellyfin 风控按 Client/UA 识别陌生软件）
	id := identity.New(cfg.Identity.Client, cfg.Identity.Version, cfg.Identity.UserAgent, cfg.Identity.Device, cfg.Identity.DeviceID)
	if id.DeviceID == "" {
		dev, derr := identity.LoadOrCreateDeviceID(baseDir)
		if derr != nil {
			log.Warn("persist device id failed, using ephemeral id", "err", derr)
			dev = uuid.NewString()
		}
		id.DeviceID = dev
	}
	identity.SetCurrent(id)
	log.Info("client identity ready", "client", id.Client, "version", id.Version, "ua", id.UserAgent, "device_id", id.DeviceID)
	imgCache := images.New(imageDir)
	scraper := metadata.NewScraper(db, client, cfg.TMDb.Workers, log)
	scraper.SetImageCache(imgCache)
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
	store := cache.New(cfg.Redis.Addr, cfg.Redis.Password, cfg.Redis.DB)
	log.Info("cache store ready", "backend", store.Name())
	srv := &Server{
		db: db, cfg: cfg, cache: store, scanner: scanner.New(db, cfg),
		scraper:      scraper,
		transcoder:   media.NewTranscoder(outputRoot, 2),
		indexer:      indexer,
		auth:         auth.NewManager(cfg.JWT.Secret, cfg.JWT.AccessTTLMin, cfg.JWT.RefreshTTLDays),
		wsHub:        newWSHub(),
		bridge:       media.NewBridge(log),
		scheduler:    tasks.NewScheduler(log),
		images:       imgCache,
		trickplay:    media.NewTrickplayManager(trickplayDir),
		downloads:    media.NewDownloadManager(downloadDir),
		onlineSubs:   subtitles.NewClient(cfg.OpenSubtitles.APIKey, cfg.OpenSubtitles.Username, cfg.OpenSubtitles.Password, cfg.OpenSubtitles.BaseURL),
		imageDir:     imageDir,
		trickplayDir: trickplayDir,
		downloadDir:  downloadDir,
		log:          log,
	}
	// 重启后恢复未过期的 access 黑名单到缓存
	srv.loadRevocations()
	return srv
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

	// ---------- 公开端点 ----------
	r.GET("/api/health", func(c *gin.Context) {
		c.JSON(http.StatusOK, gin.H{"status": "ok", "service": "vidnest", "version": BuildVersion, "ts": time.Now().Unix()})
	})
	r.POST("/api/auth/register", s.register)
	r.POST("/api/auth/login", s.login)
	r.POST("/api/auth/refresh", s.refresh)
	r.POST("/api/auth/device/code", s.createDeviceCode)  // 电视/大屏扫码配对：生成设备码 + 短码
	r.GET("/api/auth/device/token", s.pollDeviceToken)    // 电视轮询：待授权 / 过期 / 拒绝 / 换取 token
	r.GET("/ws/sync", s.wsSync)                    // token 通过 ?token= 传递（浏览器 WS 不能自定义头）
	r.GET("/api/images/:name", s.serveCachedImage) // 本地缓存的海报/背景图（随机 SHA-1 文件名）

	// 媒体端点：独立鉴权（?mt=短时媒体令牌，或 Authorization 头）；HLS 分片不再静态公开
	mediaG := r.Group("/api/stream")
	{
		mediaG.GET("/:id/direct", s.mediaAuth(auth.ScopeDirect), s.streamDirect)
		mediaG.GET("/:id/subtitles/content", s.mediaAuth(auth.ScopeSubtitle), s.getSubtitleContent)
		mediaG.GET("/:id/screenshot", s.mediaAuth(auth.ScopeScreenshot), s.getScreenshot)
		mediaG.GET("/:id/hls/index.m3u8", s.mediaAuth(auth.ScopeHLS), s.serveHLSPlaylist)
		mediaG.GET("/:id/hls/:seg", s.mediaAuth(auth.ScopeHLS), s.serveHLSSegment)
		mediaG.GET("/:id/subtitles/online/:fileid", s.mediaAuth(auth.ScopeSubtitle), s.getOnlineSubtitle)
		mediaG.GET("/:id/trickplay/:file", s.mediaAuth(auth.ScopeTrickplay), s.serveTrickplayFile)
		mediaG.GET("/:id/download", s.mediaAuth(auth.ScopeDownload), s.serveDownload)
	}

	// ---------- 认证保护 ----------
	api := r.Group("/api", s.authRequired())
	api.GET("/auth/me", s.me)
	api.POST("/auth/logout", s.logout)
	api.GET("/auth/device/inspect", s.inspectDeviceCode)   // 手机确认页：查看待配对设备信息
	api.POST("/auth/device/approve", s.approveDeviceCode) // 手机确认/拒绝：批准电视登录
	api.POST("/media/token", s.issueMediaToken)

	// 管理类端点：仅 admin（媒体源/扫描/刮削/搜索重建）
	admin := api.Group("", s.requireAdmin())

	sources := admin.Group("/sources")
	{
		sources.GET("", s.listSources)
		sources.POST("", s.createSource)
		sources.POST("/test", s.testSource)
		sources.GET("/:id", s.getSource)
		sources.PUT("/:id", s.updateSource)
		sources.DELETE("/:id", s.deleteSource)
		sources.POST("/:id/scan", s.scanSource)
	}

	lib := api.Group("/library")
	{
		lib.GET("/movies", s.listMovies)
		lib.GET("/shows", s.listShows)
		lib.GET("/shows/:id/seasons", s.listSeasons)
		lib.GET("/shows/:id/seasons/:season/episodes", s.listEpisodes)
		lib.GET("/shows/:id/missing", s.missingEpisodes)
		lib.GET("/items/:id", s.getItem)
		lib.GET("/items/:id/next", s.nextEpisode)
	}

	api.GET("/search", s.search)
	api.GET("/system/capabilities", s.capabilities)
	admin.POST("/search/reindex", s.reindex)
	api.GET("/stream/:id", s.stream)
	api.GET("/stream/:id/probe", s.streamProbe)
	api.POST("/stream/:id/transcode", s.startTranscode)
	api.POST("/stream/:id/transcode/stop", s.stopTranscode)
	api.GET("/stream/:id/transcode", s.getTranscode)
	api.GET("/stream/:id/subtitles", s.listSubtitles)
	api.POST("/stream/:id/subtitles/search", s.searchOnlineSubtitles)
	api.GET("/stream/:id/chapters", s.getChapters)
	api.POST("/stream/:id/trickplay", s.startTrickplay)
	api.GET("/stream/:id/trickplay", s.getTrickplay)

	downloads := api.Group("/downloads")
	{
		downloads.POST("", s.createDownload)
		downloads.GET("", s.listDownloads)
		downloads.GET("/:id", s.getDownload)
		downloads.DELETE("/:id", s.deleteDownload)
	}

	// 浏览器连接桥：局域网默认允许未登录直连 NAS/网盘；公网部署可设置 bridge.require_auth=true 强制 JWT 鉴权。
	// 安全性由 SSRF 校验（含 dial 层/重定向）、方法/请求头白名单、大小与超时上限保证；
	// 桥不触碰用户配置/数据库，只做按需转发；桌面与移动端原生直连不经过此桥。
	bridge := r.Group("/api/bridge")
	{
		if s.cfg.Bridge.RequireAuth {
			bridge.POST("/http", s.authRequired(), s.bridgeHTTP)
			bridge.POST("/sign", s.authRequired(), s.bridgeSign)
		} else {
			bridge.POST("/http", s.bridgeHTTP)
			bridge.POST("/sign", s.bridgeSign)
		}
		bridge.GET("/stream", s.bridgeStream) // 自包含短时令牌，供 <video src> 使用
	}

	// 跨设备配置同步（瘦同步中枢：仅认证 + 配置/进度同步，不代理媒体）
	configs := api.Group("/config")
	{
		configs.GET("", s.listConfigs)
		configs.GET("/:key", s.getConfig)
		configs.PUT("/:key", s.putConfig)
		configs.DELETE("/:key", s.deleteConfig)
	}

	playback := api.Group("/playback")
	{
		playback.GET("/:id/state", s.getState)
		playback.PUT("/:id/state", s.putState)
		playback.GET("/continue", s.continueWatching)
	}

	// ---------- 多端同步 ----------
	sync := api.Group("/sync")
	{
		sync.GET("/pull", s.syncPull)
		sync.POST("/push", s.syncPush)
		sync.POST("/devices", s.registerDevice)
		sync.GET("/devices", s.listDevices)
		sync.DELETE("/devices/:id", s.deleteDevice)
	}

	meta := admin.Group("/metadata")
	{
		meta.POST("/scrape", s.scrapeAll)
		meta.POST("/scrape/:id", s.scrapeOne)
	}

	// 后台任务状态与手动触发（admin）
	admin.GET("/tasks", s.listTasks)
	admin.POST("/tasks/:name/run", s.runTask)

	// 便携包：存在 web/index.html 时直接托管前端（无需 nginx）
	s.mountWeb(r)

	return &http.Server{Addr: s.cfg.Addr(), Handler: r, ReadHeaderTimeout: 10 * time.Second}
}

// ---------- sources ----------

var secretKeys = map[string]bool{
	"password": true, "token": true, "secret": true, "secret_key": true, "api_key": true,
}

// redactSource 返回脱敏副本，避免 API 响应泄露凭据（DB 中仍保存原值）
func redactSource(src model.MediaSource) model.MediaSource {
	if src.Config == nil {
		return src
	}
	cfg := make(model.JSONMap, len(src.Config))
	for k, v := range src.Config {
		if secretKeys[strings.ToLower(k)] {
			if s, ok := v.(string); ok && s != "" {
				cfg[k] = "***"
				continue
			}
		}
		cfg[k] = v
	}
	src.Config = cfg
	return src
}

func (s *Server) listSources(c *gin.Context) {
	var items []model.MediaSource
	if err := s.db.Order("created_at desc").Find(&items).Error; err != nil {
		c.JSON(500, gin.H{"error": err.Error()})
		return
	}
	for i := range items {
		items[i] = redactSource(items[i])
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
	s.notifySourcesChanged()
	c.JSON(201, redactSource(src))
}

// testSource POST /api/sources/test（admin）：校验配置并尝试列一次根目录
func (s *Server) testSource(c *gin.Context) {
	var req struct {
		Kind   string         `json:"kind" binding:"required"`
		Config map[string]any `json:"config" binding:"required"`
	}
	if err := c.ShouldBindJSON(&req); err != nil {
		c.JSON(400, gin.H{"ok": false, "error": err.Error()})
		return
	}
	impl, err := source.New(req.Kind, req.Config, s.cfg.Scan.VideoExts)
	if err != nil {
		c.JSON(400, gin.H{"ok": false, "error": err.Error()})
		return
	}
	defer closeSource(impl)
	ctx, cancel := context.WithTimeout(c.Request.Context(), 10*time.Second)
	defer cancel()
	root := source.ConfigString(req.Config, "root")
	if root == "" {
		root = "/"
	}
	entries, err := impl.List(ctx, root)
	if err != nil {
		c.JSON(200, gin.H{"ok": false, "error": err.Error()})
		return
	}
	c.JSON(200, gin.H{"ok": true, "entries": len(entries)})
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
	c.JSON(200, redactSource(src))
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
		// 客户端可能回传脱敏占位符 "***"，此时保留库中旧密文
		for k, v := range req.Config {
			if s, ok := v.(string); ok && s == "***" {
				if oldV, exists := src.Config[k]; exists {
					req.Config[k] = oldV
				}
			}
		}
		// 配置变更必须校验（避免存进无法工作的非法配置）
		if _, err := source.New(src.Kind, req.Config, s.cfg.Scan.VideoExts); err != nil {
			c.JSON(400, gin.H{"error": err.Error()})
			return
		}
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
	s.notifySourcesChanged()
	c.JSON(200, redactSource(src))
}

func (s *Server) deleteSource(c *gin.Context) {
	id, err := uuid.Parse(c.Param("id"))
	if err != nil {
		c.JSON(400, gin.H{"error": "invalid id"})
		return
	}
	if err := s.db.Transaction(func(tx *gorm.DB) error {
		// 清理该源条目的播放状态与收藏，避免孤儿记录
		if err := tx.Where("item_id IN (?)", tx.Model(&model.Item{}).Select("id").Where("source_id = ?", id)).
			Delete(&model.UserMediaState{}).Error; err != nil {
			return err
		}
		if err := tx.Where("source_id = ?", id).Delete(&model.Item{}).Error; err != nil {
			return err
		}
		return tx.Delete(&model.MediaSource{}, "id = ?", id).Error
	}); err != nil {
		c.JSON(500, gin.H{"error": err.Error()})
		return
	}
	s.indexer.RemoveBySource(context.Background(), id.String())
	s.notifySourcesChanged()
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
		Where("kind = ? AND show_id IS NOT NULL AND available = ?", "episode", true).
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
		Season  int `json:"season"`
		Episode int `json:"episode"`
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
			if err := s.db.Where("id IN ? AND available = ?", ids, true).Find(&items).Error; err == nil && len(items) > 0 {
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

	// PG/LIKE 兜底（只返回在线条目）
	like := "%" + kw + "%"
	items := make([]model.Item, 0)
	if err := s.db.Where("(LOWER(title) LIKE LOWER(?) OR LOWER(original_title) LIKE LOWER(?) OR LOWER(path) LIKE LOWER(?)) AND available = ?", like, like, like, true).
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
	impl, err := s.resolveSource(item)
	if err == nil {
		defer closeSource(impl) // 释放 SMB 会话等有状态连接
	}
	if err != nil {
		c.JSON(400, gin.H{"error": err.Error()})
		return
	}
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

// closeSource 释放源连接（SMB 会话等；local/webdav/alist 无状态不实现）
func closeSource(impl source.Source) {
	if c, ok := impl.(interface{ Close() error }); ok {
		_ = c.Close()
	}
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
	if err == nil {
		defer closeSource(impl) // 释放 SMB 会话等有状态连接
	}
	if err != nil {
		return "", err
	}
	return impl.Path(item.Path)
}

// streamRemote 远程源 Range 流式代理
func (s *Server) streamRemote(c *gin.Context, impl source.Source, itemPath string) {
	media.NoCache(c.Writer)
	entry, err := impl.Stat(c.Request.Context(), itemPath)
	if err != nil {
		c.JSON(404, gin.H{"error": "remote stat failed: " + err.Error()})
		return
	}
	spec := media.ParseRange(c.GetHeader("Range"), entry.Size)
	length := int64(0)
	if spec.Valid {
		length = spec.End - spec.Start + 1
	}
	r, err := impl.Open(c.Request.Context(), itemPath, spec.Start, length)
	if err != nil {
		c.JSON(502, gin.H{"error": "remote source open failed: " + err.Error()})
		return
	}
	defer r.Close()
	c.Header("Accept-Ranges", "bytes")
	c.Header("Content-Type", media.GuessContentType(itemPath))
	if spec.Valid {
		c.Header("Content-Range", media.ContentRange(spec))
		c.Header("Content-Length", strconv.FormatInt(length, 10))
		c.Status(http.StatusPartialContent)
	} else {
		c.Header("Content-Length", strconv.FormatInt(entry.Size, 10))
		c.Status(http.StatusOK)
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
	if err == nil {
		defer closeSource(impl) // 释放 SMB 会话等有状态连接
	}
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
	// Alist 直链模式：预检最终地址客户端可达则 302 直连（节省服务器带宽），否则回退代理
	if rs, ok := impl.(source.RedirectSource); ok && rs.RedirectMode() != "proxy" {
		if raw, rerr := rs.RawURL(c.Request.Context(), item.Path); rerr == nil {
			final, redirectable, perr := source.ResolveRedirect(c.Request.Context(), nil, raw)
			if perr == nil && redirectable {
				c.Redirect(http.StatusFound, final)
				return
			}
			s.log.Debug("alist direct not redirectable, using proxy", "item", id, "err", perr)
		}
	}
	// WebDAV/SMB/Alist：Range 流式代理
	s.streamRemote(c, impl, item.Path)
}

// materialize 将远程源文件下载到本地临时文件，供 ffprobe/ffmpeg 使用；
// 返回 cleanup 供调用方结束后清理（local 源为 no-op）
func (s *Server) materialize(ctx context.Context, impl source.Source, itemPath string) (string, func(), error) {
	noop := func() {}
	if impl.Kind() == "local" {
		p, err := impl.Path(itemPath)
		return p, noop, err
	}
	r, err := impl.Open(ctx, itemPath, 0, 0)
	if err != nil {
		return "", noop, err
	}
	defer r.Close()
	tmpDir := s.cfg.Storage.TranscodeDir
	if tmpDir == "" {
		tmpDir = "./data/transcode"
	}
	if err := os.MkdirAll(tmpDir, 0o755); err != nil {
		return "", noop, err
	}
	tmp, err := os.CreateTemp(tmpDir, "mat-*"+filepath.Ext(itemPath))
	if err != nil {
		return "", noop, err
	}
	if _, err := io.Copy(tmp, r); err != nil {
		tmp.Close()
		os.Remove(tmp.Name())
		return "", noop, err
	}
	tmp.Close()
	name := tmp.Name()
	cleanup := func() { os.Remove(name) }
	return name, cleanup, nil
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
	res, err := s.getItemProbe(c.Request.Context(), item)
	if err != nil {
		writeMediaError(c, err)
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
	// 用 item ID 作为 task ID，使 GET 查询可用（每个 item 同时仅一个转码任务）
	taskID := id.String()
	if existing, ok := s.transcoder.GetTask(taskID); ok && existing.Status == "running" {
		c.JSON(200, existing)
		return
	}
	// 可选请求体：音轨序号（路径 0:a:N；<0 默认）/ HDR→SDR / 限制高度
	var opts media.TranscodeOptions
	opts.AudioIndex = -1
	_ = c.ShouldBindJSON(&opts)
	if opts.AudioIndex < 0 {
		opts.AudioIndex = -1
	}
	// 复用转码目录需清理旧分片，避免新旧 m3u8 混用
	outDir := filepath.Join(s.transcodeDir(), taskID)
	if err := os.RemoveAll(outDir); err != nil {
		s.log.Warn("clean old transcode dir failed", "dir", outDir, "err", err)
	}
	inputPath, cleanup, err := s.prepareMedia(context.Background(), item)
	if err != nil {
		c.JSON(400, gin.H{"error": err.Error()})
		return
	}
	// 转码是异步任务，必须用独立 context；用 request context 会在响应返回后立即取消
	task, err := s.transcoder.Start(context.Background(), taskID, id.String(), inputPath, cleanup, opts)
	if err != nil {
		cleanup()
		c.JSON(500, gin.H{"error": err.Error()})
		return
	}
	task.HLSURL = "/api/stream/" + taskID + "/hls/index.m3u8"
	c.JSON(202, task)
}

// transcodeDir 转码输出根目录
func (s *Server) transcodeDir() string {
	if s.cfg.Storage.TranscodeDir != "" {
		return s.cfg.Storage.TranscodeDir
	}
	return "./data/transcode"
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

// ---------- P3: subtitles / chapters / screenshot / next ----------

type subtitleEntry struct {
	Source   string `json:"source"` // sidecar | embedded
	Name     string `json:"name,omitempty"`
	Index    int    `json:"index,omitempty"`
	Format   string `json:"format"`
	Language string `json:"language,omitempty"`
	Title    string `json:"title,omitempty"`
	URL      string `json:"url"`
}

// listSubtitles 列出外挂字幕（local 源）与内封字幕轨（全部源）
func (s *Server) listSubtitles(c *gin.Context) {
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
	out := make([]subtitleEntry, 0)
	// 外挂字幕：local 读同目录；远程源列出同目录并按同名规则匹配
	if impl.Kind() == "local" {
		if localPath, perr := impl.Path(item.Path); perr == nil {
			if subs, derr := media.DiscoverSubtitles(localPath); derr == nil {
				for _, sub := range subs {
					out = append(out, subtitleEntry{
						Source: "sidecar", Name: sub.Name, Format: sub.Format,
						Language: sub.Language,
						URL:      "/api/stream/" + id.String() + "/subtitles/content?file=" + url.QueryEscape(sub.Name),
					})
				}
			}
		}
		closeSource(impl)
	} else {
		remote := s.remoteSidecars(c.Request.Context(), impl, item, id.String())
		closeSource(impl)
		out = append(out, remote...)
	}
	// 内封字幕轨：经探测缓存/源桥读取，避免整文件下载
	if probe, perr := s.getItemProbe(c.Request.Context(), item); perr == nil {
		for _, st := range probe.Streams {
			if st.Type != "subtitle" {
				continue
			}
			out = append(out, subtitleEntry{
				Source: "embedded", Index: st.Index, Format: st.Codec,
				Language: st.Language, Title: st.Title,
				URL: "/api/stream/" + id.String() + "/subtitles/content?index=" + strconv.Itoa(st.Index),
			})
		}
	}
	c.JSON(200, gin.H{"items": out, "total": len(out)})
}

// getSubtitleContent 返回 WebVTT 字幕内容；支持 ?file=外挂名 与 ?index=内封流号
func (s *Server) getSubtitleContent(c *gin.Context) {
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
	defer closeSource(impl)

	// 外挂字幕（local 与远程源都支持）
	if name := c.Query("file"); name != "" {
		if strings.ContainsAny(name, "/\\") || name == ".." || name == "" {
			c.JSON(400, gin.H{"error": "invalid subtitle file name"})
			return
		}
		if !media.MatchSidecarName(item.Path, name) {
			c.JSON(404, gin.H{"error": "subtitle not found"})
			return
		}
		var data []byte
		if impl.Kind() == "local" {
			localPath, perr := impl.Path(item.Path)
			if perr != nil {
				c.JSON(400, gin.H{"error": perr.Error()})
				return
			}
			subs, derr := media.DiscoverSubtitles(localPath)
			if derr != nil {
				c.JSON(500, gin.H{"error": derr.Error()})
				return
			}
			sub, ok := media.FindSidecar(subs, name)
			if !ok {
				c.JSON(404, gin.H{"error": "subtitle not found"})
				return
			}
			data, err = os.ReadFile(sub.Path)
			if err != nil {
				c.JSON(500, gin.H{"error": err.Error()})
				return
			}
		} else {
			data, err = s.readRemoteSidecar(c.Request.Context(), impl, item, name)
			if err != nil {
				c.JSON(404, gin.H{"error": "subtitle not found"})
				return
			}
		}
		format := strings.TrimPrefix(strings.ToLower(path.Ext(name)), ".")
		vtt, cerr := media.ConvertSubtitleBytesToVTT(c.Request.Context(), format, data)
		if cerr != nil {
			c.JSON(400, gin.H{"error": cerr.Error()})
			return
		}
		c.Data(200, "text/vtt; charset=utf-8", vtt)
		return
	}

	// 内封字幕流
	streamIndex, err := strconv.Atoi(c.Query("index"))
	if err != nil || streamIndex < 0 {
		c.JSON(400, gin.H{"error": "invalid subtitle index"})
		return
	}
	probe, err := s.getItemProbe(c.Request.Context(), item)
	if err != nil {
		writeMediaError(c, err)
		return
	}
	valid := false
	for _, st := range probe.Streams {
		if st.Type == "subtitle" && st.Index == streamIndex {
			valid = true
			break
		}
	}
	if !valid {
		c.JSON(404, gin.H{"error": "subtitle stream not found"})
		return
	}
	input, cleanup, err := s.prepareMedia(c.Request.Context(), item)
	if err != nil {
		writeMediaError(c, fmt.Errorf("%w: %v", errMediaSource, err))
		return
	}
	defer cleanup()
	vtt, err := media.ExtractSubtitleVTT(c.Request.Context(), input, streamIndex)
	if err != nil {
		c.JSON(500, gin.H{"error": err.Error()})
		return
	}
	c.Data(200, "text/vtt; charset=utf-8", vtt)
}

// getChapters 返回章节与跳过片头/片尾区间
func (s *Server) getChapters(c *gin.Context) {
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
	probe, err := s.getItemProbe(c.Request.Context(), item)
	if err != nil {
		writeMediaError(c, err)
		return
	}
	chapters := probe.Chapters
	if chapters == nil {
		chapters = []media.Chapter{}
	}
	ranges := media.DetectSkipRanges(probe.Chapters, probe.Duration)
	if ranges == nil {
		ranges = []media.SkipRange{}
	}
	c.JSON(200, gin.H{"chapters": chapters, "skip_ranges": ranges, "duration": probe.Duration})
}

// getScreenshot 截取指定时间点画面，返回 jpg
func (s *Server) getScreenshot(c *gin.Context) {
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
	tSec, _ := strconv.ParseFloat(c.DefaultQuery("t", "10"), 64)
	if tSec < 0 {
		tSec = 0
	}
	data, err := s.screenshotCached(c.Request.Context(), item, tSec)
	if err != nil {
		writeMediaError(c, err)
		return
	}
	c.Header("Cache-Control", "private, max-age=300")
	c.Data(200, "image/jpeg", data)
}

// nextEpisode 返回下一集（同剧集按 season, episode 排序）
func (s *Server) nextEpisode(c *gin.Context) {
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
	if item.Kind != "episode" || item.ShowID == nil || item.Season == nil || item.Episode == nil {
		c.JSON(404, gin.H{"error": "not an episode"})
		return
	}
	var next model.Item
	err = s.db.Where("show_id = ? AND kind = ? AND available = ? AND (season > ? OR (season = ? AND episode > ?))",
		*item.ShowID, "episode", true, *item.Season, *item.Season, *item.Episode).
		Order("season asc, episode asc").First(&next).Error
	if err != nil {
		if errors.Is(err, gorm.ErrRecordNotFound) {
			c.JSON(404, gin.H{"error": "no next episode"})
			return
		}
		c.JSON(500, gin.H{"error": err.Error()})
		return
	}
	c.JSON(200, next)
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
		if r.Matched {
			matched++
		}
	}
	// 刮削改变了标题/元数据，需刷新搜索索引，否则仍按旧文件名标题命中
	if matched > 0 && s.indexer.Enabled() {
		go s.indexer.Rebuild(context.Background())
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
	res := s.scraper.ScrapeItem(ctx, item)
	if res.Matched && s.indexer.Enabled() {
		// 重新读出数据库中的最新标题/元数据再更新索引
		var fresh model.Item
		if err := s.db.First(&fresh, "id = ?", id).Error; err == nil {
			s.indexer.UpsertItem(ctx, fresh)
		}
	}
	c.JSON(200, res)
}

// ---------- playback state ----------

// demoUserID P1 阶段无认证，使用固定用户；P4 接入 JWT 后替换为真实 user_id
var demoUserID = uuid.MustParse("00000000-0000-0000-0000-000000000001")

type stateResponse struct {
	ItemID     string  `json:"item_id"`
	PositionMs int64   `json:"position_ms"`
	DurationMs int64   `json:"duration_ms"`
	Played     bool    `json:"played"`
	Favorite   bool    `json:"favorite"`
	Version    int64   `json:"version"`
	Progress   float64 `json:"progress"` // 0~1
	UpdatedAt  string  `json:"updated_at"`
}

func toStateResponse(st model.UserMediaState) stateResponse {
	progress := 0.0
	if st.DurationMs > 0 {
		progress = float64(st.PositionMs) / float64(st.DurationMs)
		if progress > 1 {
			progress = 1
		}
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
	err = s.db.First(&st, "user_id = ? AND item_id = ?", s.currentUserID(c), id).Error
	if err != nil {
		if errors.Is(err, gorm.ErrRecordNotFound) {
			// 无记录返回默认空状态
			c.JSON(200, stateResponse{ItemID: id.String()})
			return
		}
		c.JSON(500, gin.H{"error": err.Error()})
		return
	}
	c.JSON(200, toStateResponse(st))
}

// errVersionConflict putState 内部哨兵：用于事务回滚
var errVersionConflict = errors.New("version conflict")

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

	uid := s.currentUserID(c)
	var out model.UserMediaState
	var conflict *model.UserMediaState
	var syncCh *model.SyncChange
	err = s.db.Transaction(func(tx *gorm.DB) error {
		var st model.UserMediaState
		findErr := tx.First(&st, "user_id = ? AND item_id = ?", uid, id).Error
		if findErr != nil {
			if !errors.Is(findErr, gorm.ErrRecordNotFound) {
				return findErr
			}
			// 首次写入：并发下可能同时走到这里，靠主键冲突兜底
			ns := model.UserMediaState{
				UserID: uid, ItemID: id, Version: 1, UpdatedAt: time.Now(),
				DeviceID: req.DeviceID,
			}
			if req.PositionMs != nil && *req.PositionMs > 0 {
				ns.PositionMs = *req.PositionMs
			}
			if req.DurationMs != nil && *req.DurationMs > 0 {
				ns.DurationMs = *req.DurationMs
			}
			if req.Favorite != nil {
				ns.Favorite = *req.Favorite
			}
			if req.Played != nil {
				ns.Played = *req.Played
			} else if ns.DurationMs > 0 && ns.PositionMs >= int64(float64(ns.DurationMs)*0.95) {
				ns.Played = true
			}
			if err := tx.Create(&ns).Error; err != nil {
				// 主键冲突（并发首次写）→ 视为版本冲突交给客户端重试
				var cur model.UserMediaState
				if tx.First(&cur, "user_id = ? AND item_id = ?", uid, id).Error == nil {
					conflict = &cur
					return errVersionConflict
				}
				return err
			}
			out = ns
			ch, err := recordChange(tx, uid, "user_media_state", id.String(), "upsert", statePayload(ns), req.DeviceID)
			if err != nil {
				return err // 变更日志失败须回滚，否则其他设备永不同步
			}
			syncCh = ch
			return nil
		}

		// 已存在：先校验版本
		if req.Version != nil && *req.Version != st.Version {
			cp := st
			conflict = &cp
			return errVersionConflict
		}

		updated := st
		if req.PositionMs != nil {
			if *req.PositionMs < 0 {
				*req.PositionMs = 0
			}
			updated.PositionMs = *req.PositionMs
		}
		if req.DurationMs != nil {
			if *req.DurationMs < 0 {
				*req.DurationMs = 0
			}
			updated.DurationMs = *req.DurationMs
		}
		if updated.DurationMs > 0 && updated.PositionMs >= int64(float64(updated.DurationMs)*0.95) {
			updated.Played = true
		}
		if req.Played != nil {
			updated.Played = *req.Played
		}
		if req.Favorite != nil {
			updated.Favorite = *req.Favorite
		}
		if req.DeviceID != "" {
			updated.DeviceID = req.DeviceID
		}
		newVersion := st.Version + 1

		// 条件更新：WHERE version = 旧值，避免并发覆盖
		res := tx.Model(&model.UserMediaState{}).
			Where("user_id = ? AND item_id = ? AND version = ?", uid, id, st.Version).
			Updates(map[string]any{
				"position_ms": updated.PositionMs,
				"duration_ms": updated.DurationMs,
				"played":      updated.Played,
				"favorite":    updated.Favorite,
				"device_id":   updated.DeviceID,
				"version":     newVersion,
				"updated_at":  time.Now(),
			})
		if res.Error != nil {
			return res.Error
		}
		if res.RowsAffected == 0 {
			// 版本已被其他请求推进
			var cur model.UserMediaState
			if tx.First(&cur, "user_id = ? AND item_id = ?", uid, id).Error == nil {
				conflict = &cur
			}
			return errVersionConflict
		}
		updated.Version = newVersion
		updated.UpdatedAt = time.Now()
		out = updated
		ch, err := recordChange(tx, uid, "user_media_state", id.String(), "upsert", statePayload(updated), req.DeviceID)
		if err != nil {
			return err // 变更日志失败须回滚，否则其他设备永不同步
		}
		syncCh = ch
		return nil
	})

	if err != nil {
		if errors.Is(err, errVersionConflict) {
			if conflict != nil {
				c.JSON(409, gin.H{"error": "version conflict", "current": toStateResponse(*conflict)})
				return
			}
			c.JSON(409, gin.H{"error": "version conflict"})
			return
		}
		c.JSON(500, gin.H{"error": err.Error()})
		return
	}
	s.notifyChange(uid, syncCh)
	c.JSON(200, toStateResponse(out))
}

// continueWatching 返回未看完的最近 N 条
func (s *Server) continueWatching(c *gin.Context) {
	limit, _ := strconv.Atoi(c.DefaultQuery("limit", "20"))
	if limit < 1 || limit > 100 {
		limit = 20
	}
	var states []model.UserMediaState
	if err := s.db.Where("user_id = ? AND played = ? AND position_ms > 0", s.currentUserID(c), false).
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
		// 仅返回仍在线（available）的条目，源离线/文件删除后不再出现在续播列表
		if err := s.db.First(&item, "id = ? AND available = ?", st.ItemID, true).Error; err == nil {
			out = append(out, continueItem{
				stateResponse: toStateResponse(st),
				Title:         item.Title, Path: item.Path, Kind: item.Kind,
			})
		}
	}
	c.JSON(200, gin.H{"items": out, "total": len(out)})
}

// capabilities 系统能力（可用转码编码器等）
func (s *Server) capabilities(c *gin.Context) {
	list, picked := media.DetectEncoders(c.Request.Context())
	c.JSON(200, gin.H{"encoders": list, "default_encoder": picked})
}
