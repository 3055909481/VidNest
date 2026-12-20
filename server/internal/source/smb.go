package source

import (
	"context"
	"fmt"
	"io"
	"path"
	"strings"
	"sync"
	"time"
)

// smbFile 抽象 SMB 文件操作，便于单元测试 mock
type smbFile interface {
	io.Reader
	io.Seeker
	Close() error
}

// smbClient 抽象 SMB 客户端（真实实现用 go-smb2，测试用 mock）
type smbClient interface {
	ReadDir(dirname string) ([]smbEntry, error)
	Open(path string) (smbFile, error)
	Stat(path string) (smbEntry, error)
	Close() error
}

type smbEntry interface {
	Name() string
	IsDir() bool
	Size() int64
	ModTime() time.Time
}

// SMBSource SMB/CIFS 数据源
type SMBSource struct {
	Host      string
	Share     string
	Username  string
	Password  string
	Domain    string
	Port      int
	VideoExts map[string]bool
	client    smbClient
	mu        sync.Mutex
}

func NewSMBFromConfig(cfg map[string]any, exts []string) (*SMBSource, error) {
	host := ConfigString(cfg, "host")
	share := ConfigString(cfg, "share")
	if host == "" || share == "" {
		return nil, fmt.Errorf("smb source requires config.host and config.share")
	}
	port := 445
	if p, ok := cfg["port"].(float64); ok && p > 0 {
		port = int(p)
	}
	s := &SMBSource{
		Host: host, Share: share,
		Username: ConfigString(cfg, "username"), Password: ConfigString(cfg, "password"),
		Domain: ConfigString(cfg, "domain"), Port: port,
		VideoExts: extMap(exts),
	}
	// 延迟连接：构造时不拨号，首次 List/Stat/Open 时再连
	return s, nil
}

func (s *SMBSource) ensureClient() error {
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.client != nil {
		return nil
	}
	client, err := dialSMB(s)
	if err != nil {
		return err
	}
	s.client = client
	return nil
}

// Close 释放底层 SMB 会话；每个请求构造的 SMBSource 用完须关闭，否则会话/连接泄漏
func (s *SMBSource) Close() error {
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.client == nil {
		return nil
	}
	err := s.client.Close()
	s.client = nil
	return err
}

func (s *SMBSource) Kind() string { return "smb" }
func (s *SMBSource) Path(string) (string, error) {
	return "", fmt.Errorf("smb source does not support direct local path")
}

func (s *SMBSource) List(ctx context.Context, dir string) ([]Entry, error) {
	return s.list(ctx, dir, true)
}

// ListAll 列出全部文件（不过滤视频扩展名）
func (s *SMBSource) ListAll(ctx context.Context, dir string) ([]Entry, error) {
	return s.list(ctx, dir, false)
}

func (s *SMBSource) list(ctx context.Context, dir string, videosOnly bool) ([]Entry, error) {
	if err := s.ensureClient(); err != nil {
		return nil, err
	}
	out := make([]Entry, 0)
	var walk func(string) error
	walk = func(p string) error {
		select {
		case <-ctx.Done():
			return ctx.Err()
		default:
		}
		entries, err := s.client.ReadDir(p)
		if err != nil {
			return fmt.Errorf("smb readdir %s: %w", p, err)
		}
		for _, e := range entries {
			child := strings.TrimRight(p, "/") + "/" + e.Name()
			if e.IsDir() {
				if err := walk(child); err != nil {
					return err
				}
				continue
			}
			if videosOnly && !s.VideoExts[strings.ToLower(path.Ext(e.Name()))] {
				continue
			}
			out = append(out, Entry{Path: strings.TrimLeft(child, "/"), Size: e.Size(), Mtime: e.ModTime().UnixMilli()})
		}
		return nil
	}
	if err := walk(dir); err != nil {
		return nil, err
	}
	return out, nil
}

func (s *SMBSource) Stat(ctx context.Context, p string) (Entry, error) {
	if err := s.ensureClient(); err != nil {
		return Entry{}, err
	}
	e, err := s.client.Stat(p)
	if err != nil {
		return Entry{}, err
	}
	return Entry{Path: strings.TrimLeft(p, "/"), Size: e.Size(), Mtime: e.ModTime().UnixMilli(), IsDir: e.IsDir()}, nil
}

func (s *SMBSource) Open(ctx context.Context, p string, offset, length int64) (io.ReadCloser, error) {
	if err := s.ensureClient(); err != nil {
		return nil, err
	}
	f, err := s.client.Open(p)
	if err != nil {
		return nil, err
	}
	if offset > 0 {
		if _, err := f.Seek(offset, io.SeekStart); err != nil {
			f.Close()
			return nil, err
		}
	}
	if length > 0 {
		return &smbSection{Reader: io.LimitReader(f, length), closer: f}, nil
	}
	return f, nil
}

type smbSection struct {
	io.Reader
	closer io.Closer
}

func (s *smbSection) Close() error { return s.closer.Close() }
