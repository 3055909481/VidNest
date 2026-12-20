package media

import (
	"context"
	"encoding/json"
	"fmt"
	"os/exec"
	"strings"
	"time"
)

// StreamInfo ffprobe 探测结果
type StreamInfo struct {
	Index    int    `json:"index"`
	Codec    string `json:"codec_name"`
	Type     string `json:"codec_type"` // video | audio | subtitle
	Width    int    `json:"width"`
	Height   int    `json:"height"`
	Language string `json:"language"`
}

type probeOutput struct {
	Format struct {
		Duration string `json:"duration"`
		Format   string `json:"format_name"`
	} `json:"format"`
	Streams []StreamInfo `json:"streams"`
}

// ProbeResult 标准化探测结果
type ProbeResult struct {
	Duration   float64
	Container  string
	Streams    []StreamInfo
	HasVideo   bool
	DirectPlay bool // 是否可直接播放（H.264/AAC in mp4）
}

// FFprobe 探测媒体文件；未安装 ffprobe 时返回错误
func FFprobe(ctx context.Context, path string) (ProbeResult, error) {
	var res ProbeResult
	if _, err := exec.LookPath("ffprobe"); err != nil {
		return res, fmt.Errorf("ffprobe not found: %w", err)
	}
	cmdCtx, cancel := context.WithTimeout(ctx, 20*time.Second)
	defer cancel()
	cmd := exec.CommandContext(cmdCtx, "ffprobe", "-v", "quiet", "-print_format", "json", "-show_format", "-show_streams", path)
	out, err := cmd.Output()
	if err != nil {
		return res, fmt.Errorf("ffprobe failed: %w", err)
	}
	var p probeOutput
	if err := json.Unmarshal(out, &p); err != nil {
		return res, err
	}
	res.Streams = p.Streams
	res.Container = p.Format.Format
	if d := strings.Split(p.Format.Duration, ",")[0]; d != "" {
		var f float64
		if _, err := fmt.Sscanf(d, "%f", &f); err == nil {
			res.Duration = f
		}
	}
	videoCodec, audioCodec := "", ""
	for _, s := range p.Streams {
		if s.Type == "video" {
			res.HasVideo = true
			videoCodec = s.Codec
		}
		if s.Type == "audio" && audioCodec == "" {
			audioCodec = s.Codec
		}
	}
	// 直连条件：mp4/mov 容器 + h264 视频 + (aac 音频或无音轨)
	res.DirectPlay = (strings.Contains(res.Container, "mp4") || strings.Contains(res.Container, "mov")) &&
		(videoCodec == "h264" || videoCodec == "avc1") &&
		(audioCodec == "aac" || audioCodec == "")
	return res, nil
}
