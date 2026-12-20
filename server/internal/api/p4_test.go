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
	"time"

	"github.com/3055909481/VidNest/server/internal/config"
	"github.com/3055909481/VidNest/server/internal/model"
	"github.com/glebarez/sqlite"
	"github.com/google/uuid"
	"github.com/gorilla/websocket"
	"gorm.io/gorm"
	"gorm.io/gorm/logger"
)

func setupAuthServer(t *testing.T) (*http.Handler, *gorm.DB) {
	t.Helper()
	h, db, _ := setupAuthServerWith(t, nil)
	return &h, db
}

// setupAuthServerWith 可对配置做额外修改（如指定转码目录）
func setupAuthServerWith(t *testing.T, mutate func(*config.Config)) (http.Handler, *gorm.DB, *config.Config) {
	t.Helper()
	app, db, cfg := newTestApp(t, mutate)
	return app.Router().Handler, db, cfg
}

// newTestApp 构造完整 Server（含后台组件），测试结束自动 Close
func newTestApp(t *testing.T, mutate func(*config.Config)) (*Server, *gorm.DB, *config.Config) {
	t.Helper()
	db, err := gorm.Open(sqlite.Open(filepath.Join(t.TempDir(), "auth.db")), &gorm.Config{Logger: logger.Default.LogMode(logger.Silent)})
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
	cfg.JWT.Secret = "test-secret"
	cfg.JWT.AccessTTLMin = 15
	cfg.JWT.RefreshTTLDays = 30
	cfg.Auth.Required = true
	cfg.Auth.AllowRegister = true
	cfg.Storage.TranscodeDir = filepath.Join(t.TempDir(), "transcode")
	if mutate != nil {
		mutate(cfg)
	}
	log := slog.New(slog.NewTextHandler(os.Stderr, &slog.HandlerOptions{Level: slog.LevelError}))
	app := New(db, cfg, log)
	t.Cleanup(func() { app.Close() })
	return app, db, cfg
}

func doJSONAuth(t *testing.T, h http.Handler, method, path, body, token string) (int, map[string]any) {
	t.Helper()
	var r *http.Request
	if body != "" {
		r = httptest.NewRequest(method, path, bytes.NewBufferString(body))
		r.Header.Set("Content-Type", "application/json")
	} else {
		r = httptest.NewRequest(method, path, nil)
	}
	if token != "" {
		r.Header.Set("Authorization", "Bearer "+token)
	}
	w := httptest.NewRecorder()
	h.ServeHTTP(w, r)
	var out map[string]any
	if w.Body.Len() > 0 {
		_ = json.Unmarshal(w.Body.Bytes(), &out)
	}
	return w.Code, out
}

func registerUser(t *testing.T, h http.Handler, username, password string) (access, refresh string) {
	t.Helper()
	body := `{"username":"` + username + `","password":"` + password + `"}`
	code, res := doJSONAuth(t, h, "POST", "/api/auth/register", body, "")
	if code != 201 {
		t.Fatalf("register %s status = %d body = %v", username, code, res)
	}
	return res["access_token"].(string), res["refresh_token"].(string)
}

func TestMediaTokenAuth(t *testing.T) {
	h, db := setupAuthServer(t)
	item := model.Item{ID: uuid.New(), Kind: "movie", Path: "m.mkv", Title: "M", Available: true, Metadata: model.JSONMap{}}
	db.Create(&item)
	access, _ := registerUser(t, *h, "mediauser", "pass123")

	// 长效 access token 放在 query 已不再被接受（仅短时 media token）
	code, _ := doJSONAuth(t, *h, "GET", "/api/library/movies?token="+access, "", "")
	if code != 401 {
		t.Errorf("query access token status = %d, want 401", code)
	}

	// 换取 direct scope 媒体令牌
	code, res := doJSONAuth(t, *h, "POST", "/api/media/token",
		`{"item_id":"`+item.ID.String()+`","scope":"direct"}`, access)
	if code != 200 || res["token"] == nil {
		t.Fatalf("media token = %d %v", code, res)
	}
	mt := res["token"].(string)

	// 带 mt 访问媒体端点不再要求 Authorization
	code, _ = doJSONAuth(t, *h, "GET", "/api/stream/"+item.ID.String()+"/direct?mt="+mt, "", "")
	if code == 401 {
		t.Error("direct with valid media token returned 401")
	}
	// scope 不匹配
	code, _ = doJSONAuth(t, *h, "GET", "/api/stream/"+item.ID.String()+"/screenshot?mt="+mt, "", "")
	if code != 401 {
		t.Errorf("wrong scope status = %d, want 401", code)
	}
	// item 不匹配
	other := model.Item{ID: uuid.New(), Kind: "movie", Path: "o.mkv", Title: "O", Available: true, Metadata: model.JSONMap{}}
	db.Create(&other)
	code, _ = doJSONAuth(t, *h, "GET", "/api/stream/"+other.ID.String()+"/direct?mt="+mt, "", "")
	if code != 401 {
		t.Errorf("wrong item status = %d, want 401", code)
	}
	// 无任何凭证
	code, _ = doJSONAuth(t, *h, "GET", "/api/stream/"+item.ID.String()+"/direct", "", "")
	if code != 401 {
		t.Errorf("no auth status = %d, want 401", code)
	}
	// hls 令牌：尚无转码文件时应 404（说明已通过鉴权）而不是 401
	code, hres := doJSONAuth(t, *h, "POST", "/api/media/token",
		`{"item_id":"`+item.ID.String()+`","scope":"hls"}`, access)
	if code != 200 {
		t.Fatalf("hls token = %d %v", code, hres)
	}
	code, _ = doJSONAuth(t, *h, "GET", "/api/stream/"+item.ID.String()+"/hls/index.m3u8?mt="+hres["token"].(string), "", "")
	if code != 404 {
		t.Errorf("hls without transcode status = %d, want 404", code)
	}
}

