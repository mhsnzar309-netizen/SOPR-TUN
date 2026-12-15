package transport

import (
	"io"
	"net"

	"github.com/xtaci/smux"
)

// tunnelSession and tunnelStream let TCP/TLS sessions use smux while QUIC
// sessions use native QUIC streams. Native streams keep their own loss and
// flow-control state, so one delayed flow doesn't pause the rest of the session.
type tunnelSession interface {
	Close() error
	IsClosed() bool
	NumStreams() int
	OpenStream() (tunnelStream, error)
	AcceptStream() (tunnelStream, error)
}

type tunnelStream interface {
	net.Conn
	CloseWrite() error
	WriteTo(io.Writer) (int64, error)
}

type smuxTunnelSession struct{ *smux.Session }

func (s *smuxTunnelSession) OpenStream() (tunnelStream, error)   { return s.Session.OpenStream() }
func (s *smuxTunnelSession) AcceptStream() (tunnelStream, error) { return s.Session.AcceptStream() }
