package api

import (
	"context"
	"errors"
	"io"
	"mime"
	"net/http"
	"os"
	"path/filepath"
	"regexp"
	"strconv"
	"strings"
	"time"

	"github.com/3055909481/VidNest/server/internal/images"
	"github.com/3055909481/VidNest/server/internal/media"
	"github.com/3055909481/VidNest/server/internal/model"
	"github.com/3055909481/VidNest/server/internal/subtitles"
	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
)

// trickplayFileRe 只允许 ffmpeg 生成的雪碧图文件名（防目录穿越）
var trickplayFileRe = regexp.MustCompile(`^tile_\d{3,5}\.jpg$`)

// ---------- 图片缓存（海报/背景图，替代对象存储角色） ----------

// serveCachedImage GET /api/images/:name：提供本地缓存图片（公开，随机 SHA-1 文件名不可枚举）
func (s *Server) serveCachedImage(c *gin.Context) {
	name := c.Param("name")
	if !images.ValidName(name) {
		c.JSON(http.StatusBadRequest, gin.H{"error": "invalid image name"})
		return
	}
	p, err := s.images.Path(name)
	if err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"error": err.Error()})
		return
	}
	data, err := os.ReadFile(p)
	if err != nil {
		c.JSON(http.StatusNotFound, gin.H{"error": "image not found"})
		return
	}
	ct := "image/jpeg"
	switch strings.ToLower(filepath.Ext(name)) {
	case ".png":
		ct = "image/png"
	case ".webp":
		ct = "image/webp"
	}
	c.Header("Cache-Control", "public, max-age=86400")
	c.Data(http.StatusOK, ct, data)
}

// ---------- 在线字幕（OpenSubtitles） ----------

// searchOnlineSubtitles POST /api/stream/:id/subtitles/search：按标题/IMDb 搜索在线字幕
func (s *Server) searchOnlineSubtitles(c *gin.Context) {
	id, err := uuid.Parse(c.Param("id"))
	if err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"error": "invalid id"})
		return
	}
	var req struct {
		Query     string   `json:"query"`
		Languages []string `json:"languages"`
	}
	_ = c.ShouldBindJSON(&req)
	var item model.Item
	if err := s.db.First(&item, "id = ?", id).Error; err != nil {
		c.JSON(http.StatusNotFound, gin.H{"error": "not found"})
		return
	}
	if !s.onlineSubs.Enabled() {
		c.JSON(http.StatusBadRequest, gin.H{"error": "opensubtitles not configured"})
		return
	}
	query := strings.TrimSpace(req.Query)
	if query == "" {
		query = item.Title
	}
	imdbID := item.IMDbID
	if imdbID == "" && item.Metadata != nil {
		imdbID, _ = item.Metadata["imdb_id"].(string)
	}
	ctx, cancel := context.WithTimeout(c.Request.Context(), 20*time.Second)
	defer cancel()
	res, err := s.onlineSubs.Search(ctx, query, imdbID, req.Languages)
	if err != nil {
		c.JSON(http.StatusBadGateway, gin.H{"error": err.Error()})
		return
	}
	type onlineItem struct {
		subtitles.Result
		URL string `json:"url"`
	}
	out := make([]onlineItem, 0, len(res))
	for _, r := range res {
		out = append(out, onlineItem{
			Result: r,
			URL:    "/api/stream/" + id.String() + "/subtitles/online/" + strconv.FormatInt(r.FileID, 10),
		})
	}
	c.JSON(http.StatusOK, gin.H{"items": out, "total": len(out)})
}

// getOnlineSubtitle GET /api/stream/:id/subtitles/online/:fileid?mt=…：下载在线字幕并转 VTT（磁盘缓存）
func (s *Server) getOnlineSubtitle(c *gin.Context) {
	id, err := uuid.Parse(c.Param("id"))
	if err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"error": "invalid id"})
		return
	}
	fileID, err := strconv.ParseInt(c.Param("fileid"), 10, 64)
	if err != nil || fileID <= 0 {
		c.JSON(http.StatusBadRequest, gin.H{"error": "invalid subtitle file id"})
		return
	}
	var item model.Item
	if err := s.db.First(&item, "id = ?", id).Error; err != nil {
		c.JSON(http.StatusNotFound, gin.H{"error": "not found"})
		return
	}
	dir := filepath.Join(s.subtitleCacheDir(), id.String())
	final := filepath.Join(dir, strconv.FormatInt(fileID, 10)+".vtt")
	if data, rerr := os.ReadFile(final); rerr == nil && len(data) > 0 {
		c.Header("Cache-Control", "private, max-age=3600")
		c.Data(http.StatusOK, "text/vtt; charset=utf-8", data)
		return
	}
	if !s.onlineSubs.Enabled() {
		c.JSON(http.StatusBadRequest, gin.H{"error": "opensubtitles not configured"})
		return
	}
	ctx, cancel := context.WithTimeout(c.Request.Context(), 60*time.Second)
	defer cancel()
	raw, fileName, err := s.onlineSubs.Download(ctx, fileID)
	if err != nil {
		c.JSON(http.StatusBadGateway, gin.H{"error": err.Error()})
		return
	}
	format := subtitles.DetectFormat(fileName, raw)
	vtt, err := media.ConvertSubtitleBytesToVTT(ctx, format, raw)
	if err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"error": err.Error()})
		return
	}
	if err := os.MkdirAll(dir, 0o755); err == nil {
		tmp, terr := os.CreateTemp(dir, "tmp-sub-*.vtt")
		if terr == nil {
			name := tmp.Name()
			if _, werr := tmp.Write(vtt); werr == nil && tmp.Close() == nil {
				_ = os.Rename(name, final)
			} else {
				tmp.Close()
				_ = os.Remove(name)
			}
		}
	}
	c.Header("Cache-Control", "private, max-age=3600")
	c.Data(http.StatusOK, "text/vtt; charset=utf-8", vtt)
}

