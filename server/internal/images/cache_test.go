package images

import (
	"context"
	"net/http"
	"net/http/httptest"
	"net/url"
	"os"
	"path/filepath"
	"strings"
	"sync/atomic"
	"testing"
)

func TestNameForAndValidName(t *testing.T) {
	n := NameFor("https://image.tmdb.org/t/p/w500/abc.jpg")
	if len(n) != 44 || !strings.HasSuffix(n, ".jpg") || !ValidName(n) {
		t.Errorf("NameFor = %q", n)
	}
	if got := NameFor("https://image.tmdb.org/t/p/w500/abc.png"); !strings.HasSuffix(got, ".png") {
		t.Errorf("png ext = %q", got)
	}
	if got := NameFor("https://image.tmdb.org/t/p/w500/abc"); !strings.HasSuffix(got, ".jpg") {
		t.Errorf("default ext = %q", got)
	}
	for _, bad := range []string{"../secret.jpg", "abc.jpg", strings.Repeat("a", 40) + ".gif", strings.Repeat("a", 39) + ".jpg"} {
		if ValidName(bad) {
			t.Errorf("ValidName(%q) should be false", bad)
		}
	}
}

func TestCacheFetchAndCacheHit(t *testing.T) {
	var hits atomic.Int32
	payload := []byte("JPEGDATA-1234567890")
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		hits.Add(1)
		if strings.HasSuffix(r.URL.Path, ".png") {
			w.Header().Set("Content-Type", "image/png")
		} else {
			w.Header().Set("Content-Type", "image/jpeg")
		}
		_, _ = w.Write(payload)
	}))
	defer srv.Close()
	u, _ := url.Parse(srv.URL)

	dir := t.TempDir()
	c := &Cache{Dir: dir, AllowedHosts: map[string]bool{u.Hostname(): true}, HTTP: srv.Client()}
	imgURL := srv.URL + "/p/poster.jpg"
	name, err := c.Fetch(context.Background(), imgURL)
	if err != nil {
		t.Fatal(err)
	}
	if !ValidName(name) {
		t.Errorf("name = %q", name)
	}
	p, err := c.Path(name)
	if err != nil {
		t.Fatal(err)
	}
	data, err := os.ReadFile(p)
	if err != nil || string(data) != string(payload) {
		t.Fatalf("cached data = %q, %v", data, err)
	}
	// 第二次命中磁盘缓存，不再请求
	name2, err := c.Fetch(context.Background(), imgURL)
	if err != nil || name2 != name {
		t.Fatalf("second fetch = %q, %v", name2, err)
	}
	if hits.Load() != 1 {
		t.Errorf("server hits = %d, want 1", hits.Load())
	}
	// 另一路径生成不同文件名
	name3, err := c.Fetch(context.Background(), srv.URL+"/p/poster.png")
	if err != nil || name3 == name || !strings.HasSuffix(name3, ".png") {
		t.Errorf("png fetch = %q, %v", name3, err)
	}
}

func TestCacheFetchRejections(t *testing.T) {
	var hits atomic.Int32
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		hits.Add(1)
		switch r.URL.Path {
		case "/html":
			w.Header().Set("Content-Type", "text/html")
			_, _ = w.Write([]byte("<html>"))
		case "/big":
			w.Header().Set("Content-Type", "image/jpeg")
			_, _ = w.Write(make([]byte, maxImageBytes+10))
		case "/empty":
			w.Header().Set("Content-Type", "image/jpeg")
		case "/500":
			w.WriteHeader(500)
		default:
			_, _ = w.Write([]byte("x"))
		}
	}))
	defer srv.Close()
	u, _ := url.Parse(srv.URL)
	c := &Cache{Dir: t.TempDir(), AllowedHosts: map[string]bool{u.Hostname(): true}, HTTP: srv.Client()}

	// 非白名单域名
	if _, err := c.Fetch(context.Background(), "https://evil.example.com/a.jpg"); err == nil {
		t.Error("disallowed host should fail")
	}
	// 非 http(s) / 带凭据 / 空
	for _, bad := range []string{"", "ftp://x/a.jpg", "https://user:pass@" + u.Host + "/a.jpg"} {
		if _, err := c.Fetch(context.Background(), bad); err == nil {
			t.Errorf("Fetch(%q) should fail", bad)
		}
	}
	if hits.Load() != 0 {
		t.Errorf("rejected requests should not hit server, hits=%d", hits.Load())
	}
	// 非图片类型
	if _, err := c.Fetch(context.Background(), srv.URL+"/html"); err == nil || !strings.Contains(err.Error(), "not an image") {
		t.Errorf("html err = %v", err)
	}
	// 超限
	if _, err := c.Fetch(context.Background(), srv.URL+"/big"); err == nil || !strings.Contains(err.Error(), "too large") {
		t.Errorf("big err = %v", err)
	}
	// 空响应
	if _, err := c.Fetch(context.Background(), srv.URL+"/empty"); err == nil {
		t.Error("empty body should fail")
	}
	// 状态码
	if _, err := c.Fetch(context.Background(), srv.URL+"/500"); err == nil || !strings.Contains(err.Error(), "500") {
		t.Errorf("500 err = %v", err)
	}
	// 失败后不留缓存文件
	entries, _ := os.ReadDir(c.Dir)
	for _, e := range entries {
		if strings.HasSuffix(e.Name(), ".jpg") {
			t.Errorf("failed fetch left file %s", e.Name())
		}
	}
}

func TestCachePathTraversal(t *testing.T) {
	c := New(t.TempDir())
	if _, err := c.Path("../etc/passwd"); err == nil {
		t.Error("traversal path should fail")
	}
	if _, err := c.Path(""); err == nil {
		t.Error("empty name should fail")
	}
	ok := strings.Repeat("a", 40) + ".jpg"
	if _, err := c.Path(ok); err != nil {
		t.Errorf("valid path rejected: %v", err)
	}
	if c.Dir == "" || filepath.Base(c.Dir) == "" {
		t.Error("New should set default dir")
	}
}
