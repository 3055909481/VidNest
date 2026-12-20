package api

import (
	"testing"

	"github.com/google/uuid"
	"github.com/3055909481/VidNest/server/internal/model"
)

func TestRBAC_AdminVsMember(t *testing.T) {
	h, db := setupAuthServer(t)
	adminAccess, _ := registerUser(t, *h, "root_admin", "pass123")
	memberAccess, _ := registerUser(t, *h, "normal_user", "pass123")

	// 校验角色
	_, meAdmin := doJSONAuth(t, *h, "GET", "/api/auth/me", "", adminAccess)
	_, meMember := doJSONAuth(t, *h, "GET", "/api/auth/me", "", memberAccess)
	if meAdmin["role"] != "admin" || meMember["role"] != "member" {
		t.Fatalf("roles admin=%v member=%v", meAdmin["role"], meMember["role"])
	}

	// member 不能管理媒体源
	body := `{"kind":"local","name":"s","config":{"root":"/media"}}`
	if code, _ := doJSONAuth(t, *h, "POST", "/api/sources", body, memberAccess); code != 403 {
		t.Errorf("member create source status = %d, want 403", code)
	}
	if code, _ := doJSONAuth(t, *h, "GET", "/api/sources", "", memberAccess); code != 403 {
		t.Errorf("member list sources status = %d, want 403", code)
	}
	if code, _ := doJSONAuth(t, *h, "POST", "/api/metadata/scrape", "", memberAccess); code != 403 {
		t.Errorf("member scrape status = %d, want 403", code)
	}
	if code, _ := doJSONAuth(t, *h, "POST", "/api/search/reindex", "", memberAccess); code != 403 {
		t.Errorf("member reindex status = %d, want 403", code)
	}

	// admin 可以
	if code, res := doJSONAuth(t, *h, "POST", "/api/sources", body, adminAccess); code != 201 {
		t.Errorf("admin create source status = %d body = %v", code, res)
	}
	if code, _ := doJSONAuth(t, *h, "GET", "/api/sources", "", adminAccess); code != 200 {
		t.Errorf("admin list sources status = %d", code)
	}

	// member 可以浏览媒体库、保存播放进度、同步
	item := model.Item{ID: uuid.New(), Kind: "movie", Path: "m.mkv", Title: "M", Available: true, Metadata: model.JSONMap{}}
	db.Create(&item)
	if code, _ := doJSONAuth(t, *h, "GET", "/api/library/movies", "", memberAccess); code != 200 {
		t.Errorf("member movies status = %d, want 200", code)
	}
	if code, _ := doJSONAuth(t, *h, "PUT", "/api/playback/"+item.ID.String()+"/state", `{"position_ms":1000,"duration_ms":5000}`, memberAccess); code != 200 {
		t.Errorf("member put state status = %d, want 200", code)
	}
	if code, _ := doJSONAuth(t, *h, "GET", "/api/sync/pull?since=0", "", memberAccess); code != 200 {
		t.Errorf("member sync pull status = %d, want 200", code)
	}
	if code, _ := doJSONAuth(t, *h, "GET", "/api/stream/"+item.ID.String()+"/probe", "", memberAccess); code == 403 {
		t.Errorf("member probe should not be admin-blocked, got 403")
	}
}

func TestRBAC_DevModeFallbackIsAdmin(t *testing.T) {
	// auth.required=false（setupTestServer）降级用户视为 admin，管理端点可用
	h, _ := setupTestServer(t)
	body := `{"kind":"local","name":"dev","config":{"root":"/tmp"}}`
	if code, _ := doJSONAuth(t, *h, "POST", "/api/sources", body, ""); code != 201 {
		t.Errorf("dev-mode create source status = %d, want 201", code)
	}
}

func TestCapabilitiesEndpoint(t *testing.T) {
	h, _ := setupTestServer(t)
	code, body := doJSON(t, *h, "GET", "/api/system/capabilities", "")
	if code != 200 {
		t.Fatalf("capabilities status = %d body = %v", code, body)
	}
	if body["default_encoder"] == nil {
		t.Errorf("missing default_encoder: %v", body)
	}
	encs, ok := body["encoders"].([]any)
	if !ok || len(encs) == 0 {
		t.Errorf("encoders = %v", body["encoders"])
	}
}

func TestRBAC_MemberCannotDeleteSource(t *testing.T) {
	h, _ := setupAuthServer(t)
	adminAccess, _ := registerUser(t, *h, "del_admin", "pass123")
	memberAccess, _ := registerUser(t, *h, "del_member", "pass123")
	body := `{"kind":"local","name":"s","config":{"root":"/media"}}`
	_, res := doJSONAuth(t, *h, "POST", "/api/sources", body, adminAccess)
	id := res["id"].(string)
	if code, _ := doJSONAuth(t, *h, "DELETE", "/api/sources/"+id, "", memberAccess); code != 403 {
		t.Errorf("member delete source status = %d, want 403", code)
	}
	if code, _ := doJSONAuth(t, *h, "DELETE", "/api/sources/"+id, "", adminAccess); code != 200 {
		t.Errorf("admin delete source status = %d, want 200", code)
	}
}
