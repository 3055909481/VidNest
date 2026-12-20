package source

import (
	"context"
	"io"
	"net/http"
	"net/http/httptest"
	"strings"
	"sync"
	"testing"

	"github.com/3055909481/VidNest/server/internal/identity"
)

func TestEmbyFromConfigAndFactory(t *testing.T) {
	if _, err := NewEmbyFromConfig(map[string]any{"url": "http://emby.example"}, []string{".mkv"}); err == nil {
		t.Error("missing api_key should error")
	}
	if _, err := NewEmbyFromConfig(map[string]any{"api_key": "k"}, []string{".mkv"}); err == nil {
		t.Error("missing url should error")
	}
	for _, kind := range []string{"emby", "jellyfin"} {
		s, err := New(kind, map[string]any{"url": "http://emby.example", "api_key": "k"}, []string{".mkv"})
		if err != nil {
			t.Fatalf("factory %s: %v", kind, err)
		}
		if s.Kind() != "emby" {
			t.Errorf("kind = %q, want emby", s.Kind())
		}
	}
	if _, err := (&EmbySource{}).Path("x"); err == nil {
		t.Error("Path should error for emby source")
	}
	for _, bad := range []string{"", "onlyname.mkv", "/", "../x"} {
		if _, err := embyID(bad); err == nil {
			t.Errorf("embyID(%q) should error", bad)
		}
	}
	if id, err := embyID("abc-123/Inception.2010.mkv"); err != nil || id != "abc-123" {
		t.Errorf("embyID = %q, %v", id, err)
	}
}

// Emby 风控核心：所有请求的 Client/UA/Device 必须是 VidHub 身份，不出现 VidNest
func TestEmbySourceUsesVidHubIdentity(t *testing.T) {
	orig := identity.Current()
	t.Cleanup(func() { identity.SetCurrent(orig) })
	identity.SetCurrent(identity.New("", "", "", "", "stable-device-uuid"))

	var mu sync.Mutex
	var paths []string
	var lastRange string
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		uA := r.UserAgent()
		xApp := r.Header.Get("X-Application")
		xAuth := r.Header.Get("X-Emby-Authorization")
		if uA != identity.DefaultUserAgent || xApp != "VidHub/1.0.0" {
			t.Errorf("identity headers wrong: UA=%q X-Application=%q", uA, xApp)
		}
		if !strings.Contains(xAuth, `Client="VidHub"`) || !strings.Contains(xAuth, `DeviceId="stable-device-uuid"`) {
			t.Errorf("X-Emby-Authorization = %q", xAuth)
		}
		if strings.Contains(strings.ToLower(uA+xAuth), "vidnest") {
			t.Errorf("identity must not expose VidNest: %q %q", uA, xAuth)
		}
		if r.Header.Get("X-Emby-Token") != "emby-key" {
			t.Errorf("X-Emby-Token = %q", r.Header.Get("X-Emby-Token"))
		}
		mu.Lock()
		paths = append(paths, r.URL.Path)
		mu.Unlock()
		switch {
		case r.URL.Path == "/Items":
			_, _ = io.WriteString(w, `{"TotalRecordCount":2,"Items":[
				{"Id":"m1","Name":"Inception","Type":"Movie","Path":"/media/Inception.2010.mkv",
				 "ProductionYear":2010,"DateCreated":"2024-01-02T03:04:05Z","MediaSources":[{"Size":123456}]},
				{"Id":"e1","Name":"Pilot","Type":"Episode","SeriesName":"Breaking Bad",
				 "ParentIndexNumber":1,"IndexNumber":2,"DateCreated":"2024-01-03T03:04:05Z",
				 "MediaSources":[{"Size":999}]}]}`)
		case strings.HasPrefix(r.URL.Path, "/Items/"):
			_, _ = io.WriteString(w, `{"Id":"m1","Name":"Inception","Type":"Movie","Path":"/media/Inception.2010.mkv","MediaSources":[{"Size":123456}]}`)
		case strings.HasPrefix(r.URL.Path, "/Videos/"):
			mu.Lock()
			lastRange = r.Header.Get("Range")
			mu.Unlock()
			if r.URL.Query().Get("Static") != "true" {
				t.Errorf("Static=true missing")
			}
			w.WriteHeader(http.StatusPartialContent)
			_, _ = io.WriteString(w, "0123456789")
		default:
			w.WriteHeader(404)
		}
	}))
	defer srv.Close()

	s, err := NewEmbyFromConfig(map[string]any{"url": srv.URL, "api_key": "emby-key", "user_id": "u1"}, []string{".mkv"})
	if err != nil {
		t.Fatal(err)
	}
	entries, err := s.List(context.Background(), "/")
	if err != nil {
		t.Fatalf("List: %v", err)
	}
	if len(entries) != 2 {
		t.Fatalf("entries = %+v", entries)
	}
	if entries[0].Path != "m1/Inception.2010.mkv" || entries[0].Size != 123456 || entries[0].Mtime <= 0 {
		t.Errorf("movie entry = %+v", entries[0])
	}
	if !strings.Contains(entries[1].Path, "S01E02") || !strings.HasPrefix(entries[1].Path, "e1/") {
		t.Errorf("episode entry = %+v", entries[1])
	}

	st, err := s.Stat(context.Background(), "m1/Inception.2010.mkv")
	if err != nil || st.Path != "m1/Inception.2010.mkv" || st.Size != 123456 {
		t.Errorf("Stat = %+v, %v", st, err)
	}
	if _, err := s.Stat(context.Background(), "bad-path"); err == nil {
		t.Error("Stat should reject invalid path")
	}

	rc, err := s.Open(context.Background(), "m1/Inception.2010.mkv", 5, 10)
	if err != nil {
		t.Fatalf("Open: %v", err)
	}
	body, _ := io.ReadAll(rc)
	rc.Close()
	if string(body) != "0123456789" {
		t.Errorf("Open body = %q", body)
	}
	mu.Lock()
	defer mu.Unlock()
	if lastRange != "bytes=5-14" {
		t.Errorf("Range = %q, want bytes=5-14", lastRange)
	}
	joined := strings.Join(paths, ",")
	for _, want := range []string{"/Items", "/Items/m1", "/Videos/m1/stream"} {
		if !strings.Contains(joined, want) {
			t.Errorf("path %s not requested: %s", want, joined)
		}
	}
}

func TestEmbySourceErrorStatus(t *testing.T) {
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.WriteHeader(http.StatusForbidden)
		_, _ = io.WriteString(w, "client blocked")
	}))
	defer srv.Close()
	s, _ := NewEmbyFromConfig(map[string]any{"url": srv.URL, "api_key": "k"}, []string{".mkv"})
	if _, err := s.List(context.Background(), "/"); err == nil || !strings.Contains(err.Error(), "403") {
		t.Errorf("List error = %v, want 403", err)
	}
	if _, err := s.Open(context.Background(), "id/a.mkv", 0, 0); err == nil || !strings.Contains(err.Error(), "403") {
		t.Errorf("Open error = %v, want 403", err)
	}
}
