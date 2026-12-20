package media

import (
	"strings"
)

// SkipRange 可跳过区间（片头/片尾）
type SkipRange struct {
	Start float64 `json:"start"`
	End   float64 `json:"end"`
	Kind  string  `json:"kind"` // intro | outro
}

var introKeywords = []string{"intro", "opening", "片头", "op", "nk", "オープニング"}
var outroKeywords = []string{"outro", "ending", "credits", "片尾", "ed", "エンディング"}

func matchAny(title string, kws []string) bool {
	t := strings.ToLower(strings.TrimSpace(title))
	if t == "" {
		return false
	}
	for _, k := range kws {
		if strings.Contains(t, k) {
			return true
		}
	}
	return false
}

// DetectSkipRanges 基于章节标题识别片头/片尾区间（无章节时基于时长给出保守默认：开头 5s 不做自动跳过）
func DetectSkipRanges(chapters []Chapter, duration float64) []SkipRange {
	out := make([]SkipRange, 0, 2)
	for i, c := range chapters {
		if c.EndTime <= c.StartTime {
			continue
		}
		if matchAny(c.Title, introKeywords) && len(out) == 0 {
			out = append(out, SkipRange{Start: c.StartTime, End: c.EndTime, Kind: "intro"})
		}
		if matchAny(c.Title, outroKeywords) {
			out = append(out, SkipRange{Start: c.StartTime, End: c.EndTime, Kind: "outro"})
		}
		// 最后一个章节标题为空且覆盖尾部时，视为片尾
		if i == len(chapters)-1 && c.Title == "" && duration > 300 && c.EndTime-c.StartTime >= duration*0.02 && c.StartTime > duration*0.8 {
			out = append(out, SkipRange{Start: c.StartTime, End: c.EndTime, Kind: "outro"})
		}
	}
	return out
}

// FindSkipAt 判断当前播放位置是否命中可跳过区间
func FindSkipAt(ranges []SkipRange, posSec float64) *SkipRange {
	for i := range ranges {
		r := ranges[i]
		if posSec >= r.Start && posSec < r.End {
			return &r
		}
	}
	return nil
}
