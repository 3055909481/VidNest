package media

import (
	"fmt"
	"io"
	"net/http"
	"os"
	"path/filepath"
	"strconv"
	"strings"
)

// RangeSpec HTTP Range 请求解析结果
type RangeSpec struct {
	Start  int64
	End    int64 // 包含
	Length int64 // 总长度
	Valid  bool
}

// ParseRange 解析 "bytes=start-end" / "bytes=start-" / "bytes=-suffix"
func ParseRange(header string, fileSize int64) RangeSpec {
	spec := RangeSpec{Length: fileSize}
	if header == "" || fileSize <= 0 {
		return spec
	}
	if !strings.HasPrefix(header, "bytes=") {
		return spec
	}
	part := strings.TrimSpace(strings.TrimPrefix(header, "bytes="))
	parts := strings.SplitN(part, "-", 2)
	if len(parts) != 2 {
		return spec
	}

	var start, end int64
	var err error
	if parts[0] == "" {
		// suffix: bytes=-500
		suffix, err := strconv.ParseInt(parts[1], 10, 64)
		if err != nil || suffix <= 0 {
			return spec
		}
		start = fileSize - suffix
		if start < 0 {
			start = 0
		}
		end = fileSize - 1
	} else {
		start, err = strconv.ParseInt(parts[0], 10, 64)
		if err != nil || start < 0 || start >= fileSize {
			return spec
		}
		if parts[1] == "" {
			end = fileSize - 1
		} else {
			end, err = strconv.ParseInt(parts[1], 10, 64)
			if err != nil || end < start {
				return spec
			}
			if end >= fileSize {
				end = fileSize - 1
			}
		}
	}
	spec.Start = start
	spec.End = end
	spec.Valid = true
	return spec
}

// ContentRange 生成 Content-Range 头
func ContentRange(r RangeSpec) string {
	return fmt.Sprintf("bytes %d-%d/%d", r.Start, r.End, r.Length)
}

// ServeFileRange 以 HTTP Range 语义提供文件（支持断点续传/拖动进度）
func ServeFileRange(w http.ResponseWriter, r *http.Request, path string, contentType string) error {
	info, err := os.Stat(path)
	if err != nil {
		return err
	}
	spec := ParseRange(r.Header.Get("Range"), info.Size())
	status := http.StatusOK
	if spec.Valid {
		status = http.StatusPartialContent
		w.Header().Set("Content-Range", ContentRange(spec))
	}
	w.Header().Set("Accept-Ranges", "bytes")
	w.Header().Set("Content-Type", contentType)
	w.Header().Set("Content-Length", strconv.FormatInt(func() int64 {
		if spec.Valid {
			return spec.End - spec.Start + 1
		}
		return info.Size()
	}(), 10))
	w.WriteHeader(status)

	f, err := os.Open(path)
	if err != nil {
		return err
	}
	defer f.Close()
	if spec.Valid {
		if _, err := f.Seek(spec.Start, io.SeekStart); err != nil {
			return err
		}
		_, err = io.CopyN(w, f, spec.End-spec.Start+1)
		return err
	}
	_, err = io.Copy(w, f)
	return err
}

// GuessContentType 按扩展名推断 MIME
func GuessContentType(path string) string {
	switch strings.ToLower(filepath.Ext(path)) {
	case ".mp4", ".m4v":
		return "video/mp4"
	case ".mkv":
		return "video/x-matroska"
	case ".webm":
		return "video/webm"
	case ".ts":
		return "video/mp2t"
	case ".avi":
		return "video/x-msvideo"
	case ".mov":
		return "video/quicktime"
	case ".srt":
		return "application/x-subrip"
	case ".vtt":
		return "text/vtt"
	default:
		return "application/octet-stream"
	}
}

// NoCache 设置不缓存头（分片需实时）
func NoCache(w http.ResponseWriter) {
	w.Header().Set("Cache-Control", "no-store")
	w.Header().Set("Pragma", "no-cache")
	w.Header().Set("Expires", "0")
}
