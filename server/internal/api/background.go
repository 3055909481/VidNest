package api

import (
	"context"
)

// StartBackground 启动后台维护与调度：
//   - 启动时清理遗留转码目录（进程重启后已无运行中的 ffmpeg）
//   - 注册并启动定时任务：scan-all / clean-transcode / purge-tokens / watch-reconcile
//   - 启动时立即对账本地源 fsnotify 监控
func (s *Server) StartBackground(ctx context.Context) {
	if n := s.transcoder.CleanupStaleDirs(0); n > 0 {
		s.log.Info("cleaned stale transcode dirs on startup", "count", n)
	}
	s.watchers = newWatchManager(s)
	s.registerJobs()
	s.scheduler.Start(ctx)
	if s.cfg.Scan.Watch {
		if summary, err := s.jobReconcileWatchers(ctx); err != nil {
			s.log.Warn("initial watcher reconcile failed", "err", err)
		} else if summary != "" {
			s.log.Info("watchers reconciled", "summary", summary)
		}
	}
}

// Close 释放后台资源（源桥监听、缓存连接等）
func (s *Server) Close() {
	if s.watchers != nil {
		s.watchers.stopAll()
	}
	if s.bridge != nil {
		s.bridge.Close()
	}
	if s.cache != nil {
		_ = s.cache.Close()
	}
}
