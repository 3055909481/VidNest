package source

import (
	"fmt"
	"strings"
)

// ConfigFrom 从 source.config 提取字符串值
func ConfigString(cfg map[string]any, key string) string {
	if v, ok := cfg[key].(string); ok {
		return strings.TrimSpace(v)
	}
	return ""
}

// ConfigBool 从 source.config 提取布尔值
func ConfigBool(cfg map[string]any, key string, def bool) bool {
	if v, ok := cfg[key].(bool); ok {
		return v
	}
	return def
}

// New 按 kind 构造数据源
// cfg 为 media_sources.config 反序列化后的 map；exts 为视频扩展名白名单
func New(kind string, cfg map[string]any, exts []string) (Source, error) {
	switch strings.ToLower(kind) {
	case "local", "":
		root := ConfigString(cfg, "root")
		if root == "" {
			return nil, fmt.Errorf("local source requires config.root")
		}
		return NewLocal(root, exts), nil

	case "webdav":
		return NewWebDAVFromConfig(cfg, exts)

	case "alist":
		return NewAlistFromConfig(cfg, exts)

	case "smb":
		return NewSMBFromConfig(cfg, exts)

	case "emby", "jellyfin":
		return NewEmbyFromConfig(cfg, exts)

	default:
		return nil, fmt.Errorf("unsupported source kind: %q", kind)
	}
}
