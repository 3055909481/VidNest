package api

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"math"
	"net/url"
	"os"
	"path"
	"path/filepath"
	"strconv"
	"strings"
	"time"

	"github.com/3055909481/VidNest/server/internal/media"
	"github.com/3055909481/VidNest/server/internal/model"
	"github.com/3055909481/VidNest/server/internal/source"
	"github.com/gin-gonic/gin"
)

// errMediaSource 表示媒体源解析/打开失败（应返回 400 而非 500）
var errMediaSource = errors.New("media source unavailable")

// writeMediaError 按错误类型返回 HTTP 状态：源不可用 400，其余（ffprobe/ffmpeg 等）500
func writeMediaError(c *gin.Context, err error) {
	if errors.Is(err, errMediaSource) {
		c.JSON(400, gin.H{"error": err.Error()})
		return
	}
	c.JSON(500, gin.H{"error": err.Error()})
}

// prepareMedia 为 ffprobe/ffmpeg 准备输入，并返回清理函数：
//   - local 源：本地绝对路径
//   - 远程源：本地回环源桥 URL（ffmpeg/ffprobe 按其所需 Range 读取，不再整文件下载）
//   - 源桥不可用时回退旧的整文件下载（cleanup 同时删除临时文件并关闭源）
func (s *Server) prepareMedia(ctx context.Context, item model.Item) (string, func(), error) {
	noop := func() {}
	impl, err := s.resolveSource(item)
	if err != nil {
		return "", noop, err
	}
	if impl.Kind() == "local" {
		p, err := impl.Path(item.Path)
		if err != nil {
			closeSource(impl)
			return "", noop, err
		}
		return p, func() { closeSource(impl) }, nil
	}
	if s.bridge != nil {
		u, cleanup, berr := s.bridge.Open(impl, item.Path)
		if berr == nil {
			return u, cleanup, nil
		}
		s.log.Warn("media bridge unavailable, fallback to full download", "err", berr)
	}
	p, cleanup, err := s.materialize(ctx, impl, item.Path)
	if err != nil {
		closeSource(impl)
		return "", noop, err
	}
	return p, func() {
		cleanup()
		closeSource(impl)
	}, nil
}

// probeCacheEntry 存储在 item.metadata.media_probe 的探测缓存（按 size+mtime 失效）
type probeCacheEntry struct {
	media.ProbeResult
	ProbedSize  int64 `json:"probed_size"`
	ProbedMtime int64 `json:"probed_mtime"`
}

func probeCacheFromItem(item model.Item) (media.ProbeResult, bool) {
	if item.Metadata == nil {
		return media.ProbeResult{}, false
	}
	raw, ok := item.Metadata["media_probe"]
	if !ok || raw == nil {
		return media.ProbeResult{}, false
	}
	b, err := json.Marshal(raw)
	if err != nil {
		return media.ProbeResult{}, false
	}
	var entry probeCacheEntry
	if err := json.Unmarshal(b, &entry); err != nil {
		return media.ProbeResult{}, false
	}
	// 文件大小或 mtime 变化后缓存失效
	if entry.ProbedSize != item.Size || entry.ProbedMtime != item.Mtime {
		return media.ProbeResult{}, false
	}
	return entry.ProbeResult, true
}

func (s *Server) saveProbeCache(item model.Item, res media.ProbeResult) {
	if item.Metadata == nil {
		item.Metadata = model.JSONMap{}
	}
	entry := probeCacheEntry{ProbeResult: res, ProbedSize: item.Size, ProbedMtime: item.Mtime}
	b, err := json.Marshal(entry)
	if err != nil {
		return
	}
	var m map[string]any
	if err := json.Unmarshal(b, &m); err != nil {
		return
	}
	meta := model.JSONMap{}
	for k, v := range item.Metadata {
		meta[k] = v
	}
	meta["media_probe"] = m
	if err := s.db.Model(&model.Item{}).Where("id = ?", item.ID).Update("metadata", meta).Error; err != nil {
		s.log.Warn("save probe cache failed", "item", item.ID, "err", err)
	}
}

// getItemProbe 返回探测结果：优先命中 item.metadata 缓存，否则经源桥/本地路径调用 ffprobe 并写回缓存
func (s *Server) getItemProbe(ctx context.Context, item model.Item) (media.ProbeResult, error) {
	if cached, ok := probeCacheFromItem(item); ok {
		return cached, nil
	}
	input, cleanup, err := s.prepareMedia(ctx, item)
	if err != nil {
		return media.ProbeResult{}, fmt.Errorf("%w: %v", errMediaSource, err)
	}
	defer cleanup()
	res, err := media.FFprobe(ctx, input)
	if err != nil {
		return media.ProbeResult{}, err
	}
	s.saveProbeCache(item, res)
	return res, nil
}

// thumbDir 截图缓存根目录（与转码目录同级的 thumbnails）
func (s *Server) thumbDir() string {
	return filepath.Join(filepath.Dir(s.transcodeDir()), "thumbnails")
}

// subtitleCacheDir 在线字幕磁盘缓存根目录
func (s *Server) subtitleCacheDir() string {
	return filepath.Join(filepath.Dir(s.transcodeDir()), "subtitles")
}

