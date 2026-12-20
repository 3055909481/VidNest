package source

import (
	"context"
	"encoding/json"
	"io"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
)

func TestAlistListWithToken(t *testing.T) {
	var authSeen string
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		authSeen = r.Header.Get("Authorization")
		var req map[string]any
		json.NewDecoder(r.Body).Decode(&req)
		if r.URL.Path == "/api/fs/list" {
			p, _ := req["path"].(string)
			if p == "/" {
				json.NewEncoder(w).Encode(map[string]any{
					"code": 200, "data": map[string]any{"files": []any{
						map[string]any{"name": "movies", "path": "/movies", "is_dir": true},
					}},
				})
				return
			}
			if p == "/movies" {
				json.NewEncoder(w).Encode(map[string]any{
					"code": 200, "data": map[string]any{"files": []any{
						map[string]any{"name": "Film.2020.mkv", "path": "/movies/Film.2020.mkv", "is_dir": false, "size": 999, "modified": "2024-01-02T03:04:05Z"},
						map[string]any{"name": "skip.txt", "path": "/movies/skip.txt", "is_dir": false, "size": 10},
					}},
				})
				return
			}
		}
		w.WriteHeader(404)
	}))
	defer srv.Close()

	s, err := NewAlistFromConfig(map[string]any{"url": srv.URL, "token": "mytoken"}, []string{".mkv"})
	if err != nil {
		t.Fatal(err)
	}
	entries, err := s.List(context.Background(), "/")
	if err != nil {
		t.Fatalf("List() error: %v", err)
	}
	if len(entries) != 1 || entries[0].Path != "movies/Film.2020.mkv" {
		t.Errorf("entries = %+v", entries)
	}
	if entries[0].Size != 999 {
		t.Errorf("size = %d", entries[0].Size)
	}
	if authSeen != "mytoken" {
		t.Errorf("Authorization = %q, want mytoken", authSeen)
	}
}

func TestAlistLoginAndRefresh(t *testing.T) {
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path == "/api/auth/login" {
			json.NewEncoder(w).Encode(map[string]any{
				"code": 200, "data": map[string]any{"token": "logged-in-token"},
			})
			return
		}
		if r.URL.Path == "/api/fs/list" {
			if r.Header.Get("Authorization") != "logged-in-token" {
				t.Errorf("auth header = %q", r.Header.Get("Authorization"))
			}
			json.NewEncoder(w).Encode(map[string]any{"code": 200, "data": map[string]any{"files": []any{}}})
			return
		}
		w.WriteHeader(404)
	}))
	defer srv.Close()

	s, err := NewAlistFromConfig(map[string]any{
		"url": srv.URL, "username": "admin", "password": "secret",
	}, []string{".mkv"})
	if err != nil {
		t.Fatal(err)
	}
	if _, err := s.List(context.Background(), "/"); err != nil {
		t.Fatalf("List() error: %v", err)
	}
	if s.token != "logged-in-token" {
		t.Errorf("token = %q", s.token)
	}
}

func TestAlistOpenRawURL(t *testing.T) {
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		switch r.URL.Path {
		case "/api/fs/get":
			json.NewEncoder(w).Encode(map[string]any{
				"code": 200, "data": map[string]any{"raw_url": "http://" + r.Host + "/raw/file"},
			})
		case "/raw/file":
			if got := r.Header.Get("Range"); got != "bytes=100-199" {
				t.Errorf("Range = %q", got)
			}
			w.WriteHeader(http.StatusPartialContent)
			w.Write([]byte("0123456789"))
		default:
			w.WriteHeader(404)
		}
	}))
	defer srv.Close()

	s, _ := NewAlistFromConfig(map[string]any{"url": srv.URL, "token": "t"}, []string{".mkv"})
	r, err := s.Open(context.Background(), "/movies/film.mkv", 100, 100)
	if err != nil {
		t.Fatalf("Open() error: %v", err)
	}
	defer r.Close()
	b, _ := io.ReadAll(r)
	if string(b) != "0123456789" {
		t.Errorf("body = %q", b)
	}
}

func TestAlistErrors(t *testing.T) {
	if _, err := NewAlistFromConfig(map[string]any{}, nil); err == nil {
		t.Error("should error when url missing")
	}
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		json.NewEncoder(w).Encode(map[string]any{"code": 401, "msg": "unauthorized"})
	}))
	defer srv.Close()
	s, _ := NewAlistFromConfig(map[string]any{"url": srv.URL, "token": "bad"}, []string{".mkv"})
	if _, err := s.List(context.Background(), "/"); err == nil || !strings.Contains(err.Error(), "401") {
		t.Errorf("List() error = %v, want mention 401", err)
	}
}

func TestSourceFactory(t *testing.T) {
	cases := []struct {
		kind string
		cfg  map[string]any
		want string
	}{
		{"local", map[string]any{"root": "/media"}, "local"},
		{"webdav", map[string]any{"url": "http://x/dav"}, "webdav"},
		{"alist", map[string]any{"url": "http://x"}, "alist"},
	}
	for _, tt := range cases {
		s, err := New(tt.kind, tt.cfg, []string{".mkv"})
		if err != nil {
			t.Fatalf("New(%s) error: %v", tt.kind, err)
		}
		if s.Kind() != tt.want {
			t.Errorf("New(%s).Kind() = %s", tt.kind, s.Kind())
		}
	}
	if _, err := New("unknown", nil, nil); err == nil {
		t.Error("unknown kind should error")
	}
	if _, err := New("local", map[string]any{}, nil); err == nil {
		t.Error("local without root should error")
	}
}
