package api

import (
	"crypto/rand"
	"crypto/sha256"
	"encoding/base64"
	"encoding/hex"
	"math/big"
	"net/http"
	"net/url"
	"strings"
	"time"

	"github.com/3055909481/VidNest/server/internal/model"
	"github.com/gin-gonic/gin"
	"gorm.io/gorm"
)

// 电视/大屏扫码配对（设备码流程，参照 RFC 8628）：
//  1. TV 调用 POST /api/auth/device/code，拿到 device_code（秘密轮询凭据）与 user_code（8 位短码）；
//     屏幕展示 verification_uri_complete 二维码与短码。
//  2. 手机扫码打开 /pair?code=XXXX-XXXX，登录后确认授权；或直接输入短码。
//  3. TV 轮询 GET /api/auth/device/token?device_code=... 拿到 access/refresh token。
const (
	deviceCodeTTL           = 5 * time.Minute
	deviceCodePollInterval  = 2 // 秒，告知客户端轮询间隔
	deviceCodeAlphabet      = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789"
	deviceCodeUserLen       = 8
	deviceCodeCreateLimit   = 30
	deviceCodeCreateWindow  = time.Hour
	deviceCodeApproveLimit  = 20
	deviceCodeApproveWindow = 15 * time.Minute
	deviceCodeRatePrefix    = "rl:devcode:"
	deviceCodeApprovePrefix = "rl:devapprove:"
)

func hashDeviceCode(code string) string {
	sum := sha256.Sum256([]byte(code))
	return hex.EncodeToString(sum[:])
}

func randomDeviceCode() (string, error) {
	buf := make([]byte, 32)
	if _, err := rand.Read(buf); err != nil {
		return "", err
	}
	return base64.RawURLEncoding.EncodeToString(buf), nil
}

func randomUserCode() (string, error) {
	max := big.NewInt(int64(len(deviceCodeAlphabet)))
	out := make([]byte, deviceCodeUserLen)
	for i := range out {
		n, err := rand.Int(rand.Reader, max)
		if err != nil {
			return "", err
		}
		out[i] = deviceCodeAlphabet[n.Int64()]
	}
	return string(out[:4]) + "-" + string(out[4:]), nil
}

// normalizeUserCode 允许手机/遥控器输入时带空格、小写或省略连字符
func normalizeUserCode(raw string) string {
	var b strings.Builder
	for _, r := range strings.ToUpper(strings.TrimSpace(raw)) {
		if (r >= 'A' && r <= 'Z') || (r >= '0' && r <= '9') {
			b.WriteRune(r)
		}
	}
	chars := b.String()
	if len(chars) != deviceCodeUserLen {
		return strings.ToUpper(strings.TrimSpace(raw))
	}
	return chars[:4] + "-" + chars[4:]
}

func validUserCodeFormat(code string) bool {
	if len(code) != 9 || code[4] != '-' {
		return false
	}
	for i, r := range code {
		if i == 4 {
			continue
		}
		if !strings.ContainsRune(deviceCodeAlphabet, r) {
			return false
		}
	}
	return true
}

// publicBaseURL 根据请求推导服务端对外地址（支持反代 X-Forwarded-Proto / Host）
func publicBaseURL(c *gin.Context) string {
	scheme := "http"
	if c.Request.TLS != nil {
		scheme = "https"
	}
	if p := strings.ToLower(strings.TrimSpace(c.GetHeader("X-Forwarded-Proto"))); p == "http" || p == "https" {
		scheme = p
	}
	host := strings.TrimSpace(c.Request.Host)
	if host == "" {
		host = "127.0.0.1"
	}
	return scheme + "://" + host
}

