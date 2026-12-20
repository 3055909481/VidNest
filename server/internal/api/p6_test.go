package api

import (
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"

	"github.com/3055909481/VidNest/server/internal/config"
	"github.com/3055909481/VidNest/server/internal/model"
	"github.com/google/uuid"
)

func registerUserWithDevice(t *testing.T, h http.Handler, username, password, deviceID string) (access, refresh string) {
	t.Helper()
	body := `{"username":"` + username + `","password":"` + password + `","device_id":"` + deviceID + `"}`
	code, res := doJSONAuth(t, h, "POST", "/api/auth/register", body, "")
	if code != 201 {
		t.Fatalf("register %s status = %d body = %v", username, code, res)
	}
	return res["access_token"].(string), res["refresh_token"].(string)
}

// 登出：当前 access 立即失效、refresh 家族失效
func TestLogoutRevokesAccessAndRefresh(t *testing.T) {
	h, _ := setupAuthServer(t)
	access, refresh := registerUserWithDevice(t, *h, "logout_user", "pass123", "dev-logout")

	if code, _ := doJSONAuth(t, *h, "GET", "/api/auth/me", "", access); code != 200 {
		t.Fatalf("me before logout = %d, want 200", code)
	}
	code, res := doJSONAuth(t, *h, "POST", "/api/auth/logout", `{"refresh_token":"`+refresh+`"}`, access)
	if code != 200 {
		t.Fatalf("logout = %d %v", code, res)
	}
	// 旧 access 立即被黑名单拒绝
	code, body := doJSONAuth(t, *h, "GET", "/api/auth/me", "", access)
	if code != 401 {
		t.Errorf("me after logout = %d, want 401 (%v)", code, body)
	}
	// 旧 refresh 也被吊销
	code, _ = doJSONAuth(t, *h, "POST", "/api/auth/refresh", `{"refresh_token":"`+refresh+`"}`, "")
	if code != 401 {
		t.Errorf("refresh after logout = %d, want 401", code)
	}
}

// refresh 轮换：旧 refresh 重放会吊销整个会话族（新 refresh 一并失效）
func TestRefreshRotationAndReuseDetection(t *testing.T) {
	h, _ := setupAuthServer(t)
	_, refresh1 := registerUserWithDevice(t, *h, "rotate_user", "pass123", "dev-rotate")

	code, r2 := doJSONAuth(t, *h, "POST", "/api/auth/refresh", `{"refresh_token":"`+refresh1+`"}`, "")
	if code != 200 {
		t.Fatalf("first refresh = %d %v", code, r2)
	}
	refresh2 := r2["refresh_token"].(string)
	if refresh2 == refresh1 {
		t.Fatal("refresh token should rotate")
	}
	// 重放旧 refresh → 401 并吊销整个家族
	code, _ = doJSONAuth(t, *h, "POST", "/api/auth/refresh", `{"refresh_token":"`+refresh1+`"}`, "")
	if code != 401 {
		t.Errorf("replayed refresh = %d, want 401", code)
	}
	code, _ = doJSONAuth(t, *h, "POST", "/api/auth/refresh", `{"refresh_token":"`+refresh2+`"}`, "")
	if code != 401 {
		t.Errorf("refresh2 after family revoke = %d, want 401", code)
	}

	// 另一次登录（不同家族）不受影响
	code, login := doJSONAuth(t, *h, "POST", "/api/auth/login",
		`{"username":"rotate_user","password":"pass123","device_id":"dev-other"}`, "")
	if code != 200 {
		t.Fatalf("login = %d %v", code, login)
	}
	refreshOther := login["refresh_token"].(string)
	code, _ = doJSONAuth(t, *h, "POST", "/api/auth/refresh", `{"refresh_token":"`+refreshOther+`"}`, "")
	if code != 200 {
		t.Errorf("other family refresh = %d, want 200", code)
	}
}

