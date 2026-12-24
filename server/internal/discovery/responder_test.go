package discovery

import (
	"context"
	"encoding/json"
	"net"
	"testing"
	"time"
)

func TestReply(t *testing.T) {
	r := New(Info{Name: "书房 NAS", Version: "v1.27.5", HTTPPort: 8098, AuthRequired: true}, 0)
	if r.Port != DefaultPort {
		t.Fatalf("default port = %d", r.Port)
	}
	resp := r.Reply([]byte(`{"vidnest":"discover","v":1}`))
	if resp == nil {
		t.Fatal("probe should get reply")
	}
	var out map[string]any
	if err := json.Unmarshal(resp, &out); err != nil {
		t.Fatal(err)
	}
	if out["service"] != "vidnest" || out["type"] != "discovery_response" {
		t.Fatalf("unexpected response: %v", out)
	}
	if out["name"] != "书房 NAS" || int(out["http_port"].(float64)) != 8098 || out["version"] != "v1.27.5" {
		t.Fatalf("info mismatch: %v", out)
	}
	if out["auth_required"] != true {
		t.Fatalf("auth_required = %v", out["auth_required"])
	}
	if r.Reply([]byte(`{"vidnest":"other"}`)) != nil || r.Reply([]byte(`not-json`)) != nil || r.Reply(nil) != nil {
		t.Fatal("invalid packets must be ignored")
	}
}

func TestUDPServeConn(t *testing.T) {
	srv, err := net.ListenUDP("udp4", &net.UDPAddr{IP: net.IPv4(127, 0, 0, 1), Port: 0})
	if err != nil {
		t.Fatal(err)
	}
	ctx, cancel := context.WithCancel(context.Background())
	r := New(Info{Name: "测试服务器", Version: "dev", HTTPPort: 8080}, 0)
	done := make(chan error, 1)
	go func() { done <- r.ServeConn(ctx, srv) }()

	cli, err := net.DialUDP("udp4", nil, srv.LocalAddr().(*net.UDPAddr))
	if err != nil {
		t.Fatal(err)
	}
	defer cli.Close()
	if _, err := cli.Write([]byte(`{"vidnest":"discover","v":1}`)); err != nil {
		t.Fatal(err)
	}
	_ = cli.SetReadDeadline(time.Now().Add(2 * time.Second))
	buf := make([]byte, 512)
	n, err := cli.Read(buf)
	if err != nil {
		t.Fatalf("read reply: %v", err)
	}
	var out map[string]any
	if err := json.Unmarshal(buf[:n], &out); err != nil {
		t.Fatal(err)
	}
	if out["name"] != "测试服务器" || int(out["http_port"].(float64)) != 8080 {
		t.Fatalf("reply mismatch: %v", out)
	}
	cancel()
	select {
	case err := <-done:
		if err != nil {
			t.Fatalf("ServeConn returned %v", err)
		}
	case <-time.After(2 * time.Second):
		t.Fatal("ServeConn did not stop after cancel")
	}
}
