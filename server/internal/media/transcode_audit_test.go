package media

import (
	"context"
	"fmt"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

// 测试二进制充当伪 ffmpeg：
//   - VIDNEST_TEST_FAKE_FFMPEG=sleep  永久阻塞（验证转码超时）
//   - VIDNEST_TEST_FAKE_FFMPEG=hwfail 参数含 h264_nvenc 时失败，其余成功（验证硬件编码器回退软编）
func init() {
	mode := os.Getenv("VIDNEST_TEST_FAKE_FFMPEG")
	if mode == "" {
		return
	}
	switch mode {
	case "sleep":
		time.Sleep(30 * time.Second)
		os.Exit(0)
	case "hwfail":
		if strings.Contains(strings.Join(os.Args, " "), "h264_nvenc") {
			fmt.Fprintln(os.Stderr, "nvenc device unavailable")
			os.Exit(1)
		}
		os.Exit(0)
	default:
		os.Exit(2)
	}
}

func makeInput(t *testing.T) string {
	t.Helper()
	p := filepath.Join(t.TempDir(), "in.mkv")
	if err := os.WriteFile(p, []byte("fake"), 0o644); err != nil {
		t.Fatal(err)
	}
	return p
}

func waitTask(t *testing.T, tr *Transcoder, id string, timeout time.Duration) *TranscodeTask {
	t.Helper()
	deadline := time.Now().Add(timeout)
	for time.Now().Before(deadline) {
		if got, ok := tr.GetTask(id); ok && (got.Status == "done" || got.Status == "failed" || got.Status == "stopped") {
			return got
		}
		time.Sleep(20 * time.Millisecond)
	}
	got, _ := tr.GetTask(id)
	t.Fatalf("task %s did not finish in %v: %+v", id, timeout, got)
	return nil
}

func TestTranscodeTimeout(t *testing.T) {
	t.Setenv("VIDNEST_TEST_FAKE_FFMPEG", "sleep")
	tr := NewTranscoder(t.TempDir(), 1)
	tr.BinPath = os.Args[0]
	tr.Timeout = 250 * time.Millisecond
	start := time.Now()
	if _, err := tr.Start(context.Background(), "task-to", "item-to", makeInput(t), nil, TranscodeOptions{AudioIndex: -1, VideoEncoder: "libx264"}); err != nil {
		t.Fatal(err)
	}
	task := waitTask(t, tr, "task-to", 5*time.Second)
	if time.Since(start) > 4*time.Second {
		t.Errorf("timeout not enforced, took %v", time.Since(start))
	}
	if task.Status != "failed" || !strings.Contains(task.Error, "timeout") {
		t.Errorf("task = %+v, want failed with timeout error", task)
	}
}

func TestTranscodeHardwareFallbackToSoftware(t *testing.T) {
	t.Setenv("VIDNEST_TEST_FAKE_FFMPEG", "hwfail")
	tr := NewTranscoder(t.TempDir(), 1)
	tr.BinPath = os.Args[0]
	if _, err := tr.Start(context.Background(), "task-fb", "item-fb", makeInput(t), nil, TranscodeOptions{AudioIndex: -1, VideoEncoder: "h264_nvenc"}); err != nil {
		t.Fatal(err)
	}
	task := waitTask(t, tr, "task-fb", 5*time.Second)
	if task.Status != "done" {
		t.Fatalf("task = %+v, want done via libx264 fallback", task)
	}
	if task.Encoder != softwareEncoder {
		t.Errorf("encoder = %q, want %q", task.Encoder, softwareEncoder)
	}
}

// 按方案新增：转码目录清理（启动清理 all / 运行中保留 / Stop 删除目录）
func TestTranscodeCleanupAndStop(t *testing.T) {
	root := t.TempDir()
	t.Setenv("VIDNEST_TEST_FAKE_FFMPEG", "sleep")
	tr := NewTranscoder(root, 2)
	tr.BinPath = os.Args[0]

	// 准备两个遗留目录（无对应任务）
	oldDir := filepath.Join(root, "stale-dir")
	newDir := filepath.Join(root, "recent-dir")
	_ = os.MkdirAll(oldDir, 0o755)
	_ = os.MkdirAll(newDir, 0o755)
	oldTime := time.Now().Add(-48 * time.Hour)
	_ = os.Chtimes(oldDir, oldTime, oldTime)

	// maxAge=24h：旧目录删除，新目录保留
	if n := tr.CleanupStaleDirs(24 * time.Hour); n != 1 {
		t.Errorf("CleanupStaleDirs(24h) removed %d, want 1", n)
	}
	if _, err := os.Stat(oldDir); !os.IsNotExist(err) {
		t.Error("old dir should be removed")
	}
	if _, err := os.Stat(newDir); err != nil {
		t.Error("recent dir should be kept")
	}
	// maxAge=0：全部非运行目录清理
	if n := tr.CleanupStaleDirs(0); n != 1 {
		t.Errorf("CleanupStaleDirs(0) removed %d, want 1", n)
	}

	// 运行中的任务目录不能被清理；Stop 取消任务并清理目录
	tr.Timeout = 30 * time.Second
	if _, err := tr.Start(context.Background(), "task-stop", "item-stop", makeInput(t), nil, TranscodeOptions{AudioIndex: -1, VideoEncoder: "libx264"}); err != nil {
		t.Fatal(err)
	}
	runDir := filepath.Join(root, "task-stop")
	deadline := time.Now().Add(2 * time.Second)
	for {
		if _, err := os.Stat(runDir); err == nil {
			break
		}
		if time.Now().After(deadline) {
			t.Fatal("running task dir not created")
		}
		time.Sleep(20 * time.Millisecond)
	}
	if n := tr.CleanupStaleDirs(0); n != 0 {
		t.Errorf("CleanupStaleDirs removed %d while task running, want 0", n)
	}
	if stopped := tr.Stop("task-stop"); !stopped {
		t.Error("Stop() should return true for running task")
	}
	got := waitTask(t, tr, "task-stop", 5*time.Second)
	if got.Status != "stopped" {
		t.Errorf("stopped task status = %q, want stopped", got.Status)
	}
	if _, err := os.Stat(runDir); !os.IsNotExist(err) {
		t.Error("stopped task dir should be removed")
	}
}
