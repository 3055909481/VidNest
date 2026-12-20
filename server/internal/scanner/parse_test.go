package scanner

import (
	"testing"
)

func intPtr(v int) *int { return &v }

func TestParseFilename(t *testing.T) {
	tests := []struct {
		name     string
		path     string
		want     Parsed
		wantFail bool
	}{
		{
			name: "movie with year and tags",
			path: "/media/Movies/Inception.2010.1080p.BluRay.mkv",
			want: Parsed{Title: "Inception", Year: intPtr(2010), Kind: "movie"},
		},
		{
			name: "movie 4k hdr",
			path: "Interstellar.2014.4k.HDR.mkv",
			want: Parsed{Title: "Interstellar", Year: intPtr(2014), Kind: "movie"},
		},
		{
			name: "season episode standard",
			path: "Breaking.Bad.S01E02.mkv",
			want: Parsed{Title: "Breaking Bad", Season: intPtr(1), Episode: intPtr(2), Kind: "episode"},
		},
		{
			name: "lowercase season episode with quality",
			path: "friends.s02e03.720p.mkv",
			want: Parsed{Title: "friends", Season: intPtr(2), Episode: intPtr(3), Kind: "episode"},
		},
		{
			name: "alt 1x02 format",
			path: "Show.Name.1x02.720p.mkv",
			want: Parsed{Title: "Show Name", Season: intPtr(1), Episode: intPtr(2), Kind: "episode"},
		},
		{
			name: "bracket episode only",
			path: "[Group] Show Title [02].mkv",
			want: Parsed{Title: "Show Title", Episode: intPtr(2), Kind: "episode"},
		},
		{
			name: "release group suffix stripped",
			path: "Movie.Title.2020.1080p.[DIYGA].mp4",
			want: Parsed{Title: "Movie Title", Year: intPtr(2020), Kind: "movie"},
		},
		{
			name: "underscores and plain name",
			path: "plain_movie_name.mkv",
			want: Parsed{Title: "plain movie name", Kind: "movie"},
		},
		{
			name: "no extension falls back to base",
			path: "S01E05",
			want: Parsed{Title: "S01E05", Season: intPtr(1), Episode: intPtr(5), Kind: "episode"},
		},
	}

	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			got := ParseFilename(tt.path)
			if got.Kind != tt.want.Kind {
				t.Errorf("Kind = %q, want %q", got.Kind, tt.want.Kind)
			}
			if got.Title != tt.want.Title {
				t.Errorf("Title = %q, want %q", got.Title, tt.want.Title)
			}
			assertIntPtr(t, "Year", got.Year, tt.want.Year)
			assertIntPtr(t, "Season", got.Season, tt.want.Season)
			assertIntPtr(t, "Episode", got.Episode, tt.want.Episode)
		})
	}
}

func assertIntPtr(t *testing.T, field string, got, want *int) {
	t.Helper()
	if want == nil {
		if got != nil {
			t.Errorf("%s = %d, want nil", field, *got)
		}
		return
	}
	if got == nil {
		t.Errorf("%s = nil, want %d", field, *want)
		return
	}
	if *got != *want {
		t.Errorf("%s = %d, want %d", field, *got, *want)
	}
}

func TestParseFilename_EmptyUsesBase(t *testing.T) {
	// 当清洗后标题为空时回退到原文件名
	got := ParseFilename("1080p.mkv")
	if got.Title == "" {
		t.Error("Title should fall back to base name when cleaned empty")
	}
}
