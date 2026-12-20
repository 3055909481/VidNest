package api

import (
	"net/http"
	"testing"

	"github.com/google/uuid"
	"github.com/3055909481/VidNest/server/internal/model"
)

func setupShow(t *testing.T) (*http.Handler, uuid.UUID) {
	t.Helper()
	h, db := setupTestServer(t)
	showID := uuid.New()
	s1, s3 := 1, 3
	items := []model.Item{
		{ID: uuid.New(), Kind: "episode", Path: "e1.mkv", Title: "Show", ShowID: &showID, Season: &s1, Episode: intPtr(1), Available: true, Metadata: model.JSONMap{}},
		{ID: uuid.New(), Kind: "episode", Path: "e2.mkv", Title: "Show", ShowID: &showID, Season: &s1, Episode: intPtr(3), Available: true, Metadata: model.JSONMap{}},
		{ID: uuid.New(), Kind: "episode", Path: "e3.mkv", Title: "Show", ShowID: &showID, Season: &s3, Episode: intPtr(1), Available: true, Metadata: model.JSONMap{}},
		{ID: uuid.New(), Kind: "episode", Path: "e4.mkv", Title: "Show", ShowID: &showID, Season: &s3, Episode: intPtr(2), Available: false, Metadata: model.JSONMap{}},
	}
	for _, it := range items {
		db.Create(&it)
	}
	return h, showID
}

func intPtr(v int) *int { return &v }

func TestListSeasons(t *testing.T) {
	h, showID := setupShow(t)
	code, body := doJSON(t, *h, "GET", "/api/library/shows/"+showID.String()+"/seasons", "")
	if code != 200 {
		t.Fatalf("status = %d body = %v", code, body)
	}
	items := body["items"].([]any)
	if len(items) != 2 {
		t.Errorf("seasons = %d, want 2", len(items))
	}
	first := items[0].(map[string]any)
	if first["season"] != float64(1) || first["episode_count"] != float64(2) {
		t.Errorf("first season = %v", first)
	}
}

func TestListEpisodes(t *testing.T) {
	h, showID := setupShow(t)
	code, body := doJSON(t, *h, "GET", "/api/library/shows/"+showID.String()+"/seasons/1/episodes", "")
	if code != 200 || body["total"] != float64(2) {
		t.Fatalf("episodes = %d %v", code, body)
	}
	items := body["items"].([]any)
	// 按 episode 升序
	if items[0].(map[string]any)["episode"] != float64(1) {
		t.Errorf("not sorted: %v", items[0])
	}
}

func TestMissingEpisodes(t *testing.T) {
	h, showID := setupShow(t)
	code, body := doJSON(t, *h, "GET", "/api/library/shows/"+showID.String()+"/missing", "")
	if code != 200 {
		t.Fatalf("status = %d", code)
	}
	// S01 有 E01,E03 → 缺 E02；S03 仅有 E01（E02 不可用）→ 缺 E02
	if body["total"] != float64(1) {
		t.Errorf("missing total = %v, want 1 (only S01E02); body = %v", body["total"], body)
	}
	items := body["items"].([]any)
	first := items[0].(map[string]any)
	if first["season"] != float64(1) || first["episode"] != float64(2) {
		t.Errorf("missing item = %v", first)
	}
}

func TestEpisodesInvalidParams(t *testing.T) {
	h, showID := setupShow(t)
	for _, path := range []string{
		"/api/library/shows/not-a-uuid/seasons",
		"/api/library/shows/" + showID.String() + "/seasons/abc/episodes",
	} {
		code, _ := doJSON(t, *h, "GET", path, "")
		if code != 400 {
			t.Errorf("%s status = %d, want 400", path, code)
		}
	}
}
