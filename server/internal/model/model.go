package model

import (
	"time"

	"github.com/google/uuid"
	"gorm.io/gorm"
)

// MediaSource 媒体源：本地 / WebDAV / SMB / Alist
type MediaSource struct {
	ID         uuid.UUID      `gorm:"type:uuid;primaryKey" json:"id"`
	Kind       string         `gorm:"type:text;not null" json:"kind"`
	Name       string         `gorm:"type:text;not null" json:"name"`
	Config     JSONMap `gorm:"type:jsonb" json:"config"`
	Enabled    bool           `gorm:"default:true" json:"enabled"`
	LastScanAt *time.Time     `json:"last_scan_at"`
	CreatedAt  time.Time      `json:"created_at"`
	UpdatedAt  time.Time      `json:"updated_at"`
}

func (MediaSource) TableName() string { return "media_sources" }

// Item 统一媒体条目（电影 / 剧集）
type Item struct {
	ID            uuid.UUID      `gorm:"type:uuid;primaryKey" json:"id"`
	SourceID      uuid.UUID      `gorm:"type:uuid;not null;index" json:"source_id"`
	Kind          string         `gorm:"type:text;not null" json:"kind"` // movie | episode
	Path          string         `gorm:"type:text;not null" json:"path"`
	Size          int64          `json:"size"`
	Mtime         int64          `json:"mtime"`
	Hash          string         `gorm:"type:text" json:"-"`
	ShowID        *uuid.UUID     `gorm:"type:uuid;index:idx_show_season_ep" json:"show_id"`
	Season        *int           `gorm:"index:idx_show_season_ep" json:"season"`
	Episode       *int           `gorm:"index:idx_show_season_ep" json:"episode"`
	Title         string         `gorm:"type:text" json:"title"`
	OriginalTitle string         `gorm:"type:text" json:"original_title"`
	Year          *int           `json:"year"`
	TMDbID        string         `gorm:"column:tmdb_id;type:text" json:"tmdb_id"`
	IMDbID        string         `gorm:"column:imdb_id;type:text" json:"imdb_id"`
	Metadata      JSONMap `gorm:"type:jsonb" json:"metadata"`
	Available     bool           `gorm:"default:true" json:"available"`
	CreatedAt     time.Time      `json:"created_at"`
	UpdatedAt     time.Time      `json:"updated_at"`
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
