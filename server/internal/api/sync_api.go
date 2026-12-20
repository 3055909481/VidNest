package api

import (
	"errors"
	"net/http"
	"strconv"
	"strings"
	"time"

	"github.com/3055909481/VidNest/server/internal/model"
	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"gorm.io/gorm"
)

// statePayload 把播放状态转成同步事件 payload
func statePayload(st model.UserMediaState) model.JSONMap {
	r := toStateResponse(st)
	return model.JSONMap{
		"item_id": r.ItemID, "position_ms": r.PositionMs, "duration_ms": r.DurationMs,
		"played": r.Played, "favorite": r.Favorite, "version": r.Version,
		"progress": r.Progress, "updated_at": r.UpdatedAt, "device_id": st.DeviceID,
	}
}

// recordChange 在事务内写入变更日志
func recordChange(tx *gorm.DB, uid uuid.UUID, entity, entityID, op string, payload model.JSONMap, deviceID string) (*model.SyncChange, error) {
	ch := model.SyncChange{
		UserID: uid, Entity: entity, EntityID: entityID, Op: op,
		Payload: payload, DeviceID: deviceID, CreatedAt: time.Now(),
	}
	if err := tx.Create(&ch).Error; err != nil {
		return nil, err
	}
	return &ch, nil
}

// notifyChange 事务提交后广播给该用户其他设备
func (s *Server) notifyChange(uid uuid.UUID, ch *model.SyncChange) {
	if ch == nil {
		return
	}
	s.wsHub.broadcast(uid, gin.H{
		"type": "change", "seq": ch.Seq,
		"entity": ch.Entity, "entity_id": ch.EntityID, "op": ch.Op,
	})
}

// syncPull GET /api/sync/pull?since=<seq>&limit=200
func (s *Server) syncPull(c *gin.Context) {
	uid := s.currentUserID(c)
	since, _ := strconv.ParseInt(c.DefaultQuery("since", "0"), 10, 64)
	if since < 0 {
		since = 0
	}
	limit, _ := strconv.Atoi(c.DefaultQuery("limit", "200"))
	if limit < 1 || limit > 1000 {
		limit = 200
	}
	changes := make([]model.SyncChange, 0)
	if err := s.db.Where("user_id = ? AND seq > ?", uid, since).
		Order("seq asc").Limit(limit).Find(&changes).Error; err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"error": err.Error()})
		return
	}
	cursor := since
	if len(changes) > 0 {
		cursor = changes[len(changes)-1].Seq
	}
	c.JSON(http.StatusOK, gin.H{
		"changes": changes, "cursor": cursor, "has_more": len(changes) == limit,
	})
}

type pushOp struct {
	OpID     string         `json:"op_id" binding:"required"`
	Entity   string         `json:"entity" binding:"required"`
	EntityID string         `json:"entity_id" binding:"required"`
	Op       string         `json:"op"`
	Payload  map[string]any `json:"payload"`
	ClientTS int64          `json:"client_ts"`
}

type pushConflict struct {
	OpID    string        `json:"op_id"`
	Current stateResponse `json:"current"`
}

type pushError struct {
	OpID  string `json:"op_id"`
	Error string `json:"error"`
}

// syncOpKey 幂等键按用户隔离：sync_ops 以 op_id 为主键，若直接用客户端生成的 op_id，
// 另一用户恰好使用相同 op_id（计数器/时间戳）时其操作会被误判为“已处理”而静默丢弃。
func syncOpKey(uid uuid.UUID, opID string) string {
	return uid.String() + ":" + opID
}

