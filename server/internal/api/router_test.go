package api

import (
	"bytes"
	"encoding/json"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"

	"github.com/3055909481/VidNest/server/internal/config"
	"github.com/3055909481/VidNest/server/internal/model"
	"github.com/glebarez/sqlite"
	"gorm.io/gorm"
	"gorm.io/gorm/logger"
)

func setupTestServer(t *testing.T) (*http.Handler, *gorm.DB) {
	t.Helper()
	db, err := gorm.Open(sqlite.Open(filepath.Join(t.TempDir(), "api.db")), &gorm.Config{Logger: logger.Default.LogMode(logger.Silent)})
	if err != nil {
		t.Fatal(err)
	}
	if err := model.Migrate(db); err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() {
		if sqlDB, err := db.DB(); err == nil {
			sqlDB.Close()
		}
	})
	cfg := &config.Config{}
	cfg.Server.Mode = "release"
	cfg.Scan.VideoExts = []string{".mkv", ".mp4"}
	log := slog.New(slog.NewTextHandler(os.Stderr, &slog.HandlerOptions{Level: slog.LevelError}))
	h := New(db, cfg, log).Router().Handler
	return &h, db
}

func doJSON(t *testing.T, h http.Handler, method, path, body string) (int, map[string]any) {
	t.Helper()
	var r *http.Request
	if body != "" {
		r = httptest.NewRequest(method, path, bytes.NewBufferString(body))
		r.Header.Set("Content-Type", "application/json")
	} else {
		r = httptest.NewRequest(method, path, nil)
	}
	w := httptest.NewRecorder()
	h.ServeHTTP(w, r)
	var out map[string]any
	if w.Body.Len() > 0 {
		if err := json.Unmarshal(w.Body.Bytes(), &out); err != nil {
			t.Fatalf("response not JSON: %s (err %v)", w.Body.String(), err)
		}
	}
	return w.Code, out
}

func TestHealth(t *testing.T) {
	h, _ := setupTestServer(t)
	code, body := doJSON(t, *h, "GET", "/api/health", "")
	if code != 200 {
		t.Fatalf("status = %d, want 200", code)
	}
	if body["status"] != "ok" || body["service"] != "vidnest" {
		t.Errorf("body = %v", body)
	}
}

func TestSourceCRUDAndScanFlow(t *testing.T) {
	h, db := setupTestServer(t)

	// 建立测试媒体目录
	root := t.TempDir()
	for _, name := range []string{"Film.2022.mkv", "Series.S01E01.mp4"} {
		if err := os.WriteFile(filepath.Join(root, name), []byte("x"), 0o644); err != nil {
			t.Fatal(err)
		}
	}

	// 创建源（路径含 Windows 反斜杠，用 json.Marshal 正确转义）
	createBody, _ := json.Marshal(map[string]any{
		"kind": "local", "name": "test", "config": map[string]any{"root": root},
	})
	code, body := doJSON(t, *h, "POST", "/api/sources", string(createBody))
	if code != 201 {
		t.Fatalf("create source status = %d body = %v", code, body)
	}
	id, _ := body["id"].(string)
	if id == "" {
		t.Fatal("create source returned no id")
	}
	if body["kind"] != "local" || body["name"] != "test" {
		t.Errorf("create source body = %v", body)
	}

	// 扫描
	code, body = doJSON(t, *h, "POST", "/api/sources/"+id+"/scan", "")
	if code != 200 || body["added"] != float64(2) {
		t.Fatalf("scan status = %d body = %v", code, body)
	}

	// 电影列表
	code, body = doJSON(t, *h, "GET", "/api/library/movies", "")
	if code != 200 || body["total"] != float64(1) {
		t.Fatalf("movies status = %d body = %v", code, body)
	}
	items, _ := body["items"].([]any)
	if len(items) != 1 {
		t.Fatalf("movies items len = %d", len(items))
	}
	first := items[0].(map[string]any)
	if first["title"] != "Film" || first["year"] != float64(2022) {
		t.Errorf("movie item = %v", first)
	}

	// 剧集列表
	code, body = doJSON(t, *h, "GET", "/api/library/shows", "")
	if code != 200 || body["total"] != float64(1) {
		t.Fatalf("shows status = %d body = %v", code, body)
	}

	// 搜索
	code, body = doJSON(t, *h, "GET", "/api/search?q=series", "")
	if code != 200 || body["total"] != float64(1) {
		t.Fatalf("search status = %d body = %v", code, body)
	}

	// 更新源
	code, body = doJSON(t, *h, "PUT", "/api/sources/"+id, `{"name":"renamed","enabled":false}`)
	if code != 200 || body["name"] != "renamed" || body["enabled"] != false {
		t.Fatalf("update status = %d body = %v", code, body)
	}

	// 删除源应级联删除 items
	code, _ = doJSON(t, *h, "DELETE", "/api/sources/"+id, "")
	if code != 200 {
		t.Fatalf("delete status = %d", code)
	}
	var cnt int64
	db.Model(&model.Item{}).Count(&cnt)
	if cnt != 0 {
		t.Errorf("items after source delete = %d, want 0", cnt)
	}
}

