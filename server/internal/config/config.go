package config

import (
	"fmt"
	"strings"

	"github.com/spf13/viper"
)

type Config struct {
	Server struct {
		Host   string `mapstructure:"host"`
		Port   int    `mapstructure:"port"`
		Mode   string `mapstructure:"mode"`
		WebDir string `mapstructure:"web_dir"` // 静态 Web 资源目录（存在 index.html 时自动托管 SPA）
	} `mapstructure:"server"`
	Database struct {
		Driver     string `mapstructure:"driver"`
		DSN        string `mapstructure:"dsn"`
		SQLitePath string `mapstructure:"sqlite_path"`
	} `mapstructure:"database"`
	Redis struct {
		Addr     string `mapstructure:"addr"`
		Password string `mapstructure:"password"`
		DB       int    `mapstructure:"db"`
	} `mapstructure:"redis"`
	Meilisearch struct {
		URL    string `mapstructure:"url"`
		APIKey string `mapstructure:"api_key"`
	} `mapstructure:"meilisearch"`
	TMDb struct {
		APIKey  string `mapstructure:"api_key"`
		Workers int    `mapstructure:"workers"`
	} `mapstructure:"tmdb"`
	// OpenSubtitles 在线字幕（api_key 为空时在线字幕禁用）
	OpenSubtitles struct {
		APIKey   string `mapstructure:"api_key"`
		Username string `mapstructure:"username"`
		Password string `mapstructure:"password"`
		BaseURL  string `mapstructure:"base_url"`
	} `mapstructure:"opensubtitles"`
	// Identity 对外客户端身份（Emby/Jellyfin 风控按 Client/UA 识别；默认 VidHub）
	Identity struct {
		Client    string `mapstructure:"client"`
		Version   string `mapstructure:"version"`
		UserAgent string `mapstructure:"user_agent"`
		Device    string `mapstructure:"device"`
		DeviceID  string `mapstructure:"device_id"`
	} `mapstructure:"identity"`
	Storage struct {
		Endpoint     string `mapstructure:"endpoint"`
		AccessKey    string `mapstructure:"access_key"`
		SecretKey    string `mapstructure:"secret_key"`
		Bucket       string `mapstructure:"bucket"`
		UseSSL       bool   `mapstructure:"use_ssl"`
		TranscodeDir string `mapstructure:"transcode_dir"`
		ImageDir     string `mapstructure:"image_dir"`     // 海报/背景图本地缓存
		TrickplayDir string `mapstructure:"trickplay_dir"` // 拖动预览缩略图雪碧图
		DownloadDir  string `mapstructure:"download_dir"`  // 离线下载文件
	} `mapstructure:"storage"`
	// Bridge 浏览器连接桥：Web 客户端受 CORS 限制时的同源按需转发（不代理/存储媒体库内容）
	Bridge struct {
		AllowLoopback bool `mapstructure:"allow_loopback"` // 与服务端同机的 AList/Emby 才需要开启
		RequireAuth   bool `mapstructure:"require_auth"`   // 公网部署时开启：要求 /api/bridge/http 与 /sign 携带 JWT 登录态
	} `mapstructure:"bridge"`
	JWT struct {
		Secret         string `mapstructure:"secret"`
		AccessTTLMin   int    `mapstructure:"access_ttl_min"`
		RefreshTTLDays int    `mapstructure:"refresh_ttl_days"`
	} `mapstructure:"jwt"`
	Auth struct {
		Required      bool `mapstructure:"required"`
		AllowRegister bool `mapstructure:"allow_register"`
	} `mapstructure:"auth"`
	// Discovery 局域网自动发现：UDP 广播应答（TV/手机端无需输入 IP）
	Discovery struct {
		Enabled  bool   `mapstructure:"enabled"`
		Port     int    `mapstructure:"port"`
		HTTPPort int    `mapstructure:"http_port"` // 对外映射的 HTTP 端口（Docker 端口映射不同时手动指定）
		Name     string `mapstructure:"name"`      // 局域网显示名，留空用主机名
	} `mapstructure:"discovery"`
	Scan struct {
		IntervalMinutes int      `mapstructure:"interval_minutes"`
		Watch           bool     `mapstructure:"watch"`
		Workers         int      `mapstructure:"workers"`
		VideoExts       []string `mapstructure:"video_exts"`
	} `mapstructure:"scan"`
	Log struct {
		Level  string `mapstructure:"level"`
		Format string `mapstructure:"format"`
	} `mapstructure:"log"`
	// Portable 标记：无配置文件时启用零配置便携默认值（不参与 mapstructure 绑定）
	Portable bool `mapstructure:"-"`
}

