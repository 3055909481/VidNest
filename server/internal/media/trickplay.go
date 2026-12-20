package media

import (
	"context"
	"encoding/json"
	"fmt"
	"image"
	_ "image/jpeg"
	"os"
	"os/exec"
	"path/filepath"
	"sort"
	"strings"
	"sync"
	"time"
)

// TrickplayOptions 拖动预览缩略图（雪碧图）生成参数
type TrickplayOptions struct {
	Interval int `json:"interval"` // 每隔多少秒取一帧（默认 10）
	Width    int `json:"width"`    // 单帧缩略图宽度像素（默认 160，高度按比例）
	Cols     int `json:"cols"`     // 每张雪碧图列数（默认 5）
	Rows     int `json:"rows"`     // 每张雪碧图行数（默认 5）
}

func (o TrickplayOptions) normalized() TrickplayOptions {
	if o.Interval <= 0 {
		o.Interval = 10
	}
	if o.Interval > 120 {
		o.Interval = 120
	}
	if o.Width <= 0 {
		o.Width = 160
	}
	if o.Width < 80 {
		o.Width = 80
	}
	if o.Width > 640 {
		o.Width = 640
	}
	if o.Cols <= 0 {
		o.Cols = 5
	}
	if o.Rows <= 0 {
		o.Rows = 5
	}
	if o.Cols*o.Rows > 100 {
		o.Cols, o.Rows = 5, 5
	}
	return o
}

// BuildTrickplayArgs 构造 ffmpeg 生成雪碧图的参数（纯函数便于测试）：
// 按 fps=1/interval 抽帧，缩放到 width 宽，拼成 cols x rows 的 tile，输出 tile_001.jpg、tile_002.jpg …
func BuildTrickplayArgs(input, outDir string, opts TrickplayOptions) []string {
	o := opts.normalized()
	vf := fmt.Sprintf("fps=1/%d,scale=%d:-2,tile=%dx%d", o.Interval, o.Width, o.Cols, o.Rows)
	return []string{
		"-y", "-hide_banner", "-loglevel", "error",
		"-i", input,
		"-an",
		"-vf", vf,
		"-q:v", "4",
		"-start_number", "1",
		filepath.Join(outDir, "tile_%03d.jpg"),
	}
}

// TrickplayMeta 雪碧图元数据：客户端据此按时间定位到第几张图与图内第几个格子
type TrickplayMeta struct {
	Interval    int       `json:"interval"`   // 相邻缩略图时间间隔（秒）
	Width       int       `json:"width"`      // 单帧缩略图宽
	Height      int       `json:"height"`     // 单帧缩略图高
	Cols        int       `json:"cols"`       // 列数
	Rows        int       `json:"rows"`       // 行数
	TileCount   int       `json:"tile_count"` // 雪碧图张数
	Files       []string  `json:"files"`      // 按顺序排列的雪碧图文件名
	GeneratedAt time.Time `json:"generated_at"`
}

// CellsPerTile 每张雪碧图包含的缩略图数量
func (m TrickplayMeta) CellsPerTile() int {
	if m.Cols <= 0 || m.Rows <= 0 {
		return 0
	}
	return m.Cols * m.Rows
}

// GenerateTrickplay 调用 ffmpeg 生成雪碧图并返回元数据（输出目录会先清理旧 tile_*.jpg）
func GenerateTrickplay(ctx context.Context, binPath, input, outDir string, opts TrickplayOptions) (TrickplayMeta, error) {
	o := opts.normalized()
	if binPath == "" {
		if p, err := exec.LookPath("ffmpeg"); err == nil {
			binPath = p
		} else {
			binPath = "ffmpeg"
		}
	}
	if err := os.MkdirAll(outDir, 0o755); err != nil {
		return TrickplayMeta{}, err
	}
	// 清理旧输出，避免重新生成时残留过期雪碧图
	if old, err := filepath.Glob(filepath.Join(outDir, "tile_*.jpg")); err == nil {
		for _, f := range old {
			_ = os.Remove(f)
		}
	}
	cmd := exec.CommandContext(ctx, binPath, BuildTrickplayArgs(input, outDir, o)...)
	if out, err := cmd.CombinedOutput(); err != nil {
		return TrickplayMeta{}, fmt.Errorf("ffmpeg trickplay: %v: %s", err, strings.TrimSpace(string(out)))
	}
	matches, err := filepath.Glob(filepath.Join(outDir, "tile_*.jpg"))
	if err != nil {
		return TrickplayMeta{}, err
	}
	if len(matches) == 0 {
		return TrickplayMeta{}, fmt.Errorf("ffmpeg trickplay: no tiles generated")
	}
	sort.Strings(matches)
	files := make([]string, 0, len(matches))
	for _, m := range matches {
		files = append(files, filepath.Base(m))
	}
	meta := TrickplayMeta{
		Interval: o.Interval, Width: o.Width, Cols: o.Cols, Rows: o.Rows,
		TileCount: len(files), Files: files, GeneratedAt: time.Now(),
	}
	// 从第一张雪碧图解码实际尺寸，推算单帧缩略图宽高
	if f, err := os.Open(matches[0]); err == nil {
		cfg, _, derr := image.DecodeConfig(f)
		f.Close()
		if derr == nil && cfg.Width > 0 && cfg.Height > 0 {
			meta.Width = cfg.Width / o.Cols
			meta.Height = cfg.Height / o.Rows
		}
	}
	return meta, nil
}

