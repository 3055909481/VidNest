package media

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"io"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

func TestSanitizeFileName(t *testing.T) {
	cases := map[string]string{
		"Movie.mkv":               "Movie.mkv",
		`a/b\c:d*e?f"g<h>i|j.mkv`: "c_d_e_f_g_h_i_j.mkv", // / 与 \ 都视为分隔符，取最后一段
		"  ..hidden.  ":           "hidden",
		"":                        "download",
		"中文 名称.mp4":               "中文 名称.mp4",
	}
	for in, want := range cases {
		if got := SanitizeFileName(in); got != want {
			t.Errorf("SanitizeFileName(%q) = %q, want %q", in, got, want)
		}
	}
	long := SanitizeFileName(strings.Repeat("a", 200) + ".mkv")
	if len(long) > 120 || !strings.HasSuffix(long, ".mkv") {
		t.Errorf("long name = %d %q", len(long), long[len(long)-8:])
	}
}

func waitDownload(t *testing.T, m *DownloadManager, id string, timeout time.Duration) *DownloadTask {
	t.Helper()
	deadline := time.Now().Add(timeout)
	for time.Now().Before(deadline) {
		if got, ok := m.Get(id); ok && got.Status != "running" {
			return got
		}
		time.Sleep(10 * time.Millisecond)
	}
	got, _ := m.Get(id)
	t.Fatalf("download %s did not finish: %+v", id, got)
	return nil
}

func TestDownloadManagerSuccessAndDedup(t *testing.T) {
	m := NewDownloadManager(t.TempDir())
	payload := bytes.Repeat([]byte("VIDNEST-DATA-"), 50000)
	task, err := m.Start("item-1", "item-1", "Movie.mkv", int64(len(payload)), func(ctx context.Context) (io.ReadCloser, error) {
		return io.NopCloser(bytes.NewReader(payload)), nil
	})
	if err != nil {
		t.Fatal(err)
	}
	if task.Status != "running" {
		t.Errorf("initial status = %q", task.Status)
	}
	got := waitDownload(t, m, "item-1", 5*time.Second)
	if got.Status != "done" {
		t.Fatalf("task = %+v", got)
	}
	if got.BytesDone != int64(len(payload)) || got.BytesTotal != int64(len(payload)) {
		t.Errorf("bytes = %d/%d, want %d", got.BytesDone, got.BytesTotal, len(payload))
	}
	p, ok := m.Path("item-1")
	if !ok {
		t.Fatal("Path should resolve done download")
	}
	data, err := os.ReadFile(p)
	if err != nil || !bytes.Equal(data, payload) {
		t.Fatalf("downloaded data mismatch: err=%v len=%d", err, len(data))
	}
	if _, err := os.Stat(p + ".part"); !os.IsNotExist(err) {
		t.Error("partial file should be renamed away")
	}
	// 重复下载已完成条目：返回 ErrDownloadExists 与原任务
	if _, err := m.Start("item-1", "item-1", "Movie.mkv", int64(len(payload)), func(ctx context.Context) (io.ReadCloser, error) {
		t.Error("open should not be called for existing download")
		return nil, errors.New("unexpected")
	}); !errors.Is(err, ErrDownloadExists) {
		t.Errorf("duplicate Start err = %v, want ErrDownloadExists", err)
	}
	// 列表包含
	list := m.List()
	if len(list) != 1 || list[0].ID != "item-1" {
		t.Errorf("List = %+v", list)
	}
	// meta.json 已持久化：新 manager 可用
	m2 := NewDownloadManager(m.Dir)
	got2, ok := m2.Get("item-1")
	if !ok || got2.Status != "done" || got2.BytesDone != int64(len(payload)) {
		t.Errorf("recovered task = %+v, %v", got2, ok)
	}
	if _, ok := m2.Path("item-1"); !ok {
		t.Error("recovered Path should resolve")
	}
	// 删除后文件与目录消失
	if err := m2.Delete("item-1"); err != nil {
		t.Fatal(err)
	}
	if _, ok := m2.Get("item-1"); ok {
		t.Error("task should be deleted")
	}
	if _, err := os.Stat(p); !os.IsNotExist(err) {
		t.Error("download file should be removed")
	}
}

