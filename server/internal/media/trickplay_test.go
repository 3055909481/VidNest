package media

import (
	"context"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

func TestBuildTrickplayArgs(t *testing.T) {
	args := BuildTrickplayArgs("in.mkv", "/out", TrickplayOptions{})
	joined := strings.Join(args, " ")
	for _, want := range []string{
		"fps=1/10,scale=160:-2,tile=5x5",
		"-start_number 1",
		filepath.Join("/out", "tile_%03d.jpg"),
		"-an",
	} {
		if !strings.Contains(joined, want) {
			t.Errorf("args missing %q: %s", want, joined)
		}
	}
	// 自定义参数与越界收敛
	args = BuildTrickplayArgs("in.mp4", "dir", TrickplayOptions{Interval: 999, Width: 9999, Cols: 20, Rows: 20})
	joined = strings.Join(args, " ")
	if !strings.Contains(joined, "fps=1/120,scale=640:-2,tile=5x5") {
		t.Errorf("normalized args wrong: %s", joined)
	}
	opts := TrickplayOptions{Interval: 1, Width: 10, Cols: 1, Rows: 2}.normalized()
	if opts.Interval != 1 || opts.Width != 80 || opts.Cols != 1 || opts.Rows != 2 {
		t.Errorf("normalized = %+v", opts)
	}
}

func TestTrickplayMetaCells(t *testing.T) {
	m := TrickplayMeta{Cols: 5, Rows: 4}
	if m.CellsPerTile() != 20 {
		t.Errorf("cells = %d", m.CellsPerTile())
	}
	if (TrickplayMeta{}).CellsPerTile() != 0 {
		t.Error("zero meta should have 0 cells")
	}
}

// 真实 ffmpeg（不存在则跳过）：生成雪碧图并验证元数据
func TestGenerateTrickplayRealFFmpeg(t *testing.T) {
	ff, err := exec.LookPath("ffmpeg")
	if err != nil {
		t.Skip("ffmpeg not found")
	}
	dir := t.TempDir()
	input := filepath.Join(dir, "in.mp4")
	cmd := exec.Command(ff, "-y", "-hide_banner", "-loglevel", "error",
		"-f", "lavfi", "-i", "testsrc=duration=12:size=64x48:rate=1",
		"-c:v", "libx264", "-preset", "ultrafast", "-pix_fmt", "yuv420p", input)
	if out, err := cmd.CombinedOutput(); err != nil {
		t.Skipf("ffmpeg generate failed: %v: %s", err, out)
	}
	outDir := filepath.Join(dir, "tp")
	meta, err := GenerateTrickplay(context.Background(), ff, input, outDir,
		TrickplayOptions{Interval: 2, Width: 80, Cols: 2, Rows: 2})
	if err != nil {
		t.Fatalf("GenerateTrickplay: %v", err)
	}
	if meta.TileCount < 1 || len(meta.Files) != meta.TileCount {
		t.Fatalf("meta = %+v", meta)
	}
	if meta.Interval != 2 || meta.Cols != 2 || meta.Rows != 2 || meta.Width != 80 || meta.Height <= 0 {
		t.Errorf("unexpected meta dims: %+v", meta)
	}
	for _, f := range meta.Files {
		if _, err := os.Stat(filepath.Join(outDir, f)); err != nil {
			t.Errorf("tile %s missing: %v", f, err)
		}
	}
	// 重新生成会清理旧 tile，不残留
	if err := os.WriteFile(filepath.Join(outDir, "tile_999.jpg"), []byte("stale"), 0o644); err != nil {
		t.Fatal(err)
	}
	if _, err := GenerateTrickplay(context.Background(), ff, input, outDir,
		TrickplayOptions{Interval: 2, Width: 80, Cols: 2, Rows: 2}); err != nil {
		t.Fatal(err)
	}
	if _, err := os.Stat(filepath.Join(outDir, "tile_999.jpg")); !os.IsNotExist(err) {
		t.Error("stale tile should be removed on regeneration")
	}
}

func TestTrickplayManagerLifecycle(t *testing.T) {
	old := trickplayGenerate
	t.Cleanup(func() { trickplayGenerate = old })
	cleaned := false
	trickplayGenerate = func(ctx context.Context, bin, input, outDir string, opts TrickplayOptions) (TrickplayMeta, error) {
		if err := os.MkdirAll(outDir, 0o755); err != nil {
			return TrickplayMeta{}, err
		}
		// 写一个最小 JPEG 头（解码失败时 Generate 用 opts 值兜底，不影响本测试）
		if err := os.WriteFile(filepath.Join(outDir, "tile_001.jpg"), []byte("fake-jpeg"), 0o644); err != nil {
			return TrickplayMeta{}, err
		}
		return TrickplayMeta{
			Interval: 10, Width: 160, Height: 90, Cols: 5, Rows: 5,
			TileCount: 1, Files: []string{"tile_001.jpg"}, GeneratedAt: time.Now(),
		}, nil
	}

	root := t.TempDir()
	m := NewTrickplayManager(root)
	task, err := m.Start("item-1", "/fake/input.mkv", TrickplayOptions{}, func() { cleaned = true })
	if err != nil {
		t.Fatal(err)
	}
	if task.Status != "running" && task.Status != "done" {
		t.Errorf("initial status = %q", task.Status)
	}
	// 等待完成
	deadline := time.Now().Add(3 * time.Second)
	var got *TrickplayTask
	for time.Now().Before(deadline) {
		if t2, ok := m.Get("item-1"); ok && t2.Status == "done" {
			got = t2
			break
		}
		time.Sleep(10 * time.Millisecond)
	}
	if got == nil {
		t.Fatal("trickplay task did not finish")
	}
	if got.Meta == nil || got.Meta.TileCount != 1 || got.Meta.Width != 160 {
		t.Errorf("task meta = %+v", got.Meta)
	}
	if !cleaned {
		t.Error("cleanup callback should be called")
	}
	// trickplay.json 已落盘：新 manager 也能读取
	m2 := NewTrickplayManager(root)
	got2, ok := m2.Get("item-1")
	if !ok || got2.Status != "done" || got2.Meta == nil || got2.Meta.TileCount != 1 {
		t.Errorf("recovered from disk = %+v, %v", got2, ok)
	}
	// 删除后目录与记录移除
	if err := m2.Delete("item-1"); err != nil {
		t.Fatal(err)
	}
	if _, ok := m2.Get("item-1"); ok {
		t.Error("task should be gone after Delete")
	}
}

func TestTrickplayManagerFailure(t *testing.T) {
	old := trickplayGenerate
	t.Cleanup(func() { trickplayGenerate = old })
	trickplayGenerate = func(ctx context.Context, bin, input, outDir string, opts TrickplayOptions) (TrickplayMeta, error) {
		return TrickplayMeta{}, os.ErrInvalid
	}
	m := NewTrickplayManager(t.TempDir())
	if _, err := m.Start("item-bad", "/fake", TrickplayOptions{}, nil); err != nil {
		t.Fatal(err)
	}
	deadline := time.Now().Add(2 * time.Second)
	for time.Now().Before(deadline) {
		if got, ok := m.Get("item-bad"); ok && got.Status == "failed" {
			if got.Error == "" {
				t.Error("failed task should have error message")
			}
			return
		}
		time.Sleep(10 * time.Millisecond)
	}
	t.Fatal("task did not fail in time")
}
