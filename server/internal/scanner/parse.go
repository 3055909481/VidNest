package scanner

import (
	"path/filepath"
	"regexp"
	"strconv"
	"strings"
)

type Parsed struct {
	Title   string
	Year    *int
	Season  *int
	Episode *int
	Kind    string // movie | episode
}

var (
	// S01E02 / s1e2 / 1x02
	reSeasonEp = regexp.MustCompile("(?i)[s]?(\\d{1,2})[e](\\d{1,3})|(\\d{1,2})x(\\d{1,3})")
	// [02] / E02 / 第02集
	reEpOnly = regexp.MustCompile("(?i)(?:\\[|\\bep?|\\b第)(\\d{1,3})(?:\\]|\\b|集)")
	// 年份 (2024)
	reYear = regexp.MustCompile("\\b(19\\d{2}|20\\d{2})\\b")
	// 常见噪音标记
	reNoise = regexp.MustCompile("(?i)\\.(1080p|720p|2160p|4k|hdr|hdr10|dv|x264|x265|h264|h265|hevc|aac|ddp|web-dl|bluray|webrip|remux|10bit|atmos|truehd)")
	// 发布组前缀/后缀：仅删除含非数字内容的标记，保留 [02] 这类集数标记
	reGroup     = regexp.MustCompile("(?i)\\[[^\\d][^]]*\\]\\s*$|\\([^\\d][^)]*\\)\\s*$")
	reGroupHead = regexp.MustCompile("(?i)^\\[[^\\d][^]]*\\]\\s*|^\\([^\\d][^)]*\\)\\s*")
)

// ParseFilename 从文件名推断标题/年份/季集，纯启发式，供 P0 使用；P1 由 TMDB 刮削覆盖
func ParseFilename(path string) Parsed {
	base := filepath.Base(path)
	ext := filepath.Ext(base)
	name := strings.TrimSuffix(base, ext)
	name = strings.ReplaceAll(name, ".", " ")
	name = strings.ReplaceAll(name, "_", " ")
	name = reNoise.ReplaceAllString(name, " ")
	// 二次清理：去点后残留的纯标记词（如 "720p"、"HDR"）
	for _, tok := range strings.Fields(name) {
		if reNoise.MatchString("." + tok) {
			name = strings.ReplaceAll(name, tok, " ")
		}
	}
	name = strings.Join(strings.Fields(name), " ")

	p := Parsed{Kind: "movie"}

	if m := reSeasonEp.FindStringSubmatch(name); m != nil {
		s, es := m[1], m[2]
		if s == "" {
			s, es = m[3], m[4]
		}
		if si, err := strconv.Atoi(s); err == nil {
			p.Season = &si
		}
		if ei, err := strconv.Atoi(es); err == nil {
			p.Episode = &ei
		}
		p.Kind = "episode"
		name = reSeasonEp.ReplaceAllString(name, " ")
	} else if m := reEpOnly.FindStringSubmatch(name); m != nil {
		if ei, err := strconv.Atoi(m[1]); err == nil {
			p.Episode = &ei
			p.Kind = "episode"
		}
		name = reEpOnly.ReplaceAllString(name, " ")
	}

	if m := reYear.FindStringSubmatch(name); m != nil {
		if y, err := strconv.Atoi(m[1]); err == nil {
			p.Year = &y
		}
		name = reYear.ReplaceAllString(name, " ")
	}

	// 季集解析完成后再剥离发布组标记
	name = reGroupHead.ReplaceAllString(name, "")
	name = reGroup.ReplaceAllString(name, " ")
	p.Title = strings.Join(strings.Fields(name), " ")
	if p.Title == "" {
		p.Title = base
	}
	return p
}