// 删除设备：吊销其 refresh 家族、拉黑该设备 access，其他设备不受影响；重新登录可恢复
func TestDeviceRevocation(t *testing.T) {
	h, db := setupAuthServer(t)
	access1, refresh1 := registerUserWithDevice(t, *h, "dev_user", "pass123", "device-A")
	access2, refresh2 := registerUserWithDevice(t, *h, "dev_user2", "pass123", "device-B")
	for _, d := range []struct{ id, token string }{{"device-A", access1}, {"device-B", access2}} {
		code, res := doJSONAuth(t, *h, "POST", "/api/sync/devices",
			`{"id":"`+d.id+`","name":"n","platform":"web"}`, d.token)
		if code != 200 {
			t.Fatalf("register device %s = %d %v", d.id, code, res)
		}
	}
	// 不存在的设备 / 他人设备：404
	code, _ := doJSONAuth(t, *h, "DELETE", "/api/sync/devices/device-B", "", access1)
	if code != 404 {
		t.Errorf("delete other's device = %d, want 404", code)
	}
	// 本人删除 device-A
	code, res := doJSONAuth(t, *h, "DELETE", "/api/sync/devices/device-A", "", access1)
	if code != 200 {
		t.Fatalf("delete own device = %d %v", code, res)
	}
	// device-A 的 access 被拒
	code, _ = doJSONAuth(t, *h, "GET", "/api/auth/me", "", access1)
	if code != 401 {
		t.Errorf("device-A access after revoke = %d, want 401", code)
	}
	// device-A 的 refresh 被拒
	code, _ = doJSONAuth(t, *h, "POST", "/api/auth/refresh", `{"refresh_token":"`+refresh1+`"}`, "")
	if code != 401 {
		t.Errorf("device-A refresh after revoke = %d, want 401", code)
	}
	// device-B（另一用户）不受影响
	if code, _ := doJSONAuth(t, *h, "GET", "/api/auth/me", "", access2); code != 200 {
		t.Errorf("device-B access = %d, want 200", code)
	}
	if code, _ := doJSONAuth(t, *h, "POST", "/api/auth/refresh", `{"refresh_token":"`+refresh2+`"}`, ""); code != 200 {
		t.Errorf("device-B refresh = %d, want 200", code)
	}
	// 设备记录已删除
	var n int64
	db.Model(&model.Device{}).Where("id = ?", "device-A").Count(&n)
	if n != 0 {
		t.Errorf("device-A record still exists")
	}
	// 用密码重新登录该设备 → 清除吊销标记，新会话可用
	code, login := doJSONAuth(t, *h, "POST", "/api/auth/login",
		`{"username":"dev_user","password":"pass123","device_id":"device-A"}`, "")
	if code != 200 {
		t.Fatalf("relogin device-A = %d %v", code, login)
	}
	code, _ = doJSONAuth(t, *h, "GET", "/api/auth/me", "", login["access_token"].(string))
	if code != 200 {
		t.Errorf("me after relogin device-A = %d, want 200", code)
	}
}