func TestAuthRequiredReturns401(t *testing.T) {
	h, _ := setupAuthServer(t)
	code, res := doJSONAuth(t, *h, "GET", "/api/library/movies", "", "")
	if code != 401 {
		t.Fatalf("no token status = %d, want 401: %v", code, res)
	}
	code, _ = doJSONAuth(t, *h, "GET", "/api/library/movies", "", "garbage-token")
	if code != 401 {
		t.Errorf("bad token status = %d, want 401", code)
	}
}

func TestRegisterLoginMeRefresh(t *testing.T) {
	h, _ := setupAuthServer(t)

	// 注册
	access, refresh := registerUser(t, *h, "alice", "pass123")
	if access == "" || refresh == "" {
		t.Fatal("empty tokens")
	}

	// me
	code, me := doJSONAuth(t, *h, "GET", "/api/auth/me", "", access)
	if code != 200 || me["username"] != "alice" {
		t.Fatalf("me = %d %v", code, me)
	}

	// 重复用户名 409
	code, _ = doJSONAuth(t, *h, "POST", "/api/auth/register", `{"username":"alice","password":"pass123"}`, "")
	if code != 409 {
		t.Errorf("duplicate register status = %d, want 409", code)
	}

	// 错误密码 401
	code, _ = doJSONAuth(t, *h, "POST", "/api/auth/login", `{"username":"alice","password":"wrong"}`, "")
	if code != 401 {
		t.Errorf("wrong password status = %d, want 401", code)
	}

	// 正确登录
	code, login := doJSONAuth(t, *h, "POST", "/api/auth/login", `{"username":"alice","password":"pass123"}`, "")
	if code != 200 || login["access_token"] == "" {
		t.Fatalf("login = %d %v", code, login)
	}

	// refresh 换新 token
	code, ref := doJSONAuth(t, *h, "POST", "/api/auth/refresh", `{"refresh_token":"`+refresh+`"}`, "")
	if code != 200 || ref["access_token"] == "" {
		t.Fatalf("refresh = %d %v", code, ref)
	}

	// 用 access 当 refresh 应失败
	code, _ = doJSONAuth(t, *h, "POST", "/api/auth/refresh", `{"refresh_token":"`+access+`"}`, "")
	if code != 401 {
		t.Errorf("access as refresh status = %d, want 401", code)
	}

	// 注册参数校验
	for _, body := range []string{
		`{"username":"ab","password":"pass123"}`,  // 用户名太短
		`{"username":"bob","password":"123"}`,     // 密码太短
		`{"username":"x y","password":"pass123"}`, // 含空格
	} {
		if code, _ := doJSONAuth(t, *h, "POST", "/api/auth/register", body, ""); code != 400 {
			t.Errorf("register %s status = %d, want 400", body, code)
		}
	}
}

func TestFirstUserIsAdmin(t *testing.T) {
	h, _ := setupAuthServer(t)
	access, _ := registerUser(t, *h, "first", "pass123")
	_, me := doJSONAuth(t, *h, "GET", "/api/auth/me", "", access)
	if me["role"] != "admin" {
		t.Errorf("first user role = %v, want admin", me["role"])
	}
	access2, _ := registerUser(t, *h, "second", "pass123")
	_, me2 := doJSONAuth(t, *h, "GET", "/api/auth/me", "", access2)
	if me2["role"] != "member" {
		t.Errorf("second user role = %v, want member", me2["role"])
	}
}

