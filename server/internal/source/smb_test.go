package source

import (
	"bytes"
	"context"
	"io"
	"testing"
	"time"
)

type fakeSMBFile struct{ *bytes.Reader }

func (f fakeSMBFile) Close() error { return nil }

type fakeSMBEntry struct {
	name  string
	isDir bool
	size  int64
}

func (e fakeSMBEntry) Name() string       { return e.name }
func (e fakeSMBEntry) IsDir() bool        { return e.isDir }
func (e fakeSMBEntry) Size() int64        { return e.size }
func (e fakeSMBEntry) ModTime() time.Time { return time.Unix(1700000000, 0) }

type fakeSMBClient struct {
	closed int
	dirs   map[string][]smbEntry
	files  map[string][]byte
}

func (c *fakeSMBClient) ReadDir(dirname string) ([]smbEntry, error) { return c.dirs[dirname], nil }
func (c *fakeSMBClient) Open(p string) (smbFile, error) {
	return fakeSMBFile{bytes.NewReader(c.files[p])}, nil
}
func (c *fakeSMBClient) Stat(p string) (smbEntry, error) { return fakeSMBEntry{name: p, size: 3}, nil }
func (c *fakeSMBClient) Close() error {
	c.closed++
	return nil
}

// SMB 会话须由调用方 Close 释放；注入的 client 在 Close 后清空避免复用已关闭会话
func TestSMBSourceCloseAndList(t *testing.T) {
	fc := &fakeSMBClient{
		dirs: map[string][]smbEntry{
			"/": {
				fakeSMBEntry{name: "movies", isDir: true},
				fakeSMBEntry{name: "readme.txt", size: 5},
			},
			"/movies": {
				fakeSMBEntry{name: "Film.2020.mkv", size: 100},
			},
		},
		files: map[string][]byte{"/movies/Film.2020.mkv": []byte("abc")},
	}
	s := &SMBSource{VideoExts: extMap([]string{".mkv"}), client: fc}

	entries, err := s.List(context.Background(), "/")
	if err != nil {
		t.Fatalf("List() error: %v", err)
	}
	if len(entries) != 1 || entries[0].Path != "movies/Film.2020.mkv" {
		t.Errorf("entries = %+v", entries)
	}
	rc, err := s.Open(context.Background(), "/movies/Film.2020.mkv", 1, 1)
	if err != nil {
		t.Fatal(err)
	}
	b, _ := io.ReadAll(rc)
	rc.Close()
	if string(b) != "b" {
		t.Errorf("range bytes = %q, want b", b)
	}
	if err := s.Close(); err != nil {
		t.Fatalf("Close() error: %v", err)
	}
	if fc.closed != 1 {
		t.Errorf("client closed %d times, want 1", fc.closed)
	}
	if s.client != nil {
		t.Error("client should be nil after Close")
	}
	// 再次 Close 幂等
	if err := s.Close(); err != nil || fc.closed != 1 {
		t.Errorf("second Close error=%v closed=%d", err, fc.closed)
	}
}
