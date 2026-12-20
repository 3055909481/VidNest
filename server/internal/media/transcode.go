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
	sem        chan struct{}
	mu         sync.Mutex
	tasks      map[string]*TranscodeTask
}

type TranscodeTask struct {
	ID         string `json:"id"`
	ItemID     string `json:"item_id"`
	Status     string `json:"status"` // running | done | failed
	Playlist   string `json:"playlist,omitempty"`
	HLSURL     string `json:"hls_url,omitempty"`
	Error      string `json:"error,omitempty"`
	StartedAt  time.Time `json:"started_at"`
	FinishedAt *time.Time `json:"finished_at,omitempty"`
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
		OutputRoot: outputRoot, BinPath: bin,
		sem: make(chan struct{}, workers),
		tasks: make(map[string]*TranscodeTask),
	}
}

// TranscodeOptions 转码选项
type TranscodeOptions struct {
	AudioIndex int  `json:"audio_index"` // 音频流序数（0-based，路径 0:a:<n>）；<0 用默认
	HDRToSDR   bool `json:"hdr_to_sdr"`  // HDR→SDR tone mapping
	MaxHeight  int  `json:"max_height"`  // 0 = 不限制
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
		"-c:v", "libx264", "-preset", "veryfast", "-crf", "22",
		"-pix_fmt", "yuv420p", "-profile:v", "high", "-level", "4.1",
	}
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

// Start 异步启动 HLS 转码任务；cleanup 在转码结束（成功或失败）后调用，可为 nil
func (t *Transcoder) Start(ctx context.Context, taskID, itemID, sourcePath string, cleanup func(), opts TranscodeOptions) (*TranscodeTask, error) {
	task := &TranscodeTask{ID: taskID, ItemID: itemID, Status: "running", StartedAt: time.Now()}
	t.mu.Lock()
	t.tasks[taskID] = task
	t.mu.Unlock()

	go func() {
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
		args := BuildTranscodeArgs(sourcePath, outDir, opts)
		cmd := exec.CommandContext(ctx, t.BinPath, args...)
		if out, err := cmd.CombinedOutput(); err != nil {
			t.fail(task, fmt.Errorf("ffmpeg: %v: %s", err, string(out)))
			return
		}
		t.mu.Lock()
		task.Status = "done"
		task.Playlist = filepath.Join(outDir, "index.m3u8")
		now := time.Now()
		task.FinishedAt = &now
		t.mu.Unlock()
	}()
	return task, nil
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