func TestStateIsolatedByUser(t *testing.T) {
	h, db := setupAuthServer(t)
	item := model.Item{ID: uuid.New(), Kind: "movie", Path: "m.mkv", Title: "M", Available: true, Metadata: model.JSONMap{}}
	db.Create(&item)

	a1, _ := registerUser(t, *h, "user_a", "pass123")
	a2, _ := registerUser(t, *h, "user_b", "pass123")

	// 用户 A 写进度
	body := `{"position_ms":30000,"duration_ms":100000}`
	code, _ := doJSONAuth(t, *h, "PUT", "/api/playback/"+item.ID.String()+"/state", body, a1)
	if code != 200 {
		t.Fatalf("A put status = %d", code)
	}
	// 用户 B 读进度应为空
	code, stB := doJSONAuth(t, *h, "GET", "/api/playback/"+item.ID.String()+"/state", "", a2)
	if code != 200 || stB["position_ms"] != float64(0) {
		t.Errorf("B sees A's state: %v", stB)
	}
	// 用户 A 读到 30s
	_, stA := doJSONAuth(t, *h, "GET", "/api/playback/"+item.ID.String()+"/state", "", a1)
	if stA["position_ms"] != float64(30000) {
		t.Errorf("A state = %v", stA)
	}
}

func TestSyncPushPullAndIdempotency(t *testing.T) {
	h, db := setupAuthServer(t)
	item := model.Item{ID: uuid.New(), Kind: "movie", Path: "m.mkv", Title: "M", Available: true, Metadata: model.JSONMap{}}
	db.Create(&item)

	a1, _ := registerUser(t, *h, "syncuser", "pass123")
	opID := uuid.NewString()
	pushBody := `{"device_id":"dev-a","ops":[{"op_id":"` + opID + `","entity":"user_media_state","entity_id":"` + item.ID.String() + `","op":"upsert","payload":{"position_ms":45000,"duration_ms":100000}}]}`
	code, res := doJSONAuth(t, *h, "POST", "/api/sync/push", pushBody, a1)
	if code != 200 {
		t.Fatalf("push status = %d res = %v", code, res)
	}
	if len(res["applied"].([]any)) != 1 {
		t.Fatalf("applied = %v", res["applied"])
	}

	// 重复推送同 op_id 幂等
	code, res2 := doJSONAuth(t, *h, "POST", "/api/sync/push", pushBody, a1)
	if code != 200 || len(res2["applied"].([]any)) != 1 {
		t.Errorf("duplicate push = %d %v", code, res2)
	}
	var state model.UserMediaState
	db.First(&state, "item_id = ?", item.ID)
	if state.PositionMs != 45000 || state.Version != 1 {
		t.Errorf("state after duplicate = %+v (version should stay 1)", state)
	}

	// pull 拿变更
	code, pull := doJSONAuth(t, *h, "GET", "/api/sync/pull?since=0", "", a1)
	if code != 200 {
		t.Fatalf("pull status = %d", code)
	}
	changes := pull["changes"].([]any)
	if len(changes) != 1 {
		t.Fatalf("changes = %d, want 1", len(changes))
	}
	cursor := pull["cursor"].(float64)
	if cursor <= 0 {
		t.Errorf("cursor = %v", cursor)
	}
	// 用 cursor 再 pull 应为空
	_, pull2 := doJSONAuth(t, *h, "GET", "/api/sync/pull?since="+strings.TrimSuffix(strings.TrimSuffix(jsonNum(cursor), ".0"), ".000000"), "", a1)
	if len(pull2["changes"].([]any)) != 0 {
		t.Errorf("pull after cursor = %v", pull2["changes"])
	}
}

func jsonNum(v float64) string {
	b, _ := json.Marshal(v)
	return string(b)
}

func TestSyncPushVersionConflict(t *testing.T) {
	h, db := setupAuthServer(t)
	item := model.Item{ID: uuid.New(), Kind: "movie", Path: "m.mkv", Title: "M", Available: true, Metadata: model.JSONMap{}}
	db.Create(&item)
	access, _ := registerUser(t, *h, "sync2", "pass123")

	// 先 PUT 一次让 version=1
	doJSONAuth(t, *h, "PUT", "/api/playback/"+item.ID.String()+"/state", `{"position_ms":1000,"duration_ms":10000}`, access)

	// push 带旧 version=99 应冲突
	body := `{"device_id":"dev-b","ops":[{"op_id":"` + uuid.NewString() + `","entity":"user_media_state","entity_id":"` + item.ID.String() + `","op":"upsert","payload":{"position_ms":2000,"version":99}}]}`
	code, res := doJSONAuth(t, *h, "POST", "/api/sync/push", body, access)
	if code != 200 {
		t.Fatalf("push status = %d", code)
	}
	if len(res["conflicts"].([]any)) != 1 {
		t.Fatalf("conflicts = %v, want 1", res["conflicts"])
	}
	conflict := res["conflicts"].([]any)[0].(map[string]any)
	if conflict["current"].(map[string]any)["version"] != float64(1) {
		t.Errorf("conflict current = %v", conflict["current"])
	}
}

