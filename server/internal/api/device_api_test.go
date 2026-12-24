package api

import (
	"net/http"
	"net/url"
	"regexp"
	"testing"
	"time"

	"github.com/3055909481/VidNest/server/internal/model"
)

var userCodePattern = regexp.MustCompile(`^[A-HJ-NP-Z2-9]{4}-[A-HJ-NP-Z2-9]{4}$`)

func createTestDeviceCode(t *testing.T, h http.Handler, body string) map[string]any {
	t.Helper()
	code, res := doJSONAuth(t, h, "POST", "/api/auth/device/code", body, "")
	if code != http.StatusOK {
		t.Fatalf("create device code status = %d body = %v", code, res)
	}
	return res
}

func pollDeviceToken(t *testing.T, h http.Handler, deviceCode string) (int, map[string]any) {
	t.Helper()
	return doJSONAuth(t, h, "GET", "/api/auth/device/token?device_code="+url.QueryEscape(deviceCode), "", "")
}

func TestDeviceCodePairingFlow(t *testing.T) {
	h, _ := setupAuthServer(t)
	access, _ := registerUser(t, *h, "alice", "pass123")

	res := createTestDeviceCode(t, *h, `{"device_id":"tv-1","device_name":"客厅电视","platform":"android-tv"}`)
	deviceCode := res["device_code"].(string)
	userCode := res["user_code"].(string)
	if len(deviceCode) < 32 {
		t.Fatalf("device_code too short: %q", deviceCode)
	}
	if !userCodePattern.MatchString(userCode) {
		t.Fatalf("user_code format = %q", userCode)
	}
	verify := res["verification_uri"].(string)
	complete := res["verification_uri_complete"].(string)
	if verify == "" || complete != verify+"?code="+url.QueryEscape(userCode) {
		t.Fatalf("verification uri mismatch: %q / %q", verify, complete)
	}
	if int(res["expires_in"].(float64)) != int(deviceCodeTTL.Seconds()) {
		t.Errorf("expires_in = %v", res["expires_in"])
	}
	if int(res["interval"].(float64)) != deviceCodePollInterval {
		t.Errorf("interval = %v", res["interval"])
	}

	// 未授权前轮询 → authorization_pending
	code, pending := pollDeviceToken(t, *h, deviceCode)
	if code != http.StatusBadRequest || pending["error"] != "authorization_pending" {
		t.Fatalf("pending poll = %d %v", code, pending)
	}

	// 需要登录的 inspect / approve 未带 token → 401
	if code, _ := doJSONAuth(t, *h, "GET", "/api/auth/device/inspect?user_code="+url.QueryEscape(userCode), "", ""); code != http.StatusUnauthorized {
		t.Fatalf("inspect without auth = %d, want 401", code)
	}
	if code, _ := doJSONAuth(t, *h, "POST", "/api/auth/device/approve", `{"user_code":"`+userCode+`"}`, ""); code != http.StatusUnauthorized {
		t.Fatalf("approve without auth = %d, want 401", code)
	}

	// 手机确认页查看设备信息（大小写/无连字符也应识别）
	loose := string(userCode[0]) + string(userCode[1]) + string(userCode[2]) + string(userCode[3]) + string(userCode[5]) + string(userCode[6]) + string(userCode[7]) + string(userCode[8])
	code, info := doJSONAuth(t, *h, "GET", "/api/auth/device/inspect?user_code="+url.QueryEscape(loose), "", access)
	if code != http.StatusOK || info["device_name"] != "客厅电视" || info["platform"] != "android-tv" {
		t.Fatalf("inspect = %d %v", code, info)
	}

	// 错误短码 → 404
	if code, _ := doJSONAuth(t, *h, "POST", "/api/auth/device/approve", `{"user_code":"ZZZZ-9999"}`, access); code != http.StatusNotFound {
		t.Fatalf("approve wrong code = %d, want 404", code)
	}

	// 正确短码（小写 + 无连字符）→ 授权成功
	if code, out := doJSONAuth(t, *h, "POST", "/api/auth/device/approve", `{"user_code":"`+loose+`"}`, access); code != http.StatusOK || out["approved"] != true {
		t.Fatalf("approve = %d %v", code, out)
	}

	// TV 轮询拿到会话 token
	code, tok := pollDeviceToken(t, *h, deviceCode)
	if code != http.StatusOK {
		t.Fatalf("poll after approve = %d %v", code, tok)
	}
	if tok["access_token"] == "" || tok["refresh_token"] == "" {
		t.Fatalf("missing tokens: %v", tok)
	}
	if u, ok := tok["user"].(map[string]any); !ok || u["username"] != "alice" {
		t.Fatalf("user mismatch: %v", tok["user"])
	}

	// 换到的 access token 可正常访问受保护接口
	tvAccess := tok["access_token"].(string)
	if code, me := doJSONAuth(t, *h, "GET", "/api/auth/me", "", tvAccess); code != http.StatusOK || me["username"] != "alice" {
		t.Fatalf("me with pair token = %d %v", code, me)
	}
	if code, _ := doJSONAuth(t, *h, "GET", "/api/config", "", tvAccess); code != http.StatusOK {
		t.Fatalf("config with pair token = %d, want 200", code)
	}

	// 一次性：device_code 消费后再次轮询失败
	code, again := pollDeviceToken(t, *h, deviceCode)
	if code != http.StatusBadRequest || again["error"] != "invalid_grant" {
		t.Fatalf("reuse device code = %d %v", code, again)
	}

	// 已消费后 inspect 也不可再查到
	if code, _ := doJSONAuth(t, *h, "GET", "/api/auth/device/inspect?user_code="+url.QueryEscape(userCode), "", access); code != http.StatusNotFound {
		t.Fatalf("inspect after consume = %d, want 404", code)
	}
}

