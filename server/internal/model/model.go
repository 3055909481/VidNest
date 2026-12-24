package model

import (
	"time"

	"github.com/google/uuid"
	"gorm.io/gorm"
)

// MediaSource 媒体源：本地 / WebDAV / SMB / Alist
type MediaSource struct {
	ID         uuid.UUID  `gorm:"type:uuid;primaryKey" json:"id"`
	Kind       string     `gorm:"type:text;not null" json:"kind"`
	Name       string     `gorm:"type:text;not null" json:"name"`
	Config     JSONMap    `gorm:"type:jsonb" json:"config"`
	Enabled    bool       `gorm:"default:true" json:"enabled"`
	LastScanAt *time.Time `json:"last_scan_at"`
	CreatedAt  time.Time  `json:"created_at"`
	UpdatedAt  time.Time  `json:"updated_at"`
}

func (MediaSource) TableName() string { return "media_sources" }

// Item 统一媒体条目（电影 / 剧集）
type Item struct {
	ID            uuid.UUID  `gorm:"type:uuid;primaryKey" json:"id"`
	SourceID      uuid.UUID  `gorm:"type:uuid;not null;index" json:"source_id"`
	Kind          string     `gorm:"type:text;not null" json:"kind"` // movie | episode
	Path          string     `gorm:"type:text;not null" json:"path"`
	Size          int64      `json:"size"`
	Mtime         int64      `json:"mtime"`
	Hash          string     `gorm:"type:text" json:"-"`
	ShowID        *uuid.UUID `gorm:"type:uuid;index:idx_show_season_ep" json:"show_id"`
	Season        *int       `gorm:"index:idx_show_season_ep" json:"season"`
	Episode       *int       `gorm:"index:idx_show_season_ep" json:"episode"`
	Title         string     `gorm:"type:text" json:"title"`
	OriginalTitle string     `gorm:"type:text" json:"original_title"`
	Year          *int       `json:"year"`
	TMDbID        string     `gorm:"column:tmdb_id;type:text" json:"tmdb_id"`
	IMDbID        string     `gorm:"column:imdb_id;type:text" json:"imdb_id"`
	Metadata      JSONMap    `gorm:"type:jsonb" json:"metadata"`
	Available     bool       `gorm:"default:true" json:"available"`
	CreatedAt     time.Time  `json:"created_at"`
	UpdatedAt     time.Time  `json:"updated_at"`
}

func (Item) TableName() string { return "items" }

// UserMediaState 播放状态：多端同步核心表
type UserMediaState struct {
	UserID     uuid.UUID `gorm:"type:uuid;primaryKey" json:"user_id"`
	ItemID     uuid.UUID `gorm:"type:uuid;primaryKey" json:"item_id"`
	PositionMs int64     `gorm:"default:0" json:"position_ms"`
	DurationMs int64     `gorm:"default:0" json:"duration_ms"`
	Played     bool      `gorm:"default:false" json:"played"`
	Favorite   bool      `gorm:"default:false" json:"favorite"`
	Version    int64     `gorm:"default:0" json:"version"`
	DeviceID   string    `gorm:"type:text" json:"device_id"`
	UpdatedAt  time.Time `json:"updated_at"`
}

func (UserMediaState) TableName() string { return "user_media_state" }

// User 账号
type User struct {
	ID        uuid.UUID `gorm:"type:uuid;primaryKey" json:"id"`
	Username  string    `gorm:"type:text;uniqueIndex;not null" json:"username"`
	Password  string    `gorm:"type:text;not null" json:"-"`
	Role      string    `gorm:"type:text;default:member" json:"role"`
	CreatedAt time.Time `json:"created_at"`
}

func (User) TableName() string { return "users" }

// SyncChange 变更日志（游标拉取用，seq 自增）
type SyncChange struct {
	Seq       int64     `gorm:"primaryKey;autoIncrement" json:"seq"`
	UserID    uuid.UUID `gorm:"type:uuid;index" json:"user_id"`
	Entity    string    `gorm:"type:text" json:"entity"`
	EntityID  string    `gorm:"type:text" json:"entity_id"`
	Op        string    `gorm:"type:text" json:"op"` // upsert | delete
	Payload   JSONMap   `gorm:"type:jsonb" json:"payload"`
	DeviceID  string    `gorm:"type:text" json:"device_id"`
	CreatedAt time.Time `json:"created_at"`
}

func (SyncChange) TableName() string { return "sync_changes" }

// SyncOp 已处理操作幂等表
type SyncOp struct {
	OpID      string    `gorm:"type:text;primaryKey" json:"op_id"`
	UserID    uuid.UUID `gorm:"type:uuid;index" json:"user_id"`
	CreatedAt time.Time `json:"created_at"`
}

