package api

import (
	"bytes"
	"encoding/json"
	"fmt"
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
	"github.com/google/uuid"
	"golang.org/x/text/encoding/simplifiedchinese"
)

type countingResponseWriter struct {
	http.ResponseWriter
	n int64
}

func (c *countingResponseWriter) Write(p []byte) (int, error) {
	n, err := c.ResponseWriter.Write(p)
	c.n += int64(n)
	return n, err
}

// mockMediaWebDAV 提供最小 WebDAV 服务：PROPFIND 列目录/单文件属性，GET/HEAD 支持 Range 并统计服务字节数
func mockMediaWebDAV(t *testing.T, files map[string][]byte) (*httptest.Server, *atomic.Int64) {
	t.Helper()
	var served atomic.Int64
	writeEntry := func(b *strings.Builder, href string, size int) {
		fmt.Fprintf(b, `<d:response><d:href>%s</d:href><d:propstat><d:prop><d:resourcetype/><d:getcontentlength>%d</d:getcontentlength><d:getlastmodified>Wed, 21 Oct 2015 07:28:00 GMT</d:getlastmodified></d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response>`, href, size)
	}
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		p := r.URL.Path
		switch r.Method {
		case "PROPFIND":
			w.Header().Set("Content-Type", "application/xml")
			w.WriteHeader(http.StatusMultiStatus)
			var b strings.Builder
			b.WriteString(`<?xml version="1.0" encoding="utf-8"?><d:multistatus xmlns:d="DAV:">`)
			if data, ok := files[p]; ok {
				writeEntry(&b, p, len(data))
			} else {
				prefix := strings.TrimRight(p, "/") + "/"
				for fp, d := range files {
					if strings.HasPrefix(fp, prefix) {
						writeEntry(&b, fp, len(d))
					}
				}
			}
			b.WriteString(`</d:multistatus>`)
			_, _ = io.WriteString(w, b.String())
		case http.MethodGet, http.MethodHead:
			data, ok := files[p]
			if !ok {
				w.WriteHeader(http.StatusNotFound)
				return
			}
			cw := &countingResponseWriter{ResponseWriter: w}
			http.ServeContent(cw, r, filepath.Base(p), time.Time{}, bytes.NewReader(data))
			served.Add(cw.n)
		default:
			w.WriteHeader(http.StatusMethodNotAllowed)
		}
	}))
	t.Cleanup(srv.Close)
	return srv, &served
}

// makeTestVideo 生成带 faststart 的 mp4（无 ffmpeg 时跳过测试）
func makeTestVideo(t *testing.T) []byte {
	t.Helper()
	ff, err := exec.LookPath("ffmpeg")
	if err != nil {
		t.Skip("ffmpeg not found")
	}
	if _, err := exec.LookPath("ffprobe"); err != nil {
		t.Skip("ffprobe not found")
	}
	out := filepath.Join(t.TempDir(), "Movie.mp4")
	cmd := exec.Command(ff, "-y", "-f", "lavfi", "-i", "testsrc=duration=8:size=320x240:rate=15",
		"-f", "lavfi", "-i", "sine=frequency=440:duration=8",
		"-c:v", "libx264", "-preset", "ultrafast", "-b:v", "400k", "-c:a", "aac", "-shortest",
		"-movflags", "+faststart", out)
	if b, err := cmd.CombinedOutput(); err != nil {
		t.Skipf("ffmpeg generate failed: %v: %s", err, b)
	}
	data, err := os.ReadFile(out)
	if err != nil {
		t.Fatal(err)
	}
	return data
}