func TestCreateSourceValidation(t *testing.T) {
	h, _ := setupTestServer(t)

	cases := []struct {
		name string
		body string
		code int
	}{
		{"webdav missing url", `{"kind":"webdav","name":"x","config":{"root":"/tmp"}}`, 400},
		{"alist missing url", `{"kind":"alist","name":"x","config":{}}`, 400},
		{"smb missing host", `{"kind":"smb","name":"x","config":{}}`, 400},
		{"unsupported kind", `{"kind":"ftp","name":"x","config":{}}`, 400},
		{"missing root", `{"kind":"local","name":"x","config":{}}`, 400},
		{"missing name", `{"kind":"local","config":{"root":"/tmp"}}`, 400},
	}
	for _, tt := range cases {
		t.Run(tt.name, func(t *testing.T) {
			code, _ := doJSON(t, *h, "POST", "/api/sources", tt.body)
			if code != tt.code {
				t.Errorf("status = %d, want %d", code, tt.code)
			}
		})
	}
}

func TestCreateMultiSources(t *testing.T) {
	h, _ := setupTestServer(t)
	cases := []struct {
		kind string
		cfg  string
	}{
		{"webdav", `{"url":"http://example.com/dav","username":"u","password":"p"}`},
		{"alist", `{"url":"http://example.com","token":"t"}`},
		{"smb", `{"host":"nas.local","share":"media","username":"u","password":"p"}`},
	}
	for _, tt := range cases {
		t.Run(tt.kind, func(t *testing.T) {
			body := `{"kind":"` + tt.kind + `","name":"test","config":` + tt.cfg + `}`
			code, res := doJSON(t, *h, "POST", "/api/sources", body)
			if code != 201 {
				t.Errorf("status = %d body = %v", code, res)
			}
		})
	}
}

func TestGetItemAndStream(t *testing.T) {
	h, db := setupTestServer(t)
	root := t.TempDir()
	os.WriteFile(filepath.Join(root, "Film.2022.mkv"), []byte("x"), 0o644)
	src := model.MediaSource{ID: uuidNew(), Kind: "local", Name: "s", Config: model.JSONMap{"root": root}, Enabled: true}
	db.Create(&src)
	item := model.Item{ID: uuidNew(), SourceID: src.ID, Kind: "movie", Path: "Film.2022.mkv", Title: "Film", Available: true}
	db.Create(&item)

	code, body := doJSON(t, *h, "GET", "/api/library/items/"+item.ID.String(), "")
	if code != 200 || body["title"] != "Film" {
		t.Fatalf("get item status = %d body = %v", code, body)
	}

	code, body = doJSON(t, *h, "GET", "/api/stream/"+item.ID.String(), "")
	if code != 200 {
		t.Fatalf("stream status = %d body = %v", code, body)
	}
	if !strings.Contains(body["stream_url"].(string), item.ID.String()) {
		t.Errorf("stream_url = %v", body["stream_url"])
	}
}

func TestNotFoundAndInvalidIDs(t *testing.T) {
	h, _ := setupTestServer(t)
	for _, path := range []string{"/api/sources/not-a-uuid", "/api/library/items/not-a-uuid", "/api/stream/not-a-uuid"} {
		code, _ := doJSON(t, *h, "GET", path, "")
		if code != 400 {
			t.Errorf("%s status = %d, want 400", path, code)
		}
	}
	code, _ := doJSON(t, *h, "GET", "/api/library/items/00000000-0000-0000-0000-000000000000", "")
	if code != 404 {
		t.Errorf("missing item status = %d, want 404", code)
	}
}
