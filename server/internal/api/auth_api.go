package api

import (
	"context"
	"errors"
	"net/http"
	"strings"
	"time"

	"github.com/3055909481/VidNest/server/internal/auth"
	"github.com/3055909481/VidNest/server/internal/model"
	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"gorm.io/gorm"
	"gorm.io/gorm/clause"
)

const (
	ctxUserID = "ctx_user_id"
	ctxRole   = "ctx_role"
	ctxClaims = "ctx_claims"
)

const (
	accessRevokedKeyPrefix = "ra:"
	deviceRevokedKeyPrefix = "devrev:"
	loginRateKeyPrefix     = "rl:login:"
	loginRateLimit         = 10
	loginRateWindow        = 15 * time.Minute
)

// authenticate 解析并校验 access token，注入 user_id/role/claims。
// 返回非空字符串表示认证失败原因；auth.required=false 且无 token 时降级 demo 管理员（claims 为 nil）。
func (s *Server) authenticate(c *gin.Context) (*auth.Claims, string) {
	token := bearerToken(c.GetHeader("Authorization"))
	if token == "" {
		if !s.cfg.Auth.Required {
			c.Set(ctxUserID, demoUserID)
			// 未开启认证（开发/测试）视作管理员，避免本地调试被权限拦截
			c.Set(ctxRole, "admin")
			return nil, ""
		}
		return nil, "authorization required"
	}
	claims, err := s.auth.Parse(token, auth.TokenTypeAccess)
	if err != nil {
		if errors.Is(err, auth.ErrExpiredToken) {
			return nil, "token expired"
		}
		return nil, "invalid token"
	}
	if claims.ID != "" && s.isAccessRevoked(c, claims.ID) {
		return nil, "token revoked"
	}
	if claims.DeviceID != "" && s.isDeviceRevoked(c, claims.DeviceID) {
		return nil, "device revoked"
	}
	uid, err := uuid.Parse(claims.UserID)
	if err != nil {
		return nil, "invalid token subject"
	}
	c.Set(ctxUserID, uid)
	c.Set(ctxRole, claims.Role)
	c.Set(ctxClaims, claims)
	return claims, ""
}

// authRequired 认证中间件（仅接受 Authorization 头；媒体元素用 /media/token 的 mt 走 mediaAuth）
func (s *Server) authRequired() gin.HandlerFunc {
	return func(c *gin.Context) {
		if _, msg := s.authenticate(c); msg != "" {
			c.AbortWithStatusJSON(http.StatusUnauthorized, gin.H{"error": msg})
			return
		}
		c.Next()
	}
}

// mediaAuth 媒体端点鉴权：支持 ?mt=短时媒体令牌（绑定 scope+item），或常规 Authorization 头
func (s *Server) mediaAuth(scope string) gin.HandlerFunc {
	return func(c *gin.Context) {
		if mt := c.Query("mt"); mt != "" {
			if err := s.auth.ParseMediaToken(mt, scope, c.Param("id")); err != nil {
				msg := "invalid media token"
				switch {
				case errors.Is(err, auth.ErrExpiredToken):
					msg = "media token expired"
				case errors.Is(err, auth.ErrWrongScope):
					msg = "media token scope mismatch"
				}
				c.AbortWithStatusJSON(http.StatusUnauthorized, gin.H{"error": msg})
				return
			}
			c.Next()
			return
		}
		if _, msg := s.authenticate(c); msg != "" {
			c.AbortWithStatusJSON(http.StatusUnauthorized, gin.H{"error": msg})
			return
		}
		c.Next()
	}
}

func bearerToken(h string) string {
	const prefix = "Bearer "
	if len(h) > len(prefix) && strings.EqualFold(h[:len(prefix)], prefix) {
		return strings.TrimSpace(h[len(prefix):])
	}
	return ""
}

// currentUserID 取当前请求用户；未经过认证中间件时回退 demo 用户
func (s *Server) currentUserID(c *gin.Context) uuid.UUID {
	if v, ok := c.Get(ctxUserID); ok {
		if id, ok := v.(uuid.UUID); ok {
			return id
		}
	}
	return demoUserID
}

