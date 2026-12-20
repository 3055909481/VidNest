package api

import (
	"net/http"
	"os"
	"path/filepath"
	"strings"
	"testing"

	"github.com/3055909481/VidNest/server/internal/config"
)

func TestMountWebSPA(t *testing.T) {
	dir := t.TempDir()
	if err := os.MkdirAll(filepath.Join(dir, "assets"), 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(dir, "index.html"), []byte("<html>VidNest SPA</html>"), 0o644); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(dir, "assets", "app.js"), []byte("console.log('vidnest')"), 0o644); err != nil {
		t.Fatal(err)
	}
	app, _, _ := newTestApp(t, func(cfg *config.Config) { cfg.Server.WebDir = dir })
	h := app.Router().Handler
	access, _ := registerUser(t, h, "web_user", "pass123")

	// SPA 首页
	w := doRaw(t, h, "GET", "/", nil)
	if w.Code != http.StatusOK || !strings.Contains(w.Body.String(), "VidNest SPA") {
		t.Errorf("index = %d %q", w.Code, w.Body.String())
	}
	// 静态资源带长缓存
	w = doRaw(t, h, "GET", "/assets/app.js", nil)
	if w.Code != http.StatusOK || w.Body.String() != "console.log('vidnest')" {
		t.Errorf("asset = %d %q", w.Code, w.Body.String())
	}
	if cc := w.Header().Get("Cache-Control"); !strings.Contains(cc, "immutable") {
		t.Errorf("asset cache-control = %q", cc)
	}
	// 前端路由回退到 index.html
	w = doRaw(t, h, "GET", "/library/detail/123", nil)
	if w.Code != http.StatusOK || !strings.Contains(w.Body.String(), "VidNest SPA") {
		t.Errorf("SPA fallback = %d %q", w.Code, w.Body.String())
	}
	// API 路由不能被 SPA 吞掉
	if code, _ := doJSONAuth(t, h, "GET", "/api/nope", "", access); code != http.StatusNotFound {
		t.Errorf("unknown api = %d, want 404", code)
	}
	if w := doRaw(t, h, "GET", "/data/transcode/anything", nil); w.Code != http.StatusNotFound {
		t.Errorf("reserved /data = %d, want 404", w.Code)
	}
	// 已有 API 仍正常
	if code, res := doJSONAuth(t, h, "GET", "/api/health", "", ""); code != http.StatusOK && res["status"] != "ok" {
		t.Errorf("health with web mounted = %d %v", code, res)
	}
}

func TestMountWebMissingDirIsSafe(t *testing.T) {
	app, _, _ := newTestApp(t, func(cfg *config.Config) { cfg.Server.WebDir = filepath.Join(t.TempDir(), "missing") })
	h := app.Router().Handler
	if w := doRaw(t, h, "GET", "/", nil); w.Code != http.StatusNotFound {
		t.Errorf("missing web dir root = %d, want 404", w.Code)
	}
}