// TrickplayTask 单个条目的雪碧图生成任务
type TrickplayTask struct {
	ItemID     string         `json:"item_id"`
	Status     string         `json:"status"` // running | done | failed
	Error      string         `json:"error,omitempty"`
	Meta       *TrickplayMeta `json:"meta,omitempty"`
	StartedAt  time.Time      `json:"started_at"`
	FinishedAt *time.Time     `json:"finished_at,omitempty"`
}

// trickplayGenerate 可在测试中替换
var trickplayGenerate = GenerateTrickplay

// TrickplayManager 管理各条目的雪碧图生成（同一时刻单并发，减少 ffmpeg 压力）
type TrickplayManager struct {
	OutputRoot string
	BinPath    string
	mu         sync.Mutex
	tasks      map[string]*TrickplayTask
	sem        chan struct{}
}

func NewTrickplayManager(outputRoot string) *TrickplayManager {
	if strings.TrimSpace(outputRoot) == "" {
		outputRoot = "./data/trickplay"
	}
	bin, err := exec.LookPath("ffmpeg")
	if err != nil {
		bin = "ffmpeg"
	}
	return &TrickplayManager{
		OutputRoot: outputRoot, BinPath: bin,
		tasks: make(map[string]*TrickplayTask),
		sem:   make(chan struct{}, 1),
	}
}

// Dir 返回条目的雪碧图目录
func (m *TrickplayManager) Dir(itemID string) string {
	return filepath.Join(m.OutputRoot, itemID)
}

func (m *TrickplayManager) copyTask(t *TrickplayTask) *TrickplayTask {
	cp := *t
	if t.Meta != nil {
		meta := *t.Meta
		meta.Files = append([]string(nil), t.Meta.Files...)
		cp.Meta = &meta
	}
	if t.FinishedAt != nil {
		ft := *t.FinishedAt
		cp.FinishedAt = &ft
	}
	return &cp
}

// Start 异步生成雪碧图；同一 item 正在生成时返回现有任务；已完成的需强制重生成时先 Delete 磁盘
func (m *TrickplayManager) Start(itemID, inputPath string, opts TrickplayOptions, cleanup func()) (*TrickplayTask, error) {
	m.mu.Lock()
	if existing, ok := m.tasks[itemID]; ok {
		if existing.Status == "running" {
			cp := m.copyTask(existing)
			m.mu.Unlock()
			if cleanup != nil {
				cleanup()
			}
			return cp, nil
		}
	}
	now := time.Now()
	task := &TrickplayTask{ItemID: itemID, Status: "running", StartedAt: now}
	m.tasks[itemID] = task
	m.mu.Unlock()

	outDir := m.Dir(itemID)
	go func() {
		if cleanup != nil {
			defer cleanup()
		}
		m.sem <- struct{}{}
		defer func() { <-m.sem }()

		ctx, cancel := context.WithTimeout(context.Background(), 30*time.Minute)
		defer cancel()
		meta, err := trickplayGenerate(ctx, m.BinPath, inputPath, outDir, opts)
		m.mu.Lock()
		defer m.mu.Unlock()
		finished := time.Now()
		task.FinishedAt = &finished
		if err != nil {
			task.Status = "failed"
			task.Error = err.Error()
			return
		}
		// 写入 trickplay.json，重启后可恢复元数据
		if data, jerr := json.MarshalIndent(meta, "", "  "); jerr == nil {
			_ = os.WriteFile(filepath.Join(outDir, "trickplay.json"), data, 0o644)
		}
		task.Meta = &meta
		task.Status = "done"
	}()
	return m.copyTask(task), nil
}

// Get 查询任务（内存优先；无任务时尝试从磁盘 trickplay.json 恢复）
func (m *TrickplayManager) Get(itemID string) (*TrickplayTask, bool) {
	m.mu.Lock()
	if t, ok := m.tasks[itemID]; ok {
		cp := m.copyTask(t)
		m.mu.Unlock()
		return cp, true
	}
	m.mu.Unlock()
	meta, err := m.LoadMeta(itemID)
	if err != nil {
		return nil, false
	}
	return &TrickplayTask{ItemID: itemID, Status: "done", Meta: meta}, true
}

// LoadMeta 从磁盘读取已生成的元数据
func (m *TrickplayManager) LoadMeta(itemID string) (*TrickplayMeta, error) {
	data, err := os.ReadFile(filepath.Join(m.Dir(itemID), "trickplay.json"))
	if err != nil {
		return nil, err
	}
	var meta TrickplayMeta
	if err := json.Unmarshal(data, &meta); err != nil {
		return nil, err
	}
	if meta.TileCount <= 0 || len(meta.Files) == 0 {
		return nil, fmt.Errorf("invalid trickplay meta")
	}
	return &meta, nil
}

// Delete 删除条目的雪碧图与任务记录
func (m *TrickplayManager) Delete(itemID string) error {
	m.mu.Lock()
	delete(m.tasks, itemID)
	m.mu.Unlock()
	return os.RemoveAll(m.Dir(itemID))
}
