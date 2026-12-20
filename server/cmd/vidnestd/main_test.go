package main

import (
	"os"
	"path/filepath"
	"strings"
	"testing"

	"github.com/3055909481/VidNest/server/internal/config"
)

func TestDataDir(t *testing.T) {
	if got := dataDir(nil); got != "data" {
		t.Errorf("dataDir(nil) = %q", got)
	}
	cfg := &config.Config{}
	cfg.Storage.TranscodeDir = "/srv/vidnest/cache/transcode"
	want := filepath.Dir(filepath.FromSlash("/srv/vidnest/cache/transcode"))
	if got := dataDir(cfg); got != want {
		t.Errorf("dataDir(cfg) = %q, want %q", got, want)
	}
}

func TestLoadOrCreateSecret(t *testing.T) {
	dir := filepath.Join(t.TempDir(), "data")
	s1, err := loadOrCreateSecret(dir)
	if err != nil {
		t.Fatal(err)
	}
	if len(s1) != 64 {
		t.Errorf("secret length = %d, want 64 hex chars", len(s1))
	}
	s2, err := loadOrCreateSecret(dir)
	if err != nil {
		t.Fatal(err)
	}
	if s1 != s2 {
		t.Errorf("secret changed across restarts: %q -> %q", s1, s2)
	}
	b, err := os.ReadFile(filepath.Join(dir, "jwt_secret"))
	if err != nil || strings.TrimSpace(string(b)) != s1 {
		t.Errorf("persisted secret = %q, %v", b, err)
	}
	// 损坏/过短的文件会被重新生成
	other := filepath.Join(t.TempDir(), "d2")
	if err := os.MkdirAll(other, 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(other, "jwt_secret"), []byte("short"), 0o600); err != nil {
		t.Fatal(err)
	}
	s3, err := loadOrCreateSecret(other)
	if err != nil || len(s3) != 64 {
		t.Errorf("regenerated secret = %q, %v", s3, err)
	}
}

func TestNewLoggerWritesFile(t *testing.T) {
	dir := filepath.Join(t.TempDir(), "data")
	logger, closeLog := newLogger(dir)
	logger.Info("startup marker", "k", "v")
	closeLog()
	b, err := os.ReadFile(filepath.Join(dir, "vidnestd.log"))
	if err != nil || !strings.Contains(string(b), "startup marker") {
		t.Errorf("log file = %q, %v", b, err)
	}
}
