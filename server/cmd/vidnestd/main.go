package main

import (
	"context"
	"errors"
	"flag"
	"log/slog"
	"net/http"
	"os"
	"os/signal"
	"syscall"
	"time"

	"github.com/3055909481/VidNest/server/internal/api"
	"github.com/3055909481/VidNest/server/internal/config"
	"github.com/3055909481/VidNest/server/internal/model"
)

func main() {
	configPath := flag.String("config", "", "path to config.yaml")
	flag.Parse()

	logger := slog.New(slog.NewTextHandler(os.Stdout, &slog.HandlerOptions{Level: slog.LevelInfo}))
	slog.SetDefault(logger)

	cfg, err := config.Load(*configPath)
	if err != nil {
		logger.Error("load config failed", "err", err)
		os.Exit(1)
	}
	if cfg.Auth.Required && cfg.WeakJWTSecret() {
		if cfg.Server.Mode == "release" {
			logger.Error("refusing to start: weak/default jwt.secret; set VIDNEST_JWT_SECRET (>=16 chars)")
			os.Exit(1)
		}
		logger.Warn("weak/default jwt.secret in use; set VIDNEST_JWT_SECRET (>=16 chars) before deploying")
	}

	db, err := model.Open(cfg)
	if err != nil {
		logger.Error("open database failed", "err", err)
		os.Exit(1)
	}
	if err := model.Migrate(db); err != nil {
		logger.Error("migrate failed", "err", err)
		os.Exit(1)
	}
	logger.Info("database ready", "driver", cfg.Database.Driver)

	app := api.New(db, cfg, logger)
	defer app.Close()
	bgCtx, bgCancel := context.WithCancel(context.Background())
	defer bgCancel()
	app.StartBackground(bgCtx)
	srv := app.Router()
	go func() {
		logger.Info("vidnestd listening", "addr", srv.Addr)
		if err := srv.ListenAndServe(); err != nil && !errors.Is(err, http.ErrServerClosed) {
			logger.Error("server error", "err", err)
			os.Exit(1)
		}
	}()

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
