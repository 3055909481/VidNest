package search

import (
	"context"
	"encoding/json"
	"io"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
)

func mockMeili(t *testing.T, handler http.HandlerFunc) *Client {
	t.Helper()
	srv := httptest.NewServer(handler)
	t.Cleanup(srv.Close)
	return New(srv.URL, "testkey", "test_index")
}

func TestEnsureIndex(t *testing.T) {
	var settingsBody []string
	c := mockMeili(t, func(w http.ResponseWriter, r *http.Request) {
		switch {
		case r.Method == http.MethodPost && r.URL.Path == "/indexes":
			if r.Header.Get("Authorization") != "Bearer testkey" {
				t.Error("auth header missing")
			}
			var body map[string]any
			json.NewDecoder(r.Body).Decode(&body)
			if body["uid"] != "test_index" || body["primaryKey"] != "id" {
				t.Errorf("body = %v", body)
			}
		case r.Method == http.MethodPut && r.URL.Path == "/indexes/test_index/settings/filterable-attributes":
			json.NewDecoder(r.Body).Decode(&settingsBody)
		default:
			t.Errorf("unexpected request %s %s", r.Method, r.URL.Path)
		}
		w.WriteHeader(http.StatusAccepted)
	})
	if err := c.EnsureIndex(context.Background()); err != nil {
		t.Fatalf("EnsureIndex() error: %v", err)
	}
	if len(settingsBody) != 1 || settingsBody[0] != "source_id" {
		t.Errorf("filterableAttributes = %v, want [source_id]", settingsBody)
	}
}

func TestAddAndDeleteDocuments(t *testing.T) {
	var added []IndexDoc
	c := mockMeili(t, func(w http.ResponseWriter, r *http.Request) {
		switch {
		case r.Method == http.MethodPost && r.URL.Path == "/indexes/test_index/documents":
			json.NewDecoder(r.Body).Decode(&added)
			w.WriteHeader(http.StatusAccepted)
		case r.Method == http.MethodDelete && strings.Contains(r.URL.Path, "/documents/"):
			w.WriteHeader(http.StatusAccepted)
		default:
			w.WriteHeader(404)
		}
	})
	docs := []IndexDoc{{ID: "1", Title: "Inception", Kind: "movie", SourceID: "s1"}}
	if err := c.AddDocuments(context.Background(), docs); err != nil {
		t.Fatal(err)
	}
	if len(added) != 1 || added[0].Title != "Inception" {
		t.Errorf("added = %+v", added)
	}
	if err := c.DeleteDocument(context.Background(), "1"); err != nil {
		t.Fatalf("DeleteDocument() error: %v", err)
	}
	if err := c.AddDocuments(context.Background(), nil); err != nil {
		t.Errorf("empty AddDocuments should be no-op: %v", err)
	}
}

func TestSearch(t *testing.T) {
	c := mockMeili(t, func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path != "/indexes/test_index/search" {
			t.Errorf("path = %s", r.URL.Path)
		}
		var body map[string]any
		json.NewDecoder(r.Body).Decode(&body)
		if body["q"] != "inception" || body["limit"] != float64(20) {
			t.Errorf("body = %v", body)
		}
		json.NewEncoder(w).Encode(map[string]any{
			"hits": []any{
				map[string]any{"id": "abc", "title": "Inception", "kind": "movie", "_rankingScore": 0.95},
				map[string]any{"id": "def", "title": "Inception 2", "kind": "movie", "_rankingScore": 0.8},
			},
		})
	})
	hits, err := c.Search(context.Background(), "inception", 20)
	if err != nil {
		t.Fatalf("Search() error: %v", err)
	}
	if len(hits) != 2 || hits[0].ID != "abc" || hits[0].Score != 0.95 {
		t.Errorf("hits = %+v", hits)
	}
}

func TestSearchHTTPError(t *testing.T) {
	c := mockMeili(t, func(w http.ResponseWriter, r *http.Request) {
		w.WriteHeader(http.StatusInternalServerError)
		w.Write([]byte("meili down"))
	})
	if _, err := c.Search(context.Background(), "x", 10); err == nil {
		t.Error("Search() should error on 500")
	}
}

func TestDeleteDocumentsBySource(t *testing.T) {
	c := mockMeili(t, func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path != "/indexes/test_index/documents/delete-filter" {
			t.Errorf("path = %s", r.URL.Path)
		}
		body, _ := io.ReadAll(r.Body)
		if !strings.Contains(string(body), "source_id") {
			t.Errorf("body = %s", body)
		}
		w.WriteHeader(http.StatusAccepted)
	})
	if err := c.DeleteDocumentsBySource(context.Background(), "s1"); err != nil {
		t.Fatal(err)
	}
}

func TestNewDefaultIndex(t *testing.T) {
	c := New("http://localhost:7700", "", "")
	if c.Index != "vidnest_items" {
		t.Errorf("default index = %q", c.Index)
	}
}