// createDeviceCode POST /api/auth/device/code（公开）
func (s *Server) createDeviceCode(c *gin.Context) {
	var req struct {
		DeviceID   string `json:"device_id"`
		DeviceName string `json:"device_name"`
		Platform   string `json:"platform"`
	}
	if err := c.ShouldBindJSON(&req); err != nil {
		// 允许空 body（电视端只带默认参数）
		req = struct {
			DeviceID   string `json:"device_id"`
			DeviceName string `json:"device_name"`
			Platform   string `json:"platform"`
		}{}
	}
	req.DeviceID = strings.TrimSpace(req.DeviceID)
	req.DeviceName = strings.TrimSpace(req.DeviceName)
	req.Platform = strings.TrimSpace(req.Platform)
	if len(req.DeviceID) > 96 || len(req.DeviceName) > 64 || len(req.Platform) > 32 {
		c.JSON(http.StatusBadRequest, gin.H{"error": "invalid device info"})
		return
	}
	if req.DeviceName == "" {
		req.DeviceName = "VidNest 设备"
	}
	if req.Platform == "" {
		req.Platform = "unknown"
	}
	ctx := c.Request.Context()
	if n := s.cache.Incr(ctx, deviceCodeRatePrefix+c.ClientIP(), deviceCodeCreateWindow); n > deviceCodeCreateLimit {
		c.JSON(http.StatusTooManyRequests, gin.H{"error": "too_many_requests"})
		return
	}

	now := time.Now()
	// 顺手清理过期记录，避免表无限增长
	s.db.Where("expires_at < ?", now).Delete(&model.DeviceCode{})

	deviceCode, err := randomDeviceCode()
	if err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"error": "generate code failed"})
		return
	}
	var userCode string
	for attempt := 0; attempt < 5; attempt++ {
		userCode, err = randomUserCode()
		if err != nil {
			c.JSON(http.StatusInternalServerError, gin.H{"error": "generate code failed"})
			return
		}
		var count int64
		if err := s.db.Model(&model.DeviceCode{}).Where("user_code = ?", userCode).Count(&count).Error; err != nil {
			c.JSON(http.StatusInternalServerError, gin.H{"error": "store code failed"})
			return
		}
		if count == 0 {
			break
		}
		userCode = ""
	}
	if userCode == "" {
		c.JSON(http.StatusInternalServerError, gin.H{"error": "generate user code failed"})
		return
	}
	row := model.DeviceCode{
		DeviceCodeHash: hashDeviceCode(deviceCode),
		UserCode:       userCode,
		DeviceID:       req.DeviceID,
		DeviceName:     req.DeviceName,
		Platform:       req.Platform,
		IP:             c.ClientIP(),
		Status:         "pending",
		ExpiresAt:      now.Add(deviceCodeTTL),
		CreatedAt:      now,
	}
	if err := s.db.Create(&row).Error; err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"error": "store code failed"})
		return
	}
	base := publicBaseURL(c)
	verify := base + "/pair"
	c.JSON(http.StatusOK, gin.H{
		"device_code":               deviceCode,
		"user_code":                 userCode,
		"verification_uri":          verify,
		"verification_uri_complete": verify + "?code=" + url.QueryEscape(userCode),
		"expires_in":                int(deviceCodeTTL.Seconds()),
		"interval":                  deviceCodePollInterval,
	})
}

// pollDeviceToken GET /api/auth/device/token?device_code=...（公开，TV 轮询）
func (s *Server) pollDeviceToken(c *gin.Context) {
	deviceCode := strings.TrimSpace(c.Query("device_code"))
	if deviceCode == "" {
		c.JSON(http.StatusBadRequest, gin.H{"error": "invalid_request"})
		return
	}
	now := time.Now()
	var row model.DeviceCode
	if err := s.db.First(&row, "device_code_hash = ?", hashDeviceCode(deviceCode)).Error; err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"error": "invalid_grant"})
		return
	}
	if now.After(row.ExpiresAt) {
		s.db.Delete(&row)
		c.JSON(http.StatusBadRequest, gin.H{"error": "expired_token"})
		return
	}
	switch row.Status {
	case "pending":
		c.JSON(http.StatusBadRequest, gin.H{"error": "authorization_pending"})
		return
	case "denied":
		s.db.Delete(&row)
		c.JSON(http.StatusBadRequest, gin.H{"error": "access_denied"})
		return
	case "approved":
		// 一次性消费：并发轮询只允许一个请求成功换到 token
		res := s.db.Where("device_code_hash = ? AND status = ?", row.DeviceCodeHash, "approved").Delete(&model.DeviceCode{})
		if res.Error != nil || res.RowsAffected == 0 {
			c.JSON(http.StatusBadRequest, gin.H{"error": "invalid_grant"})
			return
		}
		if row.UserID == nil {
			c.JSON(http.StatusBadRequest, gin.H{"error": "invalid_grant"})
			return
		}
		var u model.User
		if err := s.db.First(&u, "id = ?", *row.UserID).Error; err != nil {
			c.JSON(http.StatusBadRequest, gin.H{"error": "invalid_grant"})
			return
		}
		if row.DeviceID != "" {
			s.cache.Del(c.Request.Context(), deviceRevokedKeyPrefix+row.DeviceID)
		}
		resp, err := s.issueSession(u, row.DeviceID)
		if err != nil {
			c.JSON(http.StatusInternalServerError, gin.H{"error": err.Error()})
			return
		}
		c.JSON(http.StatusOK, resp)
		return
	default:
		c.JSON(http.StatusBadRequest, gin.H{"error": "invalid_grant"})
	}
}

