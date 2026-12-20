package media

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"os"
	"path"
	"path/filepath"
	"sort"
	"strings"
	"sync"
	"time"
)

var (
	ErrDownloadExists = errors.New("download already exists")
	ErrDownloadNotRun = errors.New("download not running")
)

// DownloadTask 离线下载任务
type DownloadTask struct {
	ID         string     `json:"id"`
	ItemID     string     `json:"item_id"`
	FileName   string     `json:"file_name"`
	Status     string     `json:"status"` // running | done | failed | canceled
	BytesTotal int64      `json:"bytes_total"`
	BytesDone  int64      `json:"bytes_done"`
	Error      string     `json:"error,omitempty"`
	StartedAt  time.Time  `json:"started_at"`
	FinishedAt *time.Time `json:"finished_at,omitempty"`
	filePath   string
	cancel     context.CancelFunc
	partPath   string
	done       chan struct{}
}

// DownloadManager 管理离线下载（流式复制源文件到本地磁盘，支持进度/取消/删除）
type DownloadManager struct {
	Dir   string
	mu    sync.Mutex
	tasks map[string]*DownloadTask
	sem   chan struct{}
}

func NewDownloadManager(dir string) *DownloadManager {
	if strings.TrimSpace(dir) == "" {
		dir = "./data/downloads"
	}
	return &DownloadManager{
		Dir:   dir,
		tasks: make(map[string]*DownloadTask),
		sem:   make(chan struct{}, 2),
	}
}

// SanitizeFileName 清理文件名中的非法字符（Windows 兼容），限制长度
func SanitizeFileName(name string) string {
	// 同时按 / 与 \ 分隔（跨平台一致）
	name = strings.ReplaceAll(strings.TrimSpace(name), "\\", "/")
	name = path.Base(name)
	repl := func(r rune) rune {
		switch r {
		case '<', '>', ':', '"', '/', '\\', '|', '?', '*':
			return '_'
		}
		if r < 32 {
			return '_'
		}
		return r
	}
	name = strings.Map(repl, name)
	name = strings.Trim(name, ". ")
	if name == "" {
		name = "download"
	}
	if len(name) > 120 {
		ext := filepath.Ext(name)
		base := name[:120-len(ext)]
		name = base + ext
	}
	return name
}

func (m *DownloadManager) copyTask(t *DownloadTask) *DownloadTask {
	cp := *t
	if t.FinishedAt != nil {
		ft := *t.FinishedAt
		cp.FinishedAt = &ft
	}
	cp.cancel = nil
	return &cp
}

// taskDir 单个任务的目录（同时存放 meta.json）
func (m *DownloadManager) taskDir(id string) string {
	return filepath.Join(m.Dir, id)
}

// Start 启动离线下载：taskID 一般用 itemID（方便 /api/stream/:id/download 直链）；
// 已存在（运行中或已完成）时返回 ErrDownloadExists。
func (m *DownloadManager) Start(id, itemID, fileName string, total int64, open func(context.Context) (io.ReadCloser, error)) (*DownloadTask, error) {
	if id == "" || open == nil {
		return nil, fmt.Errorf("invalid download request")
	}
	fileName = SanitizeFileName(fileName)
	dir := m.taskDir(id)
	finalPath := filepath.Join(dir, fileName)

	m.mu.Lock()
	if t, ok := m.tasks[id]; ok {
		if t.Status == "running" {
			cp := m.copyTask(t)
			m.mu.Unlock()
			return cp, ErrDownloadExists
		}
		if t.Status == "done" {
			if _, err := os.Stat(finalPath); err == nil {
				cp := m.copyTask(t)
				m.mu.Unlock()
				return cp, ErrDownloadExists
			}
		}
	}
	if err := os.MkdirAll(dir, 0o755); err != nil {
		m.mu.Unlock()
		return nil, err
	}
	ctx, cancel := context.WithCancel(context.Background())
	partPath := finalPath + ".part"
	task := &DownloadTask{
		ID: id, ItemID: itemID, FileName: fileName, Status: "running",
		BytesTotal: total, StartedAt: time.Now(), filePath: finalPath, partPath: partPath,
		cancel: cancel, done: make(chan struct{}),
	}
	m.tasks[id] = task
	m.persist(task) // 立即落 meta，重启后可识别中断任务
	cp := m.copyTask(task)
	m.mu.Unlock()

	go func() {
		defer cancel()
		defer close(task.done)
		m.sem <- struct{}{}
		defer func() { <-m.sem }()

		finish := func(status, errMsg string) {
			m.mu.Lock()
			_, alive := m.tasks[id]
			if alive {
				task.Status = status
				task.Error = errMsg
				now := time.Now()
				task.FinishedAt = &now
			}
			m.mu.Unlock()
			if alive {
				m.persist(task)
			}
		}

		rc, err := open(ctx)
		if err != nil {
			_ = os.Remove(partPath)
			if ctx.Err() != nil {
				finish("canceled", "")
			} else {
				finish("failed", err.Error())
			}
			return
		}
		defer rc.Close()

		f, err := os.Create(partPath)
		if err != nil {
			finish("failed", err.Error())
			return
		}
		buf := make([]byte, 256*1024)
		var written int64
		for {
			if ctx.Err() != nil {
				f.Close()
				_ = os.Remove(partPath)
				finish("canceled", "")
				return
			}
			n, rerr := rc.Read(buf)
			if n > 0 {
				if _, werr := f.Write(buf[:n]); werr != nil {
					f.Close()
					_ = os.Remove(partPath)
					finish("failed", werr.Error())
					return
				}
				written += int64(n)
				m.mu.Lock()
				task.BytesDone = written
				m.mu.Unlock()
			}
			if rerr != nil {
				if errors.Is(rerr, io.EOF) {
					break
				}
				f.Close()
				_ = os.Remove(partPath)
				if ctx.Err() != nil {
					finish("canceled", "")
				} else {
					finish("failed", rerr.Error())
				}
				return
			}
		}
		if err := f.Close(); err != nil {
			_ = os.Remove(partPath)
			finish("failed", err.Error())
			return
		}
		if ctx.Err() != nil {
			_ = os.Remove(partPath)
			finish("canceled", "")
			return
		}
		if err := os.Rename(partPath, finalPath); err != nil {
			_ = os.Remove(partPath)
			finish("failed", err.Error())
			return
		}
		m.mu.Lock()
		task.BytesDone = written
		if task.BytesTotal <= 0 {
			task.BytesTotal = written
		}
		m.mu.Unlock()
		finish("done", "")
	}()
	return cp, nil
}

