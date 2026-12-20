package api

import (
	"context"
	"fmt"
	"time"

	"github.com/3055909481/VidNest/server/internal/model"
)

// registerJobs 注册全部后台任务（StartBackground 调用）
func (s *Server) registerJobs() {
	scanInterval := time.Duration(s.cfg.Scan.IntervalMinutes) * time.Minute
	if scanInterval < 0 {
		scanInterval = 0
	}
	s.scheduler.Register("scan-all", scanInterval, s.jobScanAll)
	s.scheduler.Register("clean-transcode", time.Hour, s.jobCleanTranscode)
	s.scheduler.Register("purge-tokens", 6*time.Hour, s.jobPurgeTokens)
	if s.cfg.Scan.Watch {
		s.scheduler.Register("watch-reconcile", 30*time.Second, s.jobReconcileWatchers)
	}
}

// jobScanAll 定时扫描所有启用的媒体源（单个源失败不影响其他源）
func (s *Server) jobScanAll(ctx context.Context) (string, error) {
	var sources []model.MediaSource
	if err := s.db.Where("enabled = ?", true).Order("created_at asc").Find(&sources).Error; err != nil {
		return "", err
	}
	scanned, failed := 0, 0
	for _, src := range sources {
		select {
		case <-ctx.Done():
			return fmt.Sprintf("scanned=%d failed=%d canceled", scanned, failed), ctx.Err()
		default:
		}
		cctx, cancel := context.WithTimeout(ctx, 10*time.Minute)
		_, err := s.scanner.ScanSource(cctx, src)
		cancel()
		if err != nil {
			failed++
			s.log.Warn("scheduled scan failed", "source", src.ID, "err", err)
			continue
		}
		scanned++
	}
	if scanned > 0 && s.indexer.Enabled() {
		if _, err := s.indexer.Rebuild(ctx); err != nil {
			s.log.Warn("index rebuild after scan failed", "err", err)
		}
	}
	return fmt.Sprintf("scanned=%d failed=%d", scanned, failed), nil
}

func (s *Server) jobCleanTranscode(ctx context.Context) (string, error) {
	dirs := s.transcoder.CleanupStaleDirs(24 * time.Hour)
	thumbs := s.cleanupThumbnails(7 * 24 * time.Hour)
	trick := cleanupStaleTree(s.trickplayDir, 30*24*time.Hour)
	subs := cleanupStaleTree(s.subtitleCacheDir(), 30*24*time.Hour)
	return fmt.Sprintf("transcode_dirs=%d thumbnails=%d trickplay=%d subtitles=%d", dirs, thumbs, trick, subs), nil
}

func (s *Server) jobPurgeTokens(ctx context.Context) (string, error) {
	ra, rt := s.PurgeExpiredTokens()
	return fmt.Sprintf("revoked_access=%d refresh=%d", ra, rt), nil
}

func (s *Server) jobReconcileWatchers(ctx context.Context) (string, error) {
	if s.watchers == nil {
		return "watchers not initialized", nil
	}
	return s.watchers.reconcile(ctx)
}

// notifySourcesChanged 源 CRUD 后触发 watcher 对账（未启动 scheduler 时为空操作）
func (s *Server) notifySourcesChanged() {
	if s.scheduler == nil || !s.scheduler.Has("watch-reconcile") {
		return
	}
	s.scheduler.Trigger(context.Background(), "watch-reconcile")
}
