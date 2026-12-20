package api

import (
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"testing"

	"github.com/3055909481/VidNest/server/internal/model"
	"github.com/google/uuid"
)

func setupStreamItem(t *testing.T, content string) (*http.Handler, string) {
	t.Helper()
	h, db := setupTestServer(t)
	root := t.TempDir()
	os.WriteFile(filepath.Join(root, "video.mp4"), []byte(content), 0o644)
	src := model.MediaSource{ID: uuid.New(), Kind: "local", Name: "s", Config: model.JSONMap{"root": root}, Enabled: true}
	db.Create(&src)
	item := model.Item{ID: uuid.New(), SourceID: src.ID, Kind: "movie", Path: "video.mp4", Title: "Video", Available: true, Metadata: model.JSONMap{}}
	db.Create(&item)
	return h, item.ID.String()
}

func TestStreamDirect_Full(t *testing.T) {
	h, id := setupStreamItem(t, "0123456789")
	req := httptest.NewRequest(http.MethodGet, "/api/stream/"+id+"/direct", nil)
	w := httptest.NewRecorder()
	(*h).ServeHTTP(w, req)
	if w.Code != http.StatusOK {
		t.Fatalf("status = %d, want 200: %s", w.Code, w.Body.String())
	}
	if w.Body.String() != "0123456789" {
		t.Errorf("body = %q", w.Body.String())
	}
	if w.Header().Get("Accept-Ranges") != "bytes" {
		t.Error("Accept-Ranges missing")
	}
	if w.Header().Get("Content-Type") != "video/mp4" {
		t.Errorf("Content-Type = %q", w.Header().Get("Content-Type"))
	}
	if w.Header().Get("Cache-Control") != "no-store" {
		t.Error("no-store cache header missing")
	}
}

func TestStreamDirect_Range(t *testing.T) {
	h, id := setupStreamItem(t, "0123456789")
	req := httptest.NewRequest(http.MethodGet, "/api/stream/"+id+"/direct", nil)
	req.Header.Set("Range", "bytes=2-5")
	w := httptest.NewRecorder()
	(*h).ServeHTTP(w, req)
	if w.Code != http.StatusPartialContent {
		t.Fatalf("status = %d, want 206: %s", w.Code, w.Body.String())
	}
	if w.Body.String() != "2345" {
		t.Errorf("body = %q, want 2345", w.Body.String())
	}
	if w.Header().Get("Content-Range") != "bytes 2-5/10" {
		t.Errorf("Content-Range = %q", w.Header().Get("Content-Range"))
	}
}

func TestStreamDirect_NotFound(t *testing.T) {
	h, _ := setupTestServer(t)
	req := httptest.NewRequest(http.MethodGet, "/api/stream/00000000-0000-0000-0000-000000000000/direct", nil)
	w := httptest.NewRecorder()
	(*h).ServeHTTP(w, req)
	if w.Code != http.StatusNotFound {
		t.Errorf("status = %d, want 404", w.Code)
	}
}

func TestStreamMetadata(t *testing.T) {
	h, id := setupStreamItem(t, "0123456789")
	req := httptest.NewRequest(http.MethodGet, "/api/stream/"+id, nil)
	w := httptest.NewRecorder()
	(*h).ServeHTTP(w, req)
	if w.Code != http.StatusOK {
		t.Fatalf("status = %d", w.Code)
	}
	code, body := doJSON(t, *h, "GET", "/api/stream/"+id, "")
	if code != 200 || body["probe_url"] == nil {
		t.Errorf("metadata body = %v", body)
	}
}
