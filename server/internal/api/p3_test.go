package api

import (
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"

	"github.com/3055909481/VidNest/server/internal/model"
	"github.com/google/uuid"
)

func setupSubtitleItem(t *testing.T) (*http.Handler, string, string) {
	t.Helper()
	h, db := setupTestServer(t)
	root := t.TempDir()
	os.WriteFile(filepath.Join(root, "Movie.2020.mkv"), []byte("x"), 0o644)
	os.WriteFile(filepath.Join(root, "Movie.2020.srt"), []byte("1\n00:00:01,000 --> 00:00:02,000\n你好\n"), 0o644)
	os.WriteFile(filepath.Join(root, "Movie.2020.en.vtt"), []byte("WEBVTT\n\n00:00:01.000 --> 00:00:02.000\nhello\n"), 0o644)
	os.WriteFile(filepath.Join(root, "Movie.2020.txt"), []byte("nope"), 0o644)
	src := model.MediaSource{ID: uuid.New(), Kind: "local", Name: "s", Config: model.JSONMap{"root": root}, Enabled: true}
	db.Create(&src)
	item := model.Item{ID: uuid.New(), SourceID: src.ID, Kind: "movie", Path: "Movie.2020.mkv", Title: "Movie", Available: true, Metadata: model.JSONMap{}}
	db.Create(&item)
	return h, item.ID.String(), root
}

func TestListSubtitlesSidecar(t *testing.T) {
	h, id, _ := setupSubtitleItem(t)
	code, body := doJSON(t, *h, "GET", "/api/stream/"+id+"/subtitles", "")
	if code != 200 {
		t.Fatalf("status = %d body = %v", code, body)
	}
	items := body["items"].([]any)
	if len(items) != 2 {
		t.Fatalf("subtitles = %d, want 2 sidecar: %v", len(items), items)
	}
	found := map[string]bool{}
	for _, it := range items {
		m := it.(map[string]any)
		if m["source"] != "sidecar" {
			t.Errorf("source = %v, want sidecar", m["source"])
		}
		found[m["name"].(string)] = true
	}
	if !found["Movie.2020.srt"] || !found["Movie.2020.en.vtt"] {
		t.Errorf("names = %v", found)
	}
}

func TestGetSubtitleContentSRTToVTT(t *testing.T) {
	h, id, _ := setupSubtitleItem(t)
	req := httptest.NewRequest("GET", "/api/stream/"+id+"/subtitles/content?file=Movie.2020.srt", nil)
	w := httptest.NewRecorder()
	(*h).ServeHTTP(w, req)
	if w.Code != 200 {
		t.Fatalf("status = %d body = %s", w.Code, w.Body.String())
	}
	ct := w.Header().Get("Content-Type")
	if !strings.HasPrefix(ct, "text/vtt") {
		t.Errorf("Content-Type = %q", ct)
	}
	body := w.Body.String()
	if !strings.HasPrefix(body, "WEBVTT") || !strings.Contains(body, "00:00:01.000 --> 00:00:02.000") || !strings.Contains(body, "你好") {
		t.Errorf("vtt body = %q", body)
	}
}

func TestGetSubtitleContentVTT(t *testing.T) {
	h, id, _ := setupSubtitleItem(t)
	req := httptest.NewRequest("GET", "/api/stream/"+id+"/subtitles/content?file=Movie.2020.en.vtt", nil)
	w := httptest.NewRecorder()
	(*h).ServeHTTP(w, req)
	if w.Code != 200 || !strings.Contains(w.Body.String(), "hello") {
		t.Errorf("status=%d body=%q", w.Code, w.Body.String())
	}
}

func TestGetSubtitleContentRejectsBadName(t *testing.T) {
	h, id, _ := setupSubtitleItem(t)
	for _, bad := range []string{"../x.srt", "Movie.2020.txt", "nope.srt"} {
		req := httptest.NewRequest("GET", "/api/stream/"+id+"/subtitles/content?file="+bad, nil)
		w := httptest.NewRecorder()
		(*h).ServeHTTP(w, req)
		if w.Code == 200 {
			t.Errorf("file=%q should not return 200: %s", bad, w.Body.String())
		}
	}
}

