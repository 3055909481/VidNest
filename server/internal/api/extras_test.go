package api

import (
	"encoding/json"
	"io"
	"net/http"
	"net/http/httptest"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"sync/atomic"
	"testing"
	"time"

	"github.com/3055909481/VidNest/server/internal/model"
	"github.com/3055909481/VidNest/server/internal/subtitles"
	"github.com/google/uuid"
	"golang.org/x/text/encoding/simplifiedchinese"
)

func doRaw(t *testing.T, h http.Handler, method, path string, headers map[string]string) *httptest.ResponseRecorder {
	t.Helper()
	req := httptest.NewRequest(method, path, nil)
	for k, v := range headers {
		req.Header.Set(k, v)
	}
	w := httptest.NewRecorder()
	h.ServeHTTP(w, req)
	return w
}

func mediaToken(t *testing.T, h http.Handler, access, itemID, scope string) string {
	t.Helper()
	code, res := doJSONAuth(t, h, "POST", "/api/media/token",
		`{"item_id":"`+itemID+`","scope":"`+scope+`"}`, access)
	if code != http.StatusOK {
		t.Fatalf("media token %s = %d %v", scope, code, res)
	}
	return res["token"].(string)
}

func TestCacheImageEndpoint(t *testing.T) {
	app, _, _ := newTestApp(t, nil)
	h := app.Router().Handler
	name := strings.Repeat("a", 40) + ".jpg"
	if err := os.MkdirAll(app.imageDir, 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(app.imageDir, name), []byte("JPEG-BYTES"), 0o644); err != nil {
		t.Fatal(err)
	}
	// 公开端点：无需认证
	w := doRaw(t, h, "GET", "/api/images/"+name, nil)
	if w.Code != http.StatusOK {
		t.Fatalf("cached image = %d body=%s", w.Code, w.Body.String())
	}
	if w.Body.String() != "JPEG-BYTES" {
		t.Errorf("body = %q", w.Body.String())
	}
	if ct := w.Header().Get("Content-Type"); ct != "image/jpeg" {
		t.Errorf("content-type = %q", ct)
	}
	if cc := w.Header().Get("Cache-Control"); !strings.Contains(cc, "max-age=86400") {
		t.Errorf("cache-control = %q", cc)
	}
	// 非法名称 → 400
	if w := doRaw(t, h, "GET", "/api/images/not-valid.jpg", nil); w.Code != http.StatusBadRequest {
		t.Errorf("invalid name = %d, want 400", w.Code)
	}
	// 合法但不存在 → 404
	missing := strings.Repeat("b", 40) + ".png"
	if w := doRaw(t, h, "GET", "/api/images/"+missing, nil); w.Code != http.StatusNotFound {
		t.Errorf("missing image = %d, want 404", w.Code)
	}
}

