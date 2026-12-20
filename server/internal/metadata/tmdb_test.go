package metadata

import (
	"context"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
)

func mockTMDB(t *testing.T, handler http.HandlerFunc) *TMDbClient {
	t.Helper()
	srv := httptest.NewServer(handler)
	t.Cleanup(srv.Close)
	c := &TMDbClient{BaseURL: srv.URL, APIKey: "test-key", HTTP: srv.Client()}
	return c
}

func TestSearchMovies(t *testing.T) {
	c := mockTMDB(t, func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path != "/search/movie" {
			t.Errorf("path = %s, want /search/movie", r.URL.Path)
		}
		if r.URL.Query().Get("api_key") != "test-key" {
			t.Error("api_key missing")
		}
		if r.URL.Query().Get("query") != "Inception" {
			t.Errorf("query = %s", r.URL.Query().Get("query"))
		}
		if r.URL.Query().Get("year") != "2010" {
			t.Errorf("year = %s", r.URL.Query().Get("year"))
		}
		w.Header().Set("Content-Type", "application/json")
		w.Write([]byte(`{"results":[{"id":27205,"title":"Inception","release_date":"2010-07-16","overview":"dream","vote_average":8.4,"popularity":500,"poster_path":"/p.jpg"}]}`))
	})

	got, err := c.SearchMovies(context.Background(), "Inception", 2010)
	if err != nil {
		t.Fatalf("SearchMovies() error: %v", err)
	}
	if len(got) != 1 {
		t.Fatalf("len = %d, want 1", len(got))
	}
	if got[0].ID != 27205 || got[0].Title != "Inception" || got[0].Year != 2010 {
		t.Errorf("candidate = %+v", got[0])
	}
	if got[0].PosterPath != "/p.jpg" {
		t.Errorf("poster path = %q", got[0].PosterPath)
	}
}

func TestSearchTV(t *testing.T) {
	c := mockTMDB(t, func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path != "/search/tv" {
			t.Errorf("path = %s", r.URL.Path)
		}
		if r.URL.Query().Get("first_air_date_year") != "2008" {
			t.Errorf("first_air_date_year = %s", r.URL.Query().Get("first_air_date_year"))
		}
		w.Write([]byte(`{"results":[{"id":1396,"name":"Breaking Bad","first_air_date":"2008-01-20","vote_average":8.9,"popularity":300}]}`))
	})

	got, err := c.SearchTV(context.Background(), "Breaking Bad", 2008)
	if err != nil {
		t.Fatalf("SearchTV() error: %v", err)
	}
	if len(got) != 1 || got[0].Title != "Breaking Bad" || got[0].Year != 2008 {
		t.Errorf("candidates = %+v", got)
	}
}

func TestTMDbClientHTTPError(t *testing.T) {
	c := mockTMDB(t, func(w http.ResponseWriter, r *http.Request) {
		w.WriteHeader(http.StatusUnauthorized)
		w.Write([]byte(`{"status_message":"Invalid API key"}`))
	})
	if _, err := c.SearchMovies(context.Background(), "x", 0); err == nil {
		t.Error("SearchMovies() should error on 401")
	} else if !strings.Contains(err.Error(), "401") {
		t.Errorf("error = %v, want mention 401", err)
	}
}

func TestTMDbClientInvalidJSON(t *testing.T) {
	c := mockTMDB(t, func(w http.ResponseWriter, r *http.Request) {
		w.Write([]byte(`not json`))
	})
	if _, err := c.SearchMovies(context.Background(), "x", 0); err == nil {
		t.Error("SearchMovies() should error on invalid JSON")
	}
}

func TestTMDbClientContextCancel(t *testing.T) {
	c := mockTMDB(t, func(w http.ResponseWriter, r *http.Request) {
		<-r.Context().Done()
	})
	ctx, cancel := context.WithCancel(context.Background())
	cancel()
	if _, err := c.SearchMovies(ctx, "x", 0); err == nil {
		t.Error("SearchMovies() should error on cancelled context")
	}
}