func TestSubtitleContentInvalidIndex(t *testing.T) {
	h, id, _ := setupSubtitleItem(t)
	for _, q := range []string{"index=abc", "index=-1", "index="} {
		code, _ := doJSON(t, *h, "GET", "/api/stream/"+id+"/subtitles/content?"+q, "")
		if code != 400 {
			t.Errorf("query %q status = %d, want 400", q, code)
		}
	}
}

func TestListSubtitlesInvalidID(t *testing.T) {
	h, _, _ := setupSubtitleItem(t)
	code, _ := doJSON(t, *h, "GET", "/api/stream/not-a-uuid/subtitles", "")
	if code != 400 {
		t.Errorf("status = %d, want 400", code)
	}
}

func setupEpisodeChain(t *testing.T) (*http.Handler, []model.Item) {
	t.Helper()
	h, db := setupTestServer(t)
	showID := uuid.New()
	s1, s2 := 1, 2
	items := []model.Item{
		{ID: uuid.New(), Kind: "episode", Path: "e1.mkv", Title: "Show", ShowID: &showID, Season: &s1, Episode: intPtr(1), Available: true, Metadata: model.JSONMap{}},
		{ID: uuid.New(), Kind: "episode", Path: "e2.mkv", Title: "Show", ShowID: &showID, Season: &s1, Episode: intPtr(2), Available: true, Metadata: model.JSONMap{}},
		{ID: uuid.New(), Kind: "episode", Path: "e3.mkv", Title: "Show", ShowID: &showID, Season: &s2, Episode: intPtr(1), Available: true, Metadata: model.JSONMap{}},
	}
	for _, it := range items {
		db.Create(&it)
	}
	return h, items
}

func TestNextEpisode(t *testing.T) {
	h, items := setupEpisodeChain(t)
	// S01E01 → S01E02
	code, body := doJSON(t, *h, "GET", "/api/library/items/"+items[0].ID.String()+"/next", "")
	if code != 200 || body["id"] != items[1].ID.String() {
		t.Fatalf("next of E01 = %d %v", code, body)
	}
	// S01E02 → S02E01（跨季）
	code, body = doJSON(t, *h, "GET", "/api/library/items/"+items[1].ID.String()+"/next", "")
	if code != 200 || body["id"] != items[2].ID.String() {
		t.Fatalf("next of E02 = %d %v", code, body)
	}
	// S02E01 → 无下一集 404
	code, _ = doJSON(t, *h, "GET", "/api/library/items/"+items[2].ID.String()+"/next", "")
	if code != 404 {
		t.Errorf("next of last = %d, want 404", code)
	}
}

func TestNextEpisodeNotEpisode(t *testing.T) {
	h, db := setupTestServer(t)
	item := model.Item{ID: uuid.New(), Kind: "movie", Path: "m.mkv", Title: "M", Available: true, Metadata: model.JSONMap{}}
	db.Create(&item)
	code, _ := doJSON(t, *h, "GET", "/api/library/items/"+item.ID.String()+"/next", "")
	if code != 404 {
		t.Errorf("movie next status = %d, want 404", code)
	}
}

func TestChaptersAndScreenshotInvalidSource(t *testing.T) {
	h, db := setupTestServer(t)
	item := model.Item{ID: uuid.New(), Kind: "movie", Path: "m.mkv", Title: "M", Available: true, Metadata: model.JSONMap{}}
	db.Create(&item) // 指向不存在 source
	if code, _ := doJSON(t, *h, "GET", "/api/stream/"+item.ID.String()+"/chapters", ""); code != 400 {
		t.Errorf("chapters missing source status = %d, want 400", code)
	}
	if code, _ := doJSON(t, *h, "GET", "/api/stream/"+item.ID.String()+"/screenshot", ""); code != 400 {
		t.Errorf("screenshot missing source status = %d, want 400", code)
	}
}
