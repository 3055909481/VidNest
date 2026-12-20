package media

import (
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"testing"
)

func TestParseRange(t *testing.T) {
	cases := []struct {
		name   string
		header string
		size   int64
		valid  bool
		start  int64
		end    int64
	}{
		{"no header", "", 1000, false, 0, 0},
		{"full range", "bytes=0-999", 1000, true, 0, 999},
		{"partial", "bytes=100-199", 1000, true, 100, 199},
		{"open ended", "bytes=500-", 1000, true, 500, 999},
		{"suffix", "bytes=-100", 1000, true, 900, 999},
		{"suffix larger than file", "bytes=-2000", 1000, true, 0, 999},
		{"end beyond file", "bytes=100-5000", 1000, true, 100, 999},
		{"invalid unit", "items=0-10", 1000, false, 0, 0},
		{"invalid start", "bytes=abc-10", 1000, false, 0, 0},
		{"start beyond file", "bytes=1000-", 1000, false, 0, 0},
		{"end before start", "bytes=500-100", 1000, false, 0, 0},
		{"zero file size", "bytes=0-10", 0, false, 0, 0},
	}
	for _, tt := range cases {
		t.Run(tt.name, func(t *testing.T) {
			got := ParseRange(tt.header, tt.size)
			if got.Valid != tt.valid {
				t.Fatalf("Valid = %v, want %v (got %+v)", got.Valid, tt.valid, got)
			}
			if tt.valid && (got.Start != tt.start || got.End != tt.end) {
				t.Errorf("range = %d-%d, want %d-%d", got.Start, got.End, tt.start, tt.end)
			}
		})
	}
}

func TestContentRange(t *testing.T) {
	r := RangeSpec{Start: 100, End: 199, Length: 1000, Valid: true}
	if got := ContentRange(r); got != "bytes 100-199/1000" {
		t.Errorf("ContentRange = %q", got)
	}
}

func TestServeFileRange_Full(t *testing.T) {
	path := filepath.Join(t.TempDir(), "video.mp4")
	data := []byte("0123456789")
	os.WriteFile(path, data, 0o644)

	req := httptest.NewRequest(http.MethodGet, "/stream", nil)
	w := httptest.NewRecorder()
	if err := ServeFileRange(w, req, path, "video/mp4"); err != nil {
		t.Fatalf("ServeFileRange() error: %v", err)
	}
	if w.Code != http.StatusOK {
		t.Errorf("status = %d, want 200", w.Code)
	}
	if w.Body.String() != string(data) {
		t.Errorf("body = %q, want %q", w.Body.String(), data)
	}
	if w.Header().Get("Accept-Ranges") != "bytes" {
		t.Error("Accept-Ranges header missing")
	}
	if w.Header().Get("Content-Length") != "10" {
		t.Errorf("Content-Length = %q", w.Header().Get("Content-Length"))
	}
}

func TestServeFileRange_Partial(t *testing.T) {
	path := filepath.Join(t.TempDir(), "video.mp4")
	os.WriteFile(path, []byte("0123456789"), 0o644)

	req := httptest.NewRequest(http.MethodGet, "/stream", nil)
	req.Header.Set("Range", "bytes=3-6")
	w := httptest.NewRecorder()
	if err := ServeFileRange(w, req, path, "video/mp4"); err != nil {
		t.Fatal(err)
	}
	if w.Code != http.StatusPartialContent {
		t.Errorf("status = %d, want 206", w.Code)
	}
	if w.Body.String() != "3456" {
		t.Errorf("body = %q, want 3456", w.Body.String())
	}
	if w.Header().Get("Content-Range") != "bytes 3-6/10" {
		t.Errorf("Content-Range = %q", w.Header().Get("Content-Range"))
	}
}

func TestServeFileRange_Suffix(t *testing.T) {
	path := filepath.Join(t.TempDir(), "video.mp4")
	os.WriteFile(path, []byte("0123456789"), 0o644)

	req := httptest.NewRequest(http.MethodGet, "/stream", nil)
	req.Header.Set("Range", "bytes=-4")
	w := httptest.NewRecorder()
	ServeFileRange(w, req, path, "video/mp4")
	if w.Body.String() != "6789" {
		t.Errorf("body = %q, want 6789", w.Body.String())
	}
}

func TestServeFileRange_MissingFile(t *testing.T) {
	req := httptest.NewRequest(http.MethodGet, "/stream", nil)
	w := httptest.NewRecorder()
	if err := ServeFileRange(w, req, "/nonexistent/video.mp4", "video/mp4"); err == nil {
		t.Error("ServeFileRange() should error for missing file")
	}
}

func TestGuessContentType(t *testing.T) {
	cases := map[string]string{
		"a.mp4": "video/mp4",
		"a.mkv": "video/x-matroska",
		"a.ts":  "video/mp2t",
		"a.srt": "application/x-subrip",
		"a.xyz": "application/octet-stream",
	}
	for name, want := range cases {
		if got := GuessContentType(name); got != want {
			t.Errorf("GuessContentType(%q) = %q, want %q", name, got, want)
		}
	}
}
