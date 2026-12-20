package cache

import (
	"context"
	"testing"
	"time"
)

func TestMemoryStore(t *testing.T) {
	ctx := context.Background()
	m := NewMemory()
	defer m.Close()
	if m.Name() != "memory" {
		t.Errorf("name = %q", m.Name())
	}
	if _, ok := m.Get(ctx, "missing"); ok {
		t.Error("missing key should not exist")
	}
	m.Set(ctx, "k", "v", time.Minute)
	if v, ok := m.Get(ctx, "k"); !ok || v != "v" {
		t.Errorf("Get = %q,%v", v, ok)
	}
	if !m.Exists(ctx, "k") {
		t.Error("Exists should be true")
	}
	// TTL 过期
	m.Set(ctx, "short", "x", 30*time.Millisecond)
	time.Sleep(50 * time.Millisecond)
	if _, ok := m.Get(ctx, "short"); ok {
		t.Error("expired key should be gone")
	}
	if m.Exists(ctx, "short") {
		t.Error("expired Exists should be false")
	}
	// Incr 固定窗口
	if n := m.Incr(ctx, "cnt", time.Minute); n != 1 {
		t.Errorf("first incr = %d", n)
	}
	if n := m.Incr(ctx, "cnt", time.Minute); n != 2 {
		t.Errorf("second incr = %d", n)
	}
	// 过期窗口重置
	m.Incr(ctx, "win", 30*time.Millisecond)
	time.Sleep(50 * time.Millisecond)
	if n := m.Incr(ctx, "win", time.Minute); n != 1 {
		t.Errorf("incr after expiry = %d, want 1", n)
	}
	m.Del(ctx, "k")
	if m.Exists(ctx, "k") {
		t.Error("key should be deleted")
	}
}

// Redis 不可达时自动降级到内存实现（登出黑名单/登录限流不能静默失效）
func TestRedisFallbackToMemory(t *testing.T) {
	ctx := context.Background()
	r := NewRedis("127.0.0.1:1", "", 0) // 无服务端口
	defer r.Close()
	if r.Name() != "redis" {
		t.Errorf("name = %q", r.Name())
	}
	r.Set(ctx, "revoked", "1", time.Minute)
	if !r.Exists(ctx, "revoked") {
		t.Error("fallback memory should see key set while redis unavailable")
	}
	if v, ok := r.Get(ctx, "revoked"); !ok || v != "1" {
		t.Errorf("fallback Get = %q,%v", v, ok)
	}
	if n := r.Incr(ctx, "rl", time.Minute); n != 1 {
		t.Errorf("fallback Incr = %d, want 1", n)
	}
	r.Del(ctx, "revoked")
	if r.Exists(ctx, "revoked") {
		t.Error("fallback Del should remove key")
	}
}
