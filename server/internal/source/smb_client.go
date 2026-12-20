package source

import (
	"fmt"
	"net"
	"strconv"
	"time"

	"github.com/hirochachacha/go-smb2"
)

// realSMBClient 用 go-smb2 实现的 SMB 客户端
type realSMBClient struct {
	conn    net.Conn
	session *smb2.Session
	share   *smb2.Share
}

func dialSMB(s *SMBSource) (smbClient, error) {
	addr := net.JoinHostPort(s.Host, strconv.Itoa(s.Port))
	conn, err := net.DialTimeout("tcp", addr, 10*time.Second)
	if err != nil {
		return nil, fmt.Errorf("smb dial %s: %w", addr, err)
	}
	d := &smb2.Dialer{
		Initiator: &smb2.NTLMInitiator{
			User: s.Username, Password: s.Password, Domain: s.Domain,
		},
	}
	session, err := d.Dial(conn)
	if err != nil {
		conn.Close()
		return nil, fmt.Errorf("smb dial session: %w", err)
	}
	share, err := session.Mount(s.Share)
	if err != nil {
		session.Logoff()
		conn.Close()
		return nil, fmt.Errorf("smb mount %s: %w", s.Share, err)
	}
	return &realSMBClient{conn: conn, session: session, share: share}, nil
}

func (c *realSMBClient) Close() error {
	if c.session != nil {
		_ = c.session.Logoff()
	}
	if c.conn != nil {
		return c.conn.Close()
	}
	return nil
}

func (c *realSMBClient) ReadDir(dirname string) ([]smbEntry, error) {
	f, err := c.share.Open(dirname)
	if err != nil {
		return nil, err
	}
	defer f.Close()
	infos, err := f.Readdir(-1)
	if err != nil {
		return nil, err
	}
	out := make([]smbEntry, 0, len(infos))
	for _, info := range infos {
		if info.Name() == "." || info.Name() == ".." {
			continue
		}
		out = append(out, info)
	}
	return out, nil
}

func (c *realSMBClient) Open(p string) (smbFile, error) {
	return c.share.Open(p)
}

func (c *realSMBClient) Stat(p string) (smbEntry, error) {
	return c.share.Stat(p)
}
