package subtitles

import (
	"context"
	"encoding/json"
	"io"
	"net/http"
	"net/http/httptest"
	"strings"
	"sync/atomic"
	"testing"
)

func TestClientDisabled(t *testing.T) {
	c := NewClient("", "", "", "")
	if c.Enabled() {
		t.Error("client without api key should be disabled")
	}
	if _, err := c.Search(context.Background(), "Inception", "", nil); err == nil {
		t.Error("Search should fail when disabled")
	}
	if _, _, err := c.Download(context.Background(), 1); err == nil {
		t.Error("Download should fail when disabled")
	}
	// base url 默认官方地址
	if c.BaseURL != DefaultBaseURL {
		t.Errorf("default base url = %q", c.BaseURL)
	}
}

func TestClientSearchParsesResultsAndHeaders(t *testing.T) {
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path != "/subtitles" {
			t.Errorf("path = %s", r.URL.Path)
		}
		if r.Header.Get("Api-Key") != "key123" {
			t.Errorf("Api-Key header = %q", r.Header.Get("Api-Key"))
		}
		if r.URL.Query().Get("query") != "Inception" {
			t.Errorf("query = %q", r.URL.Query().Get("query"))
		}
		if r.URL.Query().Get("imdb_id") != "1375666" {
			t.Errorf("imdb_id = %q", r.URL.Query().Get("imdb_id"))
		}
		if got := r.URL.Query().Get("languages"); got != "zh-cn,en" {
			t.Errorf("languages = %q", got)
		}
		_, _ = io.WriteString(w, `{"data":[
			{"attributes":{"language":"zh-cn","release":"Inception.2010.BluRay","download_count":42,"hearing_impaired":false,
				"files":[{"file_id":101,"file_name":"Inception.zh.srt"}],"feature_details":{"title":"Inception"}}},
			{"attributes":{"language":"en","download_count":7,"hearing_impaired":true,
				"files":[{"file_id":202,"file_name":"Inception.en.srt"}],"feature_details":{"title":"Inception"}}}
		]}`)
	}))
	defer srv.Close()

	c := NewClient("key123", "", "", srv.URL)
	res, err := c.Search(context.Background(), "Inception", "tt1375666", []string{"zh-cn", "en"})
	if err != nil {
		t.Fatal(err)
	}
	if len(res) != 2 {
		t.Fatalf("results = %+v", res)
	}
	if res[0].FileID != 101 || res[0].Language != "zh-cn" || res[0].DownloadCount != 42 || res[0].Title != "Inception" {
		t.Errorf("first = %+v", res[0])
	}
	if res[1].FileID != 202 || !res[1].HearingImpaired {
		t.Errorf("second = %+v", res[1])
	}
}

func TestClientSearchDefaultsAndValidation(t *testing.T) {
	var lang string
	var q string
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		lang = r.URL.Query().Get("languages")
		q = r.URL.Query().Get("query")
		_, _ = io.WriteString(w, `{"data":[]}`)
	}))
	defer srv.Close()
	c := NewClient("k", "", "", srv.URL)
	if _, err := c.Search(context.Background(), "", "", nil); err == nil {
		t.Error("Search without query/imdb should error")
	}
	res, err := c.Search(context.Background(), "Dune", "", nil)
	if err != nil || len(res) != 0 {
		t.Fatalf("Search = %v, %v", res, err)
	}
	if lang != "zh-cn,zh-tw,en" {
		t.Errorf("default languages = %q", lang)
	}
	if q != "Dune" {
		t.Errorf("query = %q", q)
	}
}

func TestClientSearchHTTPError(t *testing.T) {
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.WriteHeader(http.StatusTooManyRequests)
		_, _ = io.WriteString(w, `{"message":"rate limited"}`)
	}))
	defer srv.Close()
	c := NewClient("k", "", "", srv.URL)
	_, err := c.Search(context.Background(), "Dune", "", nil)
	if err == nil || !strings.Contains(err.Error(), "429") {
		t.Errorf("err = %v, want 429", err)
	}
}

func TestClientDownloadFlow(t *testing.T) {
	var hits atomic.Int32
	var srv *httptest.Server
	srv = httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		switch r.URL.Path {
		case "/download":
			hits.Add(1)
			if r.Method != http.MethodPost {
				t.Errorf("download method = %s", r.Method)
			}
			if r.Header.Get("Api-Key") != "k" {
				t.Errorf("api key missing on download")
			}
			var body map[string]any
			_ = json.NewDecoder(r.Body).Decode(&body)
			if body["file_id"] != float64(99) {
				t.Errorf("file_id = %v", body["file_id"])
			}
			_, _ = io.WriteString(w, `{"link":"`+srv.URL+`/files/99.srt","file_name":"Movie.zh.srt","remaining":100}`)
		case "/files/99.srt":
			if r.Header.Get("Api-Key") != "" {
				t.Errorf("file fetch should not send Api-Key")
			}
			_, _ = io.WriteString(w, "1\n00:00:01,000 --> 00:00:02,000\n你好\n")
		default:
			w.WriteHeader(404)
		}
	}))
	defer srv.Close()

	c := NewClient("k", "", "", srv.URL)
	data, name, err := c.Download(context.Background(), 99)
	if err != nil {
		t.Fatal(err)
	}
	if name != "Movie.zh.srt" || !strings.Contains(string(data), "你好") {
		t.Errorf("download = %q %q", name, data)
	}
	if hits.Load() != 1 {
		t.Errorf("download endpoint hits = %d", hits.Load())
	}
	if _, _, err := c.Download(context.Background(), 0); err == nil {
		t.Error("invalid file id should error")
	}
}

func TestClientDownloadRejectsBadLinkAndStatus(t *testing.T) {
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		_, _ = io.WriteString(w, `{"link":"ftp://bad/file.srt"}`)
	}))
	defer srv.Close()
	c := NewClient("k", "", "", srv.URL)
	if _, _, err := c.Download(context.Background(), 1); err == nil {
		t.Error("non-http link should error")
	}

	srv2 := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.WriteHeader(401)
		_, _ = io.WriteString(w, `{"message":"invalid api key"}`)
	}))
	defer srv2.Close()
	c2 := NewClient("k", "", "", srv2.URL)
	if _, _, err := c2.Download(context.Background(), 1); err == nil || !strings.Contains(err.Error(), "401") {
		t.Errorf("err = %v, want 401", err)
	}
}

func TestDetectFormat(t *testing.T) {
	cases := []struct {
		name string
		data string
		want string
	}{
		{"movie.srt", "1\n00:00:01,000 --> 00:00:02,000\nhi\n", "srt"},
		{"movie.vtt", "WEBVTT\n\n...", "vtt"},
		{"movie.ass", "[Script Info]\nTitle: x", "ass"},
		{"movie.txt", "[Script Info]\n[Events]\n", "ass"},
		{"movie.txt", "\xEF\xBB\xBFWEBVTT\n", "vtt"},
		{"movie.txt", "1\n00:00:01,000 --> 00:00:02,000\nhi\n", "srt"},
		{"unknown", "just text", "srt"},
	}
	for _, c := range cases {
		if got := DetectFormat(c.name, []byte(c.data)); got != c.want {
			t.Errorf("DetectFormat(%q) = %q, want %q", c.name, got, c.want)
		}
	}
	if FileIDString(123) != "123" {
		t.Error("FileIDString mismatch")
	}
}
