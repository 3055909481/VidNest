package auth

import (
	"testing"
	"time"
)

func TestGenerateAndParseTokens(t *testing.T) {
	m := NewManager("test-secret", 15, 30)
	access, refresh, err := m.GenerateTokens("user-1", "admin")
	if err != nil {
		t.Fatalf("GenerateTokens() error: %v", err)
	}
	if access == "" || refresh == "" {
		t.Fatal("empty tokens")
	}
	if access == refresh {
		t.Error("access and refresh should differ")
	}

	ac, err := m.Parse(access, TokenTypeAccess)
	if err != nil {
		t.Fatalf("Parse(access) error: %v", err)
	}
	if ac.UserID != "user-1" || ac.Role != "admin" || ac.Type != TokenTypeAccess {
		t.Errorf("access claims = %+v", ac)
	}

	rc, err := m.Parse(refresh, TokenTypeRefresh)
	if err != nil {
		t.Fatalf("Parse(refresh) error: %v", err)
	}
	if rc.UserID != "user-1" || rc.Type != TokenTypeRefresh {
		t.Errorf("refresh claims = %+v", rc)
	}
}

func TestParseWrongType(t *testing.T) {
	m := NewManager("s", 15, 30)
	access, refresh, _ := m.GenerateTokens("u", "member")
	if _, err := m.Parse(refresh, TokenTypeAccess); err != ErrWrongType {
		t.Errorf("refresh as access err = %v, want ErrWrongType", err)
	}
	if _, err := m.Parse(access, TokenTypeRefresh); err != ErrWrongType {
		t.Errorf("access as refresh err = %v, want ErrWrongType", err)
	}
}

func TestParseInvalidAndTampered(t *testing.T) {
	m := NewManager("secret-a", 15, 30)
	access, _, _ := m.GenerateTokens("u", "member")

	if _, err := m.Parse("not-a-jwt", TokenTypeAccess); err != ErrInvalidToken {
		t.Errorf("garbage token err = %v, want ErrInvalidToken", err)
	}
	if _, err := m.Parse("", TokenTypeAccess); err != ErrInvalidToken {
		t.Errorf("empty token err = %v, want ErrInvalidToken", err)
	}
	// 换签名密钥
	other := NewManager("secret-b", 15, 30)
	if _, err := other.Parse(access, TokenTypeAccess); err != ErrInvalidToken {
		t.Errorf("forged signature err = %v, want ErrInvalidToken", err)
	}
	// 篡改 payload
	tampered := access[:len(access)-3] + "xxx"
	if _, err := m.Parse(tampered, TokenTypeAccess); err == nil {
		t.Error("tampered token should fail")
	}
}

func TestParseExpired(t *testing.T) {
	m := NewManager("s", 15, 30)
	now := time.Now()
	m.Now = func() time.Time { return now }
	access, _, _ := m.GenerateTokens("u", "member")
	// 快进到过期之后
	m.Now = func() time.Time { return now.Add(16 * time.Minute) }
	if _, err := m.Parse(access, TokenTypeAccess); err != ErrExpiredToken {
		t.Errorf("expired token err = %v, want ErrExpiredToken", err)
	}
}

func TestHashAndCheckPassword(t *testing.T) {
	h, err := HashPassword("s3cret-pass")
	if err != nil {
		t.Fatal(err)
	}
	if h == "s3cret-pass" {
		t.Fatal("hash should not equal plaintext")
	}
	if !CheckPassword(h, "s3cret-pass") {
		t.Error("CheckPassword should accept correct password")
	}
	if CheckPassword(h, "wrong") {
		t.Error("CheckPassword should reject wrong password")
	}
}

func TestNewManagerDefaults(t *testing.T) {
	m := NewManager("x", 0, 0)
	if m.AccessTTL != 15*time.Minute {
		t.Errorf("AccessTTL = %v, want 15m", m.AccessTTL)
	}
	if m.RefreshTTL != 30*24*time.Hour {
		t.Errorf("RefreshTTL = %v, want 30d", m.RefreshTTL)
	}
}

func TestMediaToken(t *testing.T) {
	m := NewManager("media-secret", 15, 30)
	tok, err := m.SignMediaToken(ScopeDirect, "item-1", 10*time.Minute)
	if err != nil {
		t.Fatal(err)
	}
	if err := m.ParseMediaToken(tok, ScopeDirect, "item-1"); err != nil {
		t.Errorf("valid media token rejected: %v", err)
	}
	if err := m.ParseMediaToken(tok, ScopeHLS, "item-1"); err != ErrWrongScope {
		t.Errorf("wrong scope err = %v, want ErrWrongScope", err)
	}
	if err := m.ParseMediaToken(tok, ScopeDirect, "item-2"); err != ErrWrongScope {
		t.Errorf("wrong item err = %v, want ErrWrongScope", err)
	}
	if err := m.ParseMediaToken(tok+"x", ScopeDirect, "item-1"); err != ErrInvalidToken {
		t.Errorf("tampered err = %v, want ErrInvalidToken", err)
	}
	// 换密钥签发的令牌不通过
	other := NewManager("other-secret", 15, 30)
	if err := other.ParseMediaToken(tok, ScopeDirect, "item-1"); err != ErrInvalidToken {
		t.Errorf("foreign secret err = %v, want ErrInvalidToken", err)
	}
	// 过期
	now := time.Now()
	m.Now = func() time.Time { return now }
	short, _ := m.SignMediaToken(ScopeScreenshot, "i", time.Minute)
	m.Now = func() time.Time { return now.Add(2 * time.Minute) }
	if err := m.ParseMediaToken(short, ScopeScreenshot, "i"); err != ErrExpiredToken {
		t.Errorf("expired err = %v, want ErrExpiredToken", err)
	}
}
