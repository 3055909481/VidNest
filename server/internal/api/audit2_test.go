package api

import (
	"net/http/httptest"
	"strings"
	"testing"
	"time"

	"github.com/3055909481/VidNest/server/internal/model"
	"github.com/google/uuid"
	"github.com/gorilla/websocket"
)

// 不同用户使用相同 op_id 时，幂等表不能按 op_id 全局去重而吞掉第二个用户的操作
func TestSyncPushSameOpIDDifferentUsers(t *testing.T) {
	h, db := setupAuthServer(t)
	item := model.Item{ID: uuid.New(), Kind: "movie", Path: "m.mkv", Title: "M", Available: true, Metadata: model.JSONMap{}}
	db.Create(&item)
	accessA, _ := registerUser(t, *h, "alice_op", "pass123")
	accessB, _ := registerUser(t, *h, "bob_op", "pass123")

	push := func(token string, pos int) (int, map[string]any) {
		body := `{"device_id":"dev","ops":[{"op_id":"same-op-1","entity":"user_media_state","entity_id":"` +
			item.ID.String() + `","op":"upsert","payload":{"position_ms":` + itoa(pos) + `,"duration_ms":100000}}]}`
		return doJSONAuth(t, *h, "POST", "/api/sync/push", body, token)
	}
	code, resA := push(accessA, 1000)
	if code != 200 || len(resA["applied"].([]any)) != 1 {
		t.Fatalf("user A push code=%d res=%v", code, resA)
	}
	code, resB := push(accessB, 2000)
	if code != 200 {
		t.Fatalf("user B push code=%d res=%v", code, resB)
	}
	if got := len(resB["applied"].([]any)); got != 1 {
		t.Fatalf("user B applied = %d, res=%v", got, resB)
	}
	// B 的状态必须真正落库
	_, stB := doJSONAuth(t, *h, "GET", "/api/playback/"+item.ID.String()+"/state", "", accessB)
	if stB["position_ms"].(float64) != 2000 {
		t.Errorf("user B position = %v, want 2000 (op swallowed by A's op_id)", stB["position_ms"])
	}
	// A 的状态也不能被 B 的 push 改写
	_, stA := doJSONAuth(t, *h, "GET", "/api/playback/"+item.ID.String()+"/state", "", accessA)
	if stA["position_ms"].(float64) != 1000 {
		t.Errorf("user A position = %v, want 1000", stA["position_ms"])
	}
	// 同用户重复推送同一 op_id 仍然幂等
	code, resA2 := push(accessA, 9999)
	if code != 200 || len(resA2["applied"].([]any)) != 1 {
		t.Errorf("repeat push code=%d res=%v", code, resA2)
	}
	_, stA2 := doJSONAuth(t, *h, "GET", "/api/playback/"+item.ID.String()+"/state", "", accessA)
	if stA2["position_ms"].(float64) != 1000 {
		t.Errorf("repeat push changed A position to %v", stA2["position_ms"])
	}
	// 超长 op_id 应报错而不是写入超大主键
	long := strings.Repeat("x", 200)
	code, resLong := doJSONAuth(t, *h, "POST", "/api/sync/push",
		`{"ops":[{"op_id":"`+long+`","entity":"user_media_state","entity_id":"`+item.ID.String()+`","op":"upsert","payload":{}}]}`, accessA)
	if code != 200 || len(resLong["errors"].([]any)) != 1 {
		t.Errorf("long op_id: code=%d res=%v", code, resLong)
	}
}

// 搜索与剧集列表不应返回离线（available=false）条目
func TestSearchAndShowsExcludeUnavailable(t *testing.T) {
	h, db := setupAuthServer(t)
	access, _ := registerUser(t, *h, "search_user", "pass123")

	offMovie := model.Item{ID: uuid.New(), Kind: "movie", Path: "off/Ghost.2020.mkv", Title: "Ghost Story", Available: false, Metadata: model.JSONMap{}}
	onMovie := model.Item{ID: uuid.New(), Kind: "movie", Path: "on/Ghost.2021.mkv", Title: "Ghost Rider", Available: true, Metadata: model.JSONMap{}}
	showID := uuid.New()
	season, episode := 1, 1
	offEp := model.Item{ID: uuid.New(), Kind: "episode", Path: "off/Show.S01E01.mkv", Title: "Offline Show",
		ShowID: &showID, Season: &season, Episode: &episode, Available: false, Metadata: model.JSONMap{}}
	db.Create(&offMovie)
	db.Create(&onMovie)
	db.Create(&offEp)
	// GORM 对 bool 零值会套用 default:true，离线状态需显式更新
	db.Model(&model.Item{}).Where("id = ?", offMovie.ID).Update("available", false)
	db.Model(&model.Item{}).Where("id = ?", offEp.ID).Update("available", false)

	// 数据库 LIKE 兜底：只应返回 onMovie
	_, res := doJSONAuth(t, *h, "GET", "/api/search?q=Ghost", "", access)
	items := res["items"].([]any)
	if len(items) != 1 || items[0].(map[string]any)["id"].(string) != onMovie.ID.String() {
		t.Errorf("search items = %v, want only available movie", items)
	}
	// 剧集列表不应展示只有离线集的剧
	_, shows := doJSONAuth(t, *h, "GET", "/api/library/shows", "", access)
	if total := shows["total"].(float64); total != 0 {
		t.Errorf("shows total = %v, want 0 (offline episodes must be excluded)", total)
	}
	// 继续观看不应返回已离线条目的进度
	_, putRes := doJSONAuth(t, *h, "PUT", "/api/playback/"+offMovie.ID.String()+"/state",
		`{"position_ms":5000,"duration_ms":100000}`, access)
	if putRes == nil {
		t.Fatal("put state failed")
	}
	_, cont := doJSONAuth(t, *h, "GET", "/api/playback/continue", "", access)
	if total := cont["total"].(float64); total != 0 {
		t.Errorf("continue total = %v, want 0 for offline item", total)
	}
}

// WS 服务端必须周期性发送 Ping，否则读超时（120s）会把空闲连接断开
func TestWebSocketSendsPing(t *testing.T) {
	old := wsPingInterval
	wsPingInterval = 40 * time.Millisecond
	t.Cleanup(func() { wsPingInterval = old })

	h, _ := setupAuthServer(t)
	access, _ := registerUser(t, *h, "ping_user", "pass123")
	srv := httptest.NewServer(*h)
	defer srv.Close()
	wsURL := "ws" + strings.TrimPrefix(srv.URL, "http") + "/ws/sync?token=" + access
	conn, _, err := websocket.DefaultDialer.Dial(wsURL, nil)
	if err != nil {
		t.Fatalf("dial: %v", err)
	}
	defer conn.Close()

	pings := make(chan struct{}, 1)
	conn.SetPingHandler(func(appData string) error {
		select {
		case pings <- struct{}{}:
		default:
		}
		return conn.WriteControl(websocket.PongMessage, []byte(appData), time.Now().Add(time.Second))
	})
	go func() {
		for {
			if _, _, err := conn.ReadMessage(); err != nil {
				return
			}
		}
	}()
	select {
	case <-pings:
	case <-time.After(2 * time.Second):
		t.Fatal("did not receive server ping within 2s")
	}
}

func itoa(n int) string {
	if n == 0 {
		return "0"
	}
	neg := n < 0
	if neg {
		n = -n
	}
	var b [20]byte
	i := len(b)
	for n > 0 {
		i--
		b[i] = byte('0' + n%10)
		n /= 10
	}
	if neg {
		i--
		b[i] = '-'
	}
	return string(b[i:])
}
