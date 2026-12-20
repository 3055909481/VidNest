package source

import (
	"context"
	"io"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
)

const davMultiStatusResp = `<?xml version="1.0" encoding="utf-8"?>
<d:multistatus xmlns:d="DAV:">
  <d:response>
    <d:href>/dav/</d:href>
    <d:propstat><d:prop><d:resourcetype><d:collection/></d:resourcetype></d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat>
  </d:response>
  <d:response>
    <d:href>/dav/movies/</d:href>
    <d:propstat><d:prop><d:resourcetype><d:collection/></d:resourcetype></d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat>
  </d:response>
  <d:response>
    <d:href>/dav/movies/Inception.2010.mkv</d:href>
    <d:propstat><d:prop><d:resourcetype/><d:getcontentlength>12345</d:getcontentlength><d:getlastmodified>Wed, 21 Oct 2015 07:28:00 GMT</d:getlastmodified></d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat>
  </d:response>
  <d:response>
    <d:href>/dav/movies/note.txt</d:href>
    <d:propstat><d:prop><d:resourcetype/><d:getcontentlength>50</d:getcontentlength></d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat>
  </d:response>
</d:multistatus>`

func mockWebDAV(t *testing.T, handler http.HandlerFunc) *WebDAVSource {
	t.Helper()
	srv := httptest.NewServer(handler)
	t.Cleanup(srv.Close)
	return &WebDAVSource{
		BaseURL: srv.URL + "/dav", Username: "u", Password: "p",
		VideoExts: extMap([]string{".mkv", ".mp4"}), HTTP: srv.Client(),
	}
}

func TestWebDAVList(t *testing.T) {
	s := mockWebDAV(t, func(w http.ResponseWriter, r *http.Request) {
		if r.Method != "PROPFIND" {
			t.Errorf("method = %s, want PROPFIND", r.Method)
		}
		if r.Header.Get("Depth") != "infinity" {
			t.Errorf("Depth = %s, want infinity", r.Header.Get("Depth"))
		}
		u, p, ok := r.BasicAuth()
		if !ok || u != "u" || p != "p" {
			t.Error("basic auth missing or wrong")
		}
		w.Header().Set("Content-Type", "application/xml")
		w.WriteHeader(http.StatusMultiStatus)
		w.Write([]byte(davMultiStatusResp))
	})

	entries, err := s.List(context.Background(), "")
	if err != nil {
		t.Fatalf("List() error: %v", err)
	}
	if len(entries) != 1 {
		t.Fatalf("entries = %+v, want 1 video file", entries)
	}
	if entries[0].Path != "movies/Inception.2010.mkv" {
		t.Errorf("path = %q", entries[0].Path)
	}
	if entries[0].Size != 12345 {
		t.Errorf("size = %d, want 12345", entries[0].Size)
	}
	if entries[0].Mtime <= 0 {
		t.Errorf("mtime = %d, want > 0", entries[0].Mtime)
	}
}

func TestWebDAVStat(t *testing.T) {
	s := mockWebDAV(t, func(w http.ResponseWriter, r *http.Request) {
		if r.Header.Get("Depth") != "1" {
			t.Errorf("Stat should use Depth:1, got %s", r.Header.Get("Depth"))
		}
		w.WriteHeader(http.StatusMultiStatus)
		w.Write([]byte(davMultiStatusResp))
	})
	e, err := s.Stat(context.Background(), "movies/Inception.2010.mkv")
	if err != nil {
		t.Fatalf("Stat() error: %v", err)
	}
	if e.Size != 12345 {
		t.Errorf("size = %d", e.Size)
	}
}

func TestWebDAVOpenRange(t *testing.T) {
	s := mockWebDAV(t, func(w http.ResponseWriter, r *http.Request) {
		if r.Method != http.MethodGet {
			t.Errorf("method = %s, want GET", r.Method)
		}
		want := "bytes=10-19"
		if got := r.Header.Get("Range"); got != want {
			t.Errorf("Range = %q, want %q", got, want)
		}
		w.WriteHeader(http.StatusPartialContent)
		w.Write([]byte("0123456789"))
	})
	r, err := s.Open(context.Background(), "movies/film.mkv", 10, 10)
	if err != nil {
		t.Fatalf("Open() error: %v", err)
	}
	defer r.Close()
	b, err := io.ReadAll(r)
	if err != nil {
		t.Fatal(err)
	}
	if string(b) != "0123456789" {
		t.Errorf("body = %q", b)
	}
}

func TestWebDAVHTTPError(t *testing.T) {
	s := mockWebDAV(t, func(w http.ResponseWriter, r *http.Request) {
		w.WriteHeader(http.StatusUnauthorized)
	})
	if _, err := s.List(context.Background(), ""); err == nil {
		t.Error("List() should error on 401")
	} else if !strings.Contains(err.Error(), "401") {
		t.Errorf("error = %v, want mention 401", err)
	}
}

func TestWebDAVPathNotSupported(t *testing.T) {
	s := mockWebDAV(t, func(w http.ResponseWriter, r *http.Request) {})
	if _, err := s.Path("x"); err == nil {
		t.Error("Path() should error for remote source")
	}
}

func TestNewWebDAVFromConfig(t *testing.T) {
	s, err := NewWebDAVFromConfig(map[string]any{
		"url": "http://example.com/dav", "username": "u", "password": "p",
	}, []string{".mkv"})
	if err != nil {
		t.Fatalf("NewWebDAVFromConfig() error: %v", err)
	}
	if s.BaseURL != "http://example.com/dav" || s.Username != "u" {
		t.Errorf("source = %+v", s)
	}
	if _, err := NewWebDAVFromConfig(map[string]any{}, nil); err == nil {
		t.Error("should error when url missing")
	}
}