func TestOnlineSubtitlesSearchAndDownload(t *testing.T) {
	// OpenSubtitles mock：搜索 + 下载接口 + 预签名文件（GBK 编码 SRT）
	var downloadCalls, fileCalls atomic.Int32
	gbkSRT, _ := simplifiedchinese.GBK.NewEncoder().Bytes([]byte("1\n00:00:01,000 --> 00:00:02,000\n中文字幕测试\n"))
	var osSrv *httptest.Server
	osSrv = httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		switch r.URL.Path {
		case "/subtitles":
			if r.Header.Get("Api-Key") != "osk" {
				t.Errorf("search missing Api-Key: %q", r.Header.Get("Api-Key"))
			}
			if r.URL.Query().Get("query") != "Inception" || r.URL.Query().Get("imdb_id") != "1375666" {
				t.Errorf("search params = %q", r.URL.RawQuery)
			}
			_, _ = io.WriteString(w, `{"data":[{"attributes":{"language":"zh-cn","release":"Inception.2010",
				"download_count":10,"files":[{"file_id":101,"file_name":"Inception.zh.srt"}],
				"feature_details":{"title":"Inception"}}}]}`)
		case "/download":
			downloadCalls.Add(1)
			if r.Method != http.MethodPost {
				t.Errorf("download method = %s", r.Method)
			}
			_, _ = io.WriteString(w, `{"link":"`+osSrv.URL+`/files/101.srt","file_name":"Inception.zh.srt"}`)
		case "/files/101.srt":
			fileCalls.Add(1)
			_, _ = w.Write(gbkSRT)
		default:
			w.WriteHeader(404)
		}
	}))
	defer osSrv.Close()

	app, db, _ := newTestApp(t, nil)
	app.onlineSubs = subtitles.NewClient("osk", "", "", osSrv.URL)
	h := app.Router().Handler
	// 首个用户 admin，第二个为 member（验证普通成员可用）
	registerUser(t, h, "os_admin", "pass123")
	member, _ := registerUser(t, h, "os_member", "pass123")

	item := model.Item{ID: uuid.New(), Kind: "movie", Path: "Inception.2010.mkv", Title: "Inception",
		IMDbID: "tt1375666", Available: true, Metadata: model.JSONMap{}}
	if err := db.Create(&item).Error; err != nil {
		t.Fatal(err)
	}

	// 搜索：member 可用
	code, res := doJSONAuth(t, h, "POST", "/api/stream/"+item.ID.String()+"/subtitles/search", `{}`, member)
	if code != http.StatusOK {
		t.Fatalf("search = %d %v", code, res)
	}
	items := res["items"].([]any)
	if len(items) != 1 {
		t.Fatalf("items = %v", items)
	}
	first := items[0].(map[string]any)
	if first["file_id"] != float64(101) || first["language"] != "zh-cn" ||
		first["url"] != "/api/stream/"+item.ID.String()+"/subtitles/online/101" {
		t.Errorf("item = %v", first)
	}

	// 下载并转 VTT：需 subtitle scope 媒体令牌
	mt := mediaToken(t, h, member, item.ID.String(), "subtitle")
	url := "/api/stream/" + item.ID.String() + "/subtitles/online/101?mt=" + mt
	w := doRaw(t, h, "GET", url, nil)
	if w.Code != http.StatusOK {
		t.Fatalf("online subtitle = %d body=%s", w.Code, w.Body.String())
	}
	body := w.Body.String()
	if !strings.HasPrefix(body, "WEBVTT") || !strings.Contains(body, "中文字幕测试") ||
		!strings.Contains(body, "00:00:01.000 --> 00:00:02.000") {
		t.Errorf("vtt body = %q", body)
	}
	// 第二次命中磁盘缓存：不再调用下载接口
	w2 := doRaw(t, h, "GET", url, nil)
	if w2.Code != http.StatusOK || w2.Body.String() != body {
		t.Errorf("cached fetch = %d %q", w2.Code, w2.Body.String())
	}
	if downloadCalls.Load() != 1 || fileCalls.Load() != 1 {
		t.Errorf("download calls = %d file calls = %d, want 1/1", downloadCalls.Load(), fileCalls.Load())
	}
	// 无令牌 → 401；非法 fileid → 400；不匹配 scope 令牌 → 401
	if w := doRaw(t, h, "GET", "/api/stream/"+item.ID.String()+"/subtitles/online/101", nil); w.Code != http.StatusUnauthorized {
		t.Errorf("no token = %d, want 401", w.Code)
	}
	if w := doRaw(t, h, "GET", "/api/stream/"+item.ID.String()+"/subtitles/online/abc?mt="+mt, nil); w.Code != http.StatusBadRequest {
		t.Errorf("bad fileid = %d, want 400", w.Code)
	}
	directMt := mediaToken(t, h, member, item.ID.String(), "direct")
	if w := doRaw(t, h, "GET", "/api/stream/"+item.ID.String()+"/subtitles/online/101?mt="+directMt, nil); w.Code != http.StatusUnauthorized {
		t.Errorf("wrong scope = %d, want 401", w.Code)
	}

	// 未配置 API Key：搜索返回 400
	app2, db2, _ := newTestApp(t, nil)
	h2 := app2.Router().Handler
	token2, _ := registerUser(t, h2, "os_nokey", "pass123")
	item2 := model.Item{ID: uuid.New(), Kind: "movie", Path: "Inception.2010.mkv", Title: "Inception",
		Available: true, Metadata: model.JSONMap{}}
	if err := db2.Create(&item2).Error; err != nil {
		t.Fatal(err)
	}
	if code, _ := doJSONAuth(t, h2, "POST", "/api/stream/"+item2.ID.String()+"/subtitles/search", `{}`, token2); code != http.StatusBadRequest {
		t.Errorf("disabled search = %d, want 400", code)
	}
}

