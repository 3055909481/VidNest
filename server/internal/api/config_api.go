package api

import (
	"errors"
	"net/http"
	"strings"
	"time"

	"github.com/3055909481/VidNest/server/internal/model"
	"github.com/gin-gonic/gin"
	"gorm.io/gorm"
	"gorm.io/gorm/clause"
)

// ---------- 跨设备配置同步 ----------
//
// 设计定位（对齐 VidHub 3.0 / 网易爆米花）：
//   - 服务端只负责认证、配置与进度同步；媒体连接由客户端直连 NAS/网盘/Emby/Jellyfin。
//   - 每个配置是一个 key（file_sources / media_servers / preferences / library_index …），
//     以 version 做乐观锁，变更写入 sync_changes 并经 WebSocket 广播给同账号其他设备。
//   - sync_enabled=false 的配置仅归属提交设备（不广播、不进入 pull 流），实现"哪些内容允许同步由用户决定"。

const maxConfigKeys = 64
const maxConfigKeyLength = 64

var errConfigConflict = errors.New("config version conflict")

func validConfigKey(key string) bool {
	if key == "" || len(key) > maxConfigKeyLength {
		return false
	}
	for _, r := range key {
		if !(r >= 'a' && r <= 'z') && !(r >= '0' && r <= '9') && r != '_' && r != '-' && r != ':' {
			return false
		}
	}
	return true
}

// listConfigs GET /api/config?device_id=…：列出当前用户可同步的配置
func (s *Server) listConfigs(c *gin.Context) {
	uid := s.currentUserID(c)
	dev := c.Query("device_id")
	var rows []model.UserConfig
	if err := s.db.Where("user_id = ?", uid).Order("key asc").Find(&rows).Error; err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"error": err.Error()})
		return
	}
	items := make([]model.UserConfig, 0, len(rows))
	for _, r := range rows {
		if r.SyncEnabled || (dev != "" && r.DeviceID == dev) {
			items = append(items, r)
		}
	}
	c.JSON(http.StatusOK, gin.H{"items": items, "total": len(items)})
}

// getConfig GET /api/config/:key
func (s *Server) getConfig(c *gin.Context) {
	key := c.Param("key")
	if !validConfigKey(key) {
		c.JSON(http.StatusBadRequest, gin.H{"error": "invalid config key"})
		return
	}
	uid := s.currentUserID(c)
	var row model.UserConfig
	err := s.db.First(&row, "user_id = ? AND key = ?", uid, key).Error
	if errors.Is(err, gorm.ErrRecordNotFound) {
		c.JSON(http.StatusNotFound, gin.H{"error": "config not found"})
		return
	}
	if err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"error": err.Error()})
		return
	}
	if !row.SyncEnabled {
		dev := c.Query("device_id")
		if dev == "" || dev != row.DeviceID {
			c.JSON(http.StatusNotFound, gin.H{"error": "config not found"})
			return
		}
	}
	c.JSON(http.StatusOK, row)
}

type configRequest struct {
	Payload     map[string]any `json:"payload"`
	Version     *int64         `json:"version"`
	SyncEnabled *bool          `json:"sync_enabled"`
	DeviceID    string         `json:"device_id"`
}

// putConfig PUT /api/config/:key：写入配置（乐观锁）+ 记录同步变更
func (s *Server) putConfig(c *gin.Context) {
	key := c.Param("key")
	if !validConfigKey(key) {
		c.JSON(http.StatusBadRequest, gin.H{"error": "invalid config key"})
		return
	}
	var req configRequest
	if err := c.ShouldBindJSON(&req); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"error": err.Error()})
		return
	}
	uid := s.currentUserID(c)
	syncEnabled := true
	if req.SyncEnabled != nil {
		syncEnabled = *req.SyncEnabled
	}
	payload := model.JSONMap{}
	for k, v := range req.Payload {
		payload[k] = v
	}
	now := time.Now()

	var out model.UserConfig
	var change *model.SyncChange
	err := s.db.Transaction(func(tx *gorm.DB) error {
		var existing model.UserConfig
		findErr := tx.First(&existing, "user_id = ? AND key = ?", uid, key).Error
		if findErr != nil && !errors.Is(findErr, gorm.ErrRecordNotFound) {
			return findErr
		}
		if findErr == nil && req.Version != nil && *req.Version != existing.Version {
			out = existing
			return errConfigConflict
		}
		row := model.UserConfig{
			UserID: uid, Key: key, Payload: payload, Version: existing.Version + 1,
			SyncEnabled: syncEnabled, DeviceID: strings.TrimSpace(req.DeviceID), UpdatedAt: now,
		}
		// 显式 upsert：Save(struct) 会跳过 false/空字符串等零值，导致关闭同步或清空设备号失效
		if err := tx.Clauses(clause.OnConflict{
			Columns: []clause.Column{{Name: "user_id"}, {Name: "key"}},
			DoUpdates: clause.AssignmentColumns([]string{
				"payload", "version", "sync_enabled", "device_id", "updated_at",
			}),
		}).Create(&row).Error; err != nil {
			return err
		}
		out = row
		if syncEnabled {
			ch, err := recordChange(tx, uid, "config", key, "upsert", model.JSONMap{
				"key": key, "payload": payload, "version": row.Version, "sync_enabled": syncEnabled,
				"updated_at": now,
			}, row.DeviceID)
			if err != nil {
				return err
			}
			change = ch
		}
		return nil
	})
	if errors.Is(err, errConfigConflict) {
		c.JSON(http.StatusConflict, gin.H{"error": "version conflict", "current": out})
		return
	}
	if err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"error": err.Error()})
		return
	}
	s.notifyChange(uid, change)
	c.JSON(http.StatusOK, out)
}

// deleteConfig DELETE /api/config/:key
func (s *Server) deleteConfig(c *gin.Context) {
	key := c.Param("key")
	if !validConfigKey(key) {
		c.JSON(http.StatusBadRequest, gin.H{"error": "invalid config key"})
		return
	}
	uid := s.currentUserID(c)
	var existing model.UserConfig
	if err := s.db.First(&existing, "user_id = ? AND key = ?", uid, key).Error; err != nil {
		c.JSON(http.StatusNotFound, gin.H{"error": "config not found"})
		return
	}
	var change *model.SyncChange
	err := s.db.Transaction(func(tx *gorm.DB) error {
		if err := tx.Delete(&model.UserConfig{}, "user_id = ? AND key = ?", uid, key).Error; err != nil {
			return err
		}
		if existing.SyncEnabled {
			ch, err := recordChange(tx, uid, "config", key, "delete", model.JSONMap{}, existing.DeviceID)
			if err != nil {
				return err
			}
			change = ch
		}
		return nil
	})
	if err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"error": err.Error()})
		return
	}
	s.notifyChange(uid, change)
	c.JSON(http.StatusOK, gin.H{"deleted": true, "key": key})
}