// ---------- Trickplay 拖动预览雪碧图 ----------

// startTrickplay POST /api/stream/:id/trickplay：异步生成雪碧图
func (s *Server) startTrickplay(c *gin.Context) {
	id, err := uuid.Parse(c.Param("id"))
	if err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"error": "invalid id"})
		return
	}
	var item model.Item
	if err := s.db.First(&item, "id = ?", id).Error; err != nil {
		c.JSON(http.StatusNotFound, gin.H{"error": "not found"})
		return
	}
	var req struct {
		media.TrickplayOptions
		Force bool `json:"force"`
	}
	_ = c.ShouldBindJSON(&req)
	// 幂等：运行中直接返回；已完成且非强制返回现有结果
	if existing, ok := s.trickplay.Get(id.String()); ok {
		if existing.Status == "running" || (existing.Status == "done" && !req.Force) {
			c.JSON(http.StatusAccepted, existing)
			return
		}
	}
	input, cleanup, err := s.prepareMedia(context.Background(), item)
	if err != nil {
		writeMediaError(c, err)
		return
	}
	opts := media.TrickplayOptions{Interval: req.Interval, Width: req.Width, Cols: req.Cols, Rows: req.Rows}
	task, err := s.trickplay.Start(id.String(), input, opts, cleanup)
	if err != nil {
		cleanup()
		c.JSON(http.StatusInternalServerError, gin.H{"error": err.Error()})
		return
	}
	c.JSON(http.StatusAccepted, task)
}

// getTrickplay GET /api/stream/:id/trickplay：查询生成状态与元数据
func (s *Server) getTrickplay(c *gin.Context) {
	id, err := uuid.Parse(c.Param("id"))
	if err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"error": "invalid id"})
		return
	}
	task, ok := s.trickplay.Get(id.String())
	if !ok {
		c.JSON(http.StatusNotFound, gin.H{"status": "none", "error": "trickplay not generated"})
		return
	}
	resp := gin.H{"item_id": id.String(), "status": task.Status, "error": task.Error}
	if task.Meta != nil {
		resp["meta"] = task.Meta
		resp["base_url"] = "/api/stream/" + id.String() + "/trickplay/"
	}
	c.JSON(http.StatusOK, resp)
}

// serveTrickplayFile GET /api/stream/:id/trickplay/:file?mt=…（mediaAuth scope=trickplay）
func (s *Server) serveTrickplayFile(c *gin.Context) {
	id, err := uuid.Parse(c.Param("id"))
	if err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"error": "invalid id"})
		return
	}
	file := c.Param("file")
	if !trickplayFileRe.MatchString(file) {
		c.JSON(http.StatusBadRequest, gin.H{"error": "invalid trickplay file"})
		return
	}
	p := filepath.Join(s.trickplay.Dir(id.String()), file)
	if info, serr := os.Stat(p); serr != nil || info.IsDir() {
		c.JSON(http.StatusNotFound, gin.H{"error": "trickplay file not found"})
		return
	}
	c.Header("Cache-Control", "private, max-age=3600")
	if err := media.ServeFileRange(c.Writer, c.Request, p, "image/jpeg"); err != nil {
		s.log.Warn("trickplay serve failed", "item", id, "file", file, "err", err)
	}
}

// cleanupStaleTree 递归删除 root 下超过 maxAge 未修改的文件并清理空目录，返回删除文件数
func cleanupStaleTree(root string, maxAge time.Duration) int {
	removed := 0
	now := time.Now()
	_ = filepath.WalkDir(root, func(p string, d os.DirEntry, err error) error {
		if err != nil || d.IsDir() {
			return nil
		}
		if info, ierr := d.Info(); ierr == nil && now.Sub(info.ModTime()) > maxAge {
			if os.Remove(p) == nil {
				removed++
			}
		}
		return nil
	})
	// 自底向上清理空目录
	var dirs []string
	_ = filepath.WalkDir(root, func(p string, d os.DirEntry, err error) error {
		if err == nil && d.IsDir() && p != root {
			dirs = append(dirs, p)
		}
		return nil
	})
	for i := len(dirs) - 1; i >= 0; i-- {
		if sub, serr := os.ReadDir(dirs[i]); serr == nil && len(sub) == 0 {
			_ = os.Remove(dirs[i])
		}
	}
	return removed
}

