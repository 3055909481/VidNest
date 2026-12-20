package config

import (
	"os"
	"path/filepath"
	"testing"
)

func TestLoadFromFile(t *testing.T) {
	dir := t.TempDir()
	path := filepath.Join(dir, "config.yaml")
	content := `server:
  host: 127.0.0.1
  port: 9090
  mode: release
database:
  driver: sqlite
  sqlite_path: ./data/test.db
scan:
  video_exts: [".mp4", ".mkv"]
`
	if err := os.WriteFile(path, []byte(content), 0o644); err != nil {
		t.Fatal(err)
	}
	cfg, err := Load(path)
	if err != nil {
		t.Fatalf("Load() error: %v", err)
	}
	if cfg.Server.Host != "127.0.0.1" || cfg.Server.Port != 9090 {
		t.Errorf("server = %s:%d, want 127.0.0.1:9090", cfg.Server.Host, cfg.Server.Port)
	}
	if cfg.Server.Mode != "release" {
		t.Errorf("mode = %q, want release", cfg.Server.Mode)
	}
	if cfg.Database.Driver != "sqlite" {
		t.Errorf("driver = %q, want sqlite", cfg.Database.Driver)
	}
	if len(cfg.Scan.VideoExts) != 2 {
		t.Errorf("video_exts = %v, want 2 items", cfg.Scan.VideoExts)
	}
	if got := cfg.Addr(); got != "127.0.0.1:9090" {
		t.Errorf("Addr() = %q, want 127.0.0.1:9090", got)
	}
}

func TestLoadDefaults(t *testing.T) {
	cfg, err := Load("")
	if err != nil {
		t.Fatalf("Load() error: %v", err)
	}
	if cfg.Server.Port != 8080 {
		t.Errorf("default port = %d, want 8080", cfg.Server.Port)
	}
	if cfg.Database.Driver != "postgres" {
		t.Errorf("default driver = %q, want postgres", cfg.Database.Driver)
	}
	if cfg.Scan.Workers != 4 {
		t.Errorf("default workers = %d, want 4", cfg.Scan.Workers)
	}
}

func TestLoadMissingExplicitFile(t *testing.T) {
	if _, err := Load("/nonexistent/config.yaml"); err == nil {
		t.Error("Load() should error for explicit missing file")
	}
}

func TestLoadEnvOverride(t *testing.T) {
	t.Setenv("VIDNEST_SERVER_PORT", "9999")
	t.Setenv("VIDNEST_TMDB_API_KEY", "env-key")
	cfg, err := Load("")
	if err != nil {
		t.Fatalf("Load() error: %v", err)
	}
	if cfg.Server.Port != 9999 {
		t.Errorf("port = %d, want 9999 from env", cfg.Server.Port)
	}
	if cfg.TMDb.APIKey != "env-key" {
		t.Errorf("tmdb.api_key = %q, want env-key", cfg.TMDb.APIKey)
	}
}

func TestWeakJWTSecret(t *testing.T) {
	cases := []struct {
		secret string
		weak   bool
	}{
		{"", true},
		{"change-me-in-production", true},
		{"short-secret", true},
		{"0123456789abcdef0123456789abcdef", false},
	}
	for _, c := range cases {
		cfg := &Config{}
		cfg.JWT.Secret = c.secret
		if got := cfg.WeakJWTSecret(); got != c.weak {
			t.Errorf("WeakJWTSecret(%q) = %v, want %v", c.secret, got, c.weak)
		}
	}
}
