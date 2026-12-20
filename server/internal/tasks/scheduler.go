package tasks

import (
	"context"
	"errors"
	"log/slog"
	"sync"
	"time"
)

var (
	// ErrUnknownJob 任务未注册
	ErrUnknownJob = errors.New("unknown task")
	// ErrJobRunning 任务正在运行（防重入）
	ErrJobRunning = errors.New("task already running")
)

const jobTimeout = time.Hour

// Job 一个可调度任务
type Job struct {
	Name     string
	Interval time.Duration // 0 表示仅手动触发
	Run      func(ctx context.Context) (summary string, err error)

	mu          sync.Mutex
	running     bool
	lastRun     time.Time
	lastErr     string
	lastSummary string
	lastDur     time.Duration
}

// Status 任务状态快照（API 返回）
type Status struct {
	Name            string     `json:"name"`
	IntervalSeconds int64      `json:"interval_seconds"`
	Running         bool       `json:"running"`
	LastRun         *time.Time `json:"last_run,omitempty"`
	LastDurationMs  int64      `json:"last_duration_ms"`
	LastError       string     `json:"last_error,omitempty"`
	LastSummary     string     `json:"last_summary,omitempty"`
}

// Scheduler 轻量后台任务调度器：固定间隔触发、手动触发、防重入、状态可查
type Scheduler struct {
	mu    sync.RWMutex
	jobs  map[string]*Job
	order []string
	log   *slog.Logger
}

func NewScheduler(log *slog.Logger) *Scheduler {
	if log == nil {
		log = slog.Default()
	}
	return &Scheduler{jobs: make(map[string]*Job), log: log}
}

// Register 注册任务；interval<=0 的任务不自动触发，仅可手动运行
func (s *Scheduler) Register(name string, interval time.Duration, run func(ctx context.Context) (string, error)) {
	s.mu.Lock()
	defer s.mu.Unlock()
	if _, exists := s.jobs[name]; !exists {
		s.order = append(s.order, name)
	}
	s.jobs[name] = &Job{Name: name, Interval: interval, Run: run}
}

func (s *Scheduler) get(name string) *Job {
	s.mu.RLock()
	defer s.mu.RUnlock()
	return s.jobs[name]
}

// Start 为有固定间隔的任务启动调度 goroutine，直到 ctx 取消
func (s *Scheduler) Start(ctx context.Context) {
	s.mu.RLock()
	jobs := make([]*Job, 0, len(s.order))
	for _, name := range s.order {
		jobs = append(jobs, s.jobs[name])
	}
	s.mu.RUnlock()
	for _, j := range jobs {
		if j.Interval <= 0 {
			continue
		}
		job := j
		go func() {
			ticker := time.NewTicker(job.Interval)
			defer ticker.Stop()
			for {
				select {
				case <-ctx.Done():
					return
				case <-ticker.C:
					_, _ = s.execute(ctx, job)
				}
			}
		}()
	}
}

// RunOnce 同步执行一次任务（测试/脚本使用）
func (s *Scheduler) RunOnce(ctx context.Context, name string) (string, error) {
	j := s.get(name)
	if j == nil {
		return "", ErrUnknownJob
	}
	return s.execute(ctx, j)
}

// Trigger 异步触发一次任务；任务不存在返回 false
func (s *Scheduler) Trigger(ctx context.Context, name string) bool {
	j := s.get(name)
	if j == nil {
		return false
	}
	// 异步执行与请求解耦
	go func() {
		_, _ = s.execute(context.WithoutCancel(ctx), j)
	}()
	return true
}

func (s *Scheduler) execute(ctx context.Context, j *Job) (string, error) {
	j.mu.Lock()
	if j.running {
		j.mu.Unlock()
		return "", ErrJobRunning
	}
	j.running = true
	j.mu.Unlock()

	runCtx, cancel := context.WithTimeout(ctx, jobTimeout)
	defer cancel()
	start := time.Now()
	summary, err := j.Run(runCtx)
	dur := time.Since(start)

	j.mu.Lock()
	j.running = false
	j.lastRun = time.Now()
	j.lastDur = dur
	if err != nil {
		j.lastErr = err.Error()
		j.lastSummary = ""
	} else {
		j.lastErr = ""
		j.lastSummary = summary
	}
	j.mu.Unlock()

	if err != nil {
		s.log.Warn("task failed", "task", j.Name, "duration", dur, "err", err)
	} else {
		s.log.Info("task done", "task", j.Name, "duration", dur, "summary", summary)
	}
	return summary, err
}

// Snapshot 返回全部任务状态
func (s *Scheduler) Snapshot() []Status {
	s.mu.RLock()
	names := append([]string(nil), s.order...)
	jobs := make(map[string]*Job, len(s.jobs))
	for k, v := range s.jobs {
		jobs[k] = v
	}
	s.mu.RUnlock()

	out := make([]Status, 0, len(names))
	for _, name := range names {
		j := jobs[name]
		if j == nil {
			continue
		}
		j.mu.Lock()
		st := Status{
			Name: name, IntervalSeconds: int64(j.Interval.Seconds()),
			Running: j.running, LastDurationMs: j.lastDur.Milliseconds(),
			LastError: j.lastErr, LastSummary: j.lastSummary,
		}
		if !j.lastRun.IsZero() {
			t := j.lastRun
			st.LastRun = &t
		}
		j.mu.Unlock()
		out = append(out, st)
	}
	return out
}

// RunRegistered 供外部校验任务是否存在
func (s *Scheduler) Has(name string) bool {
	return s.get(name) != nil
}
