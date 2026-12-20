package source

import (
	"context"
	"io"
	"os"
	"path/filepath"
	"testing"
)

func setupSourceTree(t *testing.T) (root string) {
	t.Helper()
	root = t.TempDir()
	files := map[string]string{
		"movie.mkv":           "mkv-content",
		"show/S01E01.mp4":     "ep1-content",
		"show/S01E02.mp4":     "ep2-content",
		"readme.txt":          "ignore-me",
		"nested/deep/film.ts": "ts-content",
	}
	for rel, content := range files {
		full := filepath.Join(root, filepath.FromSlash(rel))
		if err := os.MkdirAll(filepath.Dir(full), 0o755); err != nil {
			t.Fatal(err)
		}
		if err := os.WriteFile(full, []byte(content), 0o644); err != nil {
			t.Fatal(err)
		}
	}
	return root
}

func testExts() []string { return []string{".mkv", ".mp4", ".ts"} }

func TestLocalSourceList(t *testing.T) {
	root := setupSourceTree(t)
	s := NewLocal(root, testExts())
	entries, err := s.List(context.Background(), root)
	if err != nil {
		t.Fatalf("List() error: %v", err)
	}
	if len(entries) != 4 {
		t.Fatalf("List() returned %d entries, want 4: %#v", len(entries), entries)
	}
	for _, e := range entries {
		if filepath.Ext(e.Path) == ".txt" {
			t.Errorf("List() included non-video file: %s", e.Path)
		}
		if e.Size <= 0 {
			t.Errorf("entry %s has size %d, want > 0", e.Path, e.Size)
		}
	}
	// 已排序
	for i := 1; i < len(entries); i++ {
		if entries[i-1].Path > entries[i].Path {
			t.Errorf("entries not sorted: %q > %q", entries[i-1].Path, entries[i].Path)
		}
	}
}

func TestLocalSourceStat(t *testing.T) {
	root := setupSourceTree(t)
	s := NewLocal(root, testExts())
	e, err := s.Stat(context.Background(), "show/S01E01.mp4")
	if err != nil {
		t.Fatalf("Stat() error: %v", err)
	}
	if e.Size != int64(len("ep1-content")) {
		t.Errorf("size = %d, want %d", e.Size, len("ep1-content"))
	}
	if e.IsDir {
		t.Error("IsDir = true for a file")
	}
}

func TestLocalSourceOpenRange(t *testing.T) {
	root := setupSourceTree(t)
	s := NewLocal(root, testExts())

	t.Run("full file", func(t *testing.T) {
		r, err := s.Open(context.Background(), "movie.mkv", 0, 0)
		if err != nil {
			t.Fatal(err)
		}
		defer r.Close()
		b, err := io.ReadAll(r)
		if err != nil {
			t.Fatal(err)
		}
		if string(b) != "mkv-content" {
			t.Errorf("content = %q, want mkv-content", b)
		}
	})

	t.Run("offset and length", func(t *testing.T) {
		// "mkv-content": offset=4 起 4 字节是 "cont"
		r, err := s.Open(context.Background(), "movie.mkv", 4, 4)
		if err != nil {
			t.Fatal(err)
		}
		defer r.Close()
		b, err := io.ReadAll(r)
		if err != nil {
			t.Fatal(err)
		}
		if string(b) != "cont" {
			t.Errorf("content = %q, want cont", b)
		}
	})
}

func TestLocalSourcePathTraversalBlocked(t *testing.T) {
	root := setupSourceTree(t)
	s := NewLocal(root, testExts())
	if _, err := s.List(context.Background(), root+"/../outside"); err == nil {
		t.Error("List() should block path escaping root")
	}
	if _, err := s.Open(context.Background(), "../../etc/passwd", 0, 0); err == nil {
		t.Error("Open() should block path escaping root")
	}
	if _, err := s.Stat(context.Background(), ".."); err == nil {
		t.Error("Stat() should block path escaping root")
	}
}

func TestLocalSourceKind(t *testing.T) {
	s := NewLocal(t.TempDir(), nil)
	if s.Kind() != "local" {
		t.Errorf("Kind() = %q, want local", s.Kind())
	}
}