// ---------- 离线下载 ----------

// closeBothReader 关闭源文件并释放底层源连接（SMB 会话等）
type closeBothReader struct {
	rc      io.ReadCloser
	closeFn func()
}

func (r *closeBothReader) Read(p []byte) (int, error) { return r.rc.Read(p) }
func (r *closeBothReader) Close() error {
	err := r.rc.Close()
	r.closeFn()
	return err
}

// createDownload POST /api/downloads：将条目下载（流式复制）到服务端本地
func (s *Server) createDownload(c *gin.Context) {
	var req struct {
		ItemID string `json:"item_id" binding:"required"`
	}
	if err := c.ShouldBindJSON(&req); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"error": err.Error()})
		return
	}
	id, err := uuid.Parse(req.ItemID)
	if err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"error": "invalid item_id"})
		return
	}
	var item model.Item
	if err := s.db.First(&item, "id = ?", id).Error; err != nil {
		c.JSON(http.StatusNotFound, gin.H{"error": "not found"})
		return
	}
	// 已存在（运行中/已完成且文件在）直接返回
	if existing, ok := s.downloads.Get(id.String()); ok {
		if existing.Status == "running" {
			c.JSON(http.StatusAccepted, existing)
			return
		}
		if existing.Status == "done" {
			if _, pok := s.downloads.Path(id.String()); pok {
				c.JSON(http.StatusOK, existing)
				return
			}
		}
	}

	impl, err := s.resolveSource(item)
	if err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"error": err.Error()})
		return
	}
	var once bool
	closeImpl := func() {
		if !once {
			once = true
			closeSource(impl)
		}
	}
	ext := filepath.Ext(item.Path)
	base := item.Title
	if strings.TrimSpace(base) == "" {
		base = strings.TrimSuffix(filepath.Base(item.Path), ext)
	}
	fileName := media.SanitizeFileName(base + strings.ToLower(ext))
	open := func(ctx context.Context) (io.ReadCloser, error) {
		rc, oerr := impl.Open(ctx, item.Path, 0, 0)
		if oerr != nil {
			closeImpl()
			return nil, oerr
		}
		return &closeBothReader{rc: rc, closeFn: closeImpl}, nil
	}
	task, err := s.downloads.Start(id.String(), id.String(), fileName, item.Size, open)
	if errors.Is(err, media.ErrDownloadExists) {
		closeImpl()
		status := http.StatusOK
		if task.Status == "running" {
			status = http.StatusAccepted
		}
		c.JSON(status, task)
		return
	}
	if err != nil {
		closeImpl()
		c.JSON(http.StatusInternalServerError, gin.H{"error": err.Error()})
		return
	}
	c.JSON(http.StatusAccepted, task)
}

// listDownloads GET /api/downloads
func (s *Server) listDownloads(c *gin.Context) {
	items := s.downloads.List()
	if items == nil {
		items = []media.DownloadTask{}
	}
	c.JSON(http.StatusOK, gin.H{"items": items, "total": len(items)})
}

// getDownload GET /api/downloads/:id
func (s *Server) getDownload(c *gin.Context) {
	task, ok := s.downloads.Get(c.Param("id"))
	if !ok {
		c.JSON(http.StatusNotFound, gin.H{"error": "download not found"})
		return
	}
	c.JSON(http.StatusOK, task)
}

// deleteDownload DELETE /api/downloads/:id：取消并删除已下载文件
func (s *Server) deleteDownload(c *gin.Context) {
	id := c.Param("id")
	if _, ok := s.downloads.Get(id); !ok {
		c.JSON(http.StatusNotFound, gin.H{"error": "download not found"})
		return
	}
	if err := s.downloads.Delete(id); err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"error": err.Error()})
		return
	}
	c.JSON(http.StatusOK, gin.H{"deleted": true})
}

// serveDownload GET /api/stream/:id/download?mt=…（mediaAuth scope=download）：Range 下载已保存文件
func (s *Server) serveDownload(c *gin.Context) {
	id, err := uuid.Parse(c.Param("id"))
	if err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"error": "invalid id"})
		return
	}
	p, ok := s.downloads.Path(id.String())
	if !ok {
		c.JSON(http.StatusNotFound, gin.H{"error": "download not ready"})
		return
	}
	task, _ := s.downloads.Get(id.String())
	name := filepath.Base(p)
	if task != nil && task.FileName != "" {
		name = task.FileName
	}
	if cd := mime.FormatMediaType("attachment", map[string]string{"filename": name}); cd != "" {
		c.Header("Content-Disposition", cd)
	}
	ct := media.GuessContentType(p)
	if ct == "application/octet-stream" {
		if task != nil && task.FileName != "" {
			ct = media.GuessContentType(task.FileName)
		}
	}
	media.NoCache(c.Writer)
	if err := media.ServeFileRange(c.Writer, c.Request, p, ct); err != nil {
		s.log.Warn("download serve failed", "item", id, "err", err)
	}
}