func (s *Server) findPendingDeviceCode(userCode string) (*model.DeviceCode, bool) {
	normalized := normalizeUserCode(userCode)
	if !validUserCodeFormat(normalized) {
		return nil, false
	}
	var row model.DeviceCode
	err := s.db.Where("user_code = ? AND status = ? AND expires_at > ?", normalized, "pending", time.Now()).First(&row).Error
	if err != nil {
		return nil, false
	}
	return &row, true
}

// inspectDeviceCode GET /api/auth/device/inspect?user_code=...（需登录：确认页展示待配对设备）
func (s *Server) inspectDeviceCode(c *gin.Context) {
	row, ok := s.findPendingDeviceCode(c.Query("user_code"))
	if !ok {
		c.JSON(http.StatusNotFound, gin.H{"error": "invalid or expired code"})
		return
	}
	remaining := int(time.Until(row.ExpiresAt).Seconds())
	if remaining < 0 {
		remaining = 0
	}
	c.JSON(http.StatusOK, gin.H{
		"user_code":   row.UserCode,
		"device_name": row.DeviceName,
		"platform":    row.Platform,
		"status":      "pending",
		"expires_in":  remaining,
		"created_at":  row.CreatedAt,
	})
}

// approveDeviceCode POST /api/auth/device/approve（需登录：手机确认/拒绝配对）
func (s *Server) approveDeviceCode(c *gin.Context) {
	uid := s.currentUserID(c)
	var req struct {
		UserCode string `json:"user_code"`
		Deny     bool   `json:"deny"`
	}
	if err := c.ShouldBindJSON(&req); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"error": "invalid request"})
		return
	}
	normalized := normalizeUserCode(req.UserCode)
	if !validUserCodeFormat(normalized) {
		c.JSON(http.StatusBadRequest, gin.H{"error": "invalid user_code"})
		return
	}
	ctx := c.Request.Context()
	if n := s.cache.Incr(ctx, deviceCodeApprovePrefix+uid.String(), deviceCodeApproveWindow); n > deviceCodeApproveLimit {
		c.JSON(http.StatusTooManyRequests, gin.H{"error": "too_many_requests"})
		return
	}
	var u model.User
	if err := s.db.First(&u, "id = ?", uid).Error; err != nil {
		c.JSON(http.StatusUnauthorized, gin.H{"error": "user not found"})
		return
	}
	row, ok := s.findPendingDeviceCode(normalized)
	if !ok {
		c.JSON(http.StatusNotFound, gin.H{"error": "invalid or expired code"})
		return
	}
	now := time.Now()
	updates := map[string]any{"approved_at": now, "attempts": gorm.Expr("attempts + 1")}
	if req.Deny {
		updates["status"] = "denied"
	} else {
		updates["status"] = "approved"
		updates["user_id"] = uid
	}
	res := s.db.Model(&model.DeviceCode{}).
		Where("device_code_hash = ? AND status = ? AND expires_at > ?", row.DeviceCodeHash, "pending", now).
		Updates(updates)
	if res.Error != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"error": res.Error.Error()})
		return
	}
	if res.RowsAffected == 0 {
		c.JSON(http.StatusNotFound, gin.H{"error": "invalid or expired code"})
		return
	}
	if req.Deny {
		c.JSON(http.StatusOK, gin.H{"approved": false})
		return
	}
	c.JSON(http.StatusOK, gin.H{
		"approved":    true,
		"device_name": row.DeviceName,
		"platform":    row.Platform,
		"username":    u.Username,
	})
}
