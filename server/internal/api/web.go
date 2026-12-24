package api

import (
	"net/http"
	"os"
	"path/filepath"
	"strings"

	"github.com/gin-gonic/gin"
)

// mountWeb 托管前端静态资源（便携包无需 nginx）；仅处理未匹配路由，SPA 回退到 index.html
func (s *Server) mountWeb(r *gin.Engine) {
	dir := s.cfg.Server.WebDir
	if dir == "" {
		return
	}
	index := filepath.Join(dir, "index.html")
	indexData, err := os.ReadFile(index)
	if err != nil {
		s.log.Warn("web static dir not mounted (index.html missing)", "dir", dir, "err", err)
		return
	}
	r.NoRoute(func(c *gin.Context) {
		p := c.Request.URL.Path
		// 保留 API/WS/数据路由，不能被 SPA 回退吞掉
		for _, prefix := range []string{"/api", "/ws", "/data"} {
			if p == prefix || strings.HasPrefix(p, prefix+"/") {
				c.JSON(http.StatusNotFound, gin.H{"error": "not found"})
				return
			}
		}
		rel := strings.TrimPrefix(filepath.ToSlash(p), "/")
		if rel != "" {
			clean := filepath.Clean(filepath.FromSlash(rel))
			if clean == ".." || strings.HasPrefix(clean, ".."+string(os.PathSeparator)) {
				c.JSON(http.StatusBadRequest, gin.H{"error": "invalid path"})
				return
			}
			full := filepath.Join(dir, clean)
			if st, serr := os.Stat(full); serr == nil && !st.IsDir() {
				switch {
				case strings.HasPrefix(rel, "assets/"):
					c.Header("Cache-Control", "public, max-age=31536000, immutable")
				case rel == "version.json":
					// Web 在线更新探测：禁止缓存，始终反映当前容器内前端构建
					c.Header("Cache-Control", "no-store, no-cache, must-revalidate")
				}
				http.ServeFile(c.Writer, c.Request, full)
				return
			}
		}
		c.Header("Cache-Control", "no-cache")
		c.Data(http.StatusOK, "text/html; charset=utf-8", indexData)
	})
}
