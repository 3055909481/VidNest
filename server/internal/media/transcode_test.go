package media

import (
	"context"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

func TestNewTranscoder(t *testing.T) {
	tr := NewTranscoder(t.TempDir(), 2)
	if tr.OutputRoot == "" {
		t.Error("OutputRoot empty")
	}
	if cap(tr.sem) != 2 {
		t.Errorf("sem cap = %d, want 2", cap(tr.sem))
	}
}

func TestTranscoderTaskLifecycle(t *testing.T) {
	tr := NewTranscoder(t.TempDir(), 1)
	// 用 shell 模拟 ffmpeg 成功（不依赖真实 ffmpeg）
	tr.BinPath = "sh"
	// 直接注入任务状态验证查询逻辑
	tr.mu.Lock()
	tr.tasks["task-1"] = &TranscodeTask{ID: "task-1", ItemID: "item-1", Status: "running", StartedAt: time.Now()}
	tr.mu.Unlock()

	got, ok := tr.GetTask("task-1")
	if !ok || got.Status != "running" {
		t.Fatalf("GetTask = %+v, %v", got, ok)
	}
	// 返回的是副本，修改不影响内部
	got.Status = "mutated"
	got2, _ := tr.GetTask("task-1")
	if got2.Status != "running" {
		t.Error("GetTask should return a copy")
	}

	tr.mu.Lock()
	tr.tasks["task-1"].Status = "done"
	tr.mu.Unlock()
	got3, _ := tr.GetTask("task-1")
	if got3.Status != "done" {
		t.Errorf("status = %q, want done", got3.Status)
	}
}

func TestTranscoderGetMissingTask(t *testing.T) {
	tr := NewTranscoder(t.TempDir(), 1)
	if _, ok := tr.GetTask("nope"); ok {
		t.Error("GetTask should return false for missing task")
	}
}

func TestTranscoderFail(t *testing.T) {
	tr := NewTranscoder(t.TempDir(), 1)
	task := &TranscodeTask{ID: "x", Status: "running", StartedAt: time.Now()}
	tr.fail(task, context.DeadlineExceeded)
	if task.Status != "failed" || task.Error == "" || task.FinishedAt == nil {
		t.Errorf("failed task = %+v", task)
	}
}

func TestBuildTranscodeArgs_Defaults(t *testing.T) {
	args := BuildTranscodeArgs("in.mkv", "/out", TranscodeOptions{AudioIndex: -1})
	joined := strings.Join(args, " ")
	if !strings.Contains(joined, "-map 0:a:0?") {
		t.Errorf("default audio map wrong: %s", joined)
	}
	if strings.Contains(joined, "-vf") {
		t.Errorf("no filter expected by default: %s", joined)
	}
	if !strings.Contains(joined, "-hls_playlist_type vod") {
		t.Errorf("hls args missing: %s", joined)
	}
}

func TestBuildTranscodeArgs_AudioAndHDR(t *testing.T) {
	args := BuildTranscodeArgs("in.mkv", "/out", TranscodeOptions{AudioIndex: 1, HDRToSDR: true, MaxHeight: 1080})
	joined := strings.Join(args, " ")
	if !strings.Contains(joined, "-map 0:a:1?") {
		t.Errorf("audio map = %s", joined)
	}
	if !strings.Contains(joined, "tonemap=tonemap=hable") {
		t.Errorf("HDR tonemap filter missing: %s", joined)
	}
	if !strings.Contains(joined, "scale=-2:'min(1080,ih)'") {
		t.Errorf("scale filter missing: %s", joined)
	}
	if !strings.Contains(joined, "index.m3u8") {
		t.Errorf("playlist path missing: %s", joined)
	}
}

func TestBuildTranscodeArgs_NoHDR(t *testing.T) {
	args := BuildTranscodeArgs("in.mp4", "/out", TranscodeOptions{AudioIndex: 0})
	joined := strings.Join(args, " ")
	if strings.Contains(joined, "tonemap") {
		t.Errorf("tonemap should not be present: %s", joined)
	}
}

func TestTranscoderStart_InvalidSource(t *testing.T) {
	tr := NewTranscoder(t.TempDir(), 1)
	// 用不存在的二进制让转码失败，验证状态变为 failed
	tr.BinPath = filepath.Join(t.TempDir(), "no-such-ffmpeg")
	task, err := tr.Start(context.Background(), "task-2", "item-2", filepath.Join(t.TempDir(), "missing.mkv"), nil, TranscodeOptions{AudioIndex: -1})
	if err != nil {
		t.Fatalf("Start() error: %v", err)
	}
	deadline := time.Now().Add(5 * time.Second)
	for time.Now().Before(deadline) {
		got, _ := tr.GetTask("task-2")
		if got.Status == "failed" {
			if got.Error == "" {
				t.Error("failed task should have error")
			}
			return
		}
		time.Sleep(20 * time.Millisecond)
	}
	t.Errorf("task did not fail in time: %+v", task)
}
