package media

import (
	"context"
	"strings"
	"testing"
)

const sampleEncodersOutput = `Encoders:
 V..... = Video
 ------. = Frame-level multithreading
 ...
 ------
 V..... libx264              libx264 H.264 / AVC / MPEG-4 AVC / MPEG-4 part 10 (codec h264)
 V..... h264_nvenc           NVIDIA NVENC H.264 encoder (codec h264)
 V..... h264_qsv             Intel QSV H.264 encoder (codec h264)
 V..... h264_videotoolbox    VideoToolbox H.264 Encoder (codec h264)
 A..... aac                  AAC (Advanced Audio Coding)
 S..... srt                  SubRip subtitle
`

func TestParseEncoderList(t *testing.T) {
	avail := ParseEncoderList(sampleEncodersOutput)
	for _, name := range []string{"libx264", "h264_nvenc", "h264_qsv", "h264_videotoolbox"} {
		if !avail[name] {
			t.Errorf("encoder %s should be parsed as available", name)
		}
	}
	if avail["aac"] || avail["srt"] {
		t.Errorf("audio/subtitle encoders should not be in video set: %v", avail)
	}
}

func TestPickEncoderPriority(t *testing.T) {
	// 全部可用 → nvenc 优先
	got := PickEncoder(map[string]bool{"libx264": true, "h264_nvenc": true, "h264_qsv": true, "h264_videotoolbox": true})
	if got.Name != "h264_nvenc" || !got.Hardware {
		t.Errorf("PickEncoder all = %+v, want h264_nvenc", got)
	}
	// 没有 nvenc → qsv
	got = PickEncoder(map[string]bool{"h264_qsv": true, "h264_videotoolbox": true, "libx264": true})
	if got.Name != "h264_qsv" || !got.Hardware {
		t.Errorf("PickEncoder no nvenc = %+v, want h264_qsv", got)
	}
	// 只有 videotoolbox
	got = PickEncoder(map[string]bool{"h264_videotoolbox": true, "libx264": true})
	if got.Name != "h264_videotoolbox" || !got.Hardware {
		t.Errorf("PickEncoder vt = %+v, want h264_videotoolbox", got)
	}
	// 全软编
	got = PickEncoder(map[string]bool{"libx264": true})
	if got.Name != "libx264" || got.Hardware {
		t.Errorf("PickEncoder software = %+v, want libx264", got)
	}
	// 空表 → 软编兜底
	got = PickEncoder(map[string]bool{})
	if got.Name != "libx264" || got.Hardware {
		t.Errorf("PickEncoder empty = %+v, want libx264 fallback", got)
	}
}

func TestDetectEncoders(t *testing.T) {
	list, picked := DetectEncoders(context.Background())
	if len(list) == 0 {
		t.Fatal("DetectEncoders returned empty list")
	}
	if picked.Name == "" {
		t.Fatal("DetectEncoders returned empty pick")
	}
	// 列表必须包含最终选择
	found := false
	for _, e := range list {
		if e.Name == picked.Name {
			found = true
		}
	}
	if !found {
		t.Errorf("picked %q not in list %+v", picked.Name, list)
	}
}

func TestEncoderArgs(t *testing.T) {
	cases := []struct {
		encoder string
		want    string
	}{
		{"h264_nvenc", "-c:v h264_nvenc -preset p4 -cq 23"},
		{"h264_qsv", "-c:v h264_qsv -global_quality 23"},
		{"h264_videotoolbox", "-c:v h264_videotoolbox -b:v 6M"},
		{"", "-c:v libx264 -preset veryfast -crf 22"},
		{"libx264", "-c:v libx264 -preset veryfast -crf 22"},
	}
	for _, tt := range cases {
		got := strings.Join(encoderArgs(tt.encoder), " ")
		if got != tt.want {
			t.Errorf("encoderArgs(%q) = %q, want %q", tt.encoder, got, tt.want)
		}
	}
}

func TestBuildTranscodeArgs_WithEncoder(t *testing.T) {
	args := BuildTranscodeArgs("in.mkv", "/out", TranscodeOptions{AudioIndex: -1, VideoEncoder: "h264_nvenc"})
	joined := strings.Join(args, " ")
	if !strings.Contains(joined, "-c:v h264_nvenc") {
		t.Errorf("nvenc not in args: %s", joined)
	}
	if strings.Contains(joined, "libx264") {
		t.Errorf("libx264 should not be present when encoder specified: %s", joined)
	}
}
