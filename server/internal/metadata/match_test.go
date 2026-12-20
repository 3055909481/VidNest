package metadata

import "testing"

func TestNormalizeTitle(t *testing.T) {
	cases := []struct{ in, want string }{
		{"Inception", "inception"},
		{"The Dark Knight", "the dark knight"},
		{"Spider-Man: No Way Home", "spider man no way home"},
		{"星际穿越", "星际穿越"},
		{"Movie.2020.1080p", "movie 2020 1080p"},
	}
	for _, tt := range cases {
		if got := normalizeTitle(tt.in); got != tt.want {
			t.Errorf("normalizeTitle(%q) = %q, want %q", tt.in, got, tt.want)
		}
	}
}

func TestSimilarity(t *testing.T) {
	cases := []struct {
		a, b string
		want float64
	}{
		{"Inception", "Inception", 1.0},
		{"Inception", "inception", 1.0},
		{"The Matrix", "The Matrix Reloaded", 0.0}, // 具体值只需比较相对大小
	}
	if got := similarity(cases[0].a, cases[0].b); got != cases[0].want {
		t.Errorf("similarity exact = %f, want %f", got, cases[0].want)
	}
	if got := similarity(cases[1].a, cases[1].b); got != cases[1].want {
		t.Errorf("similarity case-insensitive = %f, want %f", got, cases[1].want)
	}
	short := similarity("The Matrix", "The Matrix Reloaded")
	exact := similarity("The Matrix", "The Matrix")
	if short >= exact {
		t.Errorf("similarity partial (%f) should be < exact (%f)", short, exact)
	}
	if similarity("", "Inception") != 0 {
		t.Error("similarity with empty string should be 0")
	}
}

func TestMatchScore(t *testing.T) {
	c := Candidate{Title: "Inception", Year: 2010, Popularity: 100}

	// 标题+年份完全吻合
	score := MatchScore("Inception", 2010, c)
	if score < 0.85 {
		t.Errorf("exact match score = %f, want >= 0.85", score)
	}

	// 年份差 1 年
	c2 := c
	c2.Year = 2011
	score2 := MatchScore("Inception", 2010, c2)
	if score2 >= score {
		t.Errorf("year-off score %f should be < exact %f", score2, score)
	}

	// 标题完全不同
	c3 := Candidate{Title: "The Matrix", Year: 2010, Popularity: 100}
	score3 := MatchScore("Inception", 2010, c3)
	if score3 >= 0.6 {
		t.Errorf("mismatched title score = %f, want < 0.6", score3)
	}
}

func TestPickBest(t *testing.T) {
	candidates := []Candidate{
		{Title: "The Dark Knight", Year: 2005, Popularity: 50},
		{Title: "Inception", Year: 2010, Popularity: 500},
		{Title: "Interstellar", Year: 2014, Popularity: 400},
	}

	best := PickBest("Inception", 2010, candidates, 0.55)
	if best == nil || best.Title != "Inception" {
		t.Errorf("PickBest = %+v, want Inception", best)
	}

	// 阈值过高应返回 nil
	if got := PickBest("Inception", 2010, candidates, 0.99); got != nil {
		t.Errorf("PickBest with high threshold = %+v, want nil", got)
	}

	// 空候选
	if got := PickBest("Inception", 2010, nil, 0.5); got != nil {
		t.Errorf("PickBest with empty candidates = %+v, want nil", got)
	}
}

func TestPosterURL(t *testing.T) {
	if got := PosterURL("/abc.jpg", "w500"); got != "https://image.tmdb.org/t/p/w500/abc.jpg" {
		t.Errorf("PosterURL = %q", got)
	}
	if got := PosterURL("/abc.jpg", ""); got != "https://image.tmdb.org/t/p/w500/abc.jpg" {
		t.Errorf("PosterURL default size = %q", got)
	}
	if got := PosterURL("", "w500"); got != "" {
		t.Errorf("PosterURL empty path = %q, want empty", got)
	}
}

func TestLevenshtein(t *testing.T) {
	if got := levenshtein("kitten", "sitting"); got != 3 {
		t.Errorf("levenshtein = %d, want 3", got)
	}
	if got := levenshtein("", "abc"); got != 3 {
		t.Errorf("levenshtein empty = %d, want 3", got)
	}
	if got := levenshtein("相同文本", "相同文本"); got != 0 {
		t.Errorf("levenshtein same = %d, want 0", got)
	}
}
