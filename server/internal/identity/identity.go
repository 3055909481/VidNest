// Package identity 统一对外的客户端身份标识。
//
// Emby / Jellyfin 等媒体库会按 User-Agent 与 X-Emby-Authorization 中的 Client/Device/Version
// 识别客户端；部分共享库对陌生软件会风控封号。因此所有对第三方媒体源的出站请求都
// 使用 VidHub 客户端身份，且 DeviceId 持久化保证重启后仍是同一台设备。
package identity

import (
	"fmt"
	"net/http"
	"os"
	"path/filepath"
	"strings"
	"sync"

	"github.com/google/uuid"
)

const (
	DefaultClient    = "VidHub"
	DefaultVersion   = "1.0.0"
	DefaultUserAgent = "VidHub/1.0.0"
	DefaultDevice    = "VidHub"
)

// Identity 客户端身份（字段可通过 config.identity.* 覆盖为抓包得到的真实值）
type Identity struct {
	Client    string
	Version   string
	UserAgent string
	Device    string
	DeviceID  string
}

// New 空字段回落到 VidHub 默认值
func New(client, version, userAgent, device, deviceID string) *Identity {
	if strings.TrimSpace(client) == "" {
		client = DefaultClient
	}
	if strings.TrimSpace(version) == "" {
		version = DefaultVersion
	}
	if strings.TrimSpace(userAgent) == "" {
		userAgent = DefaultUserAgent
	}
	if strings.TrimSpace(device) == "" {
		device = DefaultDevice
	}
	return &Identity{
		Client: strings.TrimSpace(client), Version: strings.TrimSpace(version),
		UserAgent: strings.TrimSpace(userAgent), Device: strings.TrimSpace(device),
		DeviceID: strings.TrimSpace(deviceID),
	}
}

var (
	mu      sync.RWMutex
	current = New("", "", "", "", "")
)

// Current 返回当前进程身份（拷贝，避免外部修改全局状态）
func Current() *Identity {
	mu.RLock()
	defer mu.RUnlock()
	cp := *current
	return &cp
}

// SetCurrent 设置进程身份（启动时调用一次；nil 恢复默认 VidHub 身份）
func SetCurrent(i *Identity) {
	mu.Lock()
	defer mu.Unlock()
	if i == nil {
		current = New("", "", "", "", "")
		return
	}
	cp := *i
	current = &cp
}

// UserAgent 当前 User-Agent
func UserAgent() string { return Current().UserAgent }

// Apply 为出站 HTTP 请求套用 VidHub 身份（覆盖 Go 默认的 Go-http-client/1.1）。
// X-Application 是 Emby/兼容服务识别客户端名的常用头，对普通 WebDAV/网盘请求无副作用。
func Apply(req *http.Request) {
	if req == nil {
		return
	}
	i := Current()
	req.Header.Set("User-Agent", i.UserAgent)
	req.Header.Set("X-Application", i.Client+"/"+i.Version)
}

func quoteField(s string) string {
	return strings.NewReplacer("\\", "\\\\", "\"", "\\\"").Replace(s)
}

// EmbyAuthorization 构造 Emby/Jellyfin 认证头（Client 固定为 VidHub 身份，避免被风控判为陌生软件）。
// 格式：MediaBrowser Client="VidHub", Device="VidHub", DeviceId="...", Version="...", Token="..."
func EmbyAuthorization(token string) string {
	i := Current()
	return fmt.Sprintf(`MediaBrowser Client="%s", Device="%s", DeviceId="%s", Version="%s", Token="%s"`,
		quoteField(i.Client), quoteField(i.Device), quoteField(i.DeviceID), quoteField(i.Version), quoteField(token))
}

// ApplyEmby 为 Emby/Jellyfin 请求套用身份 + 认证头（新旧两种头都带，兼容不同版本服务端）
func ApplyEmby(req *http.Request, token string) {
	Apply(req)
	auth := EmbyAuthorization(token)
	req.Header.Set("X-Emby-Authorization", auth)
	// Jellyfin 10.9+ 使用 Authorization: MediaBrowser Token="..."
	if token != "" {
		req.Header.Set("Authorization", fmt.Sprintf(`MediaBrowser Token="%s"`, quoteField(token)))
	}
}

// LoadOrCreateDeviceID 读取或生成并持久化稳定设备 ID（重启后不变，避免风控把重启视作新设备）
func LoadOrCreateDeviceID(dir string) (string, error) {
	if dir == "" {
		dir = "./data"
	}
	if err := os.MkdirAll(dir, 0o755); err != nil {
		return "", err
	}
	p := filepath.Join(dir, "device_id")
	if data, err := os.ReadFile(p); err == nil {
		if id := strings.TrimSpace(string(data)); id != "" {
			return id, nil
		}
	}
	id := uuid.NewString()
	if err := os.WriteFile(p, []byte(id+"\n"), 0o600); err != nil {
		return "", err
	}
	return id, nil
}
