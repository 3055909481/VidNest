package source

import (
	"context"
	"fmt"
	"io"
	"io/fs"
	"os"
	"path/filepath"
	"sort"
	"strings"
)

// Entry 统一文件条目
type Entry struct {
	Path  string
	Size  int64
	Mtime int64
	IsDir bool
}

// Source 数据源抽象（P0 只实现 local，后续 webdav/smb/alist 同接口接入）
type Source interface {
	Kind() string
	List(ctx context.Context, dir string) ([]Entry, error)
	Stat(ctx context.Context, path string) (Entry, error)
	Open(ctx context.Context, path string, offset, length int64) (io.ReadCloser, error)
	// Path 返回用于服务端直连的本地绝对路径；远程源不支持直连时返回 error
	Path(itemPath string) (string, error)
}

// LocalSource 本地文件系统源
type LocalSource struct {
	Root    string
	VideoExts map[string]bool
}

func NewLocal(root string, exts []string) *LocalSource {
	m := make(map[string]bool, len(exts))
	for _, e := range exts {
		m[strings.ToLower(e)] = true
	}
	return &LocalSource{Root: filepath.Clean(root), VideoExts: m}
}

func (s *LocalSource) Kind() string { return "local" }

// Path 将条目相对路径解析为绝对路径，并校验不越界
func (s *LocalSource) Path(itemPath string) (string, error) {
	return s.safePath(itemPath)
}

func (s *LocalSource) safePath(p string) (string, error) {
	root, err := filepath.Abs(s.Root)
	if err != nil {
		return "", err
	}
	var full string
	if filepath.IsAbs(p) {
		full = filepath.Clean(p)
	} else {
		// items 表存的是相对路径，须相对 root 解析
		full = filepath.Join(root, filepath.FromSlash(p))
	}
	rel, err := filepath.Rel(root, full)
	if err != nil || rel == ".." || strings.HasPrefix(rel, ".."+string(os.PathSeparator)) {
		return "", fmt.Errorf("path escapes root: %s", p)
	}
	return full, nil
}

func (s *LocalSource) List(ctx context.Context, dir string) ([]Entry, error) {
	full, err := s.safePath(dir)
	if err != nil {
		return nil, err
	}
	var out []Entry
	err = filepath.WalkDir(full, func(path string, d fs.DirEntry, err error) error {
		if err != nil {
			return nil // 跳过不可读项
		}
		select {
		case <-ctx.Done():
			return ctx.Err()
		default:
		}
		if d.IsDir() {
			return nil
		}
		if !s.VideoExts[strings.ToLower(filepath.Ext(path))] {
			return nil
		}
		info, err := d.Info()
		if err != nil {
			return nil
		}
		rel, _ := filepath.Rel(s.Root, path)
		out = append(out, Entry{
			Path:  filepath.ToSlash(rel),
			Size:  info.Size(),
			Mtime: info.ModTime().UnixMilli(),
		})
		return nil
	})
	if err != nil {
		return nil, err
	}
	sort.Slice(out, func(i, j int) bool { return out[i].Path < out[j].Path })
	return out, nil
}

func (s *LocalSource) Stat(ctx context.Context, path string) (Entry, error) {
	full, err := s.safePath(path)
	if err != nil {
		return Entry{}, err
	}
	info, err := os.Stat(full)
	if err != nil {
		return Entry{}, err
	}
	rel, _ := filepath.Rel(s.Root, full)
	return Entry{Path: filepath.ToSlash(rel), Size: info.Size(), Mtime: info.ModTime().UnixMilli(), IsDir: info.IsDir()}, nil
}

func (s *LocalSource) Open(ctx context.Context, path string, offset, length int64) (io.ReadCloser, error) {
	full, err := s.safePath(path)
	if err != nil {
		return nil, err
	}
	f, err := os.Open(full)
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
		return &sectionReader{Reader: io.LimitReader(f, length), closer: f}, nil
	}
	return f, nil
}

type sectionReader struct {
	io.Reader
	closer io.Closer
}

func (s *sectionReader) Close() error { return s.closer.Close() }
