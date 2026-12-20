package media

import (
	"context"
	"os"
	"path/filepath"
	"strings"
	"testing"

	"golang.org/x/text/encoding/simplifiedchinese"
)

func TestSRTToVTT(t *testing.T) {
	srt := "1\r\n00:00:01,500 --> 00:00:04,000\r\nHello\r\n\r\n2\r\n00:00:05,250 --> 00:00:06,750\r\nWorld\r\n"
	vtt := string(SRTToVTT([]byte(srt)))
	if !strings.HasPrefix(vtt, "WEBVTT\n\n") {
		t.Errorf("missing WEBVTT header: %q", vtt)
	}
	if !strings.Contains(vtt, "00:00:01.500 --> 00:00:04.000") {
		t.Errorf("commas not converted: %q", vtt)
	}
	if strings.Contains(vtt, ",") && strings.Contains(vtt, "00:00:01,500") {
		t.Errorf("SRT timestamp comma remains: %q", vtt)
	}
	if !strings.Contains(vtt, "Hello") || !strings.Contains(vtt, "World") {
		t.Errorf("content lost: %q", vtt)
	}
}

func TestKeepOrConvertToVTT(t *testing.T) {
	vtt := []byte("WEBVTT\n\n00:00:01.000 --> 00:00:02.000\nhi\n")
	if got := KeepOrConvertToVTT("vtt", vtt); string(got) != string(vtt) {
		t.Errorf("vtt should pass through unchanged")
	}
	srt := []byte("1\n00:00:01,000 --> 00:00:02,000\nhi\n")
	if got := KeepOrConvertToVTT("srt", srt); !strings.HasPrefix(string(got), "WEBVTT") {
		t.Errorf("srt should convert to vtt: %q", got)
	}
}

func TestDetectLang(t *testing.T) {
	cases := map[string]string{
		"Movie.2020.en.srt":  "en",
		"Movie.2020.zh.srt":  "zh",
		"Movie.chi.ass":      "zh",
		"Movie.2020.ja.ass":  "ja",
		"Movie.2020.srt":     "",
		"Movie.eng.vtt":      "en",
		"Show.S01E01.zh.vtt": "zh",
	}
	for name, want := range cases {
		if got := DetectLang(name); got != want {
			t.Errorf("DetectLang(%q) = %q, want %q", name, got, want)
		}
	}
}

func TestDiscoverSubtitles(t *testing.T) {
	dir := t.TempDir()
	mk := func(n string) {
		if err := os.WriteFile(filepath.Join(dir, n), []byte("x"), 0o644); err != nil {
			t.Fatal(err)
		}
	}
	mk("Movie.2020.mkv")
	mk("Movie.2020.srt")
	mk("Movie.2020.en.srt")
	mk("Movie.2020.zh.ass")
	mk("Movie.2020.mkv.srt") // 也支持 mkv 后缀命名
	mk("Other.Movie.srt")
	mk("Movie.2020.txt")

	subs, err := DiscoverSubtitles(filepath.Join(dir, "Movie.2020.mkv"))
	if err != nil {
		t.Fatal(err)
	}
	if len(subs) != 4 {
		t.Fatalf("subs = %+v, want 4", subs)
	}
	names := map[string]bool{}
	for _, s := range subs {
		names[s.Name] = true
	}
	for _, want := range []string{"Movie.2020.srt", "Movie.2020.en.srt", "Movie.2020.zh.ass", "Movie.2020.mkv.srt"} {
		if !names[want] {
			t.Errorf("missing subtitle %s in %+v", want, names)
		}
	}
	if names["Other.Movie.srt"] {
		t.Error("Other.Movie.srt should not match")
	}
}

func TestFindSidecarBlocksTraversal(t *testing.T) {
	subs := []SidecarSubtitle{{Name: "a.srt"}, {Name: "b.srt"}}
	if _, ok := FindSidecar(subs, "a.srt"); !ok {
		t.Error("should find a.srt")
	}
	for _, bad := range []string{"../a.srt", "..", "a/b.srt", `..\a.srt`} {
		if _, ok := FindSidecar(subs, bad); ok {
			t.Errorf("FindSidecar should reject %q", bad)
		}
	}
	if _, ok := FindSidecar(subs, "c.srt"); ok {
		t.Error("should not find missing file")
	}
}

func TestDecodeSubtitleText_GBKAndUTF8(t *testing.T) {
	zh := "1\n00:00:01,000 --> 00:00:02,000\n中文字幕测试\n"
	// UTF-8 保持不变
	if got := DecodeSubtitleText([]byte(zh)); got != zh {
		t.Errorf("utf8 decode changed text: %q", got)
	}
	// GBK 编码回退解码
	gbk, err := simplifiedchinese.GBK.NewEncoder().Bytes([]byte(zh))
	if err != nil {
		t.Fatal(err)
	}
	if got := DecodeSubtitleText(gbk); got != zh {
		t.Errorf("GBK decode = %q, want %q", got, zh)
	}
	// UTF-8 BOM 去除
	if got := DecodeSubtitleText(append([]byte{0xEF, 0xBB, 0xBF}, []byte("hi")...)); got != "hi" {
		t.Errorf("BOM not stripped: %q", got)
	}
	// ConvertSubtitleBytesToVTT: GBK SRT -> UTF-8 VTT
	vtt, err := ConvertSubtitleBytesToVTT(context.Background(), "srt", gbk)
	if err != nil {
		t.Fatal(err)
	}
	if !strings.Contains(string(vtt), "WEBVTT") || !strings.Contains(string(vtt), "中文字幕测试") {
		t.Errorf("vtt = %q", vtt)
	}
	if !strings.Contains(string(vtt), "00:00:01.000 --> 00:00:02.000") {
		t.Errorf("time format not converted: %q", vtt)
	}
}

func TestMatchSidecarName(t *testing.T) {
	cases := []struct {
		video, cand string
		want        bool
	}{
		{"Movie.mkv", "Movie.srt", true},
		{"Movie.mkv", "Movie.zh.srt", true},
		{"Movie.2020.mkv", "Movie.2020.en.ass", true},
		{"Movie.mkv", "Movie.zh.forced.srt", false},
		{"Movie.mkv", "Other.srt", false},
		{"Movie.mkv", "Movie.txt", false},
		{"Movie.mkv", "Movie2.srt", false},
	}
	for _, c := range cases {
		if got := MatchSidecarName(c.video, c.cand); got != c.want {
			t.Errorf("MatchSidecarName(%q,%q) = %v, want %v", c.video, c.cand, got, c.want)
		}
	}
}
