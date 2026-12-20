package source

import (
	"context"
	"encoding/json"
	"io"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"testing"
)

// 相对 root 曾导致：List 的 filepath.Rel 计算失败得到空 Path，且 safePath 把 root 再次拼到自身下面
func TestLocalSourceRelativeRoot(t *testing.T) {
	base := t.TempDir()
	media := filepath.Join(base, "media")
	if err := os.MkdirAll(filepath.Join(media, "sub"), 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(media, "a.mkv"), []byte("data"), 0o644); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(media, "sub", "b.mp4"), []byte("data"), 0o644); err != nil {
		t.Fatal(err)
	}
	t.Chdir(base)

	s := NewLocal("./media", testExts())
	entries, err := s.List(context.Background(), "./media")
	if err != nil {
		t.Fatalf("List() error: %v", err)
	}
	if len(entries) != 2 {
		t.Fatalf("entries = %+v, want 2", entries)
	}
	got := map[string]bool{}
	for _, e := range entries {
		got[e.Path] = true
		if e.Path == "" {
			t.Errorf("entry has empty path: %+v", e)
		}
	}
	if !got["a.mkv"] || !got["sub/b.mp4"] {
		t.Errorf("paths = %v, want a.mkv and sub/b.mp4", got)
	}
	p, err := s.Path("a.mkv")
	if err != nil {
		t.Fatalf("Path() error: %v", err)
	}
	if _, err := os.Stat(p); err != nil {
		t.Errorf("resolved path %q does not exist: %v", p, err)
	}
	// 根目录不存在必须返回错误，否则扫描会误判为空库并把全部条目标记为离线
	if _, err := s.List(context.Background(), "./no-such-dir"); err == nil {
		t.Error("List() on nonexistent root should error")
	}
}

func TestWebDAVOpenEscapesPathAndDecodeHrefOnce(t *testing.T) {
	var gotPath, gotRaw, gotQuery string
	s := mockWebDAV(t, func(w http.ResponseWriter, r *http.Request) {
		gotPath = r.URL.Path
		gotRaw = r.URL.EscapedPath()
		gotQuery = r.URL.RawQuery
		w.WriteHeader(http.StatusOK)
		_, _ = w.Write([]byte("ok"))
	})
	rc, err := s.Open(context.Background(), "movies/My Movie 100%.mkv", 0, 0)
	if err != nil {
		t.Fatalf("Open() error: %v", err)
	}
	_, _ = io.ReadAll(rc)
	rc.Close()
	if gotQuery != "" {
		t.Errorf("query = %q, want empty (path must be escaped per segment)", gotQuery)
	}
	if gotPath != "/dav/movies/My Movie 100%.mkv" {
		t.Errorf("server path = %q", gotPath)
	}
	if gotRaw != "/dav/movies/My%20Movie%20100%25.mkv" {
		t.Errorf("escaped path = %q", gotRaw)
	}
	// decodeHref 只应解码一次（url.Parse 已解码）
	if p := decodeHref("/dav/movies/My%20Movie%20100%25.mkv", "http://x/dav"); p != "movies/My Movie 100%.mkv" {
		t.Errorf("decodeHref = %q", p)
	}
}

// Alist API 要求 path 以 "/" 开头；entry 传入无前导斜杠时也必须规范化
func TestAlistPathsLeadingSlash(t *testing.T) {
	var listPaths []string
	var getPath string
	var srv *httptest.Server
	srv = httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		switch r.URL.Path {
		case "/api/fs/list":
			var req map[string]any
			_ = json.NewDecoder(r.Body).Decode(&req)
			p, _ := req["path"].(string)
			listPaths = append(listPaths, p)
			files := []any{}
			if p == "/" {
				files = append(files, map[string]any{"name": "movies", "path": "/movies", "is_dir": true})
			}
			if p == "/" || p == "/movies" {
				files = append(files, map[string]any{"name": "Film.2020.mkv", "is_dir": false, "size": 42, "modified": "2024-01-02T03:04:05Z"})
			}
			_ = json.NewEncoder(w).Encode(map[string]any{"code": 200, "data": map[string]any{"files": files}})
		case "/api/fs/get":
			var req map[string]string
			_ = json.NewDecoder(r.Body).Decode(&req)
			getPath = req["path"]
			_ = json.NewEncoder(w).Encode(map[string]any{
				"code": 200, "data": map[string]any{"raw_url": srv.URL + "/raw"},
			})
		case "/raw":
			_, _ = w.Write([]byte("movie-bytes"))
		default:
			w.WriteHeader(404)
		}
	}))
	defer srv.Close()

	s, err := NewAlistFromConfig(map[string]any{"url": srv.URL, "token": "tok"}, []string{".mkv"})
	if err != nil {
		t.Fatal(err)
	}
	// 传入相对形式（无前导 /）也应正常工作
	entries, err := s.List(context.Background(), "movies")
	if err != nil {
		t.Fatalf("List() error: %v", err)
	}
	if len(entries) != 1 || entries[0].Path != "movies/Film.2020.mkv" {
		t.Fatalf("entries = %+v", entries)
	}
	for _, p := range listPaths {
		if len(p) == 0 || p[0] != '/' {
			t.Errorf("alist list request path %q must start with /", p)
		}
	}
	rc, err := s.Open(context.Background(), "movies/Film.2020.mkv", 0, 0)
	if err != nil {
		t.Fatalf("Open() error: %v", err)
	}
	b, _ := io.ReadAll(rc)
	rc.Close()
	if string(b) != "movie-bytes" {
		t.Errorf("raw bytes = %q", b)
	}
	if getPath != "/movies/Film.2020.mkv" {
		t.Errorf("fs/get path = %q, want /movies/Film.2020.mkv", getPath)
	}

	// 根目录 "/" 时子路径仍在根下
	listPaths = nil
	if _, err := s.List(context.Background(), "/"); err != nil {
		t.Fatalf("List(/) error: %v", err)
	}
	if len(listPaths) == 0 || listPaths[0] != "/" {
		t.Errorf("list paths for root = %v", listPaths)
	}
}
