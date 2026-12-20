package api

import (
	"net/http"
	"testing"

	"github.com/google/uuid"
	"github.com/3055909481/VidNest/server/internal/model"
)

func setupStateItem(t *testing.T) (*http.Handler, string) {
	t.Helper()
	h, db := setupTestServer(t)
	item := model.Item{ID: uuid.New(), Kind: "movie", Path: "film.mkv", Title: "Film", Available: true, Metadata: model.JSONMap{}}
	db.Create(&item)
	return h, item.ID.String()
}

func TestGetState_Default(t *testing.T) {
	h, id := setupStateItem(t)
	code, body := doJSON(t, *h, "GET", "/api/playback/"+id+"/state", "")
	if code != 200 {
		t.Fatalf("status = %d", code)
	}
	if body["item_id"] != id || body["position_ms"] != float64(0) || body["progress"] != float64(0) {
		t.Errorf("default state = %v", body)
	}
}

func TestPutAndGetState(t *testing.T) {
	h, id := setupStateItem(t)
	body := `{"position_ms":30000,"duration_ms":120000,"device_id":"phone"}`
	code, res := doJSON(t, *h, "PUT", "/api/playback/"+id+"/state", body)
	if code != 200 {
		t.Fatalf("PUT status = %d body = %v", code, res)
	}
	if res["position_ms"] != float64(30000) || res["duration_ms"] != float64(120000) {
		t.Errorf("PUT response = %v", res)
	}
	if res["progress"] != 0.25 {
		t.Errorf("progress = %v, want 0.25", res["progress"])
	}
	if res["version"] != float64(1) {
		t.Errorf("version = %v, want 1", res["version"])
	}

	code, res2 := doJSON(t, *h, "GET", "/api/playback/"+id+"/state", "")
	if code != 200 || res2["position_ms"] != float64(30000) || res2["favorite"] != false {
		t.Errorf("GET after PUT = %v", res2)
	}
}

func TestPutState_OptimisticLock(t *testing.T) {
	h, id := setupStateItem(t)
	doJSON(t, *h, "PUT", "/api/playback/"+id+"/state", `{"position_ms":1000,"duration_ms":10000}`)

	// 用错误的旧 version 提交，应 409
	code, res := doJSON(t, *h, "PUT", "/api/playback/"+id+"/state", `{"position_ms":2000,"version":99}`)
	if code != 409 {
		t.Fatalf("conflict status = %d, want 409: %v", code, res)
	}
	if res["error"] != "version conflict" {
		t.Errorf("conflict body = %v", res)
	}
	// 正确 version 应成功
	code, res = doJSON(t, *h, "PUT", "/api/playback/"+id+"/state", `{"position_ms":2000,"version":1}`)
	if code != 200 || res["position_ms"] != float64(2000) {
		t.Errorf("correct version PUT = %d %v", code, res)
	}
}

func TestPutState_AutoPlayed(t *testing.T) {
	h, id := setupStateItem(t)
	// 进度 >= 95% 自动标记已看
	code, res := doJSON(t, *h, "PUT", "/api/playback/"+id+"/state", `{"position_ms":9600,"duration_ms":10000}`)
	if code != 200 || res["played"] != true {
		t.Errorf("auto played state = %d %v", code, res)
	}
}

func TestPutState_Favorite(t *testing.T) {
	h, id := setupStateItem(t)
	code, res := doJSON(t, *h, "PUT", "/api/playback/"+id+"/state", `{"favorite":true}`)
	if code != 200 || res["favorite"] != true {
		t.Errorf("favorite state = %d %v", code, res)
	}
}

func TestPutState_InvalidInputs(t *testing.T) {
	h, id := setupStateItem(t)
	if code, _ := doJSON(t, *h, "PUT", "/api/playback/not-a-uuid/state", `{}`); code != 400 {
		t.Errorf("invalid id status = %d", code)
	}
	// 负数位置应被钳制为 0
	code, res := doJSON(t, *h, "PUT", "/api/playback/"+id+"/state", `{"position_ms":-500,"duration_ms":1000}`)
	if code != 200 || res["position_ms"] != float64(0) {
		t.Errorf("negative clamped = %d %v", code, res)
	}
}

func TestContinueWatching(t *testing.T) {
	h, db := setupTestServer(t)
	item1 := model.Item{ID: uuid.New(), Kind: "movie", Path: "a.mkv", Title: "A", Available: true, Metadata: model.JSONMap{}}
	item2 := model.Item{ID: uuid.New(), Kind: "episode", Path: "b.mkv", Title: "B", Available: true, Metadata: model.JSONMap{}}
	item3 := model.Item{ID: uuid.New(), Kind: "movie", Path: "c.mkv", Title: "C", Available: true, Metadata: model.JSONMap{}}
	db.Create(&item1); db.Create(&item2); db.Create(&item3)

	// 未看完有进度
	db.Create(&model.UserMediaState{UserID: demoUserID, ItemID: item1.ID, PositionMs: 30000, DurationMs: 100000, Version: 1})
	// 已看完应排除
	db.Create(&model.UserMediaState{UserID: demoUserID, ItemID: item2.ID, PositionMs: 99000, DurationMs: 100000, Played: true, Version: 1})
	// 无进度应排除
	db.Create(&model.UserMediaState{UserID: demoUserID, ItemID: item3.ID, PositionMs: 0, Version: 1})

	code, body := doJSON(t, *h, "GET", "/api/playback/continue", "")
	if code != 200 {
		t.Fatalf("status = %d", code)
	}
	if body["total"] != float64(1) {
		t.Errorf("total = %v, want 1; body = %v", body["total"], body)
	}
	items := body["items"].([]any)
	first := items[0].(map[string]any)
	if first["item_id"] != item1.ID.String() || first["title"] != "A" {
		t.Errorf("continue item = %v", first)
	}
}
