package media

import (
	"context"
	"os/exec"
	"strings"
	"sync"
	"time"
)

// EncoderOption 编码器信息
type EncoderOption struct {
	Name     string `json:"name"`
	Hardware bool   `json:"hardware"`
}

// 硬件编码器优先级：NVIDIA > Intel QSV > Apple VideoToolbox；都不行回退 libx264
var hwEncoderPriority = []EncoderOption{
	{Name: "h264_nvenc", Hardware: true},
	{Name: "h264_qsv", Hardware: true},
	{Name: "h264_videotoolbox", Hardware: true},
}

const softwareEncoder = "libx264"

// ParseEncoderList 从 `ffmpeg -encoders` 输出中提取可用编码器集合（纯函数，便于测试）
func ParseEncoderList(out string) map[string]bool {
	available := make(map[string]bool)
	for _, line := range strings.Split(out, "\n") {
		line = strings.TrimSpace(line)
		if line == "" {
			continue
		}
		// 行格式： " V..... libx264              H.264 / AVC ..." 或 " V....D h264_nvenc ..."
		fields := strings.Fields(line)
		if len(fields) < 2 {
			continue
		}
		flag := fields[0]
		if len(flag) == 0 || flag[0] != 'V' {
			continue // 只看视频编码器
		}
		name := fields[1]
		available[name] = true
	}
	return available
}

// PickEncoder 按优先级选择编码器（纯函数）
func PickEncoder(available map[string]bool) EncoderOption {
	for _, e := range hwEncoderPriority {
		if available[e.Name] {
			return e
		}
	}
	return EncoderOption{Name: softwareEncoder, Hardware: false}
}

// DetectEncoders 调用 ffmpeg 枚举编码器并选出最优；ffmpeg 不可用时回退软编
func DetectEncoders(ctx context.Context) ([]EncoderOption, EncoderOption) {
	if _, err := exec.LookPath("ffmpeg"); err != nil {
		return []EncoderOption{{Name: softwareEncoder}}, EncoderOption{Name: softwareEncoder}
	}
	cmdCtx, cancel := context.WithTimeout(ctx, 10*time.Second)
	defer cancel()
	out, err := exec.CommandContext(cmdCtx, "ffmpeg", "-hide_banner", "-encoders").Output()
	if err != nil {
		return []EncoderOption{{Name: softwareEncoder}}, EncoderOption{Name: softwareEncoder}
	}
	avail := ParseEncoderList(string(out))
	list := make([]EncoderOption, 0, len(hwEncoderPriority)+1)
	picked := PickEncoder(avail)
	for _, e := range hwEncoderPriority {
		if avail[e.Name] {
			list = append(list, e)
		}
	}
	list = append(list, EncoderOption{Name: softwareEncoder})
	if !avail[softwareEncoder] && !picked.Hardware {
		// ffmpeg 没有 libx264 时仍按默认返回（避免返回空）
		picked = EncoderOption{Name: softwareEncoder}
	}
	return list, picked
}

var (
	encoderOnce     sync.Once
	encoderDetected EncoderOption
)

// DefaultEncoder 懒检测并缓存本机默认编码器
func DefaultEncoder() EncoderOption {
	encoderOnce.Do(func() {
		_, encoderDetected = DetectEncoders(context.Background())
	})
	return encoderDetected
}
