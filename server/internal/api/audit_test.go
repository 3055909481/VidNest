package api

import (
	"strings"
	"testing"
)

func TestSourceSecretsRedacted(t *testing.T) {
	h, _ := setupTestServer(t)
	createBody := `{"kind":"webdav","name":"dav","config":{"url":"http://example.com/dav","username":"u","password":"supersecret","token":"tok123"}}`
	code, res := doJSON(t, *h, "POST", "/api/sources", createBody)
	if code != 201 {
		t.Fatalf("create status = %d body = %v", code, res)
	}
	cfg := res["config"].(map[string]any)
	if cfg["password"] != "***" {
		t.Errorf("create response password = %v, want ***", cfg["password"])
	}
	id := res["id"].(string)

	code, res = doJSON(t, *h, "GET", "/api/sources/"+id, "")
	if code != 200 {
		t.Fatalf("get status = %d", code)
	}
	cfg = res["config"].(map[string]any)
	if cfg["password"] != "***" || cfg["token"] != "***" {
		t.Errorf("get response not redacted: %v", cfg)
	}

	code, res = doJSON(t, *h, "GET", "/api/sources", "")
	if code != 200 {
		t.Fatalf("list status = %d", code)
	}
	items := res["items"].([]any)
	cfg = items[0].(map[string]any)["config"].(map[string]any)
	if cfg["password"] != "***" {
		t.Errorf("list response not redacted: %v", cfg)
	}
}

func TestUpdateSourceKeepsSecretWhenPlaceholder(t *testing.T) {
	h, db := setupTestServer(t)
	createBody := `{"kind":"webdav","name":"dav","config":{"url":"http://example.com/dav","password":"supersecret"}}`
	_, res := doJSON(t, *h, "POST", "/api/sources", createBody)
	id := res["id"].(string)

	// 客户端回传脱敏配置：password=*** 应保留旧值，只改 username
	upd := `{"config":{"url":"http://example.com/dav","username":"newuser","password":"***"}}`
	code, _ := doJSON(t, *h, "PUT", "/api/sources/"+id, upd)
	if code != 200 {
		t.Fatalf("update status = %d", code)
	}
	var cfgRaw string
	db.Raw("SELECT config FROM media_sources WHERE id = ?", id).Scan(&cfgRaw)
	if !strings.Contains(cfgRaw, "supersecret") {
		t.Errorf("stored config lost password: %s", cfgRaw)
	}
}

func TestUpdateSourceInvalidConfigRejected(t *testing.T) {
	h, _ := setupTestServer(t)
	_, res := doJSON(t, *h, "POST", "/api/sources", `{"kind":"local","name":"s","config":{"root":"/media"}}`)
	id := res["id"].(string)
	code, _ := doJSON(t, *h, "PUT", "/api/sources/"+id, `{"config":{"root":""}}`)
	if code != 400 {
		t.Errorf("invalid config update status = %d, want 400", code)
	}
}
