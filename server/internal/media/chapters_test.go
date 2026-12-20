package media

import "testing"

func TestDetectSkipRanges_IntroOutro(t *testing.T) {
	chapters := []Chapter{
		{StartTime: 0, EndTime: 90, Title: "Intro"},
		{StartTime: 90, EndTime: 1400, Title: "Main"},
		{StartTime: 1400, EndTime: 1500, Title: "Credits"},
	}
	ranges := DetectSkipRanges(chapters, 1500)
	if len(ranges) != 2 {
		t.Fatalf("ranges = %+v, want 2", ranges)
	}
	if ranges[0].Kind != "intro" || ranges[0].Start != 0 || ranges[0].End != 90 {
		t.Errorf("intro range = %+v", ranges[0])
	}
	if ranges[1].Kind != "outro" || ranges[1].Start != 1400 || ranges[1].End != 1500 {
		t.Errorf("outro range = %+v", ranges[1])
	}
	if hit := FindSkipAt(ranges, 30); hit == nil || hit.Kind != "intro" {
		t.Errorf("FindSkipAt(30) = %+v, want intro", hit)
	}
	if hit := FindSkipAt(ranges, 600); hit != nil {
		t.Errorf("FindSkipAt(600) = %+v, want nil", hit)
	}
	if hit := FindSkipAt(ranges, 1450); hit == nil || hit.Kind != "outro" {
		t.Errorf("FindSkipAt(1450) = %+v, want outro", hit)
	}
}

func TestDetectSkipRanges_ChineseTitles(t *testing.T) {
	chapters := []Chapter{
		{StartTime: 0, EndTime: 60, Title: "片头曲"},
		{StartTime: 60, EndTime: 1200, Title: "正片"},
		{StartTime: 1200, EndTime: 1260, Title: "片尾曲"},
	}
	ranges := DetectSkipRanges(chapters, 1300)
	if len(ranges) != 2 {
		t.Fatalf("ranges = %+v, want 2", ranges)
	}
}

func TestDetectSkipRanges_FallbackLastChapter(t *testing.T) {
	chapters := []Chapter{
		{StartTime: 0, EndTime: 1500, Title: "Chapter 1"},
		{StartTime: 1500, EndTime: 1600, Title: ""},
	}
	ranges := DetectSkipRanges(chapters, 1700)
	if len(ranges) != 1 || ranges[0].Kind != "outro" || ranges[0].Start != 1500 {
		t.Errorf("ranges = %+v, want fallback outro at 1500", ranges)
	}
}

func TestDetectSkipRanges_NoChapters(t *testing.T) {
	if got := DetectSkipRanges(nil, 2000); len(got) != 0 {
		t.Errorf("nil chapters should produce no ranges, got %+v", got)
	}
}

func TestFindSkipAt_Boundary(t *testing.T) {
	ranges := []SkipRange{{Start: 0, End: 90, Kind: "intro"}}
	if hit := FindSkipAt(ranges, 90); hit != nil {
		t.Errorf("at end boundary should be nil, got %+v", hit)
	}
	if hit := FindSkipAt(ranges, 0); hit == nil {
		t.Error("at start boundary should hit")
	}
}
