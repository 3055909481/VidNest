package api

import (
	"context"
	"encoding/json"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"github.com/3055909481/VidNest/server/internal/config"
	"github.com/3055909481/VidNest/server/internal/model"
	"github.com/google/uuid"
)

// 任务 API：admin 可查看/触发，非 admin 403；触发 scan-all 能扫到新媒体并记录状态
func TestTasksAPIAndScanAll(t *testing.T) {
	app, db, _ := newTestApp(t, func(cfg *config.Config) {
		cfg.Scan.IntervalMinutes = 0
		cfg.Scan.Watch = false
	})
	h := app.Router().Handler
	admin, _ := registerUser(t, h, "task_admin", "pass123")
	member, _ := registerUser(t, h, "task_member", "pass123")

	// 未认证 / member 访问任务管理应被拒
	if code, _ := doJSONAuth(t, h, "GET", "/api/tasks", "", ""); code != 401 {
		t.Errorf("tasks without auth = %d, want 401", code)
	}
	if code, _ := doJSONAuth(t, h, "GET", "/api/tasks", "", member); code != 403 {
		t.Errorf("tasks as member = %d, want 403", code)
	}
	if code, _ := doJSONAuth(t, h, "POST", "/api/tasks/scan-all/run", "", member); code != 403 {
		t.Errorf("run task as member = %d, want 403", code)
	}

	root := t.TempDir()
	mediaFile := filepath.Join(root, "Task.Movie.2024.mkv")
	if err := os.WriteFile(mediaFile, []byte("data"), 0o644); err != nil {
		t.Fatal(err)
	}
	src := model.MediaSource{ID: uuid.New(), Kind: "local", Name: "task-src",
		Config: model.JSONMap{"root": root}, Enabled: true}
	if err := db.Create(&src).Error; err != nil {
		t.Fatal(err)
	}

	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	app.StartBackground(ctx)

	// 任务列表已注册 scan-all 等任务
	code, list := doJSONAuth(t, h, "GET", "/api/tasks", "", admin)
	if code != 200 {
		t.Fatalf("list tasks = %d %v", code, list)
	}
	items := list["items"].([]any)
	names := map[string]bool{}
	for _, it := range items {
		names[it.(map[string]any)["name"].(string)] = true
	}
	for _, want := range []string{"scan-all", "clean-transcode", "purge-tokens"} {
		if !names[want] {
			t.Errorf("task %q not registered: %v", want, names)
		}
	}

	// 手动触发 scan-all
	code, res := doJSONAuth(t, h, "POST", "/api/tasks/scan-all/run", "", admin)
	if code != 202 || res["accepted"] != true {
		t.Fatalf("trigger scan-all = %d %v", code, res)
	}
	// 未知任务 404
	if code, _ := doJSONAuth(t, h, "POST", "/api/tasks/nope/run", "", admin); code != 404 {
		t.Errorf("unknown task = %d, want 404", code)
	}

	// 等待入库
	deadline := time.Now().Add(5 * time.Second)
	var count int64
	for time.Now().Before(deadline) {
		db.Model(&model.Item{}).Where("source_id = ?", src.ID).Count(&count)
		if count > 0 {
			break
		}
		time.Sleep(20 * time.Millisecond)
	}
	if count == 0 {
		t.Fatal("scan-all did not import media file")
	}
	var item model.Item
	if err := db.First(&item, "source_id = ?", src.ID).Error; err != nil {
		t.Fatal(err)
	}
	if !strings.Contains(item.Title, "Task") {
		t.Errorf("item title = %q", item.Title)
	}

	// 任务状态记录了执行结果
	deadline = time.Now().Add(3 * time.Second)
	for time.Now().Before(deadline) {
		_, list = doJSONAuth(t, h, "GET", "/api/tasks", "", admin)
		for _, it := range list["items"].([]any) {
			m := it.(map[string]any)
			if m["name"] == "scan-all" && m["last_run"] != nil {
				if s, _ := m["last_summary"].(string); !strings.Contains(s, "scanned=1") {
					t.Errorf("scan-all summary = %q, want scanned=1", s)
				}
				return
			}
		}
		time.Sleep(20 * time.Millisecond)
	}
	t.Errorf("scan-all status not updated: %v", list)
}

