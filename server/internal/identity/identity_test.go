package identity

import (
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func TestNewDefaultsToVidHub(t *testing.T) {
	i := New("", "", "", "", "")
	if i.Client != DefaultClient || i.Version != DefaultVersion || i.UserAgent != DefaultUserAgent || i.Device != DefaultDevice {
		t.Errorf("defaults = %+v", i)
	}
	if strings.Contains(strings.ToLower(i.UserAgent), "vidnest") || strings.Contains(strings.ToLower(i.Client), "vidnest") {
		t.Errorf("identity must not expose VidNest: %+v", i)
	}
	custom := New("OtherClient", "9.9", "OtherClient/9.9 (TV)", "MyTV", "dev-1")
	if custom.Client != "OtherClient" || custom.Version != "9.9" || custom.UserAgent != "OtherClient/9.9 (TV)" ||
		custom.Device != "MyTV" || custom.DeviceID != "dev-1" {
		t.Errorf("custom = %+v", custom)
	}
}

func TestSetCurrentIsolatedCopy(t *testing.T) {
	orig := Current()
	t.Cleanup(func() { SetCurrent(orig) })
	i := New("VidHub", "2.1", "VidHub/2.1 (iOS)", "iPhone", "device-abc")
	SetCurrent(i)
	got := Current()
	if got.UserAgent != "VidHub/2.1 (iOS)" || got.DeviceID != "device-abc" {
		t.Fatalf("Current = %+v", got)
	}
	got.Client = "mutated"
	if Current().Client != "VidHub" {
		t.Error("Current should return an isolated copy")
	}
	SetCurrent(nil)
	if UserAgent() != DefaultUserAgent {
		t.Error("nil SetCurrent should restore default VidHub identity")
	}
}

func TestApplyOutboundRequest(t *testing.T) {
	orig := Current()
	t.Cleanup(func() { SetCurrent(orig) })
	SetCurrent(New("", "", "", "", "dev-xyz"))
	req := httptest.NewRequest(http.MethodGet, "http://example.com/Items", nil)
	req.Header.Set("User-Agent", "Go-http-client/1.1")
	Apply(req)
	if ua := req.Header.Get("User-Agent"); ua != DefaultUserAgent {
		t.Errorf("User-Agent = %q, want %q", ua, DefaultUserAgent)
	}
	if got := req.Header.Get("X-Application"); got != DefaultClient+"/"+DefaultVersion {
		t.Errorf("X-Application = %q", got)
	}
	// nil 安全
	Apply(nil)
}

func TestEmbyAuthorizationUsesVidHubClient(t *testing.T) {
	orig := Current()
	t.Cleanup(func() { SetCurrent(orig) })
	SetCurrent(New("", "", "", "", "stable-device-1234"))
	got := EmbyAuthorization("tok'en\"x")
	for _, want := range []string{`Client="VidHub"`, `Device="VidHub"`, `DeviceId="stable-device-1234"`,
		`Version="1.0.0"`, `Token="tok'en\"x"`} {
		if !strings.Contains(got, want) {
			t.Errorf("EmbyAuthorization missing %s: %s", want, got)
		}
	}
	if strings.Contains(strings.ToLower(got), "vidnest") || strings.Contains(got, "MediaBrowser Client=\"\"") {
		t.Errorf("bad authorization: %s", got)
	}
	req := httptest.NewRequest(http.MethodGet, "http://emby.example/System/Info", nil)
	ApplyEmby(req, "api-key-1")
	if req.Header.Get("User-Agent") != DefaultUserAgent {
		t.Errorf("UA = %q", req.Header.Get("User-Agent"))
	}
	if !strings.Contains(req.Header.Get("X-Emby-Authorization"), `Client="VidHub"`) {
		t.Errorf("X-Emby-Authorization = %q", req.Header.Get("X-Emby-Authorization"))
	}
	if got := req.Header.Get("Authorization"); got != `MediaBrowser Token="api-key-1"` {
		t.Errorf("Authorization = %q", got)
	}
	// 空 token 不写 Authorization（避免覆盖 Basic Auth 等）
	req2 := httptest.NewRequest(http.MethodGet, "http://emby.example/System/Info/Public", nil)
	ApplyEmby(req2, "")
	if req2.Header.Get("Authorization") != "" {
		t.Error("empty token must not set Authorization")
	}
}

func TestLoadOrCreateDeviceIDStable(t *testing.T) {
	dir := filepath.Join(t.TempDir(), "data")
	id1, err := LoadOrCreateDeviceID(dir)
	if err != nil {
		t.Fatal(err)
	}
	if id1 == "" {
		t.Fatal("empty device id")
	}
	id2, err := LoadOrCreateDeviceID(dir)
	if err != nil {
		t.Fatal(err)
	}
	if id1 != id2 {
		t.Errorf("device id changed across restarts: %q -> %q", id1, id2)
	}
	data, err := os.ReadFile(filepath.Join(dir, "device_id"))
	if err != nil || strings.TrimSpace(string(data)) != id1 {
		t.Errorf("persisted device id = %q, %v", data, err)
	}
	// 已有合法内容直接沿用
	other := filepath.Join(t.TempDir(), "d2")
	if err := os.MkdirAll(other, 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(other, "device_id"), []byte("existing-id\n"), 0o600); err != nil {
		t.Fatal(err)
	}
	got, err := LoadOrCreateDeviceID(other)
	if err != nil || got != "existing-id" {
		t.Errorf("existing id = %q, %v", got, err)
	}
}