// 远程 WebDAV 源：probe 经回环源桥只读取必要字节，并写入探测缓存；截图带缓存
func TestRemoteBridgeProbeCacheAndScreenshot(t *testing.T) {
	video := makeTestVideo(t)
	// 追加 40MB 填充，验证 ffprobe 经源桥只做 Range 读取而不会整文件下载
	bigVideo := append(append([]byte{}, video...), make([]byte, 40<<20)...)
	srv, served := mockMediaWebDAV(t, map[string][]byte{"/movies/Movie.mp4": bigVideo})

	h, db, _ := setupAuthServerWith(t, nil)
	access, _ := registerUserWithDevice(t, h, "bridge_user", "pass123", "dev-bridge")
	src := model.MediaSource{ID: uuid.New(), Kind: "webdav", Name: "dav", Config: model.JSONMap{"url": srv.URL}, Enabled: true}
	if err := db.Create(&src).Error; err != nil {
		t.Fatal(err)
	}
	item := model.Item{ID: uuid.New(), SourceID: src.ID, Kind: "movie", Path: "movies/Movie.mp4",
		Size: int64(len(bigVideo)), Mtime: 1700000000000, Title: "Movie", Available: true, Metadata: model.JSONMap{}}
	if err := db.Create(&item).Error; err != nil {
		t.Fatal(err)
	}

	// 1) 首次 probe：成功并只读取部分字节（通过桥 Range），不落盘整文件
	code, res := doJSONAuth(t, h, "GET", "/api/stream/"+item.ID.String()+"/probe", "", access)
	if code != 200 {
		t.Fatalf("probe = %d %v", code, res)
	}
	if res["directplay"] != true || res["has_video"] != true {
		t.Errorf("probe res = %v", res)
	}
	if dur, _ := res["duration"].(float64); dur <= 0 {
		t.Errorf("duration = %v", res["duration"])
	}
	served1 := served.Load()
	if served1 <= 0 {
		t.Fatal("probe served 0 bytes from source")
	}
	if served1 >= int64(len(bigVideo)) {
		t.Errorf("probe read %d bytes >= full file %d (bridge should range-read only)", served1, len(bigVideo))
	}
	if served1 > 20<<20 {
		t.Errorf("probe read %d bytes, expected bounded by probesize (~5MB), not full 40MB", served1)
	}
	// 2) 探测缓存已写入 item.metadata.media_probe
	var fresh model.Item
	if err := db.First(&fresh, "id = ?", item.ID).Error; err != nil {
		t.Fatal(err)
	}
	if _, ok := fresh.Metadata["media_probe"]; !ok {
		t.Errorf("media_probe not cached in metadata: %v", fresh.Metadata)
	}
	// 3) 第二次 probe 命中缓存，不再读取源
	code, _ = doJSONAuth(t, h, "GET", "/api/stream/"+item.ID.String()+"/probe", "", access)
	if code != 200 {
		t.Fatalf("second probe = %d", code)
	}
	if served.Load() != served1 {
		t.Errorf("cached probe still read source: before=%d after=%d", served1, served.Load())
	}
	// 4) chapters 也复用缓存
	code, _ = doJSONAuth(t, h, "GET", "/api/stream/"+item.ID.String()+"/chapters", "", access)
	if code != 200 || served.Load() != served1 {
		t.Errorf("chapters = %d served delta=%d (should reuse probe cache)", code, served.Load()-served1)
	}

	// 5) 截图：首次生成并缓存，第二次不再读取源
	req, _ := http.NewRequest("GET", "/api/stream/"+item.ID.String()+"/screenshot?t=2", nil)
	req.Header.Set("Authorization", "Bearer "+access)
	w := httptest.NewRecorder()
	h.ServeHTTP(w, req)
	if w.Code != 200 || w.Header().Get("Content-Type") != "image/jpeg" {
		t.Fatalf("screenshot = %d type=%s body=%s", w.Code, w.Header().Get("Content-Type"), w.Body.String())
	}
	if b := w.Body.Bytes(); len(b) < 100 || b[0] != 0xFF || b[1] != 0xD8 {
		t.Errorf("screenshot is not a JPEG (len=%d)", len(b))
	}
	servedAfterShot := served.Load()
	if servedAfterShot <= served1 {
		t.Errorf("screenshot did not read remote source: before=%d after=%d", served1, servedAfterShot)
	}
	w2 := httptest.NewRecorder()
	h.ServeHTTP(w2, req)
	if w2.Code != 200 || !bytes.Equal(w2.Body.Bytes(), w.Body.Bytes()) {
		t.Errorf("cached screenshot mismatch: code=%d", w2.Code)
	}
	if served.Load() != servedAfterShot {
		t.Errorf("cached screenshot still read source: delta=%d", served.Load()-servedAfterShot)
	}
}