// syncPush POST /api/sync/push
// 每个 op 带 op_id 幂等；user_media_state 走乐观锁，冲突返回当前状态
func (s *Server) syncPush(c *gin.Context) {
	uid := s.currentUserID(c)
	var req struct {
		DeviceID string   `json:"device_id"`
		Ops      []pushOp `json:"ops"`
	}
	if err := c.ShouldBindJSON(&req); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"error": err.Error()})
		return
	}
	if len(req.Ops) > 500 {
		c.JSON(http.StatusBadRequest, gin.H{"error": "too many ops (max 500)"})
		return
	}

	applied := make([]string, 0, len(req.Ops))
	conflicts := make([]pushConflict, 0)
	errs := make([]pushError, 0)
	var lastSeq int64

	for _, op := range req.Ops {
		if op.Op == "" {
			op.Op = "upsert"
		}
		if len(op.OpID) == 0 || len(op.OpID) > 128 {
			errs = append(errs, pushError{OpID: op.OpID, Error: "invalid op_id length"})
			continue
		}
		// 幂等：当前用户已处理过的 op 直接视为成功
		var existing model.SyncOp
		if err := s.db.First(&existing, "op_id = ? AND user_id = ?", syncOpKey(uid, op.OpID), uid).Error; err == nil {
			applied = append(applied, op.OpID)
			continue
		}

		var ch *model.SyncChange
		var conflict *model.UserMediaState
		var opErr error

		switch op.Entity {
		case "user_media_state":
			ch, conflict, opErr = s.applyStateSyncOp(uid, op, req.DeviceID)
		default:
			opErr = errors.New("unsupported entity: " + op.Entity)
		}

		if conflict != nil {
			conflicts = append(conflicts, pushConflict{OpID: op.OpID, Current: toStateResponse(*conflict)})
			continue
		}
		if opErr != nil {
			errs = append(errs, pushError{OpID: op.OpID, Error: opErr.Error()})
			continue
		}
		applied = append(applied, op.OpID)
		if ch != nil {
			lastSeq = ch.Seq
			s.notifyChange(uid, ch)
		}
	}

	c.JSON(http.StatusOK, gin.H{
		"applied": applied, "conflicts": conflicts, "errors": errs, "last_seq": lastSeq,
	})
}

// applyStateSyncOp 应用一条播放状态同步操作（事务内完成幂等标记 + 状态更新 + 变更记录）
func (s *Server) applyStateSyncOp(uid uuid.UUID, op pushOp, deviceID string) (*model.SyncChange, *model.UserMediaState, error) {
	itemID, err := uuid.Parse(op.EntityID)
	if err != nil {
		return nil, nil, errors.New("invalid entity_id")
	}
	var item model.Item
	if err := s.db.First(&item, "id = ?", itemID).Error; err != nil {
		return nil, nil, errors.New("item not found")
	}
	payload := model.JSONMap(op.Payload)

	var ch *model.SyncChange
	var conflict *model.UserMediaState

	err = s.db.Transaction(func(tx *gorm.DB) error {
		// 幂等占位（按用户隔离；重复时直接跳过）
		key := syncOpKey(uid, op.OpID)
		var seen model.SyncOp
		if findErr := tx.First(&seen, "op_id = ? AND user_id = ?", key, uid).Error; findErr == nil {
			return nil
		}
		rec := model.SyncOp{OpID: key, UserID: uid, CreatedAt: time.Now()}
		if err := tx.Create(&rec).Error; err != nil {
			return err
		}

		var st model.UserMediaState
		findErr := tx.First(&st, "user_id = ? AND item_id = ?", uid, itemID).Error
		if findErr != nil && !errors.Is(findErr, gorm.ErrRecordNotFound) {
			return findErr
		}
		if errors.Is(findErr, gorm.ErrRecordNotFound) {
			st = model.UserMediaState{UserID: uid, ItemID: itemID}
		}

		// 客户端携带 version 时校验乐观锁
		if op.Op == "upsert" {
			if v, ok := asInt64(payload["version"]); ok && findErr == nil && v != st.Version {
				cp := st
				conflict = &cp
				return errVersionConflict
			}
			if v, ok := asInt64(payload["position_ms"]); ok {
				if v < 0 {
					v = 0
				}
				st.PositionMs = v
			}
			if v, ok := asInt64(payload["duration_ms"]); ok {
				if v < 0 {
					v = 0
				}
				st.DurationMs = v
			}
			if v, ok := payload["played"].(bool); ok {
				st.Played = v
			}
			if v, ok := payload["favorite"].(bool); ok {
				st.Favorite = v
			}
			if st.DurationMs > 0 && st.PositionMs >= int64(float64(st.DurationMs)*0.95) {
				st.Played = true
			}
			if deviceID != "" {
				st.DeviceID = deviceID
			}
		}
		if op.Op == "delete" {
			// 删除 = 重置进度与收藏
			st.PositionMs, st.DurationMs, st.Played, st.Favorite = 0, 0, false, false
		}

		st.Version++
		st.UpdatedAt = time.Now()
		if err := tx.Save(&st).Error; err != nil {
			return err
		}
		c, err := recordChange(tx, uid, "user_media_state", itemID.String(), op.Op, statePayload(st), deviceID)
		if err != nil {
			return err
		}
		ch = c
		return nil
	})
	if err != nil {
		if errors.Is(err, errVersionConflict) {
			return nil, conflict, nil
		}
		return nil, nil, err
	}
	return ch, nil, nil
}