// currentRole 取当前请求角色；未设置时视为 member（保守默认）
func (s *Server) currentRole(c *gin.Context) string {
	if v, ok := c.Get(ctxRole); ok {
		if r, ok := v.(string); ok && r != "" {
			return r
		}
	}
	return "member"
}

// requestClaims 返回本次请求的 token claims（demo 模式为 nil）
func (s *Server) requestClaims(c *gin.Context) *auth.Claims {
	if v, ok := c.Get(ctxClaims); ok {
		if cl, ok := v.(*auth.Claims); ok {
			return cl
		}
	}
	return nil
}

// requireAdmin 管理员权限中间件：必须已通过 authRequired 且角色为 admin
func (s *Server) requireAdmin() gin.HandlerFunc {
	return func(c *gin.Context) {
		if s.currentRole(c) != "admin" {
			c.AbortWithStatusJSON(http.StatusForbidden, gin.H{"error": "admin role required"})
			return
		}
		c.Next()
	}
}

// ---------- 吊销/黑名单 ----------

func (s *Server) isAccessRevoked(c *gin.Context, jti string) bool {
	return s.cache.Exists(c.Request.Context(), accessRevokedKeyPrefix+jti)
}

func (s *Server) isDeviceRevoked(c *gin.Context, deviceID string) bool {
	return s.cache.Exists(c.Request.Context(), deviceRevokedKeyPrefix+deviceID)
}

// revokeAccess 将单个 access token 的 jti 写入黑名单（DB 持久化 + 缓存），TTL 到 token 过期
func (s *Server) revokeAccess(jti string, expiresAt time.Time) {
	if jti == "" {
		return
	}
	ttl := time.Until(expiresAt)
	if ttl <= 0 {
		return
	}
	row := model.RevokedAccess{JTI: jti, ExpiresAt: expiresAt}
	_ = s.db.Clauses(clause.OnConflict{DoNothing: true}).Create(&row).Error
	s.cache.Set(context.Background(), accessRevokedKeyPrefix+jti, "1", ttl+time.Minute)
}

// revokeFamily 吊销一个 refresh 会话族的全部 refresh token
func (s *Server) revokeFamily(familyID string) {
	if familyID == "" {
		return
	}
	now := time.Now()
	_ = s.db.Model(&model.RefreshToken{}).
		Where("family_id = ? AND revoked_at IS NULL", familyID).
		Update("revoked_at", now).Error
}

// loadRevocations 启动时把未过期的 access 黑名单重载进缓存（内存缓存重启不丢）
func (s *Server) loadRevocations() {
	var rows []model.RevokedAccess
	if err := s.db.Where("expires_at > ?", time.Now()).Find(&rows).Error; err != nil {
		return
	}
	for _, r := range rows {
		if ttl := time.Until(r.ExpiresAt); ttl > 0 {
			s.cache.Set(context.Background(), accessRevokedKeyPrefix+r.JTI, "1", ttl)
		}
	}
}

// PurgeExpiredTokens 清理过期的黑名单记录与 refresh token（由定时任务调用）
func (s *Server) PurgeExpiredTokens() (int64, int64) {
	now := time.Now()
	ra := s.db.Where("expires_at < ?", now).Delete(&model.RevokedAccess{})
	rt := s.db.Where("expires_at < ?", now).Delete(&model.RefreshToken{})
	return ra.RowsAffected, rt.RowsAffected
}

// ---------- 令牌签发 ----------

type userResponse struct {
	ID       string `json:"id"`
	Username string `json:"username"`
	Role     string `json:"role"`
}

type tokenResponse struct {
	AccessToken  string       `json:"access_token"`
	RefreshToken string       `json:"refresh_token"`
	TokenType    string       `json:"token_type"`
	ExpiresIn    int          `json:"expires_in"` // access token 秒数
	User         userResponse `json:"user"`
}

