package api

import (
	"encoding/base64"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"

	"github.com/3055909481/VidNest/server/internal/config"
)

func TestValidateBridgeTarget(t *testing.T) {
	ok := []string{
		"http://192.168.1.10:5244/api/fs/list",
		"https://dav.jianguoyun.com/dav/",
		"http://nas.local:8096/Items",
	}
	for _, raw := range ok {
		if _, err := validateBridgeTarget(raw, false); err != nil {
			t.Errorf("should allow %s: %v", raw, err)
		}
	}
	bad := []string{
		"", "ftp://192.168.1.10/x", "file:///etc/passwd",
		"http://127.0.0.1:8080/api/config", "http://localhost:5244",
		"http://169.254.169.254/latest/meta-data", "http://metadata.google.internal/",
		"http://100.100.100.200/latest/meta-data", "http://user:pass@192.168.1.10/dav",
		"http://[::1]:8080/", "://bad",
	}
	for _, raw := range bad {
		if _, err := validateBridgeTarget(raw, false); err == nil {
			t.Errorf("should reject %s", raw)
		}
	}
	if _, err := validateBridgeTarget("http://127.0.0.1:5244/dav", true); err != nil {
		t.Errorf("allow_loopback should permit loopback: %v", err)
	}
}

func TestFilterBridgeHeaders(t *testing.T) {
	in := map[string]string{
		"Authorization": "Basic eA==", "Depth": "1", "X-Emby-Token": "tk",
		"Host": "evil.example", "Cookie": "session=x", "X-Evil": "1", "": "x",
	}
	out := filterBridgeHeaders(in)
	if out["Authorization"] != "Basic eA==" || out["Depth"] != "1" || out["X-Emby-Token"] != "tk" {
		t.Fatalf("allowed headers lost: %v", out)
	}
	if len(out) != 3 {
		t.Fatalf("unexpected headers forwarded: %v", out)
	}
}

func TestBridgeTicketSealOpen(t *testing.T) {
	app, _, _ := newTestApp(t, nil)
	tok, err := app.sealTicket(bridgeTicket{URL: "http://192.168.1.10/dav/a.mkv", Exp: time.Now().Add(time.Hour).Unix()})
	if err != nil {
		t.Fatal(err)
	}
	got, err := app.openTicket(tok)
	if err != nil || got.URL != "http://192.168.1.10/dav/a.mkv" {
		t.Fatalf("open = %v, %v", got, err)
	}
	expired, _ := app.sealTicket(bridgeTicket{URL: "x", Exp: time.Now().Add(-time.Second).Unix()})
	if _, err := app.openTicket(expired); err == nil {
		t.Error("expired ticket accepted")
	}
	if _, err := app.openTicket(tok + "tampered"); err == nil {
		t.Error("tampered ticket accepted")
	}
	if _, err := app.openTicket(""); err == nil {
		t.Error("empty ticket accepted")
	}
	// 不同密钥不能解开
	other, _, _ := newTestApp(t, func(c *config.Config) { c.JWT.Secret = "another-secret" })
	if _, err := other.openTicket(tok); err == nil {
		t.Error("ticket from another server accepted")
	}
}

func bridgeTestApp(t *testing.T) (*Server, http.Handler, string) {
	t.Helper()
	app, _, _ := newTestApp(t, func(c *config.Config) { c.Bridge.AllowLoopback = true })
	h := app.Router().Handler
	access, _ := registerUser(t, h, "bridgeuser", "pass123")
	return app, h, access
}

func TestBridgeHTTPForwardsAndFilters(t *testing.T) {
	_, h, token := bridgeTestApp(t)
	var gotMethod, gotAuth, gotDepth, gotUA string
	up := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		gotMethod, gotAuth, gotDepth, gotUA = r.Method, r.Header.Get("Authorization"), r.Header.Get("Depth"), r.Header.Get("User-Agent")
		w.Header().Set("Content-Type", "application/xml")
		w.WriteHeader(http.StatusMultiStatus)
		_, _ = w.Write([]byte(`<D:multistatus xmlns:D="DAV:"><D:response/></D:multistatus>`))
	}))
	defer up.Close()

	reqBody, _ := json.Marshal(bridgeHTTPRequest{
		URL: up.URL + "/dav/", Method: "PROPFIND",
		Headers: map[string]string{"Authorization": "Basic eA==", "Depth": "1", "Cookie": "session=x", "Host": "evil"},
		Body:    base64.StdEncoding.EncodeToString([]byte(`<?xml version="1.0"?>`)),
	})
	code, res := doJSONAuth(t, h, "POST", "/api/bridge/http", string(reqBody), token)
	if code != http.StatusOK {
		t.Fatalf("bridge http = %d %v", code, res)
	}
	if res["status"] != float64(http.StatusMultiStatus) {
		t.Fatalf("upstream status lost: %v", res)
	}
	decoded, err := base64.StdEncoding.DecodeString(res["body_base64"].(string))
	if err != nil || !strings.Contains(string(decoded), "multistatus") {
		t.Fatalf("body = %q, %v", decoded, err)
	}
	if gotMethod != "PROPFIND" || gotAuth != "Basic eA==" || gotDepth != "1" {
		t.Fatalf("upstream got method=%s auth=%s depth=%s", gotMethod, gotAuth, gotDepth)
	}
	if gotUA != "VidHub/1.0.0" {
		t.Fatalf("identity UA lost: %q", gotUA)
	}
	headers := res["headers"].(map[string]any)
	if headers["Content-Type"] != "application/xml" {
		t.Fatalf("upstream headers lost: %v", headers)
	}
}

