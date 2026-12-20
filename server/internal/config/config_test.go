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
	// 无配置文件时为零配置便携模式（本地 sqlite），避免双击 exe 连 PostgreSQL 失败闪退
	if cfg.Database.Driver != "sqlite" || !cfg.Portable {
		t.Errorf("portable defaults: driver = %q portable = %v", cfg.Database.Driver, cfg.Portable)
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

func TestStorageAndOpenSubtitlesConfig(t *testing.T) {
	t.Setenv("VIDNEST_STORAGE_IMAGE_DIR", "/tmp/img")
	t.Setenv("VIDNEST_STORAGE_TRICKPLAY_DIR", "/tmp/tp")
	t.Setenv("VIDNEST_STORAGE_DOWNLOAD_DIR", "/tmp/dl")
	t.Setenv("VIDNEST_OPENSUBTITLES_API_KEY", "os-key")
	t.Setenv("VIDNEST_OPENSUBTITLES_BASE_URL", "https://os.example/v1")
	cfg, err := Load("")
	if err != nil {
		t.Fatal(err)
	}
	if cfg.Storage.ImageDir != "/tmp/img" || cfg.Storage.TrickplayDir != "/tmp/tp" || cfg.Storage.DownloadDir != "/tmp/dl" {
		t.Errorf("storage dirs = %+v", cfg.Storage)
	}
	if cfg.OpenSubtitles.APIKey != "os-key" || cfg.OpenSubtitles.BaseURL != "https://os.example/v1" {
		t.Errorf("opensubtitles = %+v", cfg.OpenSubtitles)
	}
	// 未设置环境变量时使用默认目录
	for _, k := range []string{"VIDNEST_STORAGE_IMAGE_DIR", "VIDNEST_STORAGE_TRICKPLAY_DIR", "VIDNEST_STORAGE_DOWNLOAD_DIR"} {
		t.Setenv(k, "")
	}
	cfg2, err := Load("")
	if err != nil {
		t.Fatal(err)
	}
	if cfg2.Storage.ImageDir != "./data/images" || cfg2.Storage.TrickplayDir != "./data/trickplay" || cfg2.Storage.DownloadDir != "./data/downloads" {
		t.Errorf("default dirs = %+v", cfg2.Storage)
	}
}

func TestIdentityConfigDefaultsAndEnv(t *testing.T) {
	t.Setenv("VIDNEST_IDENTITY_CLIENT", "VidHub")
	t.Setenv("VIDNEST_IDENTITY_VERSION", "2.3.1")
	t.Setenv("VIDNEST_IDENTITY_USER_AGENT", "VidHub/2.3.1 (iOS)")
	t.Setenv("VIDNEST_IDENTITY_DEVICE", "iPhone")
	t.Setenv("VIDNEST_IDENTITY_DEVICE_ID", "configured-device")
	cfg, err := Load("")
	if err != nil {
		t.Fatal(err)
	}
	if cfg.Identity.Client != "VidHub" || cfg.Identity.Version != "2.3.1" ||
		cfg.Identity.UserAgent != "VidHub/2.3.1 (iOS)" || cfg.Identity.Device != "iPhone" ||
		cfg.Identity.DeviceID != "configured-device" {
		t.Errorf("identity env = %+v", cfg.Identity)
	}
	for _, k := range []string{"VIDNEST_IDENTITY_CLIENT", "VIDNEST_IDENTITY_VERSION", "VIDNEST_IDENTITY_USER_AGENT", "VIDNEST_IDENTITY_DEVICE", "VIDNEST_IDENTITY_DEVICE_ID"} {
		t.Setenv(k, "")
	}
	cfg2, err := Load("")
	if err != nil {
		t.Fatal(err)
	}
	if cfg2.Identity.Client != "VidHub" || cfg2.Identity.UserAgent != "VidHub/1.0.0" || cfg2.Identity.DeviceID != "" {
		t.Errorf("identity defaults = %+v", cfg2.Identity)
	}
}

func TestPortableDefaults(t *testing.T) {
	cfg, err := Load("")
	if err != nil {
		t.Fatal(err)
	}
	if !cfg.Portable {
		t.Fatal("expected portable mode without config file")
	}
	if cfg.Server.Host != "127.0.0.1" || cfg.Server.Port != 8080 || cfg.Server.Mode != "release" || cfg.Server.WebDir != "./web" {
		t.Errorf("portable server = %+v", cfg.Server)
	}
	if cfg.Database.SQLitePath != "./data/vidnest.db" || cfg.Storage.TranscodeDir != "./data/transcode" {
		t.Errorf("portable data dirs = %+v / %+v", cfg.Database, cfg.Storage)
	}
	if cfg.JWT.Secret != "" || cfg.Redis.Addr != "" || cfg.Meilisearch.URL != "" {
		t.Errorf("portable should not require external services or hardcode secret: %+v", cfg)
	}
	if len(cfg.Scan.VideoExts) < 5 || !cfg.Auth.Required || !cfg.Auth.AllowRegister {
		t.Errorf("portable scan/auth = %+v / %+v", cfg.Scan, cfg.Auth)
	}
	if cfg.Identity.Client != "VidHub" || cfg.Identity.UserAgent != "VidHub/1.0.0" {
		t.Errorf("portable identity = %+v", cfg.Identity)
	}
}

func TestLoadFromFileNotPortable(t *testing.T) {
	dir := t.TempDir()
	path := filepath.Join(dir, "config.yaml")
	if err := os.WriteFile(path, []byte("database://n  driver: postgres\n"), 0o644); err != nil {
		t.Fatal(err)
	}
	cfg, err := Load(path)
	if err != nil {
		t.Fatal(err)
	}
	if cfg.Portable || cfg.Database.Driver != "postgres" {
		t.Errorf("explicit config should not be portable: %+v", cfg.Database)
	}
}