func TestDownloadManagerFailures(t *testing.T) {
	m := NewDownloadManager(t.TempDir())
	// 打开失败
	if _, err := m.Start("bad-open", "bad-open", "x.mkv", 100, func(ctx context.Context) (io.ReadCloser, error) {
		return nil, errors.New("source unavailable")
	}); err != nil {
		t.Fatal(err)
	}
	got := waitDownload(t, m, "bad-open", 3*time.Second)
	if got.Status != "failed" || !strings.Contains(got.Error, "source unavailable") {
		t.Errorf("open failure task = %+v", got)
	}
	// 读取中途失败
	if _, err := m.Start("bad-read", "bad-read", "y.mkv", 100, func(ctx context.Context) (io.ReadCloser, error) {
		return io.NopCloser(&failingReader{}), nil
	}); err != nil {
		t.Fatal(err)
	}
	got = waitDownload(t, m, "bad-read", 3*time.Second)
	if got.Status != "failed" || got.Error == "" {
		t.Errorf("read failure task = %+v", got)
	}
	if _, ok := m.Path("bad-read"); ok {
		t.Error("failed download should not resolve Path")
	}
	// 失败后不留 .part 文件
	if entries, err := os.ReadDir(m.taskDir("bad-read")); err == nil {
		for _, e := range entries {
			if strings.HasSuffix(e.Name(), ".part") {
				t.Errorf("partial file left after failure: %s", e.Name())
			}
		}
	}
}

type failingReader struct{ n int }

func (f *failingReader) Read(p []byte) (int, error) {
	if f.n > 0 {
		return 0, errors.New("read boom")
	}
	f.n++
	copy(p, "partial")
	return 7, nil
}

// ctxReader 读取时遵循 context 取消（模拟真实源读取）
type ctxReader struct {
	ctx  context.Context
	sent bool
}

func (r *ctxReader) Read(p []byte) (int, error) {
	if !r.sent {
		r.sent = true
		copy(p, "chunk-1")
		return 7, nil
	}
	<-r.ctx.Done()
	return 0, r.ctx.Err()
}

func (r *ctxReader) Close() error { return nil }

// 取消：读取阻塞时 Delete 取消任务并清理
func TestDownloadManagerCancel(t *testing.T) {
	m := NewDownloadManager(t.TempDir())
	if _, err := m.Start("slow", "slow", "slow.mkv", 1000, func(ctx context.Context) (io.ReadCloser, error) {
		return &ctxReader{ctx: ctx}, nil
	}); err != nil {
		t.Fatal(err)
	}
	// 等待第一块进度更新
	deadline := time.Now().Add(2 * time.Second)
	for time.Now().Before(deadline) {
		if t1, ok := m.Get("slow"); ok && t1.BytesDone == 7 {
			break
		}
		time.Sleep(10 * time.Millisecond)
	}
	if t1, _ := m.Get("slow"); t1.BytesDone != 7 {
		t.Fatalf("progress not updated: %+v", t1)
	}
	if err := m.Delete("slow"); err != nil {
		t.Fatal(err)
	}
	if _, ok := m.Get("slow"); ok {
		t.Error("task should be gone after Delete")
	}
	if _, err := os.Stat(m.taskDir("slow")); !os.IsNotExist(err) {
		t.Errorf("task dir should be removed, err=%v", err)
	}
}

// 重启恢复：meta.json 中 running 的任务应标记为 failed/interrupted
func TestDownloadManagerInterruptedRecovery(t *testing.T) {
	dir := t.TempDir()
	taskDir := filepath.Join(dir, "old-task")
	if err := os.MkdirAll(taskDir, 0o755); err != nil {
		t.Fatal(err)
	}
	meta := map[string]any{"id": "old-task", "item_id": "old-task", "file_name": "a.mkv", "status": "running"}
	b, _ := json.Marshal(meta)
	if err := os.WriteFile(filepath.Join(taskDir, "meta.json"), b, 0o644); err != nil {
		t.Fatal(err)
	}
	m := NewDownloadManager(dir)
	got, ok := m.Get("old-task")
	if !ok || got.Status != "failed" || !strings.Contains(got.Error, "interrupted") {
		t.Errorf("recovered running task = %+v, %v", got, ok)
	}
	list := m.List()
	if len(list) != 1 || list[0].ID != "old-task" {
		t.Errorf("List from disk = %+v", list)
	}
}
