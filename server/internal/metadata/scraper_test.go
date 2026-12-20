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

type fakeImageCache struct {
	calls []string
	fail  bool
}

func (f *fakeImageCache) Fetch(ctx context.Context, rawURL string) (string, error) {
	f.calls = append(f.calls, rawURL)
	if f.fail {
		return "", context.DeadlineExceeded
	}
	return "0123456789abcdef0123456789abcdef01234567.jpg", nil
}

func TestScrapeItem_CachesImages(t *testing.T) {
	db := setupScraperDB(t)
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Write([]byte(`{"results":[{"id":1,"title":"Dune","release_date":"2021-10-22","poster_path":"/p.jpg","backdrop_path":"/b.jpg"}]}`))
	}))
	defer srv.Close()
	client := &TMDbClient{BaseURL: srv.URL, APIKey: "k", HTTP: srv.Client()}
	s := NewScraper(db, client, 1, silentLogger())
	ic := &fakeImageCache{}
	s.SetImageCache(ic)

	src := model.MediaSource{ID: uuid.New(), Kind: "local", Name: "s", Config: model.JSONMap{}, Enabled: true}
	db.Create(&src)
	item := model.Item{ID: uuid.New(), SourceID: src.ID, Kind: "movie", Path: "Dune.2021.mkv", Title: "Dune", Available: true, Metadata: model.JSONMap{}}
	db.Create(&item)

	res := s.ScrapeItem(context.Background(), item)
	if !res.Matched {
		t.Fatalf("not matched: %+v", res)
	}
	if len(ic.calls) != 2 {
		t.Errorf("image cache calls = %d, want 2 (%v)", len(ic.calls), ic.calls)
	}
	var got model.Item
	db.First(&got, "id = ?", item.ID)
	want := "/api/images/0123456789abcdef0123456789abcdef01234567.jpg"
	if got.Metadata["poster_local"] != want || got.Metadata["backdrop_local"] != want {
		t.Errorf("local images metadata = poster:%v backdrop:%v", got.Metadata["poster_local"], got.Metadata["backdrop_local"])
	}

	// 图片下载失败不影响刮削结果，也不写 *_local
	s2 := NewScraper(db, client, 1, silentLogger())
	s2.SetImageCache(&fakeImageCache{fail: true})
	item2 := model.Item{ID: uuid.New(), SourceID: src.ID, Kind: "movie", Path: "Dune.2.mkv", Title: "Dune", Available: true, Metadata: model.JSONMap{}}
	db.Create(&item2)
	res2 := s2.ScrapeItem(context.Background(), item2)
	if !res2.Matched || res2.Error != "" {
		t.Errorf("scrape with failing image cache = %+v", res2)
	}
	var got2 model.Item
	db.First(&got2, "id = ?", item2.ID)
	if _, ok := got2.Metadata["poster_local"]; ok {
		t.Error("poster_local should not be set when image fetch fails")
	}
}