func (SyncOp) TableName() string { return "sync_ops" }

// Device 设备注册信息
type Device struct {
	ID         string    `gorm:"type:text;primaryKey" json:"id"`
	UserID     uuid.UUID `gorm:"type:uuid;index" json:"user_id"`
	Name       string    `gorm:"type:text" json:"name"`
	Platform   string    `gorm:"type:text" json:"platform"`
	LastSeenAt time.Time `json:"last_seen_at"`
	CreatedAt  time.Time `json:"created_at"`
}

func (Device) TableName() string { return "devices" }

// RefreshToken refresh token 会话记录（轮换 + 重放检测 + 吊销）
type RefreshToken struct {
	JTI        string     `gorm:"type:text;primaryKey" json:"jti"`
	FamilyID   string     `gorm:"type:text;index" json:"family_id"`
	UserID     uuid.UUID  `gorm:"type:uuid;index" json:"user_id"`
	DeviceID   string     `gorm:"type:text" json:"device_id"`
	TokenHash  string     `gorm:"type:text;uniqueIndex" json:"-"`
	ExpiresAt  time.Time  `json:"expires_at"`
	RevokedAt  *time.Time `json:"revoked_at,omitempty"`
	ReplacedBy string     `gorm:"type:text" json:"replaced_by,omitempty"`
	CreatedAt  time.Time  `json:"created_at"`
}

func (RefreshToken) TableName() string { return "refresh_tokens" }

// DeviceCode 电视/设备扫码配对的一次性设备码（RFC 8628 Device Authorization Grant 简化实现）
// 仅存 device_code 的 SHA-256 哈希；user_code 由手机端扫码后输入/携带并授权。
type DeviceCode struct {
	DeviceCodeHash string     `gorm:"type:text;primaryKey" json:"-"`
	UserCode       string     `gorm:"type:text;uniqueIndex;not null" json:"user_code"`
	DeviceID       string     `gorm:"type:text" json:"device_id"`
	DeviceName     string     `gorm:"type:text" json:"device_name"`
	Platform       string     `gorm:"type:text" json:"platform"`
	IP             string     `gorm:"type:text" json:"ip"`
	Status         string     `gorm:"type:text;default:pending;index" json:"status"` // pending | approved | denied
	UserID         *uuid.UUID `gorm:"type:uuid;index" json:"user_id,omitempty"`
	Attempts       int        `gorm:"default:0" json:"attempts"`
	ExpiresAt      time.Time  `gorm:"index" json:"expires_at"`
	ApprovedAt     *time.Time `json:"approved_at,omitempty"`
	CreatedAt      time.Time  `json:"created_at"`
}

func (DeviceCode) TableName() string { return "device_codes" }

// RevokedAccess 已登出的 access token 黑名单（jti，过期后可清理）
type RevokedAccess struct {
	JTI       string    `gorm:"type:text;primaryKey" json:"jti"`
	ExpiresAt time.Time `gorm:"index" json:"expires_at"`
}

func (RevokedAccess) TableName() string { return "revoked_access" }

// UserConfig 用户级跨设备配置（瘦同步中枢核心表）：
// 文件源/影视服务器配置、首页类目、播放器偏好、客户端刮削出的媒体库索引。
// 服务端不扫描、不刮削、不代理媒体流；实际连接由客户端直连 NAS/网盘/影视服务器。
type UserConfig struct {
	UserID      uuid.UUID `gorm:"type:uuid;primaryKey" json:"-"`
	Key         string    `gorm:"type:text;primaryKey" json:"key"`
	Payload     JSONMap   `gorm:"type:jsonb" json:"payload"`
	Version     int64     `gorm:"default:0" json:"version"`
	SyncEnabled bool      `gorm:"not null" json:"sync_enabled"`
	DeviceID    string    `gorm:"type:text" json:"device_id"`
	UpdatedAt   time.Time `json:"updated_at"`
}

func (UserConfig) TableName() string { return "user_configs" }

// BeforeCreate 自动填充 UUID
func (m *MediaSource) BeforeCreate(tx *gorm.DB) error {
	if m.ID == uuid.Nil {
		m.ID = uuid.New()
	}
	return nil
}
func (m *Item) BeforeCreate(tx *gorm.DB) error {
	if m.ID == uuid.Nil {
		m.ID = uuid.New()
	}
	return nil
}
func (m *User) BeforeCreate(tx *gorm.DB) error {
	if m.ID == uuid.Nil {
		m.ID = uuid.New()
	}
	return nil
}
