package auth

import (
	"crypto/hmac"
	"crypto/sha256"
	"encoding/base64"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"strings"
	"time"

	"github.com/golang-jwt/jwt/v5"
	"github.com/google/uuid"
	"golang.org/x/crypto/bcrypt"
)

const (
	TokenTypeAccess  = "access"
	TokenTypeRefresh = "refresh"
)

// MediaToken 短时媒体令牌 scope 常量
const (
	ScopeDirect     = "direct"
	ScopeHLS        = "hls"
	ScopeSubtitle   = "subtitle"
	ScopeScreenshot = "screenshot"
	ScopeTrickplay  = "trickplay"
	ScopeDownload   = "download"
)

// Claims 自定义 JWT 载荷
type Claims struct {
	UserID    string `json:"uid"`
	Role      string `json:"role,omitempty"`
	Type      string `json:"typ"` // access | refresh
	SessionID string `json:"sid,omitempty"`
	DeviceID  string `json:"did,omitempty"`
	jwt.RegisteredClaims
}

// 错误定义，便于 API 层映射 HTTP 状态码
var (
	ErrInvalidToken = errors.New("invalid token")
	ErrWrongType    = errors.New("wrong token type")
	ErrExpiredToken = errors.New("token expired")
	ErrWrongScope   = errors.New("wrong media token scope")
)

// Manager 负责签发与校验 JWT
type Manager struct {
	Secret     []byte
	AccessTTL  time.Duration
	RefreshTTL time.Duration
	// Now 可注入时钟（测试用）
	Now func() time.Time
}

func NewManager(secret string, accessTTLMin, refreshTTLDays int) *Manager {
	if accessTTLMin <= 0 {
		accessTTLMin = 15
	}
	if refreshTTLDays <= 0 {
		refreshTTLDays = 30
	}
	return &Manager{
		Secret:     []byte(secret),
		AccessTTL:  time.Duration(accessTTLMin) * time.Minute,
		RefreshTTL: time.Duration(refreshTTLDays) * 24 * time.Hour,
		Now:        time.Now,
	}
}

func (m *Manager) now() time.Time {
	if m.Now != nil {
		return m.Now()
	}
	return time.Now()
}

func (m *Manager) sign(userID, role, typ, sessionID, deviceID, jti string, ttl time.Duration) (string, error) {
	now := m.now()
	claims := Claims{
		UserID:    userID,
		Role:      role,
		Type:      typ,
		SessionID: sessionID,
		DeviceID:  deviceID,
		RegisteredClaims: jwt.RegisteredClaims{
			Subject:   userID,
			IssuedAt:  jwt.NewNumericDate(now),
			ExpiresAt: jwt.NewNumericDate(now.Add(ttl)),
			Issuer:    "vidnest",
			ID:        jti,
		},
	}
	tok := jwt.NewWithClaims(jwt.SigningMethodHS256, claims)
	return tok.SignedString(m.Secret)
}

// GenerateSessionTokens 签发 access + refresh；sessionID 为空时新建会话族。
// 返回会话族 ID 与两个 token 各自的 jti，refresh 的 jti 用于服务端 refresh_tokens 记录。
func (m *Manager) GenerateSessionTokens(userID, role, deviceID, sessionID string) (access, refresh, sessionIDOut, accessJTI, refreshJTI string, err error) {
	if sessionID == "" {
		sessionID = uuid.NewString()
	}
	sessionIDOut = sessionID
	accessJTI = uuid.NewString()
	refreshJTI = uuid.NewString()
	access, err = m.sign(userID, role, TokenTypeAccess, sessionID, deviceID, accessJTI, m.AccessTTL)
	if err != nil {
		return "", "", "", "", "", err
	}
	refresh, err = m.sign(userID, role, TokenTypeRefresh, sessionID, deviceID, refreshJTI, m.RefreshTTL)
	if err != nil {
		return "", "", "", "", "", err
	}
	return access, refresh, sessionIDOut, accessJTI, refreshJTI, nil
}

// GenerateTokens 兼容旧调用：签发一对 token（随机会话族）
func (m *Manager) GenerateTokens(userID, role string) (access, refresh string, err error) {
	access, refresh, _, _, _, err = m.GenerateSessionTokens(userID, role, "", "")
	return access, refresh, err
}

