package main

import (
	"context"
	"crypto/rand"
	"encoding/hex"
	"errors"
	"flag"
	"io"
	"log/slog"
	"net/http"
	"os"
	"os/exec"
	"os/signal"
	"path/filepath"
	"runtime"
	"strings"
	"syscall"
	"time"

	"github.com/3055909481/VidNest/server/internal/api"
	"github.com/3055909481/VidNest/server/internal/config"
	"github.com/3055909481/VidNest/server/internal/discovery"
	"github.com/3055909481/VidNest/server/internal/model"
)

// guiMode 由 Windows GUI 构建通过 -ldflags "-X main.guiMode=true" 注入：
// 无控制台窗口，启动后自动打开浏览器，日志写入 data/vidnestd.log。
var guiMode string

func dataDir(cfg *config.Config) string {
	root := "./data/transcode"
	if cfg != nil && cfg.Storage.TranscodeDir != "" {
		root = cfg.Storage.TranscodeDir
	}
	return filepath.Dir(root)
}

// newLogger 同时写标准输出与日志文件（GUI 构建无控制台，文件仍可诊断）
func newLogger(dir string) (*slog.Logger, func()) {
	_ = os.MkdirAll(dir, 0o755)
	var w io.Writer = os.Stdout
	f, err := os.OpenFile(filepath.Join(dir, "vidnestd.log"), os.O_CREATE|os.O_APPEND|os.O_WRONLY, 0o644)
	if err == nil {
		w = io.MultiWriter(os.Stdout, f)
	} else {
		f = nil
	}
	logger := slog.New(slog.NewTextHandler(w, &slog.HandlerOptions{Level: slog.LevelInfo}))
	slog.SetDefault(logger)
	return logger, func() {
		if f != nil {
			_ = f.Close()
		}
	}
}

// fail 启动失败时给出可见提示（Windows 弹窗），避免控制台黑框一闪而过
func fail(logger *slog.Logger, dir, msg string, err error) {
	full := msg
	if err != nil {
		full += ": " + err.Error()
		logger.Error(msg, "err", err)
	} else {
		logger.Error(msg)
	}
	showStartupError(full + "\n\n详细日志：" + filepath.Join(dir, "vidnestd.log"))
	os.Exit(1)
}

// loadOrCreateSecret 生成并持久化随机 JWT 密钥，保证重启后已签发的 token 仍有效
func loadOrCreateSecret(dir string) (string, error) {
	if err := os.MkdirAll(dir, 0o755); err != nil {
		return "", err
	}
	p := filepath.Join(dir, "jwt_secret")
	if b, err := os.ReadFile(p); err == nil {
		if s := strings.TrimSpace(string(b)); len(s) >= 16 {
			return s, nil
		}
	}
	b := make([]byte, 32)
	if _, err := rand.Read(b); err != nil {
		return "", err
	}
	s := hex.EncodeToString(b)
	if err := os.WriteFile(p, []byte(s+"\n"), 0o600); err != nil {
		return "", err
	}
	return s, nil
}

func openBrowser(addr string) {
	if os.Getenv("VIDNEST_NO_BROWSER") == "1" { // 自动化/冒烟时可禁用弹浏览器
		return
	}
	host := addr
	if strings.HasPrefix(host, "0.0.0.0") {
		host = "127.0.0.1" + strings.TrimPrefix(host, "0.0.0.0")
	}
	time.Sleep(800 * time.Millisecond)
	_ = exec.Command("rundll32", "url.dll,FileProtocolHandler", "http://"+host+"/").Start()
}

func main() {
	configPath := flag.String("config", "", "path to config.yaml")
	flag.Parse()

	cfg, loadErr := config.Load(*configPath)
	dir := dataDir(cfg)
	logger, closeLog := newLogger(dir)
	defer closeLog()
	if loadErr != nil {
		fail(logger, dir, "读取配置失败", loadErr)
	}
	// 零配置/配置留空：生成并持久化强随机密钥，避免弱密钥防护导致裸 exe 闪退
	if cfg.Portable || cfg.JWT.Secret == "" {
		secret, err := loadOrCreateSecret(dir)
		if err != nil {
			fail(logger, dir, "生成 JWT 密钥失败", err)
		}
		cfg.JWT.Secret = secret
		logger.Info("local JWT secret ready", "path", filepath.Join(dir, "jwt_secret"))
	}
	if cfg.Auth.Required && cfg.WeakJWTSecret() {
		if cfg.Server.Mode == "release" {
			fail(logger, dir, "拒绝启动：JWT 密钥过弱或为默认值，请设置 >=16 位随机值（VIDNEST_JWT_SECRET）", nil)
		}
		logger.Warn("weak/default jwt.secret in use; set VIDNEST_JWT_SECRET (>=16 chars) before deploying")
	}

	db, err := model.Open(cfg)
	if err != nil {
		fail(logger, dir, "打开数据库失败", err)
	}
	if err := model.Migrate(db); err != nil {
		fail(logger, dir, "初始化数据库失败", err)
	}
	logger.Info("database ready", "driver", cfg.Database.Driver)

	app := api.New(db, cfg, logger)
	defer app.Close()
	bgCtx, bgCancel := context.WithCancel(context.Background())
	defer bgCancel()
	app.StartBackground(bgCtx)
	if cfg.Discovery.Enabled {
		discPort := cfg.Discovery.Port
		if discPort <= 0 {
			discPort = discovery.DefaultPort
		}
		httpPort := cfg.Discovery.HTTPPort
		if httpPort <= 0 {
			httpPort = cfg.Server.Port
		}
		discName := strings.TrimSpace(cfg.Discovery.Name)
		if discName == "" {
			if h, err := os.Hostname(); err == nil && strings.TrimSpace(h) != "" {
				discName = strings.TrimSpace(h)
			} else {
				discName = "VidNest 服务端"
			}
		}
		responder := discovery.New(discovery.Info{
			Name: discName, Version: api.BuildVersion, HTTPPort: httpPort, Scheme: "http", AuthRequired: cfg.Auth.Required,
		}, discPort)
		logger.Info("lan discovery enabled", "udp_port", discPort, "http_port", httpPort, "name", discName)
		go func() {
			if err := responder.Serve(bgCtx); err != nil {
				logger.Warn("lan discovery stopped", "err", err)
			}
		}()
	}
	srv := app.Router()
	go func() {
		logger.Info("vidnestd listening", "addr", srv.Addr)
		if err := srv.ListenAndServe(); err != nil && !errors.Is(err, http.ErrServerClosed) {
			fail(logger, dir, "服务运行失败（端口可能已被占用）", err)
		}
	}()
	if guiMode == "true" && runtime.GOOS == "windows" {
		go openBrowser(srv.Addr)
	}

	quit := make(chan os.Signal, 1)
	signal.Notify(quit, syscall.SIGINT, syscall.SIGTERM)
	<-quit

	ctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
	defer cancel()
	if err := srv.Shutdown(ctx); err != nil {
		logger.Error("shutdown error", "err", err)
	}
	logger.Info("vidnestd stopped")
}
