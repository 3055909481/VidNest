package scanner

import (
	"context"
	"os"
	"path/filepath"
	"testing"

	"github.com/glebarez/sqlite"
	"github.com/google/uuid"
	"github.com/3055909481/VidNest/server/internal/config"
	"github.com/3055909481/VidNest/server/internal/model"
	"gorm.io/gorm"
	"gorm.io/gorm/logger"
)

func setupScannerDB(t *testing.T) *gorm.DB {
	t.Helper()
	db, err := gorm.Open(sqlite.Open(filepath.Join(t.TempDir(), "test.db")), &gorm.Config{Logger: logger.Default.LogMode(logger.Silent)})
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

func testConfig() *config.Config {
	cfg := &config.Config{}
	cfg.Scan.VideoExts = []string{".mkv", ".mp4", ".ts"}
	return cfg
}

func makeMediaTree(t *testing.T) string {
	t.Helper()
	root := t.TempDir()
	for _, name := range []string{
		"Movie.A.2020.1080p.mkv",
		"Movie.B.2021.4k.mkv",
		"Show.X.S01E01.mkv",
		"Show.X.S01E02.mkv",
		"Show.Y.2x05.mp4",
		"notes.txt",
	} {
		if err := os.WriteFile(filepath.Join(root, name), []byte("x"), 0o644); err != nil {
			t.Fatal(err)
		}
	}
	return root
}

func TestScanSource_FirstScan(t *testing.T) {
	db := setupScannerDB(t)
	root := makeMediaTree(t)
	src := model.MediaSource{ID: uuid.New(), Kind: "local", Name: "test", Config: model.JSONMap{"root": root}, Enabled: true}
	if err := db.Create(&src).Error; err != nil {
		t.Fatal(err)
	}

	res, err := New(db, testConfig()).ScanSource(context.Background(), src)
	if err != nil {
		t.Fatalf("ScanSource() error: %v", err)
	}
	if res.Total != 5 || res.Added != 5 || res.Updated != 0 || res.Skipped != 0 {
		t.Errorf("result = %+v, want added=5 total=5", res)
	}

	var movies, episodes int64
	db.Model(&model.Item{}).Where("kind = ?", "movie").Count(&movies)
	db.Model(&model.Item{}).Where("kind = ?", "episode").Count(&episodes)
	if movies != 2 || episodes != 3 {
		t.Errorf("movies=%d episodes=%d, want 2 and 3", movies, episodes)
	}
}

func TestScanSource_Incremental(t *testing.T) {
	db := setupScannerDB(t)
	root := makeMediaTree(t)
	src := model.MediaSource{ID: uuid.New(), Kind: "local", Name: "test", Config: model.JSONMap{"root": root}, Enabled: true}
	db.Create(&src)
	s := New(db, testConfig())

	if _, err := s.ScanSource(context.Background(), src); err != nil {
		t.Fatal(err)
	}
	// 第二次扫描应全部跳过
	res, err := s.ScanSource(context.Background(), src)
	if err != nil {
		t.Fatal(err)
	}
	if res.Added != 0 || res.Updated != 0 || res.Skipped != 5 {
		t.Errorf("second scan = %+v, want skipped=5", res)
	}

	// 修改一个文件的 mtime，应触发更新
	target := filepath.Join(root, "Movie.A.2020.1080p.mkv")
	info, err := os.Stat(target)
	if err != nil {
		t.Fatal(err)
	}
	now := info.ModTime().Add(1000000000) // +1s
	if err := os.Chtimes(target, now, now); err != nil {
		t.Fatal(err)
	}
	res, err = s.ScanSource(context.Background(), src)
	if err != nil {
		t.Fatal(err)
	}
	if res.Updated != 1 || res.Added != 0 {
		t.Errorf("after mtime change = %+v, want updated=1", res)
	}
}

func TestScanSource_EpisodeGrouping(t *testing.T) {
	db := setupScannerDB(t)
	root := makeMediaTree(t)
	src := model.MediaSource{ID: uuid.New(), Kind: "local", Name: "test", Config: model.JSONMap{"root": root}, Enabled: true}
	db.Create(&src)
	if _, err := New(db, testConfig()).ScanSource(context.Background(), src); err != nil {
		t.Fatal(err)
	}

	var xShow, yShow []model.Item
	db.Where("title = ?", "Show X").Find(&xShow)
	db.Where("title LIKE ?", "Show Y%").Find(&yShow)
	if len(xShow) != 2 {
		t.Errorf("Show X episodes = %d, want 2", len(xShow))
	}
	if len(yShow) != 1 {
		t.Errorf("Show Y episodes = %d, want 1", len(yShow))
	}
	if len(xShow) == 2 && (xShow[0].ShowID == nil || xShow[1].ShowID == nil || *xShow[0].ShowID != *xShow[1].ShowID) {
		t.Error("Show X episodes should share the same show_id")
	}
	if len(xShow) == 2 && (*xShow[0].Season != 1 || *xShow[1].Episode != 2) {
		t.Errorf("Show X parse wrong: season=%v episode=%v", xShow[0].Season, xShow[1].Episode)
	}
}

func TestScanSource_EmptyRoot(t *testing.T) {
	db := setupScannerDB(t)
	src := model.MediaSource{ID: uuid.New(), Config: model.JSONMap{}}
	res, err := New(db, testConfig()).ScanSource(context.Background(), src)
	if err == nil {
		t.Error("ScanSource() should error when root missing")
	}
	if res.Total != 0 {
		t.Errorf("result = %+v, want zero", res)
	}
}

func TestScanSource_OfflineRemoteMarksUnavailable(t *testing.T) {
	db := setupScannerDB(t)
	src := model.MediaSource{
		ID: uuid.New(), Kind: "alist", Name: "offline", Enabled: true,
		Config: model.JSONMap{"url": "http://127.0.0.1:1"},
	}
	db.Create(&src)
	// 预先有 2 个可用条目
	db.Create(&model.Item{ID: uuid.New(), SourceID: src.ID, Kind: "movie", Path: "a.mkv", Available: true, Metadata: model.JSONMap{}})
	db.Create(&model.Item{ID: uuid.New(), SourceID: src.ID, Kind: "movie", Path: "b.mkv", Available: true, Metadata: model.JSONMap{}})

	res, err := New(db, testConfig()).ScanSource(context.Background(), src)
	if err != nil {
		t.Fatalf("offline scan should not return error: %v", err)
	}
	if res.MarkedOff != 2 {
		t.Errorf("MarkedOff = %d, want 2", res.MarkedOff)
	}
	var available int64
	db.Model(&model.Item{}).Where("source_id = ? AND available = ?", src.ID, true).Count(&available)
	if available != 0 {
		t.Errorf("available items = %d, want 0 after offline", available)
	}
	// 记录未删除
	var total int64
	db.Model(&model.Item{}).Where("source_id = ?", src.ID).Count(&total)
	if total != 2 {
		t.Errorf("items = %d, want 2 (should keep records)", total)
	}
}

func TestScanSource_DeletedFileMarkedUnavailable(t *testing.T) {
	db := setupScannerDB(t)
	root := makeMediaTree(t)
	src := model.MediaSource{ID: uuid.New(), Kind: "local", Name: "test", Config: model.JSONMap{"root": root}, Enabled: true}
	db.Create(&src)
	s := New(db, testConfig())
	if _, err := s.ScanSource(context.Background(), src); err != nil {
		t.Fatal(err)
	}
	// 删除一个文件后重扫
	if err := os.Remove(filepath.Join(root, "Movie.B.2021.4k.mkv")); err != nil {
		t.Fatal(err)
	}
	res, err := s.ScanSource(context.Background(), src)
	if err != nil {
		t.Fatal(err)
	}
	if res.MarkedOff != 1 {
		t.Errorf("MarkedOff = %d, want 1", res.MarkedOff)
	}
	var gone model.Item
	db.Where("path = ?", "Movie.B.2021.4k.mkv").First(&gone)
	if gone.Available {
		t.Error("deleted file item should be available=false")
	}
	// 记录仍保留（不删库）
	var cnt int64
	db.Model(&model.Item{}).Where("source_id = ?", src.ID).Count(&cnt)
	if cnt != 5 {
		t.Errorf("items = %d, want 5 (records kept)", cnt)
	}
}

func TestScanSource_UnsupportedKind(t *testing.T) {
	db := setupScannerDB(t)
	src := model.MediaSource{ID: uuid.New(), Kind: "ftp", Config: model.JSONMap{}}
	if _, err := New(db, testConfig()).ScanSource(context.Background(), src); err == nil {
		t.Error("unsupported kind should error")
	}
}