// HLS：受控 m3u8/分片端点必须带 hls scope 媒体令牌；m3u8 分片行被重写带上 mt
func TestHLSEndpointsRequireMediaToken(t *testing.T) {
	dir := filepath.Join(t.TempDir(), "transcode")
	h, db, _ := setupAuthServerWith(t, func(cfg *config.Config) { cfg.Storage.TranscodeDir = dir })
	item := model.Item{ID: uuid.New(), Kind: "movie", Path: "m.mkv", Title: "M", Available: true, Metadata: model.JSONMap{}}
	db.Create(&item)
	access, _ := registerUserWithDevice(t, h, "hls_user", "pass123", "dev-hls")

	// 伪造转码产物
	itemDir := filepath.Join(dir, item.ID.String())
	if err := os.MkdirAll(itemDir, 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(itemDir, "index.m3u8"),
		[]byte("#EXTM3U\n#EXT-X-TARGETDURATION:6\n#EXTINF:6.0,\nseg_00000.ts\n#EXT-X-ENDLIST\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(itemDir, "seg_00000.ts"), []byte("ts-segment-bytes"), 0o644); err != nil {
		t.Fatal(err)
	}

	token := func(scope string) string {
		code, res := doJSONAuth(t, h, "POST", "/api/media/token",
			`{"item_id":"`+item.ID.String()+`","scope":"`+scope+`"}`, access)
		if code != 200 {
			t.Fatalf("media token %s = %d %v", scope, code, res)
		}
		return res["token"].(string)
	}
	hlsTok := token("hls")
	directTok := token("direct")

	// 无令牌：401
	code, _ := doJSONAuth(t, h, "GET", "/api/stream/"+item.ID.String()+"/hls/index.m3u8", "", "")
	if code != 401 {
		t.Errorf("playlist without token = %d, want 401", code)
	}
	// scope 不匹配：401
	code, _ = doJSONAuth(t, h, "GET", "/api/stream/"+item.ID.String()+"/hls/index.m3u8?mt="+directTok, "", "")
	if code != 401 {
		t.Errorf("playlist with direct token = %d, want 401", code)
	}
	// 正确 hls 令牌：200，分片行被重写带上 mt
	w := httptest.NewRecorder()
	req := httptest.NewRequest("GET", "/api/stream/"+item.ID.String()+"/hls/index.m3u8?mt="+hlsTok, nil)
	h.ServeHTTP(w, req)
	if w.Code != 200 {
		t.Fatalf("playlist with hls token = %d body=%s", w.Code, w.Body.String())
	}
	body := w.Body.String()
	if !strings.Contains(body, "seg_00000.ts?mt=") {
		t.Errorf("playlist segment not rewritten with mt: %s", body)
	}
	if !strings.Contains(body, "#EXTM3U") || strings.Contains(body, "?mt=mt") {
		t.Errorf("unexpected playlist body: %s", body)
	}
	// 分片：带 mt 200 且内容正确；不带 mt 401
	code, _ = doJSONAuth(t, h, "GET", "/api/stream/"+item.ID.String()+"/hls/seg_00000.ts?mt="+hlsTok, "", "")
	if code != 200 {
		t.Errorf("segment with token = %d, want 200", code)
	}
	seg := httptest.NewRecorder()
	h.ServeHTTP(seg, httptest.NewRequest("GET", "/api/stream/"+item.ID.String()+"/hls/seg_00000.ts?mt="+hlsTok, nil))
	if seg.Body.String() != "ts-segment-bytes" {
		t.Errorf("segment body = %q", seg.Body.String())
	}
	code, _ = doJSONAuth(t, h, "GET", "/api/stream/"+item.ID.String()+"/hls/seg_00000.ts", "", "")
	if code != 401 {
		t.Errorf("segment without token = %d, want 401", code)
	}
	// 非法分片名（非 seg_NNNNN.ts）拒绝
	code, _ = doJSONAuth(t, h, "GET", "/api/stream/"+item.ID.String()+"/hls/evil.sh?mt="+hlsTok, "", "")
	if code != 400 {
		t.Errorf("invalid segment name status = %d, want 400", code)
	}
}

// 转码停止接口：无任务时返回 stopped=false，带鉴权可调用
func TestStopTranscodeEndpoint(t *testing.T) {
	dir := filepath.Join(t.TempDir(), "transcode")
	h, db, _ := setupAuthServerWith(t, func(cfg *config.Config) { cfg.Storage.TranscodeDir = dir })
	item := model.Item{ID: uuid.New(), Kind: "movie", Path: "m.mkv", Title: "M", Available: true, Metadata: model.JSONMap{}}
	db.Create(&item)
	access, _ := registerUserWithDevice(t, h, "stop_user", "pass123", "dev-stop")
	code, res := doJSONAuth(t, h, "POST", "/api/stream/"+item.ID.String()+"/transcode/stop", "", access)
	if code != 200 || res["stopped"] != false {
		t.Errorf("stop = %d %v", code, res)
	}
	// 未认证 401
	code, _ = doJSONAuth(t, h, "POST", "/api/stream/"+item.ID.String()+"/transcode/stop", "", "")
	if code != 401 {
		t.Errorf("stop without auth = %d, want 401", code)
	}
}
