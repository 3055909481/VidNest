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
		if got, ok := tr.GetTask(id); ok && (got.Status == "done" || got.Status == "failed") {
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