func toUserResponse(u model.User) userResponse {
	return userResponse{ID: u.ID.String(), Username: u.Username, Role: u.Role}
}

func validateUsername(u string) bool {
	if len(u) < 3 || len(u) > 32 {
		return false
	}
	for _, r := range u {
		if r == ' ' || r == '\t' || r == '\n' || r == '/' || r == '\\' {
			return false
		}
	}
	return true
}

// issueSession 签发 access+refresh 并落库 refresh 会话记录
func (s *Server) issueSession(u model.User, deviceID string) (tokenResponse, error) {
	access, refresh, sessionID, _, refreshJTI, err := s.auth.GenerateSessionTokens(u.ID.String(), u.Role, deviceID, "")
	if err != nil {
		return tokenResponse{}, err
	}
	now := time.Now()
	row := model.RefreshToken{
		JTI: refreshJTI, FamilyID: sessionID, UserID: u.ID, DeviceID: deviceID,
		TokenHash: auth.HashToken(refresh), ExpiresAt: now.Add(s.auth.RefreshTTL), CreatedAt: now,
	}
	if err := s.db.Create(&row).Error; err != nil {
		return tokenResponse{}, err
	}
	return tokenResponse{
		AccessToken: access, RefreshToken: refresh, TokenType: "Bearer",
		ExpiresIn: s.cfg.JWT.AccessTTLMin * 60, User: toUserResponse(u),
	}, nil
}

func (s *Server) register(c *gin.Context) {
	if !s.cfg.Auth.AllowRegister {
		c.JSON(http.StatusForbidden, gin.H{"error": "registration disabled"})
		return
	}
	var req struct {
		Username string `json:"username" binding:"required"`
		Password string `json:"password" binding:"required"`
		DeviceID string `json:"device_id"`
	}
	if err := c.ShouldBindJSON(&req); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"error": err.Error()})
		return
	}
	req.Username = strings.TrimSpace(req.Username)
	if !validateUsername(req.Username) {
		c.JSON(http.StatusBadRequest, gin.H{"error": "username must be 3-32 chars without spaces/slashes"})
		return
	}
	if len(req.Password) < 6 {
		c.JSON(http.StatusBadRequest, gin.H{"error": "password must be at least 6 characters"})
		return
	}

	var existing model.User
	err := s.db.Where("LOWER(username) = LOWER(?)", req.Username).First(&existing).Error
	if err == nil {
		c.JSON(http.StatusConflict, gin.H{"error": "username already taken"})
		return
	}
	if !errors.Is(err, gorm.ErrRecordNotFound) {
		c.JSON(http.StatusInternalServerError, gin.H{"error": err.Error()})
		return
	}

	hash, err := auth.HashPassword(req.Password)
	if err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"error": "hash password failed"})
		return
	}
	// 第一个注册用户默认 admin，其余 member
	var count int64
	s.db.Model(&model.User{}).Count(&count)
	role := "member"
	if count == 0 {
		role = "admin"
	}
	u := model.User{ID: uuid.New(), Username: req.Username, Password: hash, Role: role}
	if err := s.db.Create(&u).Error; err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"error": err.Error()})
		return
	}
	devID := strings.TrimSpace(req.DeviceID)
	if devID != "" {
		// 重新注册/登录即视为该设备的新会话，清除吊销标记
		s.cache.Del(c.Request.Context(), deviceRevokedKeyPrefix+devID)
	}
	resp, err := s.issueSession(u, devID)
	if err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"error": err.Error()})
		return
	}
	c.JSON(http.StatusCreated, resp)
}

