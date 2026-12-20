package scanner

import (
	"context"
	"os"
	"path/filepath"
	"testing"

	"github.com/3055909481/VidNest/server/internal/model"
	"github.com/google/uuid"
)

// 新增剧集文件在后续扫描中必须归入已存在剧集的 show_id；
// 修复前每次扫描 showIDs 为空，新集会拿到新 show_id 导致同一部剧分裂。
func TestScanSource_NewEpisodeReusesShowID(t *testing.T) {
	db := setupScannerDB(t)
	root := t.TempDir()
	if err := os.WriteFile(filepath.Join(root, "Show.Z.S01E01.mkv"), []byte("ep1"), 0o644); err != nil {
		t.Fatal(err)
	}
	src := model.MediaSource{
		ID: uuid.New(), Kind: "local", Name: "s",
		Config: model.JSONMap{"root": root}, Enabled: true,
	}
	if err := db.Create(&src).Error; err != nil {
		t.Fatal(err)
	}
	sc := New(db, testConfig())
	if _, err := sc.ScanSource(context.Background(), src); err != nil {
		t.Fatalf("first scan: %v", err)
	}
	var first model.Item
	if err := db.First(&first, "source_id = ?", src.ID).Error; err != nil {
		t.Fatal(err)
	}
	if first.ShowID == nil {
		t.Fatal("episode has nil show_id")
	}

	// 第二次扫描前新增第二集
	if err := os.WriteFile(filepath.Join(root, "Show.Z.S01E02.mkv"), []byte("ep2"), 0o644); err != nil {
		t.Fatal(err)
	}
	if _, err := sc.ScanSource(context.Background(), src); err != nil {
		t.Fatalf("second scan: %v", err)
	}
	var eps []model.Item
	if err := db.Where("source_id = ? AND kind = ?", src.ID, "episode").Find(&eps).Error; err != nil {
		t.Fatal(err)
	}
	if len(eps) != 2 {
		t.Fatalf("episodes = %d, want 2", len(eps))
	}
	for _, ep := range eps {
		if ep.ShowID == nil || *ep.ShowID != *first.ShowID {
			t.Errorf("episode %s show_id = %v, want %s", ep.Path, ep.ShowID, *first.ShowID)
		}
	}
}

// 扫描已存在剧集（title 已被刮削改写为 TMDB 标题）时，新增集仍须复用 show_id
func TestScanSource_ReusesShowIDWhenTitleScraped(t *testing.T) {
	db := setupScannerDB(t)
	root := t.TempDir()
	if err := os.WriteFile(filepath.Join(root, "Show.Q.S01E01.mkv"), []byte("ep1"), 0o644); err != nil {
		t.Fatal(err)
	}
	src := model.MediaSource{ID: uuid.New(), Kind: "local", Name: "s", Config: model.JSONMap{"root": root}, Enabled: true}
	if err := db.Create(&src).Error; err != nil {
		t.Fatal(err)
	}
	sc := New(db, testConfig())
	if _, err := sc.ScanSource(context.Background(), src); err != nil {
		t.Fatal(err)
	}
	var first model.Item
	if err := db.First(&first, "source_id = ?", src.ID).Error; err != nil {
		t.Fatal(err)
	}
	// 模拟刮削把 title 改为 TMDB 的剧名
	if err := db.Model(&model.Item{}).Where("id = ?", first.ID).Update("title", "Scraped Show Title").Error; err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(root, "Show.Q.S01E02.mkv"), []byte("ep2"), 0o644); err != nil {
		t.Fatal(err)
	}
	if _, err := sc.ScanSource(context.Background(), src); err != nil {
		t.Fatal(err)
	}
	var eps []model.Item
	db.Where("source_id = ? AND kind = ?", src.ID, "episode").Find(&eps)
	if len(eps) != 2 {
		t.Fatalf("episodes = %d, want 2", len(eps))
	}
	for _, ep := range eps {
		if ep.ShowID == nil || *ep.ShowID != *first.ShowID {
			t.Errorf("episode %s show_id = %v, want %s", ep.Path, ep.ShowID, *first.ShowID)
		}
	}
}
