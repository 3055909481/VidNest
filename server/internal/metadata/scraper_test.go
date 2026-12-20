package metadata

import (
	"context"
	"io"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"path/filepath"
	"sync/atomic"
	"testing"

	"github.com/3055909481/VidNest/server/internal/model"
	"github.com/glebarez/sqlite"
	"github.com/google/uuid"
	"gorm.io/gorm"
	"gorm.io/gorm/logger"
)

func setupScraperDB(t *testing.T) *gorm.DB {
	t.Helper()
	db, err := gorm.Open(sqlite.Open(filepath.Join(t.TempDir(), "meta.db")), &gorm.Config{Logger: logger.Default.LogMode(logger.Silent)})
	if err != nil {
		t.Fatal(err)
	}
	if err := model.Migrate(db); err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() {
		if sqlDB, err := db.DB(); err == nil {
			sqlDB.Close()
		}
	})
	return db
}

func silentLogger() *slog.Logger {
	return slog.New(slog.NewTextHandler(io.Discard, &slog.HandlerOptions{Level: slog.LevelError}))
}

func TestScrapeItem_MatchAndWrite(t *testing.T) {
	db := setupScraperDB(t)
	var callCount int32
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		atomic.AddInt32(&callCount, 1)
		w.Write([]byte(`{"results":[{"id":27205,"title":"Inception","release_date":"2010-07-16","overview":"dream heist","vote_average":8.4,"popularity":500,"poster_path":"/p.jpg","backdrop_path":"/b.jpg"}]}`))
	}))
	defer srv.Close()

	client := &TMDbClient{BaseURL: srv.URL, APIKey: "k", HTTP: srv.Client()}
	s := NewScraper(db, client, 2, silentLogger())

	src := model.MediaSource{ID: uuid.New(), Kind: "local", Name: "s", Config: model.JSONMap{}, Enabled: true}
	db.Create(&src)
	year := 2010
	item := model.Item{
		ID: uuid.New(), SourceID: src.ID, Kind: "movie", Path: "Inception.2010.mkv",
		Title: "Inception", Year: &year, Available: true, Metadata: model.JSONMap{},
	}
	db.Create(&item)

	res := s.ScrapeItem(context.Background(), item)
	if !res.Matched {
		t.Fatalf("ScrapeItem not matched: %+v", res)
	}
	if res.TMDbID != "27205" {
		t.Errorf("TMDbID = %q, want 27205", res.TMDbID)
	}

	var got model.Item
	db.First(&got, "id = ?", item.ID)
	if got.TMDbID != "27205" || got.Title != "Inception" {
		t.Errorf("DB item = %+v", got)
	}
	if got.Metadata["poster_url"] != "https://image.tmdb.org/t/p/w500/p.jpg" {
		t.Errorf("poster_url = %v", got.Metadata["poster_url"])
	}
	if got.Metadata["overview"] != "dream heist" {
		t.Errorf("overview = %v", got.Metadata["overview"])
	}
}

func TestScrapeItem_CacheAvoidsDuplicateCalls(t *testing.T) {
	db := setupScraperDB(t)
	var callCount int32
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		atomic.AddInt32(&callCount, 1)
		w.Write([]byte(`{"results":[{"id":1,"title":"Same Movie","release_date":"2020-01-01","popularity":100}]}`))
	}))
	defer srv.Close()

	client := &TMDbClient{BaseURL: srv.URL, APIKey: "k", HTTP: srv.Client()}
	s := NewScraper(db, client, 2, silentLogger())
	src := model.MediaSource{ID: uuid.New(), Config: model.JSONMap{}, Enabled: true}
	db.Create(&src)
	for i := 0; i < 3; i++ {
		item := model.Item{ID: uuid.New(), SourceID: src.ID, Kind: "movie", Path: "m" + string(rune('0'+i)), Title: "Same Movie", Available: true, Metadata: model.JSONMap{}}
		db.Create(&item)
		s.ScrapeItem(context.Background(), item)
	}
	if c := atomic.LoadInt32(&callCount); c != 1 {
		t.Errorf("TMDB called %d times, want 1 (cache)", c)
	}
}

func TestScrapeItem_NoMatch(t *testing.T) {
	db := setupScraperDB(t)
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Write([]byte(`{"results":[{"id":99,"title":"Completely Different","release_date":"1990-01-01","popularity":1}]}`))
	}))
	defer srv.Close()

	client := &TMDbClient{BaseURL: srv.URL, APIKey: "k", HTTP: srv.Client()}
	s := NewScraper(db, client, 2, silentLogger())
	src := model.MediaSource{ID: uuid.New(), Config: model.JSONMap{}, Enabled: true}
	db.Create(&src)
	year := 2020
	item := model.Item{ID: uuid.New(), SourceID: src.ID, Kind: "movie", Path: "x.mkv", Title: "Unrelated Film", Year: &year, Available: true, Metadata: model.JSONMap{}}
	db.Create(&item)

	res := s.ScrapeItem(context.Background(), item)
	if res.Matched {
		t.Errorf("should not match: %+v", res)
	}
}

func TestScrapeAll_SkipsMatched(t *testing.T) {
	db := setupScraperDB(t)
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Write([]byte(`{"results":[{"id":1,"title":"Test Film","release_date":"2020-01-01","popularity":100}]}`))
	}))
	defer srv.Close()

	client := &TMDbClient{BaseURL: srv.URL, APIKey: "k", HTTP: srv.Client()}
	s := NewScraper(db, client, 2, silentLogger())
	src := model.MediaSource{ID: uuid.New(), Config: model.JSONMap{}, Enabled: true}
	db.Create(&src)
	db.Create(&model.Item{ID: uuid.New(), SourceID: src.ID, Kind: "movie", Path: "a.mkv", Title: "Test Film", TMDbID: "1", Available: true, Metadata: model.JSONMap{}})
	db.Create(&model.Item{ID: uuid.New(), SourceID: src.ID, Kind: "movie", Path: "b.mkv", Title: "Test Film", Available: true, Metadata: model.JSONMap{}})

	results, err := s.ScrapeAll(context.Background(), nil)
	if err != nil {
		t.Fatalf("ScrapeAll() error: %v", err)
	}
	if len(results) != 1 {
		t.Errorf("ScrapeAll results = %d, want 1 (only unmatched)", len(results))
	}
}

func TestScraper_UnsupportedKind(t *testing.T) {
	db := setupScraperDB(t)
	s := NewScraper(db, NewTMDbClient("k"), 2, silentLogger())
	res := s.ScrapeItem(context.Background(), model.Item{ID: uuid.New(), Kind: "unknown"})
	if res.Error == "" {
		t.Error("unsupported kind should produce error")
	}
}
