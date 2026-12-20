package media

import (
	"bytes"
	"context"
	"io"
	"net/http"
	"testing"

	"github.com/3055909481/VidNest/server/internal/source"
)

// fakeBridgeSource 记录读取字节数的最小 Source 实现
type fakeBridgeSource struct {
	data      []byte
	bytesRead int64
	closed    bool
	opens     int
}

func (f *fakeBridgeSource) Kind() string { return "fake" }
func (f *fakeBridgeSource) List(context.Context, string) ([]source.Entry, error) {
	return nil, nil
}
func (f *fakeBridgeSource) Stat(_ context.Context, _ string) (source.Entry, error) {
	return source.Entry{Path: "a.mkv", Size: int64(len(f.data))}, nil
}
func (f *fakeBridgeSource) Open(_ context.Context, _ string, offset, length int64) (io.ReadCloser, error) {
	f.opens++
	data := f.data
	if offset > 0 {
		if offset >= int64(len(data)) {
			data = nil
		} else {
			data = data[offset:]
		}
	}
	if length > 0 && length < int64(len(data)) {
		data = data[:length]
	}
	return &countingReadCloser{r: bytes.NewReader(data), f: f}, nil
}
func (f *fakeBridgeSource) Path(string) (string, error) { return "", nil }
func (f *fakeBridgeSource) Close() error                { f.closed = true; return nil }

type countingReadCloser struct {
	r io.Reader
	f *fakeBridgeSource
}

func (c *countingReadCloser) Read(p []byte) (int, error) {
	n, err := c.r.Read(p)
	c.f.bytesRead += int64(n)
	return n, err
}
func (c *countingReadCloser) Close() error { return nil }

func TestBridgeRangeHeadAndCleanup(t *testing.T) {
	b := NewBridge(nil)
	defer b.Close()
	payload := []byte("0123456789abcdefghijklmnopqrstuvwxyz")
	src := &fakeBridgeSource{data: payload}

	url, cleanup, err := b.Open(src, "a.mkv")
	if err != nil {
		t.Fatalf("Open() error: %v", err)
	}
	// HEAD：只返回长度，不打开源
	resp, err := http.Head(url)
	if err != nil {
		t.Fatal(err)
	}
	resp.Body.Close()
	if resp.StatusCode != 200 || resp.ContentLength != int64(len(payload)) {
		t.Errorf("HEAD status=%d len=%d", resp.StatusCode, resp.ContentLength)
	}
	if src.opens != 0 || src.bytesRead != 0 {
		t.Errorf("HEAD should not read source: opens=%d bytes=%d", src.opens, src.bytesRead)
	}

	// Range：只读取请求字节数
	req, _ := http.NewRequest("GET", url, nil)
	req.Header.Set("Range", "bytes=10-19")
	resp, err = http.DefaultClient.Do(req)
	if err != nil {
		t.Fatal(err)
	}
	body, _ := io.ReadAll(resp.Body)
	resp.Body.Close()
	if resp.StatusCode != http.StatusPartialContent {
		t.Errorf("range status = %d, want 206", resp.StatusCode)
	}
	if string(body) != "abcdefghij" {
		t.Errorf("range body = %q", body)
	}
	if cr := resp.Header.Get("Content-Range"); cr != "bytes 10-19/36" {
		t.Errorf("Content-Range = %q", cr)
	}
	if src.bytesRead != 10 {
		t.Errorf("source bytesRead = %d, want only 10 (no full download)", src.bytesRead)
	}

	// 签名被篡改 → 403
	if resp, err := http.Get(url + "x"); err != nil || resp.StatusCode != http.StatusForbidden {
		if err == nil {
			resp.Body.Close()
		}
		t.Errorf("tampered sig status = %v, want 403", resp)
	}

	// cleanup 关闭会话与底层源；之后访问 404
	cleanup()
	cleanup() // 幂等
	if !src.closed {
		t.Error("cleanup should close underlying source")
	}
	if resp, err := http.Get(url); err == nil {
		defer resp.Body.Close()
		if resp.StatusCode != http.StatusNotFound {
			t.Errorf("expired session status = %d, want 404", resp.StatusCode)
		}
	}
}

func TestBridgeFullGet(t *testing.T) {
	b := NewBridge(nil)
	defer b.Close()
	payload := bytes.Repeat([]byte("x"), 100)
	src := &fakeBridgeSource{data: payload}
	url, cleanup, err := b.Open(src, "a.mkv")
	if err != nil {
		t.Fatal(err)
	}
	defer cleanup()
	resp, err := http.Get(url)
	if err != nil {
		t.Fatal(err)
	}
	defer resp.Body.Close()
	body, _ := io.ReadAll(resp.Body)
	if resp.StatusCode != 200 || len(body) != 100 {
		t.Errorf("GET status=%d len=%d, want 200/100", resp.StatusCode, len(body))
	}
	if src.bytesRead != 100 {
		t.Errorf("bytesRead = %d, want 100", src.bytesRead)
	}
}