// screenshotCached 截取指定秒数的画面并缓存为 JPEG；同一秒第二次直接命中缓存
func (s *Server) screenshotCached(ctx context.Context, item model.Item, tSec float64) ([]byte, error) {
	sec := int64(math.Floor(tSec))
	if sec < 0 {
		sec = 0
	}
	dir := filepath.Join(s.thumbDir(), item.ID.String())
	final := filepath.Join(dir, strconv.FormatInt(sec, 10)+".jpg")
	if data, err := os.ReadFile(final); err == nil {
		return data, nil
	}
	input, cleanup, err := s.prepareMedia(ctx, item)
	if err != nil {
		return nil, fmt.Errorf("%w: %v", errMediaSource, err)
	}
	defer cleanup()
	if err := os.MkdirAll(dir, 0o755); err != nil {
		return nil, err
	}
	tmp, err := os.CreateTemp(dir, "tmp-*.jpg")
	if err != nil {
		return nil, err
	}
	tmpPath := tmp.Name()
	tmp.Close()
	defer os.Remove(tmpPath)
	if err := media.Screenshot(ctx, input, tmpPath, tSec); err != nil {
		return nil, err
	}
	if err := os.Rename(tmpPath, final); err != nil {
		// Windows 并发 rename 到已存在文件可能失败：若已有其他请求生成完成则直接读
		if data, rerr := os.ReadFile(final); rerr == nil {
			return data, nil
		}
		return nil, err
	}
	return os.ReadFile(final)
}

// cleanupThumbnails 清理超过 maxAge 未修改的截图缓存文件
func (s *Server) cleanupThumbnails(maxAge time.Duration) int {
	root := s.thumbDir()
	removed := 0
	_ = filepath.WalkDir(root, func(p string, d os.DirEntry, err error) error {
		if err != nil || d.IsDir() {
			return nil
		}
		if info, ierr := d.Info(); ierr == nil && time.Since(info.ModTime()) > maxAge {
			if os.Remove(p) == nil {
				removed++
			}
		}
		return nil
	})
	// 清理空目录
	entries, err := os.ReadDir(root)
	if err == nil {
		for _, e := range entries {
			if e.IsDir() {
				dir := filepath.Join(root, e.Name())
				if sub, serr := os.ReadDir(dir); serr == nil && len(sub) == 0 {
					_ = os.Remove(dir)
				}
			}
		}
	}
	return removed
}

// remoteSidecars 列出远程源同目录同名的外挂字幕
func (s *Server) remoteSidecars(ctx context.Context, impl source.Source, item model.Item, itemID string) []subtitleEntry {
	out := make([]subtitleEntry, 0)
	p := strings.ReplaceAll(item.Path, "\\", "/")
	dir := path.Dir(p)
	listDir := dir
	if listDir == "." || listDir == "" {
		listDir = "/"
	}
	entries, err := listAllEntries(ctx, impl, listDir)
	if err != nil {
		return out
	}
	wantDir := strings.Trim(dir, "/")
	videoBase := path.Base(p)
	for _, e := range entries {
		if e.IsDir {
			continue
		}
		ep := strings.ReplaceAll(e.Path, "\\", "/")
		if strings.Trim(path.Dir(ep), "/") != wantDir {
			continue
		}
		name := path.Base(ep)
		if !media.MatchSidecarName(videoBase, name) {
			continue
		}
		out = append(out, subtitleEntry{
			Source: "sidecar", Name: name,
			Format:   strings.TrimPrefix(strings.ToLower(path.Ext(name)), "."),
			Language: media.DetectLang(name),
			URL:      "/api/stream/" + itemID + "/subtitles/content?file=" + url.QueryEscape(name),
		})
	}
	return out
}

// readRemoteSidecar 读取远程源同目录指定外挂字幕内容（最多 8MB）
func (s *Server) readRemoteSidecar(ctx context.Context, impl source.Source, item model.Item, name string) ([]byte, error) {
	p := strings.ReplaceAll(item.Path, "\\", "/")
	dir := path.Dir(p)
	listDir := dir
	if listDir == "." || listDir == "" {
		listDir = "/"
	}
	entries, err := listAllEntries(ctx, impl, listDir)
	if err != nil {
		return nil, err
	}
	wantDir := strings.Trim(dir, "/")
	for _, e := range entries {
		if e.IsDir {
			continue
		}
		ep := strings.ReplaceAll(e.Path, "\\", "/")
		if strings.Trim(path.Dir(ep), "/") != wantDir || path.Base(ep) != name {
			continue
		}
		rc, err := impl.Open(ctx, e.Path, 0, 0)
		if err != nil {
			return nil, err
		}
		defer rc.Close()
		return io.ReadAll(io.LimitReader(rc, 8<<20))
	}
	return nil, os.ErrNotExist
}

// listAllEntries 优先用 FileLister 列出全部文件（含字幕），否则回退仅视频列表
func listAllEntries(ctx context.Context, impl source.Source, dir string) ([]source.Entry, error) {
	if fl, ok := impl.(source.FileLister); ok {
		return fl.ListAll(ctx, dir)
	}
	return impl.List(ctx, dir)
}
