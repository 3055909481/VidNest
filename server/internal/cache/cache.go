package cache

import (
	"context"
	"strings"
	"sync"
	"time"

	"github.com/redis/go-redis/v9"
)

// Store 轻量缓存/计数抽象：单实例默认内存实现，配置 Redis 后走 Redis（多实例共享）。
type Store interface {
	Get(ctx context.Context, key string) (string, bool)
	Set(ctx context.Context, key, val string, ttl time.Duration)
	Exists(ctx context.Context, key string) bool
	Del(ctx context.Context, key string)
	// Incr 原子自增；key 首次创建时设置 ttl（固定窗口）
	Incr(ctx context.Context, key string, ttl time.Duration) int64
	Name() string
	Close() error
}

// New 根据配置返回 Store：addr 为空用内存实现，否则用 Redis
func New(addr, password string, db int) Store {
	if strings.TrimSpace(addr) == "" {
		return NewMemory()
	}
	return NewRedis(addr, password, db)
}

// ---------- memory ----------

type memEntry struct {
	val string
	cnt int64
	exp time.Time
}

type Memory struct {
	mu   sync.Mutex
	data map[string]*memEntry
	stop chan struct{}
	once sync.Once
}

func NewMemory() *Memory {
	m := &Memory{data: make(map[string]*memEntry), stop: make(chan struct{})}
	go m.janitor()
	return m
}

func (m *Memory) janitor() {
	t := time.NewTicker(time.Minute)
	defer t.Stop()
	for {
		select {
		case <-m.stop:
			return
		case <-t.C:
			now := time.Now()
			m.mu.Lock()
			for k, e := range m.data {
				if !e.exp.IsZero() && now.After(e.exp) {
					delete(m.data, k)
				}
			}
			m.mu.Unlock()
		}
	}
}

func (m *Memory) getLocked(key string, now time.Time) (*memEntry, bool) {
	e, ok := m.data[key]
	if !ok {
		return nil, false
	}
	if !e.exp.IsZero() && now.After(e.exp) {
		delete(m.data, key)
		return nil, false
	}
	return e, true
}

func (m *Memory) Get(_ context.Context, key string) (string, bool) {
	m.mu.Lock()
	defer m.mu.Unlock()
	e, ok := m.getLocked(key, time.Now())
	if !ok {
		return "", false
	}
	return e.val, true
}

func (m *Memory) Set(_ context.Context, key, val string, ttl time.Duration) {
	m.mu.Lock()
	defer m.mu.Unlock()
	e := &memEntry{val: val}
	if ttl > 0 {
		e.exp = time.Now().Add(ttl)
	}
	m.data[key] = e
}

func (m *Memory) Exists(ctx context.Context, key string) bool {
	_, ok := m.Get(ctx, key)
	return ok
}

func (m *Memory) Del(_ context.Context, key string) {
	m.mu.Lock()
	delete(m.data, key)
	m.mu.Unlock()
}

func (m *Memory) Incr(_ context.Context, key string, ttl time.Duration) int64 {
	m.mu.Lock()
	defer m.mu.Unlock()
	now := time.Now()
	e, ok := m.getLocked(key, now)
	if !ok {
		e = &memEntry{}
		if ttl > 0 {
			e.exp = now.Add(ttl)
		}
		m.data[key] = e
	}
	e.cnt++
	return e.cnt
}

func (m *Memory) Name() string { return "memory" }

func (m *Memory) Close() error {
	m.once.Do(func() { close(m.stop) })
	return nil
}

// ---------- redis ----------

// Redis Redis 实现；Redis 不可用时自动降级到进程内 Memory（避免登出黑名单/限流在故障时静默失效）
type Redis struct {
	client *redis.Client
	local  *Memory
}

func NewRedis(addr, password string, db int) *Redis {
	return &Redis{
		client: redis.NewClient(&redis.Options{
			Addr: addr, Password: password, DB: db,
			DialTimeout: 300 * time.Millisecond, ReadTimeout: 300 * time.Millisecond, WriteTimeout: 300 * time.Millisecond,
			MaxRetries: 0, // 故障时快速失败降级内存，避免每次操作重试等待
		}),
		local: NewMemory(),
	}
}

func (r *Redis) Get(ctx context.Context, key string) (string, bool) {
	v, err := r.client.Get(ctx, key).Result()
	if err == nil {
		return v, true
	}
	if err != redis.Nil {
		return r.local.Get(ctx, key)
	}
	return "", false
}

func (r *Redis) Set(ctx context.Context, key, val string, ttl time.Duration) {
	if err := r.client.Set(ctx, key, val, ttl).Err(); err != nil {
		r.local.Set(ctx, key, val, ttl)
	}
}

func (r *Redis) Exists(ctx context.Context, key string) bool {
	n, err := r.client.Exists(ctx, key).Result()
	if err != nil {
		return r.local.Exists(ctx, key)
	}
	return n > 0
}

func (r *Redis) Del(ctx context.Context, key string) {
	r.local.Del(ctx, key)
	if err := r.client.Del(ctx, key).Err(); err != nil {
		return
	}
}

func (r *Redis) Incr(ctx context.Context, key string, ttl time.Duration) int64 {
	v, err := r.client.Incr(ctx, key).Result()
	if err != nil {
		return r.local.Incr(ctx, key, ttl)
	}
	if v == 1 && ttl > 0 {
		_ = r.client.Expire(ctx, key, ttl).Err()
	}
	return v
}

func (r *Redis) Name() string { return "redis" }

func (r *Redis) Close() error {
	_ = r.local.Close()
	return r.client.Close()
}
