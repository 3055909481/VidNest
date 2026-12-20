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
	"unicode/utf8"

	"golang.org/x/text/encoding/simplifiedchinese"
	"golang.org/x/text/encoding/unicode"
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

// MatchSidecarName 判断 candidateName（不含目录）是否为视频的外挂字幕文件：
// movie.srt / movie.en.srt / movie.zh.ass 等，前缀之后只允许语言标记。
func MatchSidecarName(videoPath, candidateName string) bool {
	ext := strings.ToLower(filepath.Ext(candidateName))
	if !subExts[ext] {
		return false
	}
	vstem := strings.TrimSuffix(filepath.Base(videoPath), filepath.Ext(videoPath))
	nstem := strings.TrimSuffix(candidateName, ext)
	if nstem != vstem && !strings.HasPrefix(nstem, vstem+".") && !strings.HasPrefix(nstem, vstem+"_") && !strings.HasPrefix(nstem, vstem+"-") {
		return false
	}
	rest := strings.TrimPrefix(nstem, vstem)
	rest = strings.TrimLeft(rest, "._-")
	return rest == "" || strings.Count(rest, ".") == 0
}

// DiscoverSubtitles 发现同目录下与视频同名的外挂字幕（movie.srt / movie.en.srt / movie.zh.ass 等）
func DiscoverSubtitles(videoPath string) ([]SidecarSubtitle, error) {
	dir := filepath.Dir(videoPath)
	base := filepath.Base(videoPath)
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
		if !MatchSidecarName(base, name) {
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

// DecodeSubtitleText 将字幕字节解码为 UTF-8：
// 识别 UTF-16 BOM；合法 UTF-8 直接使用；否则按 GB18030（GBK 超集）回退（修复中文字幕 GBK 乱码）。
func DecodeSubtitleText(raw []byte) string {
	if len(raw) == 0 {
		return ""
	}
	if len(raw) >= 2 && ((raw[0] == 0xFF && raw[1] == 0xFE) || (raw[0] == 0xFE && raw[1] == 0xFF)) {
		order := unicode.LittleEndian
		if raw[0] == 0xFE {
			order = unicode.BigEndian
		}
		if out, err := unicode.UTF16(order, unicode.ExpectBOM).NewDecoder().Bytes(raw); err == nil {
			return strings.TrimPrefix(string(out), "\ufeff")
		}
	}
	raw = bytes.TrimPrefix(raw, []byte{0xEF, 0xBB, 0xBF})
	if utf8.Valid(raw) {
		return string(raw)
	}
	if out, err := simplifiedchinese.GB18030.NewDecoder().Bytes(raw); err == nil {
		return string(out)
	}
	return string(raw)
}

// ConvertSubtitleBytesToVTT 将任意支持的字幕内容（自动解码编码）转换为 WebVTT。
// ASS/SSA 通过 ffmpeg 转换（写入临时文件后处理）。
func ConvertSubtitleBytesToVTT(ctx context.Context, format string, raw []byte) ([]byte, error) {
	text := DecodeSubtitleText(raw)
	switch strings.ToLower(format) {
	case "srt":
		return SRTToVTT([]byte(text)), nil
	case "vtt":
		if !strings.HasPrefix(text, "WEBVTT") {
			text = "WEBVTT\n\n" + text
		}
		return []byte(text), nil
	case "ass", "ssa":
		tmp, err := os.CreateTemp("", "vidnest-sub-*."+strings.ToLower(format))
		if err != nil {
			return nil, err
		}
		name := tmp.Name()
		if _, err := tmp.WriteString(text); err != nil {
			tmp.Close()
			os.Remove(name)
			return nil, err
		}
		tmp.Close()
		defer os.Remove(name)
		return ConvertSubtitleFileToVTT(ctx, name)
	default:
		return nil, fmt.Errorf("unsupported subtitle format: %s", format)
	}
}