// 本地源 fsnotify：写入文件后经防抖自动扫描入库
func TestLocalWatcherTriggersScan(t *testing.T) {
	app, db, _ := newTestApp(t, func(cfg *config.Config) {
		cfg.Scan.IntervalMinutes = 0
		cfg.Scan.Watch = true
	})
	root := t.TempDir()
	src := model.MediaSource{ID: uuid.New(), Kind: "local", Name: "watch-src",
		Config: model.JSONMap{"root": root}, Enabled: true}
	if err := db.Create(&src).Error; err != nil {
		t.Fatal(err)
	}

	old := watchDebounce
	watchDebounce = 60 * time.Millisecond
	t.Cleanup(func() { watchDebounce = old })

	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	app.StartBackground(ctx) // 启动时同步对账 watcher，确保已 watch root
	if app.watchers == nil {
		t.Fatal("watchers not initialized")
	}

	// 新增视频文件 → 防抖后自动扫描
	if err := os.WriteFile(filepath.Join(root, "Watch.Movie.2024.mkv"), []byte("x"), 0o644); err != nil {
		t.Fatal(err)
	}
	deadline := time.Now().Add(6 * time.Second)
	var count int64
	for time.Now().Before(deadline) {
		db.Model(&model.Item{}).Where("source_id = ?", src.ID).Count(&count)
		if count > 0 {
			break
		}
		time.Sleep(30 * time.Millisecond)
	}
	if count == 0 {
		t.Fatal("watcher did not trigger scan after file creation")
	}
	// 再新增一个文件也应触发
	if err := os.WriteFile(filepath.Join(root, "Watch.Second.2025.mkv"), []byte("y"), 0o644); err != nil {
		t.Fatal(err)
	}
	deadline = time.Now().Add(6 * time.Second)
	for time.Now().Before(deadline) {
		db.Model(&model.Item{}).Where("source_id = ?", src.ID).Count(&count)
		if count >= 2 {
			break
		}
		time.Sleep(30 * time.Millisecond)
	}
	if count < 2 {
		t.Fatalf("watcher did not import second file, count=%d", count)
	}
}

// 源配置测试端点：admin 可测试连接并返回视频数量；非法配置 400；member 403
func TestSourceTestEndpoint(t *testing.T) {
	app, _, _ := newTestApp(t, nil)
	h := app.Router().Handler
	admin, _ := registerUser(t, h, "src_admin", "pass123")
	member, _ := registerUser(t, h, "src_member2", "pass123")
	root := t.TempDir()
	if err := os.WriteFile(filepath.Join(root, "A.mkv"), []byte("x"), 0o644); err != nil {
		t.Fatal(err)
	}
	bodyBytes, _ := json.Marshal(map[string]any{"kind": "local", "config": map[string]any{"root": root}})
	code, res := doJSONAuth(t, h, "POST", "/api/sources/test", string(bodyBytes), admin)
	if code != 200 || res["ok"] != true || res["entries"] != float64(1) {
		t.Errorf("test local source = %d %v", code, res)
	}
	// 缺 root 的非法配置
	code, res = doJSONAuth(t, h, "POST", "/api/sources/test", `{"kind":"local","config":{}}`, admin)
	if code != 400 || res["ok"] != false {
		t.Errorf("invalid config = %d %v", code, res)
	}
	// member 无权调用
	if code, _ := doJSONAuth(t, h, "POST", "/api/sources/test", string(bodyBytes), member); code != 403 {
		t.Errorf("test source as member = %d, want 403", code)
	}
}