func Load(path string) (*Config, error) {
	v := viper.New()
	if path != "" {
		v.SetConfigFile(path)
	} else {
		v.SetConfigName("config")
		v.SetConfigType("yaml")
		v.AddConfigPath("./configs")
		v.AddConfigPath(".")
	}
	v.SetEnvPrefix("VIDNEST")
	v.AutomaticEnv()
	v.SetEnvKeyReplacer(strings.NewReplacer(".", "_"))
	// AutomaticEnv 不会参与 Unmarshal，需显式 BindEnv 才生效（VIDNEST_SERVER_PORT 等）
	for _, k := range []string{
		"server.host", "server.port", "server.mode", "server.web_dir",
		"database.driver", "database.dsn", "database.sqlite_path",
		"redis.addr", "redis.password", "redis.db",
		"meilisearch.url", "meilisearch.api_key",
		"tmdb.api_key", "tmdb.workers",
		"opensubtitles.api_key", "opensubtitles.username", "opensubtitles.password", "opensubtitles.base_url",
		"identity.client", "identity.version", "identity.user_agent", "identity.device", "identity.device_id",
		"storage.transcode_dir", "storage.image_dir", "storage.trickplay_dir", "storage.download_dir",
		"bridge.allow_loopback", "bridge.require_auth",
		"jwt.secret", "jwt.access_ttl_min", "jwt.refresh_ttl_days",
		"auth.required", "auth.allow_register",
		"discovery.enabled", "discovery.port", "discovery.http_port", "discovery.name",
		"scan.workers", "scan.interval_minutes", "scan.watch",
		"log.level",
	} {
		_ = v.BindEnv(k)
	}
	// 便携默认视频扩展名（零配置启动时使用）
	defaultVideoExts := []string{".mp4", ".mkv", ".avi", ".mov", ".m4v", ".ts", ".webm", ".flv", ".wmv", ".rmvb", ".iso"}
	v.SetDefault("server.host", "0.0.0.0")
	v.SetDefault("server.port", 8080)
	v.SetDefault("server.mode", "debug")
	v.SetDefault("database.driver", "postgres")
	v.SetDefault("database.sqlite_path", "./data/vidnest.db")
	v.SetDefault("tmdb.workers", 4)
	v.SetDefault("identity.client", "VidHub")
	v.SetDefault("identity.version", "1.0.0")
	v.SetDefault("identity.user_agent", "VidHub/1.0.0")
	v.SetDefault("identity.device", "VidHub")
	v.SetDefault("storage.image_dir", "./data/images")
	v.SetDefault("storage.trickplay_dir", "./data/trickplay")
	v.SetDefault("storage.download_dir", "./data/downloads")
	v.SetDefault("bridge.allow_loopback", false)
	v.SetDefault("auth.required", true)
	v.SetDefault("auth.allow_register", true)
	v.SetDefault("discovery.enabled", true)
	v.SetDefault("discovery.port", 41234)
	v.SetDefault("jwt.secret", "change-me-in-production")
	v.SetDefault("scan.interval_minutes", 60)
	v.SetDefault("scan.workers", 4)
	v.SetDefault("scan.watch", true)
	v.SetDefault("log.level", "info")
	v.SetDefault("log.format", "console")
	portable := false
	if err := v.ReadInConfig(); err != nil {
		if path != "" {
			return nil, fmt.Errorf("read config %s: %w", path, err)
		}
		// 无配置文件（例如直接双击 exe）：启用零配置便携默认，本地 sqlite + 随机密钥，
		// 避免默认连 PostgreSQL 失败后控制台黑框闪退。
		portable = true
		v.SetDefault("server.host", "127.0.0.1")
		v.SetDefault("server.mode", "release")
		v.SetDefault("server.web_dir", "./web")
		v.SetDefault("database.driver", "sqlite")
		v.SetDefault("database.sqlite_path", "./data/vidnest.db")
		v.SetDefault("redis.addr", "")
		v.SetDefault("meilisearch.url", "")
		v.SetDefault("jwt.secret", "") // main 首次启动生成并持久化到 data/jwt_secret
		v.SetDefault("storage.transcode_dir", "./data/transcode")
		v.SetDefault("scan.video_exts", defaultVideoExts)
	}

	var cfg Config
	if err := v.Unmarshal(&cfg); err != nil {
		return nil, fmt.Errorf("unmarshal config: %w", err)
	}
	cfg.Portable = portable
	if cfg.Discovery.Port <= 0 {
		cfg.Discovery.Port = 41234
	}
	if cfg.Discovery.HTTPPort <= 0 {
		cfg.Discovery.HTTPPort = cfg.Server.Port
	}
	return &cfg, nil
}

func (c *Config) Addr() string {
	return fmt.Sprintf("%s:%d", c.Server.Host, c.Server.Port)
}

// WeakJWTSecret 判断 JWT 密钥是否为空、默认占位或过短（可被离线爆破/伪造 token）
func (c *Config) WeakJWTSecret() bool {
	s := strings.TrimSpace(c.JWT.Secret)
	return s == "" || s == "change-me-in-production" || len(s) < 16
}
