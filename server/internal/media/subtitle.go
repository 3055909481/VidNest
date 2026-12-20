package media

import (
	"bytes"
	"context"
	"errors"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"regexp"
	"sort"
	"strings"
	"time"
)

var subExts = map[string]bool{".srt": true, ".vtt": true, ".ass": true, ".ssa": true}

// SidecarSubtitle 外挂字幕文件
type SidecarSubtitle struct {
	Name     string `json:"name"`
	Language string `json:"language,omitempty"`
	Format   string `json:"format"`
	Path     string `json:"-"`
}

var langToken = regexp.MustCompile(`(?i)[._-](zh|chi|chs|cht|eng|en|ja|jpn|ko|kor|fr|fre|de|ger|es|spa|pt|por|ru|rus|it|ita)$`)

// DetectLang 从文件名推断语言码（common naming: Movie.2020.en.srt）
func DetectLang(name string) string {
	stem := strings.TrimSuffix(name, filepath.Ext(name))
	m := langToken.FindStringSubmatch(stem)
	if m == nil {
		return ""
	}
	switch strings.ToLower(m[1]) {
	case "zh", "chi", "chs", "cht":
		return "zh"
	case "en", "eng":
		return "en"
	case "ja", "jpn":
		return "ja"
	case "ko", "kor":
		return "ko"
	case "fr", "fre":
		return "fr"
	case "de", "ger":
		return "de"
	case "es", "spa":
		return "es"
	case "pt", "por":
		return "pt"
	case "ru", "rus":
		return "ru"
	case "it", "ita":
		return "it"
	}
	return strings.ToLower(m[1])
}

// DiscoverSubtitles 发现同目录下与视频同名的外挂字幕（movie.srt / movie.en.srt / movie.zh.ass 等）
func DiscoverSubtitles(videoPath string) ([]SidecarSubtitle, error) {
	dir := filepath.Dir(videoPath)
	base := filepath.Base(videoPath)
	stem := strings.TrimSuffix(base, filepath.Ext(base))
	entries, err := os.ReadDir(dir)
	if err != nil {
		return nil, err
	}
	out := make([]SidecarSubtitle, 0)
	for _, e := range entries {
		if e.IsDir() {
			continue
		}
		name := e.Name()
		ext := strings.ToLower(filepath.Ext(name))
		if !subExts[ext] {
			continue
		}
		nstem := strings.TrimSuffix(name, filepath.Ext(name))
		if nstem != stem && !strings.HasPrefix(nstem, stem+".") && !strings.HasPrefix(nstem, stem+"_") && !strings.HasPrefix(nstem, stem+"-") {
			continue
		}
		// 避免把 other.movie.srt 之类误判：前缀匹配后剩余部分只能是语言标记（不含点以外的词）
		rest := strings.TrimPrefix(nstem, stem)
		rest = strings.TrimLeft(rest, "._-")
		if rest != "" && strings.Count(rest, ".") > 0 {
			continue
		}
		out = append(out, SidecarSubtitle{
			Name: name, Language: DetectLang(name),
			Format: strings.TrimPrefix(ext, "."), Path: filepath.Join(dir, name),
		})
	}
	sort.Slice(out, func(i, j int) bool { return out[i].Name < out[j].Name })
	return out, nil
}

// FindSidecar 在已发现的字幕中按文件名查找（防目录穿越）
func FindSidecar(paths []SidecarSubtitle, name string) (SidecarSubtitle, bool) {
	if strings.ContainsAny(name, `/\`) || name == ".." {
		return SidecarSubtitle{}, false
	}
	for _, s := range paths {
		if s.Name == name {
			return s, true
		}
	}
	return SidecarSubtitle{}, false
}

var srtTimeLine = regexp.MustCompile(`^\d{2}:\d{2}:\d{2},\d{3}\s+-->`)

// SRTToVTT 将 SRT 转换为 WebVTT（纯函数；不合法的行原样保留）
func SRTToVTT(srt []byte) []byte {
	s := strings.ReplaceAll(string(srt), "\r\n", "\n")
	s = strings.TrimPrefix(s, "\ufeff")
	lines := strings.Split(s, "\n")
	var b strings.Builder
	b.WriteString("WEBVTT\n\n")
	for _, line := range lines {
		if srtTimeLine.MatchString(line) {
			line = strings.ReplaceAll(line, ",", ".")
		}
		b.WriteString(line)
		b.WriteString("\n")
	}
	return []byte(b.String())
}

// KeepOrConvertToVTT 已是 VTT 直接返回，否则按 SRT 转换
func KeepOrConvertToVTT(format string, data []byte) []byte {
	if strings.EqualFold(format, "vtt") {
		return data
	}
	return SRTToVTT(data)
}

// ExtractSubtitleVTT 提取内封字幕流为 WebVTT（streamIndex 为全局流 index，与 ffprobe streams[].index 一致）
func ExtractSubtitleVTT(ctx context.Context, srcPath string, streamIndex int) ([]byte, error) {
	if _, err := exec.LookPath("ffmpeg"); err != nil {
		return nil, fmt.Errorf("ffmpeg not found: %w", err)
	}
	cmdCtx, cancel := context.WithTimeout(ctx, 60*time.Second)
	defer cancel()
	args := []string{
		"-v", "error", "-i", srcPath,
		"-map", fmt.Sprintf("0:%d", streamIndex),
		"-f", "webvtt", "-",
	}
	cmd := exec.CommandContext(cmdCtx, "ffmpeg", args...)
	var stdout, stderr bytes.Buffer
	cmd.Stdout = &stdout
	cmd.Stderr = &stderr
	if err := cmd.Run(); err != nil {
		return nil, fmt.Errorf("extract subtitle: %v: %s", err, strings.TrimSpace(stderr.String()))
	}
	if stdout.Len() == 0 {
		return nil, errors.New("extract subtitle: empty output")
	}
	return stdout.Bytes(), nil
}
