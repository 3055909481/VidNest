package api

import (
	"net/http"
	"net/url"
	"strings"
	"testing"
)

func TestConfigSyncIsolationAndVersioning(t *testing.T) {
	app, _, _ := newTestApp(t, nil)
	h := app.Router().Handler
	registerUser(t, h, "cfg_admin", "pass123")
	a, _ := registerUser(t, h, "cfg_a", "pass123")
	b, _ := registerUser(t, h, "cfg_b", "pass123")

	// 写入配置
	code, res := doJSONAuth(t, h, "PUT", "/api/config/file_sources",
		`{"payload":{"items":[{"name":"我的NAS","kind":"webdav"}]},"device_id":"dev-a"}`, a)
	if code != http.StatusOK || res["version"] != float64(1) {
		t.Fatalf("put config = %d %v", code, res)
	}
	// 同用户可读
	code, got := doJSONAuth(t, h, "GET", "/api/config/file_sources", "", a)
	if code != http.StatusOK || got["key"] != "file_sources" {
		t.Fatalf("get config = %d %v", code, got)
	}
	payload := got["payload"].(map[string]any)
	if _, ok := payload["items"]; !ok {
		t.Errorf("payload lost: %v", payload)
	}
	// 另一用户不可见
	if code, _ := doJSONAuth(t, h, "GET", "/api/config/file_sources", "", b); code != http.StatusNotFound {
		t.Errorf("other user config = %d, want 404", code)
	}
	if _, list := doJSONAuth(t, h, "GET", "/api/config", "", b); list["total"] != float64(0) {
		t.Errorf("other user config list = %v", list)
	}

	// 用旧 version 更新 → 409
	code, conflict := doJSONAuth(t, h, "PUT", "/api/config/file_sources",
		`{"payload":{},"version":0}`, a)
	if code != http.StatusConflict {
		t.Errorf("stale version = %d %v, want 409", code, conflict)
	}
	// 用正确 version 更新 → v2
	code, res = doJSONAuth(t, h, "PUT", "/api/config/file_sources",
		`{"payload":{"items":[]},"version":1,"device_id":"dev-a"}`, a)
	if code != http.StatusOK || res["version"] != float64(2) {
		t.Errorf("versioned update = %d %v", code, res)
	}

	// 变更进入 pull 流
	_, pulled := doJSONAuth(t, h, "GET", "/api/sync/pull?since=0", "", a)
	changes := pulled["changes"].([]any)
	found := false
	for _, c := range changes {
		m := c.(map[string]any)
		if m["entity"] == "config" && m["entity_id"] == "file_sources" && m["op"] == "upsert" {
			found = true
		}
	}
	if !found {
		t.Errorf("config change not in sync pull: %v", changes)
	}
	// 删除也进入 pull 流
	if code, _ := doJSONAuth(t, h, "DELETE", "/api/config/file_sources", "", a); code != http.StatusOK {
		t.Errorf("delete config = %d", code)
	}
	_, pulled = doJSONAuth(t, h, "GET", "/api/sync/pull?since=0", "", a)
	for _, c := range pulled["changes"].([]any) {
		m := c.(map[string]any)
		if m["entity"] == "config" && m["op"] == "delete" {
			return
		}
	}
	t.Error("config delete not in sync pull")
}

func TestConfigSyncSwitchAndValidation(t *testing.T) {
	app, _, _ := newTestApp(t, nil)
	h := app.Router().Handler
	registerUser(t, h, "cfg_admin2", "pass123")
	a, _ := registerUser(t, h, "cfg_a2", "pass123")

	// 关闭同步：仅提交设备可见，不进 pull 流
	code, res := doJSONAuth(t, h, "PUT", "/api/config/private_servers",
		`{"payload":{"x":1},"sync_enabled":false,"device_id":"dev-private"}`, a)
	if code != http.StatusOK || res["sync_enabled"] != false {
		t.Fatalf("private put = %d %v", code, res)
	}
	if code, _ := doJSONAuth(t, h, "GET", "/api/config/private_servers", "", a); code != http.StatusNotFound {
		t.Errorf("private config visible without device id = %d, want 404", code)
	}
	if code, _ := doJSONAuth(t, h, "GET", "/api/config/private_servers?device_id=dev-private", "", a); code != http.StatusOK {
		t.Errorf("private config invisible to owning device = %d", code)
	}
	_, list := doJSONAuth(t, h, "GET", "/api/config", "", a)
	if list["total"] != float64(0) {
		t.Errorf("private config should be hidden from list: %v", list)
	}
	_, list = doJSONAuth(t, h, "GET", "/api/config?device_id=dev-private", "", a)
	if list["total"] != float64(1) {
		t.Errorf("private config missing for owning device: %v", list)
	}
	_, pulled := doJSONAuth(t, h, "GET", "/api/sync/pull?since=0", "", a)
	if len(pulled["changes"].([]any)) != 0 {
		t.Errorf("private config should not produce sync changes: %v", pulled)
	}

	// key 校验
	for _, key := range []string{"../evil", "Bad Key", strings.Repeat("a", 100)} {
		if code, _ := doJSONAuth(t, h, "PUT", "/api/config/"+url.PathEscape(key), `{"payload":{}}`, a); code != http.StatusBadRequest && code != http.StatusNotFound {
			t.Errorf("invalid key %q = %d", key, code)
		}
	}
	// 未认证
	if code, _ := doJSONAuth(t, h, "GET", "/api/config", "", ""); code != http.StatusUnauthorized {
		t.Errorf("unauthenticated config = %d, want 401", code)
	}
}