// persist 持久化任务元数据（重启后可恢复列表与文件定位）
func (m *DownloadManager) persist(t *DownloadTask) {
	cp := m.copyTask(t)
	data, err := json.MarshalIndent(cp, "", "  ")
	if err != nil {
		return
	}
	_ = os.WriteFile(filepath.Join(m.taskDir(t.ID), "meta.json"), data, 0o644)
}

// Get 查询任务（内存优先；缺失时从磁盘 meta.json 恢复，重启前中断的运行中任务标记 failed）
func (m *DownloadManager) Get(id string) (*DownloadTask, bool) {
	m.mu.Lock()
	if t, ok := m.tasks[id]; ok {
		cp := m.copyTask(t)
		m.mu.Unlock()
		return cp, true
	}
	m.mu.Unlock()
	dir := m.taskDir(id)
	data, err := os.ReadFile(filepath.Join(dir, "meta.json"))
	if err != nil {
		return nil, false
	}
	var t DownloadTask
	if err := json.Unmarshal(data, &t); err != nil {
		return nil, false
	}
	t.filePath = filepath.Join(dir, t.FileName)
	if t.Status == "running" {
		// 进程重启后运行中的任务已中断
		t.Status = "failed"
		t.Error = "interrupted by restart"
	}
	cp := t
	return &cp, true
}

// Path 返回已完成下载的文件路径
func (m *DownloadManager) Path(id string) (string, bool) {
	t, ok := m.Get(id)
	if !ok || t.Status != "done" || t.filePath == "" {
		return "", false
	}
	if _, err := os.Stat(t.filePath); err != nil {
		return "", false
	}
	return t.filePath, true
}

// List 列出全部任务（按开始时间倒序）
func (m *DownloadManager) List() []DownloadTask {
	seen := map[string]bool{}
	out := make([]DownloadTask, 0)
	m.mu.Lock()
	for id, t := range m.tasks {
		seen[id] = true
		out = append(out, *m.copyTask(t))
	}
	m.mu.Unlock()
	if entries, err := os.ReadDir(m.Dir); err == nil {
		for _, e := range entries {
			if !e.IsDir() || seen[e.Name()] {
				continue
			}
			if t, ok := m.Get(e.Name()); ok {
				out = append(out, *t)
			}
		}
	}
	sort.Slice(out, func(i, j int) bool { return out[i].StartedAt.After(out[j].StartedAt) })
	return out
}

// Delete 取消并删除任务文件（取消后短暂等待复制 goroutine 退出，避免 Windows 文件占用）
func (m *DownloadManager) Delete(id string) error {
	m.mu.Lock()
	var done chan struct{}
	if t, ok := m.tasks[id]; ok {
		if t.cancel != nil {
			t.cancel()
		}
		done = t.done
		delete(m.tasks, id)
	}
	m.mu.Unlock()
	if done != nil {
		select {
		case <-done:
		case <-time.After(2 * time.Second):
		}
	}
	return os.RemoveAll(m.taskDir(id))
}
