package media

import (
	"context"
	"fmt"
	"os/exec"
	"strings"
	"time"
)

// Screenshot 在指定时间点截取一帧保存为 jpg
func Screenshot(ctx context.Context, srcPath, outPath string, atSec float64) error {
	if _, err := exec.LookPath("ffmpeg"); err != nil {
		return fmt.Errorf("ffmpeg not found: %w", err)
	}
	cmdCtx, cancel := context.WithTimeout(ctx, 30*time.Second)
	defer cancel()
	args := []string{
		"-y", "-ss", fmt.Sprintf("%.3f", atSec), "-i", srcPath,
		"-frames:v", "1", "-q:v", "2", outPath,
	}
	cmd := exec.CommandContext(cmdCtx, "ffmpeg", args...)
	var stderr strings.Builder
	cmd.Stderr = &stderr
	if err := cmd.Run(); err != nil {
		return fmt.Errorf("screenshot failed: %v: %s", err, strings.TrimSpace(stderr.String()))
	}
	return nil
}

// ConvertSubtitleFileToVTT 用 ffmpeg 将 ASS/SSA 等字幕文件转为 VTT
func ConvertSubtitleFileToVTT(ctx context.Context, subPath string) ([]byte, error) {
	if _, err := exec.LookPath("ffmpeg"); err != nil {
		return nil, fmt.Errorf("ffmpeg not found: %w", err)
	}
	cmdCtx, cancel := context.WithTimeout(ctx, 30*time.Second)
	defer cancel()
	cmd := exec.CommandContext(cmdCtx, "ffmpeg", "-v", "error", "-i", subPath, "-f", "webvtt", "-")
	var stderr strings.Builder
	cmd.Stderr = &stderr
	out, err := cmd.Output()
	if err != nil {
		return nil, fmt.Errorf("subtitle convert: %v: %s", err, strings.TrimSpace(stderr.String()))
	}
	return out, nil
}