func asInt64(v any) (int64, bool) {
	switch n := v.(type) {
	case float64:
		return int64(n), true
	case int64:
		return n, true
	case int:
		return int64(n), true
	}
	return 0, false
}

// registerDevice POST /api/sync/devices 注册/更新设备
func (s *Server) registerDevice(c *gin.Context) {
	uid := s.currentUserID(c)
	var req struct {
		ID       string `json:"id" binding:"required"`
		Name     string `json:"name"`
		Platform string `json:"platform"`
	}
	if err := c.ShouldBindJSON(&req); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"error": err.Error()})
		return
	}
	if len(req.ID) > 128 {
		c.JSON(http.StatusBadRequest, gin.H{"error": "device id too long"})
		return
	}
	var dev model.Device
	err := s.db.First(&dev, "id = ?", req.ID).Error
	now := time.Now()
	if err == nil {
		if dev.UserID != uid {
			c.JSON(http.StatusConflict, gin.H{"error": "device belongs to another user"})
			return
		}
		dev.Name, dev.Platform, dev.LastSeenAt = req.Name, req.Platform, now
		if err := s.db.Save(&dev).Error; err != nil {
			c.JSON(http.StatusInternalServerError, gin.H{"error": err.Error()})
			return
		}
	} else if errors.Is(err, gorm.ErrRecordNotFound) {
		dev = model.Device{ID: req.ID, UserID: uid, Name: req.Name, Platform: req.Platform, LastSeenAt: now, CreatedAt: now}
		if err := s.db.Create(&dev).Error; err != nil {
			c.JSON(http.StatusInternalServerError, gin.H{"error": err.Error()})
			return
		}
	} else {
		c.JSON(http.StatusInternalServerError, gin.H{"error": err.Error()})
		return
	}
	// 重新注册即恢复该设备（清除之前的吊销标记）
	s.cache.Del(c.Request.Context(), deviceRevokedKeyPrefix+req.ID)
	c.JSON(http.StatusOK, dev)
}

// deleteDevice DELETE /api/sync/devices/:id 吊销设备：吊销其 refresh 家族、拉黑设备并断开 WS
func (s *Server) deleteDevice(c *gin.Context) {
	uid := s.currentUserID(c)
	id := strings.TrimSpace(c.Param("id"))
	if id == "" {
		c.JSON(http.StatusBadRequest, gin.H{"error": "device id required"})
		return
	}
	var dev model.Device
	if err := s.db.First(&dev, "id = ?", id).Error; err != nil {
		c.JSON(http.StatusNotFound, gin.H{"error": "device not found"})
		return
	}
	if dev.UserID != uid {
		// 不暴露他人设备是否存在
		c.JSON(http.StatusNotFound, gin.H{"error": "device not found"})
		return
	}
	if err := s.db.Delete(&model.Device{}, "id = ?", id).Error; err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"error": err.Error()})
		return
	}
	now := time.Now()
	_ = s.db.Model(&model.RefreshToken{}).
		Where("user_id = ? AND device_id = ? AND revoked_at IS NULL", uid, id).
		Update("revoked_at", now).Error
	s.cache.Set(c.Request.Context(), deviceRevokedKeyPrefix+id, "1", s.auth.RefreshTTL)
	s.wsHub.closeUser(uid)
	c.JSON(http.StatusOK, gin.H{"deleted": true})
}

// listDevices GET /api/sync/devices
func (s *Server) listDevices(c *gin.Context) {
	uid := s.currentUserID(c)
	devices := make([]model.Device, 0)
	if err := s.db.Where("user_id = ?", uid).Order("last_seen_at desc").Find(&devices).Error; err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"error": err.Error()})
		return
	}
	c.JSON(http.StatusOK, gin.H{"items": devices, "total": len(devices)})
}