func TestTrickplayAPI(t *testing.T) {
	ff, err := exec.LookPath("ffmpeg")
	if err != nil {
		t.Skip("ffmpeg not found")
	}
	app, db, _ := newTestApp(t, nil)
	h := app.Router().Handler
	access, _ := registerUser(t, h, "tp_user", "pass123")

	root := t.TempDir()
	videoPath := filepath.Join(root, "Tp.Movie.2024.mp4")
	cmd := exec.Command(ff, "-y", "-hide_banner", "-loglevel", "error",
		"-f", "lavfi", "-i", "testsrc=duration=8:size=64x48:rate=5",
		"-c:v", "libx264", "-preset", "ultrafast", "-pix_fmt", "yuv420p", videoPath)
	if out, err := cmd.CombinedOutput(); err != nil {
		t.Skipf("ffmpeg generate failed: %v: %s", err, out)
	}
	info, err := os.Stat(videoPath)
	if err != nil {
		t.Fatal(err)
	}
	src := model.MediaSource{ID: uuid.New(), Kind: "local", Name: "tp-src",
		Config: model.JSONMap{"root": root}, Enabled: true}
	if err := db.Create(&src).Error; err != nil {
		t.Fatal(err)
	}
	item := model.Item{ID: uuid.New(), SourceID: src.ID, Kind: "movie", Path: "Tp.Movie.2024.mp4",
		Size: info.Size(), Mtime: info.ModTime().Unix(), Title: "Tp Movie", Available: true, Metadata: model.JSONMap{}}
	if err := db.Create(&item).Error; err != nil {
		t.Fatal(err)
	}
	idStr := item.ID.String()

	// 未生成：GET 404
	if code, _ := doJSONAuth(t, h, "GET", "/api/stream/"+idStr+"/trickplay", "", access); code != http.StatusNotFound {
		t.Errorf("trickplay before start = %d, want 404", code)
	}
	// 启动生成
	code, res := doJSONAuth(t, h, "POST", "/api/stream/"+idStr+"/trickplay",
		`{"interval":2,"width":80,"cols":2,"rows":2}`, access)
	if code != http.StatusAccepted {
		t.Fatalf("start trickplay = %d %v", code, res)
	}
	// 轮询至完成
	deadline := time.Now().Add(25 * time.Second)
	var final map[string]any
	for time.Now().Before(deadline) {
		code, got := doJSONAuth(t, h, "GET", "/api/stream/"+idStr+"/trickplay", "", access)
		if code != http.StatusOK {
			t.Fatalf("get trickplay = %d %v", code, got)
		}
		status, _ := got["status"].(string)
		if status == "done" {
			final = got
			break
		}
		if status == "failed" {
			t.Fatalf("trickplay failed: %v", got)
		}
		time.Sleep(100 * time.Millisecond)
	}
	if final == nil {
		t.Fatal("trickplay generation timed out")
	}
	meta := final["meta"].(map[string]any)
	if meta["interval"] != float64(2) || meta["cols"] != float64(2) || meta["rows"] != float64(2) || meta["width"] != float64(80) {
		t.Errorf("meta = %v", meta)
	}
	if meta["height"] == float64(0) || meta["tile_count"].(float64) < 1 {
		t.Errorf("meta dims/tile_count = %v", meta)
	}
	files := meta["files"].([]any)
	if len(files) == 0 {
		t.Fatal("meta files empty")
	}
	firstTile := files[0].(string)

	// 已完成且非 force：再次 POST 直接返回现有结果（202）
	code, res2 := doJSONAuth(t, h, "POST", "/api/stream/"+idStr+"/trickplay", `{}`, access)
	if code != http.StatusAccepted || res2["status"] != "done" {
		t.Errorf("repeat start = %d %v", code, res2)
	}

	// 取雪碧图：需 trickplay scope 媒体令牌
	mt := mediaToken(t, h, access, idStr, "trickplay")
	w := doRaw(t, h, "GET", "/api/stream/"+idStr+"/trickplay/"+firstTile+"?mt="+mt, nil)
	if w.Code != http.StatusOK || w.Body.Len() == 0 {
		t.Fatalf("tile fetch = %d len=%d", w.Code, w.Body.Len())
	}
	if ct := w.Header().Get("Content-Type"); ct != "image/jpeg" {
		t.Errorf("tile content-type = %q", ct)
	}
	if w := doRaw(t, h, "GET", "/api/stream/"+idStr+"/trickplay/"+firstTile, nil); w.Code != http.StatusUnauthorized {
		t.Errorf("tile without token = %d, want 401", w.Code)
	}
	if w := doRaw(t, h, "GET", "/api/stream/"+idStr+"/trickplay/evil.php?mt="+mt, nil); w.Code != http.StatusBadRequest {
		t.Errorf("invalid tile name = %d, want 400", w.Code)
	}
	if w := doRaw(t, h, "GET", "/api/stream/"+idStr+"/trickplay/tile_999.jpg?mt="+mt, nil); w.Code != http.StatusNotFound {
		t.Errorf("missing tile = %d, want 404", w.Code)
	}
}