// Parse 解析并校验 token；expectedType 为空时不校验类型
func (m *Manager) Parse(tokenStr, expectedType string) (*Claims, error) {
	if tokenStr == "" {
		return nil, ErrInvalidToken
	}
	var claims Claims
	tok, err := jwt.ParseWithClaims(tokenStr, &claims, func(t *jwt.Token) (any, error) {
		if _, ok := t.Method.(*jwt.SigningMethodHMAC); !ok {
			return nil, ErrInvalidToken
		}
		return m.Secret, nil
	}, jwt.WithTimeFunc(m.now), jwt.WithIssuer("vidnest"))
	if err != nil {
		if errors.Is(err, jwt.ErrTokenExpired) {
			return nil, ErrExpiredToken
		}
		return nil, ErrInvalidToken
	}
	if !tok.Valid {
		return nil, ErrInvalidToken
	}
	if expectedType != "" && claims.Type != expectedType {
		return nil, ErrWrongType
	}
	if claims.UserID == "" {
		return nil, ErrInvalidToken
	}
	return &claims, nil
}

// ---------- 短时媒体令牌 ----------
// 格式：base64url(payload).base64url(HMAC-SHA256(secret, "mt."+payload))，无状态、可校验、绑定 scope+item+exp。

type mediaPayload struct {
	Scope  string `json:"s"`
	ItemID string `json:"i"`
	Exp    int64  `json:"e"`
	Nonce  string `json:"n"`
}

func (m *Manager) mediaMAC(payload string) string {
	mac := hmac.New(sha256.New, m.Secret)
	mac.Write([]byte("mt." + payload))
	return base64.RawURLEncoding.EncodeToString(mac.Sum(nil))
}

// SignMediaToken 签发指定 scope 与 item 的短时媒体令牌
func (m *Manager) SignMediaToken(scope, itemID string, ttl time.Duration) (string, error) {
	if ttl <= 0 {
		ttl = 15 * time.Minute
	}
	p, err := json.Marshal(mediaPayload{
		Scope: scope, ItemID: itemID, Exp: m.now().Add(ttl).Unix(), Nonce: uuid.NewString()[:8],
	})
	if err != nil {
		return "", err
	}
	payload := base64.RawURLEncoding.EncodeToString(p)
	return payload + "." + m.mediaMAC(payload), nil
}

// ParseMediaToken 校验媒体令牌的签名、过期时间、scope 与 item 绑定
func (m *Manager) ParseMediaToken(token, scope, itemID string) error {
	parts := strings.Split(token, ".")
	if len(parts) != 2 || parts[0] == "" || parts[1] == "" {
		return ErrInvalidToken
	}
	expected := m.mediaMAC(parts[0])
	if !hmac.Equal([]byte(expected), []byte(parts[1])) {
		return ErrInvalidToken
	}
	raw, err := base64.RawURLEncoding.DecodeString(parts[0])
	if err != nil {
		return ErrInvalidToken
	}
	var p mediaPayload
	if err := json.Unmarshal(raw, &p); err != nil {
		return ErrInvalidToken
	}
	if p.Exp == 0 || m.now().Unix() >= p.Exp {
		return ErrExpiredToken
	}
	if p.Scope != scope {
		return ErrWrongScope
	}
	if p.ItemID != itemID {
		return ErrWrongScope
	}
	return nil
}

// HashPassword 生成 bcrypt 哈希
func HashPassword(plain string) (string, error) {
	b, err := bcrypt.GenerateFromPassword([]byte(plain), bcrypt.DefaultCost)
	if err != nil {
		return "", err
	}
	return string(b), nil
}

// CheckPassword 校验密码
func CheckPassword(hash, plain string) bool {
	return bcrypt.CompareHashAndPassword([]byte(hash), []byte(plain)) == nil
}

// HashToken 计算 token 的 sha256（hex），用于只保存 refresh token 哈希
func HashToken(token string) string {
	sum := sha256.Sum256([]byte(token))
	return fmt.Sprintf("%x", sum)
}

// randReader 便于测试替换（当前固定 crypto/rand）
var randReader io.Reader = nil
