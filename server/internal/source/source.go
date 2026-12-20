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

// FileLister 可选能力：列出目录下全部文件（不过滤视频扩展名，用于发现外挂字幕等）
type FileLister interface {
	ListAll(ctx context.Context, dir string) ([]Entry, error)
}

// LocalSource 本地文件系统源
type LocalSource struct {
	Root      string
	VideoExts map[string]bool
}

func NewLocal(root string, exts []string) *LocalSource {
	// 统一转绝对路径：Root 为相对路径时，WalkDir 得到的绝对路径无法与相对 Root 做 filepath.Rel，
	// 且 safePath 会把新的相对 dir 再次拼到 root 下导致扫描静默返回空列表。
	if abs, err := filepath.Abs(root); err == nil {
		root = abs
	}
	root = filepath.Clean(root)
	m := make(map[string]bool, len(exts))
	for _, e := range exts {
		m[strings.ToLower(e)] = true
	}
	return &LocalSource{Root: root, VideoExts: m}
}

func (s *LocalSource) Kind() string { return "local" }

// Path 将条目相对路径解析为绝对路径，并校验不越界
func (s *LocalSource) Path(itemPath string) (string, error) {
	return s.safePath(itemPath)
}

func (s *LocalSource) safePath(p string) (string, error) {
	root := s.Root
	var full string
	if filepath.IsAbs(p) {
		full = filepath.Clean(p)
	} else {
		// 兼容调用方把“相对形式的 root 配置”原样传入（如 ./media）：若相对 CWD 解析后落在 root 内则直接使用
		if cwdAbs, err := filepath.Abs(p); err == nil && within(root, cwdAbs) {
			full = cwdAbs
		} else {
			// items 表存的是相对路径，须相对 root 解析
			full = filepath.Join(root, filepath.FromSlash(p))
		}
	}
	rel, err := filepath.Rel(root, full)
	if err != nil || rel == ".." || strings.HasPrefix(rel, ".."+string(os.PathSeparator)) {
		return "", fmt.Errorf("path escapes root: %s", p)
	}
	return full, nil
}

func within(root, p string) bool {
	rel, err := filepath.Rel(root, p)
	if err != nil {
		return false
	}
	return rel == "." || (rel != ".." && !strings.HasPrefix(rel, ".."+string(os.PathSeparator)))
}

func (s *LocalSource) List(ctx context.Context, dir string) ([]Entry, error) {
	return s.list(ctx, dir, true)
}

// ListAll 列出目录下全部文件（含字幕等非视频文件）
func (s *LocalSource) ListAll(ctx context.Context, dir string) ([]Entry, error) {
	return s.list(ctx, dir, false)
}

func (s *LocalSource) list(ctx context.Context, dir string, videosOnly bool) ([]Entry, error) {
	full, err := s.safePath(dir)
	if err != nil {
		return nil, err
	}
	var out []Entry
	err = filepath.WalkDir(full, func(path string, d fs.DirEntry, err error) error {
		if err != nil {
			// 根目录本身不可读/不存在必须上报，否则扫描会被误判为"空媒体库"并下线全部条目
			if path == full {
				return err
			}
			return nil // 子项不可读跳过
		}
		select {
		case <-ctx.Done():
			return ctx.Err()
		default:
		}
		if d.IsDir() {
			return nil
		}
		if videosOnly && !s.VideoExts[strings.ToLower(filepath.Ext(path))] {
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