func TestDeviceCodeDenyAndExpire(t *testing.T) {
	h, db := setupAuthServer(t)
	access, _ := registerUser(t, *h, "bob", "pass123")

	// 拒绝授权
	res := createTestDeviceCode(t, *h, `{"device_name":"卧室盒子","platform":"android"}`)
	deviceCode := res["device_code"].(string)
	userCode := res["user_code"].(string)
	if code, out := doJSONAuth(t, *h, "POST", "/api/auth/device/approve", `{"user_code":"`+userCode+`","deny":true}`, access); code != http.StatusOK || out["approved"] != false {
		t.Fatalf("deny approve = %d %v", code, out)
	}
	if code, out := pollDeviceToken(t, *h, deviceCode); code != http.StatusBadRequest || out["error"] != "access_denied" {
		t.Fatalf("poll denied = %d %v", code, out)
	}
	if code, _ := doJSONAuth(t, *h, "GET", "/api/auth/device/inspect?user_code="+url.QueryEscape(userCode), "", access); code != http.StatusNotFound {
		t.Fatalf("inspect denied = %d, want 404", code)
	}

	// 过期短码不可确认，轮询返回 expired_token
	res2 := createTestDeviceCode(t, *h, `{"device_name":"过期设备","platform":"android-tv"}`)
	deviceCode2 := res2["device_code"].(string)
	userCode2 := res2["user_code"].(string)
	if err := db.Model(&model.DeviceCode{}).Where("user_code = ?", userCode2).Update("expires_at", time.Now().Add(-time.Second)).Error; err != nil {
		t.Fatal(err)
	}
	if code, out := pollDeviceToken(t, *h, deviceCode2); code != http.StatusBadRequest || out["error"] != "expired_token" {
		t.Fatalf("poll expired = %d %v", code, out)
	}
	if code, _ := doJSONAuth(t, *h, "POST", "/api/auth/device/approve", `{"user_code":"`+userCode2+`"}`, access); code != http.StatusNotFound {
		t.Fatalf("approve expired = %d, want 404", code)
	}

	// 无效 device_code
	if code, out := pollDeviceToken(t, *h, "not-a-real-code"); code != http.StatusBadRequest || out["error"] != "invalid_grant" {
		t.Fatalf("poll unknown = %d %v", code, out)
	}
}

func TestNormalizeUserCodeAndValidation(t *testing.T) {
	if got := normalizeUserCode(" abcd-efgh "); got != "ABCD-EFGH" {
		t.Errorf("normalize = %q", got)
	}
	if got := normalizeUserCode("abcdefgh"); got != "ABCD-EFGH" {
		t.Errorf("normalize no hyphen = %q", got)
	}
	if !validUserCodeFormat("ABCD-EFGH") {
		t.Errorf("ABCD-EFGH should be valid")
	}
	if validUserCodeFormat("ABCD-EFG0") {
		t.Errorf("zero should be invalid")
	}
	if validUserCodeFormat("ABCDEFGH") {
		t.Errorf("missing hyphen should be invalid format")
	}
}
