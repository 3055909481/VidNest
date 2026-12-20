package media

import (
	"testing"
)

const probeSample = `{
  "format": {"duration": "5400.500000", "format_name": "matroska,webm"},
  "streams": [
    {"index": 0, "codec_name": "hevc", "codec_type": "video", "width": 3840, "height": 2160,
     "pix_fmt": "yuv420p10le", "color_transfer": "smpte2084", "disposition": {"default": 1}},
    {"index": 1, "codec_name": "eac3", "codec_type": "audio", "channels": 6, "tags": {"language": "eng", "title": "English 5.1"}},
    {"index": 2, "codec_name": "subrip", "codec_type": "subtitle", "tags": {"language": "chi", "title": "简体中文"}}
  ],
  "chapters": [
    {"start_time": "0.000000", "end_time": "90.000000", "tags": {"title": "Intro"}},
    {"start_time": "90.000000", "end_time": "5400.000000", "tags": {"title": "Main"}}
  ]
}`

func TestParseProbeJSON(t *testing.T) {
	res, err := ParseProbeJSON([]byte(probeSample))
	if err != nil {
		t.Fatalf("ParseProbeJSON() error: %v", err)
	}
	if res.Duration != 5400.5 {
		t.Errorf("duration = %f, want 5400.5", res.Duration)
	}
	if res.Container != "matroska,webm" {
		t.Errorf("container = %q", res.Container)
	}
	if !res.HasVideo || len(res.Streams) != 3 {
		t.Errorf("streams = %+v", res.Streams)
	}
	if !res.HDR {
		t.Error("HDR should be true for smpte2084")
	}
	if res.DirectPlay {
		t.Error("DirectPlay should be false for hevc/mkv")
	}
	audio := res.Streams[1]
	if audio.Language != "eng" || audio.Title != "English 5.1" || audio.Channels != 6 {
		t.Errorf("audio stream = %+v", audio)
	}
	sub := res.Streams[2]
	if sub.Type != "subtitle" || sub.Language != "chi" {
		t.Errorf("subtitle stream = %+v", sub)
	}
	if len(res.Chapters) != 2 || res.Chapters[0].Title != "Intro" || res.Chapters[0].EndTime != 90 {
		t.Errorf("chapters = %+v", res.Chapters)
	}
}

func TestParseProbeJSON_DirectPlayH264(t *testing.T) {
	data := `{"format":{"duration":"120.0","format_name":"mov,mp4,m4a,3gp,3g2,mj2"},
	  "streams":[
	    {"index":0,"codec_name":"h264","codec_type":"video","width":1920,"height":1080},
	    {"index":1,"codec_name":"aac","codec_type":"audio","channels":2}
	  ]}`
	res, err := ParseProbeJSON([]byte(data))
	if err != nil {
		t.Fatal(err)
	}
	if !res.DirectPlay {
		t.Error("DirectPlay should be true for mp4 h264/aac")
	}
	if res.HDR {
		t.Error("HDR should be false")
	}
}

func TestParseProbeJSON_HLG(t *testing.T) {
	data := `{"format":{"duration":"10","format_name":"matroska"},
	  "streams":[{"index":0,"codec_name":"hevc","codec_type":"video","color_transfer":"arib-std-b67"}]}`
	res, err := ParseProbeJSON([]byte(data))
	if err != nil {
		t.Fatal(err)
	}
	if !res.HDR {
		t.Error("HLG should be detected as HDR")
	}
}

func TestParseProbeJSON_Invalid(t *testing.T) {
	if _, err := ParseProbeJSON([]byte("not json")); err == nil {
		t.Error("should error on invalid JSON")
	}
}

func TestParseProbeJSON_Empty(t *testing.T) {
	res, err := ParseProbeJSON([]byte(`{}`))
	if err != nil {
		t.Fatal(err)
	}
	if res.HasVideo || res.DirectPlay || res.Duration != 0 {
		t.Errorf("empty probe = %+v", res)
	}
}
