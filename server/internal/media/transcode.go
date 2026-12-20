package media

import (
	"context"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"sync"
	"time"
)

// Transcoder HLS 转码器
type Transcoder struct {
	OutputRoot string
	BinPath    string
	Timeout    time.Duration // 单任务超时，<=0 时默认 2 小时
	sem        chan struct{}
	mu         sync.Mutex
	tasks      map[string]*TranscodeTask
}

type TranscodeTask struct {
	ID         string     `json:"id"`
	ItemID     string     `json:"item_id"`
	Status     string     `json:"status"` // running | done | failed | stopped
	Encoder    string     `json:"encoder,omitempty"`
	Playlist   string     `json:"playlist,omitempty"`
	HLSURL     string     `json:"hls_url,omitempty"`
	Error      string     `json:"error,omitempty"`
	StartedAt  time.Time  `json:"started_at"`
	FinishedAt *time.Time `json:"finished_at,omitempty"`
	// LastAccess 最近一次播放访问时间（清理任务据此判断是否空闲）
	LastAccess time.Time `json:"-"`
	cancel     context.CancelFunc
	stopped    bool
}

func NewTranscoder(outputRoot string, workers int) *Transcoder {
	if workers < 1 {
		workers = 2
	}
	bin, err := exec.LookPath("ffmpeg")
	if err != nil {
		bin = "ffmpeg"
	}
	return &Transcoder{
		OutputRoot: outputRoot, BinPath: bin, Timeout: 2 * time.Hour,
		sem:   make(chan struct{}, workers),
		tasks: make(map[string]*TranscodeTask),
	}
}

// TranscodeOptions 转码选项
type TranscodeOptions struct {
	AudioIndex   int    `json:"audio_index"`   // 音频流序数（0-based，路径 0:a:<n>）；<0 用默认
	HDRToSDR     bool   `json:"hdr_to_sdr"`    // HDR→SDR tone mapping
	MaxHeight    int    `json:"max_height"`    // 0 = 不限制
	VideoEncoder string `json:"video_encoder"` // 空 = 自动（硬解优先，否则 libx264）
}

// encoderArgs 返回视频编码参数（纯函数）
func encoderArgs(encoder string) []string {
	switch encoder {
	case "h264_nvenc":
		return []string{"-c:v", "h264_nvenc", "-preset", "p4", "-cq", "23"}
	case "h264_qsv":
		return []string{"-c:v", "h264_qsv", "-global_quality", "23"}
	case "h264_videotoolbox":
		return []string{"-c:v", "h264_videotoolbox", "-b:v", "6M"}
	default:
		return []string{"-c:v", "libx264", "-preset", "veryfast", "-crf", "22"}
	}
}

// BuildTranscodeArgs 构造 ffmpeg HLS 转码参数（纯函数，便于测试）
func BuildTranscodeArgs(sourcePath, outDir string, opts TranscodeOptions) []string {
	audioMap := "0:a:0?"
	if opts.AudioIndex >= 0 {
		audioMap = fmt.Sprintf("0:a:%d?", opts.AudioIndex)
	}
	args := []string{
		"-y", "-i", sourcePath,
		"-map", "0:v:0", "-map", audioMap,
	}
	args = append(args, encoderArgs(opts.VideoEncoder)...)
	args = append(args, "-pix_fmt", "yuv420p", "-profile:v", "high", "-level", "4.1")
	// 视频滤镜：HDR→SDR tone mapping（zscale+tonemap）与缩放
	filters := []string{}
	if opts.HDRToSDR {
		filters = append(filters, "zscale=t=linear:npl=100,format=gbrpf32le,zscale=p=bt709,tonemap=tonemap=hable:desat=0,zscale=t=bt709:m=bt709:r=tv,format=yuv420p")
	}
	if opts.MaxHeight > 0 {
		filters = append(filters, fmt.Sprintf("scale=-2:'min(%d,ih)'", opts.MaxHeight))
	}
	if len(filters) > 0 {
		args = append(args, "-vf", strings.Join(filters, ","))
	}
	args = append(args,
		"-c:a", "aac", "-b:a", "192k",
		"-hls_time", "6", "-hls_playlist_type", "vod",
		"-hls_segment_filename", filepath.Join(outDir, "seg_%05d.ts"),
		"-f", "hls", filepath.Join(outDir, "index.m3u8"),
	)
	return args
}