func (s *Server) login(c *gin.Context) {
	var req struct {
		Username string `json:"username" binding:"required"`
		Password string `json:"password" binding:"required"`
		DeviceID string `json:"device_id"`
	}
	if err := c.ShouldBindJSON(&req); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"error": err.Error()})
		return
	}
	// 登录失败限流（按 IP，15 分钟最多 10 次）
	rlKey := loginRateKeyPrefix + c.ClientIP()
	if n := s.cache.Incr(c.Request.Context(), rlKey, loginRateWindow); n > loginRateLimit {
		c.JSON(http.StatusTooManyRequests, gin.H{"error": "too many login attempts, try again later"})
		return
	}
	var u model.User
	err := s.db.Where("LOWER(username) = LOWER(?)", strings.TrimSpace(req.Username)).First(&u).Error
	if err != nil {
		// 统一错误信息，避免用户名枚举
		c.JSON(http.StatusUnauthorized, gin.H{"error": "invalid username or password"})
		return
	}
	if !auth.CheckPassword(u.Password, req.Password) {
		c.JSON(http.StatusUnauthorized, gin.H{"error": "invalid username or password"})
		return
	}
	s.cache.Del(c.Request.Context(), rlKey)
	devID := strings.TrimSpace(req.DeviceID)
	if devID != "" {
		// 重新登录即该设备的新会话，清除吊销标记
		s.cache.Del(c.Request.Context(), deviceRevokedKeyPrefix+devID)
	}
	resp, err := s.issueSession(u, devID)
	if err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"error": err.Error()})
		return
	}
	c.JSON(http.StatusOK, resp)
}

// refresh 轮换 refresh token：
//   - 已轮换/已吊销的 refresh 再次使用 → 判定重放，吊销整个会话族
//   - 正常则旧纪录标记 revoked + replaced_by，签发同族新 refresh 与新 access
func (s *Server) refresh(c *gin.Context) {
	var req struct {
		RefreshToken string `json:"refresh_token" binding:"required"`
	}
	if err := c.ShouldBindJSON(&req); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"error": err.Error()})
		return
	}
	claims, err := s.auth.Parse(req.RefreshToken, auth.TokenTypeRefresh)
	if err != nil || claims.ID == "" || claims.SessionID == "" {
		c.JSON(http.StatusUnauthorized, gin.H{"error": "invalid refresh token"})
		return
	}
	var row model.RefreshToken
	if err := s.db.First(&row, "jti = ?", claims.ID).Error; err != nil {
		c.JSON(http.StatusUnauthorized, gin.H{"error": "invalid refresh token"})
		return
	}
	if row.TokenHash != auth.HashToken(req.RefreshToken) || row.UserID.String() != claims.UserID {
		c.JSON(http.StatusUnauthorized, gin.H{"error": "invalid refresh token"})
		return
	}
	if row.RevokedAt != nil {
		// 已轮换/已吊销的 refresh 被重放：吊销整个会话族（强制重新登录）
		s.revokeFamily(row.FamilyID)
		c.JSON(http.StatusUnauthorized, gin.H{"error": "refresh token reused"})
		return
	}
	if time.Now().After(row.ExpiresAt) {
		c.JSON(http.StatusUnauthorized, gin.H{"error": "refresh token expired"})
		return
	}
	if row.DeviceID != "" && s.cache.Exists(c.Request.Context(), deviceRevokedKeyPrefix+row.DeviceID) {
		c.JSON(http.StatusUnauthorized, gin.H{"error": "device revoked"})
		return
	}
	var u model.User
	if err := s.db.First(&u, "id = ?", row.UserID).Error; err != nil {
		c.JSON(http.StatusUnauthorized, gin.H{"error": "user not found"})
		return
	}

	access, refresh, _, _, newJTI, err := s.auth.GenerateSessionTokens(u.ID.String(), u.Role, row.DeviceID, row.FamilyID)
	if err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"error": err.Error()})
		return
	}
	now := time.Now()
	newRow := model.RefreshToken{
		JTI: newJTI, FamilyID: row.FamilyID, UserID: u.ID, DeviceID: row.DeviceID,
		TokenHash: auth.HashToken(refresh), ExpiresAt: now.Add(s.auth.RefreshTTL), CreatedAt: now,
	}
	reused := false
	if err := s.db.Transaction(func(tx *gorm.DB) error {
		res := tx.Model(&model.RefreshToken{}).
			Where("jti = ? AND revoked_at IS NULL", row.JTI).
			Updates(map[string]any{"revoked_at": now, "replaced_by": newJTI})
		if res.Error != nil {
			return res.Error
		}
		if res.RowsAffected == 0 {
			reused = true
			return errors.New("refresh reuse")
		}
		return tx.Create(&newRow).Error
	}); err != nil {
		if reused {
			s.revokeFamily(row.FamilyID)
			c.JSON(http.StatusUnauthorized, gin.H{"error": "refresh token reused"})
			return
		}
		c.JSON(http.StatusInternalServerError, gin.H{"error": err.Error()})
		return
	}
	c.JSON(http.StatusOK, tokenResponse{
		AccessToken: access, RefreshToken: refresh, TokenType: "Bearer",
		ExpiresIn: s.cfg.JWT.AccessTTLMin * 60, User: toUserResponse(u),
	})
}

