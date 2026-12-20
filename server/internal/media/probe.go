package media

import (
	"context"
	"encoding/json"
	"fmt"
	"os/exec"
	"strconv"
	"strings"
	"time"
)

// StreamInfo ffprobe 流信息
type StreamInfo struct {
	Index       int          `json:"index"`
	Codec       string       `json:"codec_name"`
	Type        string       `json:"codec_type"` // video | audio | subtitle
	Width       int          `json:"width"`
	Height      int          `json:"height"`
	Language    string       `json:"language"`
	Title       string       `json:"title,omitempty"`
	Channels    int          `json:"channels,omitempty"`
	PixFmt      string       `json:"pix_fmt,omitempty"`
	ColorTr     string       `json:"color_transfer,omitempty"`
	Disposition *Disposition `json:"disposition,omitempty"`
}

type Disposition struct {
	Default int `json:"default"`
	Forced  int `json:"forced"`
}

// Chapter 章节信息（用于跳过片头/片尾）
type Chapter struct {
	StartTime float64 `json:"start_time"`
	EndTime   float64 `json:"end_time"`
	Title     string  `json:"title"`
}

type probeOutput struct {
	Format struct {
		Duration string `json:"duration"`
		Format   string `json:"format_name"`
	} `json:"format"`
	Streams  []rawStream `json:"streams"`
	Chapters []struct {
		StartTime string `json:"start_time"`
		EndTime   string `json:"end_time"`
		Tags      struct {
			Title string `json:"title"`
		} `json:"tags"`
	} `json:"chapters"`
}

type rawStream struct {
	Index       int          `json:"index"`
	CodecName   string       `json:"codec_name"`
	CodecType   string       `json:"codec_type"`
	Width       int          `json:"width"`
	Height      int          `json:"height"`
	Channels    int          `json:"channels"`
	PixFmt      string       `json:"pix_fmt"`
	ColorTr     string       `json:"color_transfer"`
	Disposition *Disposition `json:"disposition"`
	Tags        struct {
		Language string `json:"language"`
		Title    string `json:"title"`
	} `json:"tags"`
}

// ProbeResult 标准化探测结果
type ProbeResult struct {
	Duration   float64      `json:"duration"`
	Container  string       `json:"container"`
	Streams    []StreamInfo `json:"streams"`
	HasVideo   bool         `json:"has_video"`
	DirectPlay bool         `json:"directplay"` // 是否可直接播放（H.264/AAC in mp4）
	HDR        bool         `json:"hdr"`
	Chapters   []Chapter    `json:"chapters,omitempty"`
}

// ParseProbeJSON 解析 ffprobe JSON 输出（纯函数，便于单元测试）
func ParseProbeJSON(data []byte) (ProbeResult, error) {
	var res ProbeResult
	var p probeOutput
	if err := json.Unmarshal(data, &p); err != nil {
		return res, err
	}
	res.Container = p.Format.Format
	if d := strings.Split(p.Format.Duration, ",")[0]; d != "" {
		if f, err := strconv.ParseFloat(d, 64); err == nil {
			res.Duration = f
		}
	}
	videoCodec, audioCodec := "", ""
	for _, rs := range p.Streams {
		si := StreamInfo{
			Index: rs.Index, Codec: rs.CodecName, Type: rs.CodecType,
			Width: rs.Width, Height: rs.Height, Language: rs.Tags.Language,
			Title: rs.Tags.Title, Channels: rs.Channels, PixFmt: rs.PixFmt,
			ColorTr: rs.ColorTr, Disposition: rs.Disposition,
		}
		res.Streams = append(res.Streams, si)
		switch rs.CodecType {
		case "video":
			if videoCodec == "" {
				res.HasVideo = true
				videoCodec = rs.CodecName
			}
			// HDR 判定：PQ (smpte2084) / HLG (arib-std-b67)
			if rs.ColorTr == "smpte2084" || rs.ColorTr == "arib-std-b67" {
				res.HDR = true
			}
		case "audio":
			if audioCodec == "" {
				audioCodec = rs.CodecName
			}
		}
	}
	for _, c := range p.Chapters {
		st, _ := strconv.ParseFloat(c.StartTime, 64)
		et, _ := strconv.ParseFloat(c.EndTime, 64)
		res.Chapters = append(res.Chapters, Chapter{StartTime: st, EndTime: et, Title: c.Tags.Title})
	}
	res.DirectPlay = (strings.Contains(res.Container, "mp4") || strings.Contains(res.Container, "mov")) &&
		(videoCodec == "h264" || videoCodec == "avc1") &&
		(audioCodec == "aac" || audioCodec == "")
	return res, nil
}

// FFprobe 探测媒体文件；未安装 ffprobe 时返回错误
func FFprobe(ctx context.Context, path string) (ProbeResult, error) {
	if _, err := exec.LookPath("ffprobe"); err != nil {
		return ProbeResult{}, fmt.Errorf("ffprobe not found: %w", err)
	}
	cmdCtx, cancel := context.WithTimeout(ctx, 20*time.Second)
	defer cancel()
	cmd := exec.CommandContext(cmdCtx, "ffprobe", "-v", "quiet", "-print_format", "json",
		"-show_format", "-show_streams", "-show_chapters", path)
	out, err := cmd.Output()
	if err != nil {
		return ProbeResult{}, fmt.Errorf("ffprobe failed: %w", err)
	}
	res, err := ParseProbeJSON(out)
	if err != nil {
		return res, fmt.Errorf("ffprobe parse: %w", err)
	}
	return res, nil
}
