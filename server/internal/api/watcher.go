package api

import (
	"context"
	"fmt"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"time"

	"github.com/3055909481/VidNest/server/internal/model"
	"github.com/3055909481/VidNest/server/internal/source"
	"github.com/fsnotify/fsnotify"
	"github.com/google/uuid"
)

// watchDebounce 本地源文件事件防抖时长（测试可调小）
var watchDebounce = 3 * time.Second

type activeWatcher struct {
	root   string
	cancel context.CancelFunc
}

// watchManager 为本地源维护 fsnotify 监控（参考 Jellyfin 仅对本地文件系统实时监控，网络共享靠定时）
type watchManager struct {
	s      *Server
	mu     sync.Mutex
	active map[uuid.UUID]*activeWatcher
}

func newWatchManager(s *Server) *watchManager {
	return &watchManager{s: s, active: make(map[uuid.UUID]*activeWatcher)}
}

// reconcile 根据数据库中启用的 local 源增删 watcher（返回 active/started 统计）
func (w *watchManager) reconcile(ctx context.Context) (string, error) {
	var sources []model.MediaSource
	if err := w.s.db.Where("kind = ? AND enabled = ?", "local", true).Find(&sources).Error; err != nil {
		return "", err
	}
	wanted := make(map[uuid.UUID]string, len(sources))
	for _, src := range sources {
		root := source.ConfigString(src.Config, "root")
		if root == "" {
			continue
		}
		if abs, err := filepath.Abs(root); err == nil {
			root = abs
		}
		wanted[src.ID] = filepath.Clean(root)
	}
	// 停止已删除/禁用/根目录变化的 watcher
	w.mu.Lock()
	for id, aw := range w.active {
		newRoot, ok := wanted[id]
		if !ok || newRoot != aw.root {
			aw.cancel()
			delete(w.active, id)
		}
	}
	w.mu.Unlock()

	started := 0
	for id, root := range wanted {
		w.mu.Lock()
		_, exists := w.active[id]
		w.mu.Unlock()
		if exists {
			continue
		}
		aw, err := w.start(ctx, id, root)
		if err != nil {
			w.s.log.Warn("start source watcher failed", "source", id, "root", root, "err", err)
			continue
		}
		w.mu.Lock()
		w.active[id] = aw
		w.mu.Unlock()
		started++
	}
	w.mu.Lock()
	count := len(w.active)
	w.mu.Unlock()
	return fmt.Sprintf("active=%d started=%d", count, started), nil
}

func (w *watchManager) stopAll() {
	w.mu.Lock()
	defer w.mu.Unlock()
	for id, aw := range w.active {
		aw.cancel()
		delete(w.active, id)
	}
}

func (w *watchManager) start(parent context.Context, sourceID uuid.UUID, root string) (*activeWatcher, error) {
	info, err := os.Stat(root)
	if err != nil {
		return nil, fmt.Errorf("stat root: %w", err)
	}
	if !info.IsDir() {
		return nil, fmt.Errorf("root is not a directory: %s", root)
	}
	fw, err := fsnotify.NewWatcher()
	if err != nil {
		return nil, err
	}
	added := 0
	_ = filepath.WalkDir(root, func(p string, d os.DirEntry, werr error) error {
		if werr != nil || !d.IsDir() {
			return nil
		}
		if fw.Add(p) == nil {
			added++
		}
		return nil
	})
	if added == 0 {
		fw.Close()
		return nil, fmt.Errorf("no watchable directories under %s", root)
	}
	ctx, cancel := context.WithCancel(parent)
	go w.loop(ctx, fw, sourceID)
	return &activeWatcher{root: root, cancel: cancel}, nil
}

func (w *watchManager) loop(ctx context.Context, fw *fsnotify.Watcher, sourceID uuid.UUID) {
	defer fw.Close()
	extSet := make(map[string]bool, len(w.s.cfg.Scan.VideoExts))
	for _, e := range w.s.cfg.Scan.VideoExts {
		extSet[strings.ToLower(e)] = true
	}
	var timer *time.Timer
	var timerC <-chan time.Time
	resetTimer := func() {
		if timer == nil {
			timer = time.NewTimer(watchDebounce)
			timerC = timer.C
			return
		}
		if !timer.Stop() {
			select {
			case <-timer.C:
			default:
			}
		}
		timer.Reset(watchDebounce)
	}
	for {
		select {
		case <-ctx.Done():
			if timer != nil {
				timer.Stop()
			}
			return
		case ev, ok := <-fw.Events:
			if !ok {
				return
			}
			if ev.Op&(fsnotify.Create|fsnotify.Write|fsnotify.Rename|fsnotify.Remove) == 0 {
				continue
			}
			if ev.Op&fsnotify.Create != 0 {
				if info, serr := os.Stat(ev.Name); serr == nil && info.IsDir() {
					_ = filepath.WalkDir(ev.Name, func(p string, d os.DirEntry, werr error) error {
						if werr == nil && d.IsDir() {
							_ = fw.Add(p)
						}
						return nil
					})
					resetTimer()
					continue
				}
			}
			if ev.Op&(fsnotify.Remove|fsnotify.Rename) == 0 && !extSet[strings.ToLower(filepath.Ext(ev.Name))] {
				continue
			}
			resetTimer()
		case <-timerC:
			timer = nil
			timerC = nil
			w.scanSource(ctx, sourceID)
		case _, ok := <-fw.Errors:
			if !ok {
				return
			}
		}
	}
}

// scanSource 对指定源执行增量扫描；有新增/更新且启用搜索索引时异步重建索引
func (w *watchManager) scanSource(ctx context.Context, id uuid.UUID) {
	var src model.MediaSource
	if err := w.s.db.First(&src, "id = ?", id).Error; err != nil {
		return
	}
	scanCtx, cancel := context.WithTimeout(ctx, 10*time.Minute)
	defer cancel()
	res, err := w.s.scanner.ScanSource(scanCtx, src)
	if err != nil {
		w.s.log.Warn("watcher scan failed", "source", id, "err", err)
		return
	}
	w.s.log.Info("watcher scan done", "source", id, "added", res.Added, "updated", res.Updated, "skipped", res.Skipped)
	if res.Added+res.Updated > 0 && w.s.indexer.Enabled() {
		go w.s.indexer.Rebuild(context.Background())
	}
}