func TestBridgeHTTPRejects(t *testing.T) {
	_, h, token := bridgeTestApp(t)
	cases := []struct{ body, want string }{
		{`{"url":"http://169.254.169.254/latest/meta-data","method":"GET"}`, "元数据"},
		{`{"url":"http://192.168.1.10/x","method":"DELETE"}`, "请求方法"},
		{`{"url":"file:///etc/passwd","method":"GET"}`, "http/https"},
		{`{"url":"http://192.168.1.10/x","method":"GET","body":"!!!"}`, "base64"},
	}
	for _, c := range cases {
		code, res := doJSONAuth(t, h, "POST", "/api/bridge/http", c.body, token)
		if code != http.StatusBadRequest || !strings.Contains(res["error"].(string), c.want) {
			t.Errorf("body %s => %d %v, want 400 containing %q", c.body, code, res, c.want)
		}
	}
}

func TestBridgeHTTPAnonymousAllowed(t *testing.T) {
	// 未登录也要能连自己的 NAS/网盘：连接桥是公开转发端点，靠 SSRF/白名单/限额防护
	_, h, _ := bridgeTestApp(t)
	up := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
		_, _ = w.Write([]byte("ok"))
	}))
	defer up.Close()
	body, _ := json.Marshal(bridgeHTTPRequest{URL: up.URL, Method: "GET"})
	code, res := doJSONAuth(t, h, "POST", "/api/bridge/http", string(body), "")
	if code != http.StatusOK || res["status"] != float64(http.StatusOK) {
		t.Fatalf("anonymous bridge = %d %v, want 200", code, res)
	}
}

func TestBridgeSignAndStreamRange(t *testing.T) {
	_, h, token := bridgeTestApp(t)
	var gotRange, gotAuth string
	up := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		gotRange, gotAuth = r.Header.Get("Range"), r.Header.Get("Authorization")
		w.Header().Set("Content-Type", "video/mp4")
		w.Header().Set("Accept-Ranges", "bytes")
		if gotRange != "" {
			w.Header().Set("Content-Range", "bytes 0-3/8")
			w.WriteHeader(http.StatusPartialContent)
			_, _ = w.Write([]byte("0123"))
			return
		}
		_, _ = w.Write([]byte("01234567"))
	}))
	defer up.Close()

	signBody, _ := json.Marshal(map[string]any{
		"url": up.URL + "/dav/a.mp4", "headers": map[string]string{"Authorization": "Basic eA==", "Cookie": "nope"},
	})
	code, res := doJSONAuth(t, h, "POST", "/api/bridge/sign", string(signBody), token)
	if code != http.StatusOK {
		t.Fatalf("sign = %d %v", code, res)
	}
	path := res["path"].(string)
	r := httptest.NewRequest("GET", path, nil)
	r.Header.Set("Range", "bytes=0-3")
	w := httptest.NewRecorder()
	h.ServeHTTP(w, r)
	if w.Code != http.StatusPartialContent || w.Body.String() != "0123" {
		t.Fatalf("stream = %d %q", w.Code, w.Body.String())
	}
	if w.Header().Get("Content-Range") != "bytes 0-3/8" || w.Header().Get("Accept-Ranges") != "bytes" {
		t.Fatalf("range headers lost: %v", w.Header())
	}
	if gotRange != "bytes=0-3" || gotAuth != "Basic eA==" {
		t.Fatalf("upstream got range=%q auth=%q", gotRange, gotAuth)
	}

	// 无令牌 / 伪造令牌不可用
	for _, p := range []string{"/api/bridge/stream", "/api/bridge/stream?t=forged"} {
		wr := httptest.NewRecorder()
		h.ServeHTTP(wr, httptest.NewRequest("GET", p, nil))
		if wr.Code != http.StatusUnauthorized {
			t.Errorf("%s = %d, want 401", p, wr.Code)
		}
	}
}

func TestBridgeRequireAuth(t *testing.T) {
	_, h, token := newTestApp(t, func(cfg *config.Config) {
		cfg.Bridge.AllowLoopback = true
		cfg.Bridge.RequireAuth = true
	})
	up := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
		_, _ = w.Write([]byte("ok"))
	}))
	defer up.Close()

	body, _ := json.Marshal(bridgeHTTPRequest{URL: up.URL, Method: "GET"})
	code, _ := doJSONAuth(t, h, "POST", "/api/bridge/http", string(body), "")
	if code != http.StatusUnauthorized {
		t.Fatalf("anonymous bridge/http with require_auth = %d, want 401", code)
	}
	code, res := doJSONAuth(t, h, "POST", "/api/bridge/http", string(body), token)
	if code != http.StatusOK || res["status"] != float64(http.StatusOK) {
		t.Fatalf("authenticated bridge/http = %d %v, want 200", code, res)
	}
}