// 远程源外挂字幕：列出同目录同名 SRT（GBK 编码）并转 VTT 输出中文
func TestRemoteSidecarSubtitleGBK(t *testing.T) {
	zh := "1\r\n00:00:01,000 --> 00:00:02,000\r\n中文字幕测试\r\n"
	gbk, err := simplifiedchinese.GBK.NewEncoder().Bytes([]byte(zh))
	if err != nil {
		t.Fatal(err)
	}
	files := map[string][]byte{
		"/movies/Movie.mp4":        []byte("not-a-real-video"),
		"/movies/Movie.zh.srt":     gbk,
		"/movies/Other.srt":        []byte("should-not-match"),
		"/movies/sub/Movie.en.srt": []byte("nested"),
	}
	srv, _ := mockMediaWebDAV(t, files)
	h, db, _ := setupAuthServerWith(t, nil)
	access, _ := registerUserWithDevice(t, h, "sub_user", "pass123", "dev-sub")
	src := model.MediaSource{ID: uuid.New(), Kind: "webdav", Name: "dav", Config: model.JSONMap{"url": srv.URL}, Enabled: true}
	db.Create(&src)
	item := model.Item{ID: uuid.New(), SourceID: src.ID, Kind: "movie", Path: "movies/Movie.mp4",
		Size: int64(len(files["/movies/Movie.mp4"])), Mtime: 1, Title: "Movie", Available: true, Metadata: model.JSONMap{}}
	db.Create(&item)

	// 字幕列表包含且仅包含 Movies 同目录同名外挂字幕
	code, res := doJSONAuth(t, h, "GET", "/api/stream/"+item.ID.String()+"/subtitles", "", access)
	if code != 200 {
		t.Fatalf("subtitles = %d %v", code, res)
	}
	items := res["items"].([]any)
	if len(items) != 1 {
		t.Fatalf("subtitle items = %v, want 1 (Movie.zh.srt)", items)
	}
	first := items[0].(map[string]any)
	if first["source"] != "sidecar" || first["name"] != "Movie.zh.srt" || first["language"] != "zh" {
		t.Errorf("subtitle entry = %v", first)
	}

	// 换取 subtitle 媒体令牌后读取内容
	code, tokRes := doJSONAuth(t, h, "POST", "/api/media/token",
		`{"item_id":"`+item.ID.String()+`","scope":"subtitle"}`, access)
	if code != 200 {
		t.Fatalf("subtitle media token = %d %v", code, tokRes)
	}
	mt := tokRes["token"].(string)
	req := httptest.NewRequest("GET", "/api/stream/"+item.ID.String()+"/subtitles/content?file=Movie.zh.srt&mt="+mt, nil)
	w := httptest.NewRecorder()
	h.ServeHTTP(w, req)
	if w.Code != 200 {
		t.Fatalf("subtitle content = %d body=%s", w.Code, w.Body.String())
	}
	body := w.Body.String()
	if !strings.Contains(body, "WEBVTT") || !strings.Contains(body, "中文字幕测试") {
		t.Errorf("vtt content wrong (GBK decode?): %q", body)
	}
	if !strings.Contains(body, "00:00:01.000 --> 00:00:02.000") {
		t.Errorf("srt time not converted: %q", body)
	}
	// 不在字幕匹配范围内的文件名不能读取
	reqBad := httptest.NewRequest("GET", "/api/stream/"+item.ID.String()+"/subtitles/content?file=Other.srt&mt="+mt, nil)
	wBad := httptest.NewRecorder()
	h.ServeHTTP(wBad, reqBad)
	if wBad.Code != 404 {
		t.Errorf("unrelated subtitle file status = %d, want 404", wBad.Code)
	}
}

// Alist auto 模式：直链落在回环/私网时不能 302，必须回退服务端代理
func TestAlistAutoModeFallsBackToProxyForLoopback(t *testing.T) {
	video := []byte("alist-video-bytes")
	var srv *httptest.Server
	srv = httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		switch r.URL.Path {
		case "/api/fs/get":
			_ = json.NewEncoder(w).Encode(map[string]any{
				"code": 200, "data": map[string]any{"raw_url": srv.URL + "/raw/Movie.mkv"},
			})
		case "/api/fs/list":
			_ = json.NewEncoder(w).Encode(map[string]any{
				"code": 200, "data": map[string]any{"files": []any{
					map[string]any{"name": "Movie.mkv", "is_dir": false, "size": len(video)},
				}},
			})
		case "/raw/Movie.mkv":
			w.WriteHeader(200)
			_, _ = w.Write(video)
		default:
			w.WriteHeader(404)
		}
	}))
	defer srv.Close()

	h, db, _ := setupAuthServerWith(t, nil)
	access, _ := registerUserWithDevice(t, h, "alist_user", "pass123", "dev-alist")
	src := model.MediaSource{ID: uuid.New(), Kind: "alist", Name: "alist",
		Config: model.JSONMap{"url": srv.URL, "token": "tok", "mode": "auto"}, Enabled: true}
	db.Create(&src)
	item := model.Item{ID: uuid.New(), SourceID: src.ID, Kind: "movie", Path: "movies/Movie.mkv",
		Size: int64(len(video)), Mtime: 1, Title: "Movie", Available: true, Metadata: model.JSONMap{}}
	db.Create(&item)

	// 直连请求：直链是 127.0.0.1，不可交给客户端 → 不返回 302，而是代理返回字节
	req := httptest.NewRequest("GET", "/api/stream/"+item.ID.String()+"/direct?mt="+mustDirectToken(t, h, access, item.ID.String()), nil)
	w := httptest.NewRecorder()
	h.ServeHTTP(w, req)
	if w.Code == http.StatusFound || w.Code == http.StatusMovedPermanently {
		t.Errorf("loopback raw url should not redirect, got %d -> %s", w.Code, w.Header().Get("Location"))
	}
	if w.Code != 200 {
		t.Fatalf("proxy fallback = %d body=%s", w.Code, w.Body.String())
	}
	if !bytes.Equal(w.Body.Bytes(), video) {
		t.Errorf("proxy body mismatch: %q", w.Body.String())
	}
}

func mustDirectToken(t *testing.T, h http.Handler, access, itemID string) string {
	t.Helper()
	code, res := doJSONAuth(t, h, "POST", "/api/media/token", `{"item_id":"`+itemID+`","scope":"direct"}`, access)
	if code != 200 {
		t.Fatalf("direct media token = %d %v", code, res)
	}
	return res["token"].(string)
}
