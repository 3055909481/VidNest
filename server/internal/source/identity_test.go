package source

import (
	"context"
	"io"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"

	"github.com/3055909481/VidNest/server/internal/identity"
)

// 全量出站请求（WebDAV / Alist / 直链 / 302 预检）都必须带 VidHub 身份，不暴露 VidNest
func TestOutboundRequestsUseVidHubIdentity(t *testing.T) {
	orig := identity.Current()
	t.Cleanup(func() { identity.SetCurrent(orig) })
	identity.SetCurrent(identity.New("", "", "", "", "dev-outbound"))

	var srv *httptest.Server
	srv = httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		ua := r.UserAgent()
		if ua != identity.DefaultUserAgent {
			t.Errorf("UA = %q on %s %s, want %q", ua, r.Method, r.URL.Path, identity.DefaultUserAgent)
		}
		if strings.Contains(strings.ToLower(ua), "vidnest") || strings.Contains(ua, "Go-http-client") {
			t.Errorf("leaked client identity: %q", ua)
		}
		if got := r.Header.Get("X-Application"); got != "VidHub/1.0.0" {
			t.Errorf("X-Application = %q on %s", got, r.URL.Path)
		}
		switch {
		case r.Method == "PROPFIND":
			w.Header().Set("Content-Type", "application/xml")
			w.WriteHeader(http.StatusMultiStatus)
			_, _ = io.WriteString(w, `<?xml version="1.0"?><d:multistatus xmlns:d="DAV:"></d:multistatus>`)
		case strings.HasPrefix(r.URL.Path, "/api/fs/list"):
			_, _ = io.WriteString(w, `{"code":200,"data":{"content":[]}}`)
		case strings.HasPrefix(r.URL.Path, "/api/fs/get"):
			_, _ = io.WriteString(w, `{"code":200,"data":{"raw_url":"`+srv.URL+`/raw"}}`)
		case r.URL.Path == "/raw":
			_, _ = io.WriteString(w, "bytes")
		default:
			_, _ = io.WriteString(w, "ok")
		}
	}))
	defer srv.Close()

	w, err := NewWebDAVFromConfig(map[string]any{"url": srv.URL}, []string{".mkv"})
	if err != nil {
		t.Fatal(err)
	}
	if _, err := w.List(context.Background(), "/"); err != nil {
		t.Fatalf("webdav List: %v", err)
	}

	a, err := NewAlistFromConfig(map[string]any{"url": srv.URL, "token": "t"}, []string{".mkv"})
	if err != nil {
		t.Fatal(err)
	}
	if _, err := a.List(context.Background(), "/"); err != nil {
		t.Fatalf("alist List: %v", err)
	}
	rc, err := a.Open(context.Background(), "movies/A.mkv", 0, 0)
	if err != nil {
		t.Fatalf("alist Open: %v", err)
	}
	_, _ = io.Copy(io.Discard, rc)
	rc.Close()

	if _, _, err := ResolveRedirect(context.Background(), nil, srv.URL+"/preflight"); err != nil {
		t.Fatalf("ResolveRedirect: %v", err)
	}
}