func TestDownloadsAPI(t *testing.T) {
	app, db, _ := newTestApp(t, nil)
	h := app.Router().Handler
	// 首个用户 admin，第二个为 member（离线下载普通成员可用）
	registerUser(t, h, "dl_admin", "pass123")
	member, _ := registerUser(t, h, "dl_member", "pass123")

	root := t.TempDir()
	content := []byte("DOWNLOAD-BYTES-0123456789")
	fileName := "Test.Movie.2024.mkv"
	if err := os.WriteFile(filepath.Join(root, fileName), content, 0o644); err != nil {
		t.Fatal(err)
	}
	src := model.MediaSource{ID: uuid.New(), Kind: "local", Name: "dl-src",
		Config: model.JSONMap{"root": root}, Enabled: true}
	if err := db.Create(&src).Error; err != nil {
		t.Fatal(err)
	}
	item := model.Item{ID: uuid.New(), SourceID: src.ID, Kind: "movie", Path: fileName,
		Size: int64(len(content)), Title: "Test Movie", Available: true, Metadata: model.JSONMap{}}
	if err := db.Create(&item).Error; err != nil {
		t.Fatal(err)
	}
	idStr := item.ID.String()

	// 创建下载
	code, res := doJSONAuth(t, h, "POST", "/api/downloads", `{"item_id":"`+idStr+`"}`, member)
	if code != http.StatusAccepted && code != http.StatusOK {
		t.Fatalf("create download = %d %v", code, res)
	}
	// 轮询完成
	deadline := time.Now().Add(5 * time.Second)
	var final map[string]any
	for time.Now().Before(deadline) {
		code, got := doJSONAuth(t, h, "GET", "/api/downloads/"+idStr, "", member)
		if code != http.StatusOK {
			t.Fatalf("get download = %d %v", code, got)
		}
		status, _ := got["status"].(string)
		if status != "running" {
			final = got
			break
		}
		time.Sleep(20 * time.Millisecond)
	}
	if final == nil {
		t.Fatal("download did not finish")
	}
	if final["status"] != "done" || final["bytes_done"] != float64(len(content)) || final["bytes_total"] != float64(len(content)) {
		t.Errorf("download task = %v", final)
	}
	if final["file_name"] != "Test Movie.mkv" {
		t.Errorf("file_name = %v", final["file_name"])
	}
	// 重复创建返回现有（200）
	code, res3 := doJSONAuth(t, h, "POST", "/api/downloads", `{"item_id":"`+idStr+`"}`, member)
	if code != http.StatusOK || res3["status"] != "done" {
		t.Errorf("repeat create = %d %v", code, res3)
	}
	// 列表
	_, list := doJSONAuth(t, h, "GET", "/api/downloads", "", member)
	if list["total"] != float64(1) {
		t.Errorf("downloads list = %v", list)
	}

	// 取文件：需 download scope 媒体令牌；支持 Range
	mt := mediaToken(t, h, member, idStr, "download")
	w := doRaw(t, h, "GET", "/api/stream/"+idStr+"/download?mt="+mt, nil)
	if w.Code != http.StatusOK || w.Body.String() != string(content) {
		t.Fatalf("download file = %d body=%q", w.Code, w.Body.String())
	}
	if cd := w.Header().Get("Content-Disposition"); !strings.Contains(cd, "attachment") {
		t.Errorf("content-disposition = %q", cd)
	}
	wRange := doRaw(t, h, "GET", "/api/stream/"+idStr+"/download?mt="+mt, map[string]string{"Range": "bytes=0-7"})
	if wRange.Code != http.StatusPartialContent || wRange.Body.String() != string(content[:8]) {
		t.Errorf("range download = %d body=%q", wRange.Code, wRange.Body.String())
	}
	if w := doRaw(t, h, "GET", "/api/stream/"+idStr+"/download", nil); w.Code != http.StatusUnauthorized {
		t.Errorf("download without token = %d, want 401", w.Code)
	}

	// 未知条目 404；非法 body 400
	if code, _ := doJSONAuth(t, h, "POST", "/api/downloads", `{"item_id":"`+uuid.NewString()+`"}`, member); code != http.StatusNotFound {
		t.Errorf("unknown item = %d, want 404", code)
	}
	if code, _ := doJSONAuth(t, h, "POST", "/api/downloads", `{}`, member); code != http.StatusBadRequest {
		t.Errorf("missing item_id = %d, want 400", code)
	}

	// 删除：文件与任务移除
	if code, _ := doJSONAuth(t, h, "DELETE", "/api/downloads/"+idStr, "", member); code != http.StatusOK {
		t.Errorf("delete download = %d, want 200", code)
	}
	if code, _ := doJSONAuth(t, h, "GET", "/api/downloads/"+idStr, "", member); code != http.StatusNotFound {
		t.Errorf("download after delete = %d, want 404", code)
	}
	if w := doRaw(t, h, "GET", "/api/stream/"+idStr+"/download?mt="+mt, nil); w.Code != http.StatusNotFound {
		t.Errorf("download file after delete = %d, want 404", w.Code)
	}
	// 校验 json 可序列化（任务字段）
	if _, err := json.Marshal(final); err != nil {
		t.Errorf("marshal download task: %v", err)
	}
}
