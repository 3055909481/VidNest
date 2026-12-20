package api

import (
	"net/http"
	"net/url"
	"os"
	"path/filepath"
	"regexp"
	"strings"

	"github.com/3055909481/VidNest/server/internal/media"
	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
)

// hlsSegmentName 只允许 ffmpeg 生成的分片文件名，防止目录穿越
var hlsSegmentName = regexp.MustCompile(`^seg_\d{5}\.ts$`)

// rewriteHLSPlaylist 给分片行追加媒体令牌，使 hls.js / Safari 原生 / ExoPlayer 的分片请求都携带鉴权
func rewriteHLSPlaylist(data []byte, mt string) []byte {
	lines := strings.Split(string(data), "\n")
	q := "?mt=" + url.QueryEscape(mt)
	for i, line := range lines {
		t := strings.TrimSpace(line)
		if t != "" && !strings.HasPrefix(t, "#") && hlsSegmentName.MatchString(t) {
			lines[i] = t + q
		}
	}
	return []byte(strings.Join(lines, "\n"))
}

// serveHLSPlaylist GET /api/stream/:id/hls/index.m3u8?mt=…（mediaAuth scope=hls）
func (s *Server) serveHLSPlaylist(c *gin.Context) {
	id, err := uuid.Parse(c.Param("id"))
	if err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"error": "invalid id"})
		return
	}
	playlist := filepath.Join(s.transcodeDir(), id.String(), "index.m3u8")
	data, err := os.ReadFile(playlist)
	if err != nil {
		c.JSON(http.StatusNotFound, gin.H{"error": "transcode playlist not ready"})
		return
	}
	s.transcoder.Touch(id.String())
	if mt := c.Query("mt"); mt != "" {
		data = rewriteHLSPlaylist(data, mt)
	}
	media.NoCache(c.Writer)
	c.Data(http.StatusOK, "application/vnd.apple.mpegurl", data)
}

// serveHLSSegment GET /api/stream/:id/hls/:seg?mt=…（mediaAuth scope=hls）
func (s *Server) serveHLSSegment(c *gin.Context) {
	id, err := uuid.Parse(c.Param("id"))
	if err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"error": "invalid id"})
		return
	}
	seg := c.Param("seg")
	if !hlsSegmentName.MatchString(seg) {
		c.JSON(http.StatusBadRequest, gin.H{"error": "invalid segment"})
		return
	}
	path := filepath.Join(s.transcodeDir(), id.String(), seg)
	if _, err := os.Stat(path); err != nil {
		c.JSON(http.StatusNotFound, gin.H{"error": "segment not found"})
		return
	}
	s.transcoder.Touch(id.String())
	media.NoCache(c.Writer)
	if err := media.ServeFileRange(c.Writer, c.Request, path, "video/mp2t"); err != nil {
		s.log.Warn("hls segment serve failed", "item", id, "seg", seg, "err", err)
	}
}

// stopTranscode POST /api/stream/:id/transcode/stop：停止任务并删除分片目录（播放器关闭时调用）
func (s *Server) stopTranscode(c *gin.Context) {
	id, err := uuid.Parse(c.Param("id"))
	if err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"error": "invalid id"})
		return
	}
	stopped := s.transcoder.Stop(id.String())
	c.JSON(http.StatusOK, gin.H{"stopped": stopped})
}