// logout 吊销当前会话族（或 ?all=true 吊销该用户全部会话）并拉黑当前 access token
func (s *Server) logout(c *gin.Context) {
	uid := s.currentUserID(c)
	all := c.Query("all") == "true" || c.Query("all") == "1"
	var req struct {
		RefreshToken string `json:"refresh_token"`
	}
	_ = c.ShouldBindJSON(&req) // body 可为空

	if all {
		now := time.Now()
		_ = s.db.Model(&model.RefreshToken{}).
			Where("user_id = ? AND revoked_at IS NULL", uid).
			Update("revoked_at", now).Error
	}
	if cl := s.requestClaims(c); cl != nil {
		if cl.SessionID != "" {
			s.revokeFamily(cl.SessionID)
		}
		if cl.ID != "" && cl.ExpiresAt != nil {
			s.revokeAccess(cl.ID, cl.ExpiresAt.Time)
		}
	}
	// 兼容：body 携带 refresh token 时也吊销其会话族（仅限本人）
	if req.RefreshToken != "" {
		if rc, err := s.auth.Parse(req.RefreshToken, auth.TokenTypeRefresh); err == nil &&
			rc.UserID == uid.String() && rc.SessionID != "" {
			s.revokeFamily(rc.SessionID)
		}
	}
	c.JSON(http.StatusOK, gin.H{"ok": true})
}

func (s *Server) me(c *gin.Context) {
	uid := s.currentUserID(c)
	var u model.User
	if err := s.db.First(&u, "id = ?", uid).Error; err != nil {
		c.JSON(http.StatusNotFound, gin.H{"error": "user not found"})
		return
	}
	c.JSON(http.StatusOK, toUserResponse(u))
}

// issueMediaToken POST /api/media/token：为媒体元素/播放器换取短时、按资源绑定的媒体令牌
func (s *Server) issueMediaToken(c *gin.Context) {
	var req struct {
		ItemID string `json:"item_id" binding:"required"`
		Scope  string `json:"scope" binding:"required"`
	}
	if err := c.ShouldBindJSON(&req); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"error": err.Error()})
		return
	}
	var item model.Item
	if err := s.db.First(&item, "id = ?", req.ItemID).Error; err != nil {
		c.JSON(http.StatusNotFound, gin.H{"error": "item not found"})
		return
	}
	var ttl time.Duration
	switch req.Scope {
	case auth.ScopeDirect:
		ttl = 15 * time.Minute
	case auth.ScopeScreenshot:
		ttl = 10 * time.Minute
	case auth.ScopeSubtitle:
		ttl = 30 * time.Minute
	case auth.ScopeHLS:
		ttl = 2 * time.Hour
	case auth.ScopeTrickplay:
		ttl = 2 * time.Hour
	case auth.ScopeDownload:
		ttl = 2 * time.Hour
	default:
		c.JSON(http.StatusBadRequest, gin.H{"error": "unsupported media scope"})
		return
	}
	token, err := s.auth.SignMediaToken(req.Scope, req.ItemID, ttl)
	if err != nil {
		c.JSON(http.StatusInternalServerError, gin.H{"error": err.Error()})
		return
	}
	c.JSON(http.StatusOK, gin.H{"token": token, "expires_in": int(ttl.Seconds())})
}