// Start 异步启动 HLS 转码任务；cleanup 在转码结束（成功或失败/停止）后调用，可为 nil
func (t *Transcoder) Start(ctx context.Context, taskID, itemID, sourcePath string, cleanup func(), opts TranscodeOptions) (*TranscodeTask, error) {
	if opts.VideoEncoder == "" {
		opts.VideoEncoder = DefaultEncoder().Name
	}
	startCtx, startCancel := context.WithCancel(ctx)
	now := time.Now()
	task := &TranscodeTask{
		ID: taskID, ItemID: itemID, Status: "running", StartedAt: now,
		Encoder: opts.VideoEncoder, LastAccess: now, cancel: startCancel,
	}
	t.mu.Lock()
	t.tasks[taskID] = task
	t.mu.Unlock()

	go func() {
		defer startCancel()
		if cleanup != nil {
			defer cleanup()
		}
		t.sem <- struct{}{}
		defer func() { <-t.sem }()

		outDir := filepath.Join(t.OutputRoot, taskID)
		if err := os.MkdirAll(outDir, 0o755); err != nil {
			t.fail(task, err)
			return
		}
		timeout := t.Timeout
		if timeout <= 0 {
			timeout = 2 * time.Hour
		}
		runCtx, cancel := context.WithTimeout(startCtx, timeout)
		defer cancel()

		err := t.encode(runCtx, sourcePath, outDir, opts)
		if err != nil && runCtx.Err() == nil && isHardwareEncoder(opts.VideoEncoder) {
			// 硬件编码器在列表中存在但设备不可用（驱动/占用/不支持）时回退软编
			fb := opts
			fb.VideoEncoder = softwareEncoder
			t.mu.Lock()
			task.Encoder = softwareEncoder
			t.mu.Unlock()
			err = t.encode(runCtx, sourcePath, outDir, fb)
		}
		if err != nil {
			t.mu.Lock()
			stopped := task.stopped
			t.mu.Unlock()
			if stopped {
				t.markStopped(task, outDir)
				return
			}
			t.fail(task, err)
			return
		}
		t.mu.Lock()
		task.Status = "done"
		task.Playlist = filepath.Join(outDir, "index.m3u8")
		finished := time.Now()
		task.FinishedAt = &finished
		task.LastAccess = finished
		t.mu.Unlock()
	}()
	return task, nil
}

// markStopped 标记用户主动停止并立即清理分片目录
func (t *Transcoder) markStopped(task *TranscodeTask, outDir string) {
	t.mu.Lock()
	task.Status = "stopped"
	task.Error = "stopped"
	finished := time.Now()
	task.FinishedAt = &finished
	t.mu.Unlock()
	_ = os.RemoveAll(outDir)
}

// Touch 更新任务最近访问时间（播放 m3u8/分片时调用）
func (t *Transcoder) Touch(taskID string) {
	t.mu.Lock()
	if task, ok := t.tasks[taskID]; ok {
		task.LastAccess = time.Now()
	}
	t.mu.Unlock()
}

// Stop 停止任务并删除其转码目录：运行中取消 ffmpeg；已完成则直接删除目录
func (t *Transcoder) Stop(taskID string) bool {
	t.mu.Lock()
	task, ok := t.tasks[taskID]
	if !ok {
		t.mu.Unlock()
		return false
	}
	task.stopped = true
	if task.Status == "running" && task.cancel != nil {
		cancel := task.cancel
		t.mu.Unlock()
		cancel()
		return true
	}
	task.Status = "stopped"
	t.mu.Unlock()
	_ = os.RemoveAll(filepath.Join(t.OutputRoot, taskID))
	return false
}

// CleanupStaleDirs 清理非运行中且超过 maxAge 未访问的转码目录；
// maxAge<=0 时清理全部非运行任务目录（进程启动时使用）。
// 返回删除的目录数。
func (t *Transcoder) CleanupStaleDirs(maxAge time.Duration) int {
	entries, err := os.ReadDir(t.OutputRoot)
	if err != nil {
		return 0
	}
	now := time.Now()
	removed := 0
	for _, e := range entries {
		if !e.IsDir() {
			continue
		}
		name := e.Name()
		t.mu.Lock()
		task, known := t.tasks[name]
		running := known && task != nil && task.Status == "running"
		var last time.Time
		if known && task != nil {
			last = task.LastAccess
			if last.IsZero() {
				last = task.StartedAt
			}
		}
		t.mu.Unlock()
		if running {
			continue
		}
		if maxAge > 0 {
			if known {
				if now.Sub(last) < maxAge {
					continue
				}
			} else if info, err := e.Info(); err == nil && now.Sub(info.ModTime()) < maxAge {
				continue
			}
		}
		if err := os.RemoveAll(filepath.Join(t.OutputRoot, name)); err == nil {
			removed++
			t.mu.Lock()
			delete(t.tasks, name)
			t.mu.Unlock()
		}
	}
	return removed
}

// encode 执行一次 ffmpeg 转码
func (t *Transcoder) encode(ctx context.Context, sourcePath, outDir string, opts TranscodeOptions) error {
	args := BuildTranscodeArgs(sourcePath, outDir, opts)
	cmd := exec.CommandContext(ctx, t.BinPath, args...)
	if out, err := cmd.CombinedOutput(); err != nil {
		if ctx.Err() != nil {
			return fmt.Errorf("ffmpeg timeout/canceled: %v", ctx.Err())
		}
		return fmt.Errorf("ffmpeg: %v: %s", err, string(out))
	}
	return nil
}

// isHardwareEncoder 是否为需要回退保护的硬件编码器
func isHardwareEncoder(name string) bool {
	for _, e := range hwEncoderPriority {
		if e.Name == name {
			return true
		}
	}
	return false
}

func (t *Transcoder) fail(task *TranscodeTask, err error) {
	t.mu.Lock()
	task.Status = "failed"
	task.Error = err.Error()
	now := time.Now()
	task.FinishedAt = &now
	t.mu.Unlock()
}

// GetTask 查询任务状态
func (t *Transcoder) GetTask(id string) (*TranscodeTask, bool) {
	t.mu.Lock()
	defer t.mu.Unlock()
	task, ok := t.tasks[id]
	if !ok {
		return nil, false
	}
	copy := *task
	return &copy, true
}
