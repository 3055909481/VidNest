package source

import (
	"context"
	"net/http"
	"net/http/httptest"
	"net/url"
	"testing"
)

func TestIsPublicHTTPURL(t *testing.T) {
	cases := []struct {
		raw  string
		want bool
	}{
		{"https://cdn.example.com/video.mkv", true},
		{"http://1.2.3.4/a.mp4", true},
		{"http://127.0.0.1:8080/a", false},
		{"http://localhost/a", false},
		{"http://192.168.1.10/a", false},
		{"http://10.0.0.5/a", false},
		{"http://169.254.1.1/a", false},
		{"http://[::1]/a", false},
		{"https://user:pass@cdn.example.com/a", false},
		{"ftp://cdn.example.com/a", false},
		{"http://nas.local/a", false},
	}
	for _, c := range cases {
		u, err := url.Parse(c.raw)
		if err != nil {
			t.Fatalf("parse %s: %v", c.raw, err)
		}
		if got := IsPublicHTTPURL(u); got != c.want {
			t.Errorf("IsPublicHTTPURL(%s) = %v, want %v", c.raw, got, c.want)
		}
	}
}

func TestResolveRedirect_LocalNotRedirectable(t *testing.T) {
	final := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.Header.Get("Range") != "bytes=0-0" {
			t.Errorf("preflight should send Range bytes=0-0, got %q", r.Header.Get("Range"))
		}
		w.WriteHeader(200)
		_, _ = w.Write([]byte("ok"))
	}))
	defer final.Close()
	entry := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		http.Redirect(w, r, final.URL+"/file.mkv", http.StatusFound)
	}))
	defer entry.Close()

	got, redirectable, err := ResolveRedirect(context.Background(), nil, entry.URL+"/raw")
	if err != nil {
		t.Fatalf("ResolveRedirect error: %v", err)
	}
	if got != final.URL+"/file.mkv" {
		t.Errorf("final = %q", got)
	}
	// 最终地址是 127.0.0.1，客户端不可直连 → 必须回退代理
	if redirectable {
		t.Error("loopback final url must not be redirectable")
	}
}

func TestResolveRedirect_TooManyHops(t *testing.T) {
	var srv *httptest.Server
	srv = httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		http.Redirect(w, r, srv.URL+"/next", http.StatusFound)
	}))
	defer srv.Close()
	if _, _, err := ResolveRedirect(context.Background(), nil, srv.URL); err == nil {
		t.Error("redirect loop should error")
	}
}

func TestAlistRedirectModeAndRawURL(t *testing.T) {
	// proxy 模式不提供直链
	s, err := NewAlistFromConfig(map[string]any{"url": "http://example.com", "token": "t"}, []string{".mkv"})
	if err != nil {
		t.Fatal(err)
	}
	if s.RedirectMode() != "proxy" {
		t.Errorf("default mode = %q, want proxy", s.RedirectMode())
	}
	if _, err := s.RawURL(context.Background(), "movies/a.mkv"); err == nil {
		t.Error("proxy mode RawURL should error")
	}
	// auto 模式返回直链
	s2, _ := NewAlistFromConfig(map[string]any{"url": "http://example.com", "token": "t", "mode": "auto"}, []string{".mkv"})
	if s2.RedirectMode() != "auto" {
		t.Errorf("mode = %q", s2.RedirectMode())
	}
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path != "/api/fs/get" {
			w.WriteHeader(404)
			return
		}
		w.Header().Set("Content-Type", "application/json")
		_, _ = w.Write([]byte(`{"code":200,"data":{"raw_url":"https://cdn.example.com/v.mkv"}}`))
	}))
	defer srv.Close()
	s3, _ := NewAlistFromConfig(map[string]any{"url": srv.URL, "token": "t", "mode": "redirect"}, []string{".mkv"})
	raw, err := s3.RawURL(context.Background(), "movies/a.mkv")
	if err != nil || raw != "https://cdn.example.com/v.mkv" {
		t.Errorf("RawURL = %q, %v", raw, err)
	}
}
