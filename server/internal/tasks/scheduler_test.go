package tasks

import (
	"context"
	"errors"
	"sync/atomic"
	"testing"
	"time"
)

func TestSchedulerRunOnceAndSnapshot(t *testing.T) {
	s := NewScheduler(nil)
	var n atomic.Int32
	s.Register("demo", 0, func(ctx context.Context) (string, error) {
		n.Add(1)
		return "ok", nil
	})
	if !s.Has("demo") {
		t.Fatal("registered job missing")
	}
	if _, err := s.RunOnce(context.Background(), "nope"); !errors.Is(err, ErrUnknownJob) {
		t.Errorf("unknown err = %v", err)
	}
	summary, err := s.RunOnce(context.Background(), "demo")
	if err != nil || summary != "ok" || n.Load() != 1 {
		t.Fatalf("RunOnce summary=%q err=%v n=%d", summary, err, n.Load())
	}
	snap := s.Snapshot()
	if len(snap) != 1 || snap[0].Name != "demo" || snap[0].LastError != "" || snap[0].LastRun == nil || snap[0].LastSummary != "ok" {
		t.Errorf("snapshot = %+v", snap)
	}
}

func TestSchedulerRejectsConcurrentRun(t *testing.T) {
	s := NewScheduler(nil)
	started := make(chan struct{})
	release := make(chan struct{})
	s.Register("block", 0, func(ctx context.Context) (string, error) {
		close(started)
		<-release
		return "done", nil
	})
	go func() { _, _ = s.RunOnce(context.Background(), "block") }()
	<-started
	if _, err := s.RunOnce(context.Background(), "block"); !errors.Is(err, ErrJobRunning) {
		t.Errorf("concurrent RunOnce err = %v, want ErrJobRunning", err)
	}
	// 运行中状态可见
	snap := s.Snapshot()
	if len(snap) != 1 || !snap[0].Running {
		t.Errorf("running snapshot = %+v", snap)
	}
	close(release)
	// 等待完成
	deadline := time.Now().Add(time.Second)
	for time.Now().Before(deadline) {
		if snap := s.Snapshot(); len(snap) == 1 && !snap[0].Running {
			return
		}
		time.Sleep(5 * time.Millisecond)
	}
	t.Error("job did not finish")
}

func TestSchedulerPeriodicAndTrigger(t *testing.T) {
	s := NewScheduler(nil)
	var n atomic.Int32
	s.Register("tick", 15*time.Millisecond, func(ctx context.Context) (string, error) {
		n.Add(1)
		return "t", nil
	})
	s.Register("manual", 0, func(ctx context.Context) (string, error) {
		n.Add(1)
		return "m", nil
	})
	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	s.Start(ctx)

	deadline := time.Now().Add(2 * time.Second)
	for time.Now().Before(deadline) && n.Load() < 2 {
		time.Sleep(10 * time.Millisecond)
	}
	if n.Load() < 2 {
		t.Fatalf("periodic job did not tick: n=%d", n.Load())
	}
	if !s.Trigger(context.Background(), "manual") {
		t.Error("Trigger known job returned false")
	}
	if s.Trigger(context.Background(), "nope") {
		t.Error("Trigger unknown job returned true")
	}
	deadline = time.Now().Add(time.Second)
	for time.Now().Before(deadline) {
		if snap := s.Snapshot(); len(snap) == 2 && snap[1].LastRun != nil {
			break
		}
		time.Sleep(10 * time.Millisecond)
	}
	snap := s.Snapshot()
	if len(snap) != 2 || snap[1].LastRun == nil || snap[1].LastError != "" {
		t.Errorf("manual job not run: %+v", snap)
	}
}

func TestSchedulerErrorRecorded(t *testing.T) {
	s := NewScheduler(nil)
	s.Register("bad", 0, func(ctx context.Context) (string, error) {
		return "", errors.New("boom")
	})
	if _, err := s.RunOnce(context.Background(), "bad"); err == nil {
		t.Fatal("expected error")
	}
	snap := s.Snapshot()
	if len(snap) != 1 || snap[0].LastError != "boom" {
		t.Errorf("snapshot = %+v", snap)
	}
}
