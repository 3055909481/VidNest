package metadata

import (
	"regexp"
	"strings"
	"unicode"
)

var nonAlphaNum = regexp.MustCompile(`[^\p{L}\p{N}]+`)

// normalizeTitle 归一化标题：小写、去标点、合并空白
func normalizeTitle(s string) string {
	s = strings.ToLower(s)
	s = nonAlphaNum.ReplaceAllString(s, " ")
	return strings.Join(strings.Fields(s), " ")
}

// levenshtein 编辑距离
func levenshtein(a, b string) int {
	ra, rb := []rune(a), []rune(b)
	if len(ra) == 0 {
		return len(rb)
	}
	if len(rb) == 0 {
		return len(ra)
	}
	prev := make([]int, len(rb)+1)
	cur := make([]int, len(rb)+1)
	for j := range prev {
		prev[j] = j
	}
	for i, ca := range ra {
		cur[0] = i + 1
		for j, cb := range rb {
			cost := 1
			if ca == cb {
				cost = 0
			}
			cur[j+1] = min3(cur[j]+1, prev[j+1]+1, prev[j]+cost)
		}
		prev, cur = cur, prev
	}
	return prev[len(rb)]
}

func min3(a, b, c int) int {
	m := a
	if b < m {
		m = b
	}
	if c < m {
		m = c
	}
	return m
}

// similarity 基于编辑距离的相似度 0~1
func similarity(a, b string) float64 {
	a, b = normalizeTitle(a), normalizeTitle(b)
	if a == b {
		return 1.0
	}
	if a == "" || b == "" {
		return 0
	}
	maxLen := len([]rune(a))
	if lb := len([]rune(b)); lb > maxLen {
		maxLen = lb
	}
	d := levenshtein(a, b)
	return 1 - float64(d)/float64(maxLen)
}

// MatchScore 计算候选匹配分数 0~1
// 权重：标题相似度 60% + 年份吻合 30% + 人气 10%
func MatchScore(queryTitle string, queryYear int, c Candidate) float64 {
	titleScore := similarity(queryTitle, c.Title)

	yearScore := 0.0
	if queryYear > 0 && c.Year > 0 {
		diff := queryYear - c.Year
		if diff < 0 {
			diff = -diff
		}
		switch {
		case diff == 0:
			yearScore = 1.0
		case diff == 1:
			yearScore = 0.7
		case diff <= 3:
			yearScore = 0.3
		default:
			yearScore = 0
		}
	} else if queryYear == 0 || c.Year == 0 {
		yearScore = 0.5 // 年份未知，中性
	}

	// 人气归一化：1000 以上视为满分人气
	popScore := 0.0
	if c.Popularity > 0 {
		popScore = c.Popularity / 1000
		if popScore > 1 {
			popScore = 1
		}
	}

	return 0.6*titleScore + 0.3*yearScore + 0.1*popScore
}

// PickBest 选出分数最高的候选，低于阈值返回 nil
func PickBest(queryTitle string, queryYear int, candidates []Candidate, threshold float64) *Candidate {
	var best *Candidate
	bestScore := -1.0
	for i := range candidates {
		score := MatchScore(queryTitle, queryYear, candidates[i])
		if score > bestScore {
			bestScore = score
			best = &candidates[i]
		}
	}
	if best == nil || bestScore < threshold {
		return nil
	}
	return best
}

// cleanForMatch 辅助：移除常见前缀符号
func cleanForMatch(s string) string {
	return strings.TrimFunc(s, func(r rune) bool {
		return unicode.IsSpace(r) || r == '-' || r == '_' || r == '.'
	})
}