func TestSyncPullIsolatedByUser(t *testing.T) {
	h, db := setupAuthServer(t)
	item := model.Item{ID: uuid.New(), Kind: "movie", Path: "m.mkv", Title: "M", Available: true, Metadata: model.JSONMap{}}
	db.Create(&item)
	a1, _ := registerUser(t, *h, "iso1", "pass123")
	a2, _ := registerUser(t, *h, "iso2", "pass123")

	pushBody := `{"device_id":"d","ops":[{"op_id":"` + uuid.NewString() + `","entity":"user_media_state","entity_id":"` + item.ID.String() + `","op":"upsert","payload":{"position_ms":5000}}]}`
	doJSONAuth(t, *h, "POST", "/api/sync/push", pushBody, a1)

	_, pull2 := doJSONAuth(t, *h, "GET", "/api/sync/pull?since=0", "", a2)
	if len(pull2["changes"].([]any)) != 0 {
		t.Errorf("user2 should not see user1 changes: %v", pull2["changes"])
	}
}

func TestDeviceRegisterAndList(t *testing.T) {
	h, _ := setupAuthServer(t)
	access, _ := registerUser(t, *h, "devuser", "pass123")
	body := `{"id":"dev-1","name":"My Phone","platform":"ios"}`
	code, res := doJSONAuth(t, *h, "POST", "/api/sync/devices", body, access)
	if code != 200 || res["id"] != "dev-1" {
		t.Fatalf("register device = %d %v", code, res)
	}
	// 同 id 不同用户应 409
	access2, _ := registerUser(t, *h, "devuser2", "pass123")
	code, _ = doJSONAuth(t, *h, "POST", "/api/sync/devices", body, access2)
	if code != 409 {
		t.Errorf("device taken by another user status = %d, want 409", code)
	}
	_, list := doJSONAuth(t, *h, "GET", "/api/sync/devices", "", access)
	if list["total"] != float64(1) {
		t.Errorf("devices = %v", list)
	}
}

func TestWebSocketSyncBroadcast(t *testing.T) {
	h, db := setupAuthServer(t)
	item := model.Item{ID: uuid.New(), Kind: "movie", Path: "m.mkv", Title: "M", Available: true, Metadata: model.JSONMap{}}
	db.Create(&item)
	access, _ := registerUser(t, *h, "ws_user", "pass123")

	srv := httptest.NewServer(*h)
	defer srv.Close()
	wsURL := "ws" + strings.TrimPrefix(srv.URL, "http") + "/ws/sync?token=" + access

	conn, _, err := websocket.DefaultDialer.Dial(wsURL, nil)
	if err != nil {
		t.Fatalf("ws dial error: %v", err)
	}
	defer conn.Close()
	_ = conn.SetReadDeadline(time.Now().Add(3 * time.Second))

	var hello map[string]any
	if err := conn.ReadJSON(&hello); err != nil {
		t.Fatalf("read hello: %v", err)
	}
	if hello["type"] != "hello" {
		t.Errorf("hello = %v", hello)
	}

	// 另一路 HTTP push（模拟另一设备）应广播 change
	pushBody := `{"device_id":"dev-other","ops":[{"op_id":"` + uuid.NewString() + `","entity":"user_media_state","entity_id":"` + item.ID.String() + `","op":"upsert","payload":{"position_ms":7000,"duration_ms":10000}}]}`
	req, _ := http.NewRequest("POST", srv.URL+"/api/sync/push", bytes.NewBufferString(pushBody))
	req.Header.Set("Content-Type", "application/json")
	req.Header.Set("Authorization", "Bearer "+access)
	resp, err := http.DefaultClient.Do(req)
	if err != nil {
		t.Fatalf("push error: %v", err)
	}
	resp.Body.Close()

	var event map[string]any
	if err := conn.ReadJSON(&event); err != nil {
		t.Fatalf("read change event: %v", err)
	}
	if event["type"] != "change" || event["entity"] != "user_media_state" || event["entity_id"] != item.ID.String() {
		t.Errorf("event = %v", event)
	}
}

func TestWebSocketRejectsNoToken(t *testing.T) {
	h, _ := setupAuthServer(t)
	srv := httptest.NewServer(*h)
	defer srv.Close()
	wsURL := "ws" + strings.TrimPrefix(srv.URL, "http") + "/ws/sync"
	_, resp, err := websocket.DefaultDialer.Dial(wsURL, nil)
	if err == nil {
		t.Fatal("ws without token should fail")
	}
	if resp == nil || resp.StatusCode != 401 {
		t.Errorf("ws no token status = %v, want 401", resp)
	}
}
