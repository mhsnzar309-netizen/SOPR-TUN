package transport

import (
	"context"
	"crypto/tls"
	"errors"
	"fmt"
	"io"
	"net"
	"net/netip"
	"strconv"
	"sync"
	"sync/atomic"
	"time"

	"github.com/quic-go/quic-go"

	"neotunnel/internal/config"
	"neotunnel/internal/instance"
	"neotunnel/internal/tcptun"
)

const quicALPN = "sopr-tun/1"

func quicConfig() *quic.Config {
	c := &quic.Config{
		HandshakeIdleTimeout:           10 * time.Second,
		MaxIdleTimeout:                 45 * time.Second,
		KeepAlivePeriod:                15 * time.Second,
		MaxIncomingStreams:             1024,
		MaxIncomingUniStreams:          0,
		InitialStreamReceiveWindow:     2 << 20,
		MaxStreamReceiveWindow:         4 << 20,
		InitialConnectionReceiveWindow: 4 << 20,
		MaxConnectionReceiveWindow:     8 << 20,
	}
	if instance.LowMemory() {
		c.InitialStreamReceiveWindow = 128 << 10
		c.MaxStreamReceiveWindow = 512 << 10
		c.InitialConnectionReceiveWindow = 1 << 20
		c.MaxConnectionReceiveWindow = 4 << 20
	}
	return c
}

func quicClientTLS(sni string) *tls.Config {
	return &tls.Config{MinVersion: tls.VersionTLS13, ServerName: sni, NextProtos: []string{quicALPN}, InsecureSkipVerify: true} // the PSK handshake is bound to this TLS session's exporter.
}

func quicServerTLS(base *tls.Config) *tls.Config {
	c := base.Clone()
	c.MinVersion = tls.VersionTLS13
	c.NextProtos = []string{quicALPN}
	return c
}

// quicStreamConn presents a single QUIC stream as a net.Conn to the existing
// session multiplexer. Closing it also releases its one-session QUIC connection.
type quicStreamConn struct {
	*quic.Stream
	conn      *quic.Conn
	closeConn bool
	onClose   func()
	closeOnce sync.Once
}

func (c *quicStreamConn) LocalAddr() net.Addr  { return c.conn.LocalAddr() }
func (c *quicStreamConn) RemoteAddr() net.Addr { return c.conn.RemoteAddr() }
func (c *quicStreamConn) Close() error {
	c.Stream.CancelRead(0)
	err := c.CloseWrite()
	c.closeOnce.Do(func() {
		if c.onClose != nil {
			c.onClose()
		}
		if c.closeConn {
			err = errors.Join(err, c.conn.CloseWithError(0, "session closed"))
		}
	})
	return err
}

func (c *quicStreamConn) CloseWrite() error { return c.Stream.Close() }

func (c *quicStreamConn) WriteTo(w io.Writer) (int64, error) {
	return io.Copy(w, c.Stream)
}

// meteredQUICStream keeps the existing tunnel counters and rate limiter in
// the data path for every native QUIC stream.
type meteredQUICStream struct {
	*meter
	stream *quicStreamConn
}

func (s *meteredQUICStream) CloseWrite() error { return s.stream.CloseWrite() }
func (s *meteredQUICStream) WriteTo(w io.Writer) (int64, error) {
	return io.Copy(w, s.meter)
}

type quicTunnelSession struct {
	conn    *quic.Conn
	streams atomic.Int64
	ctr     *Counters
	lim     *limiter
}

func (s *quicTunnelSession) Close() error { return s.conn.CloseWithError(0, "session closed") }
func (s *quicTunnelSession) IsClosed() bool {
	select {
	case <-s.conn.Context().Done():
		return true
	default:
		return false
	}
}
func (s *quicTunnelSession) NumStreams() int { return int(s.streams.Load()) }
func (s *quicTunnelSession) stream(st *quic.Stream) tunnelStream {
	s.streams.Add(1)
	raw := &quicStreamConn{Stream: st, conn: s.conn, onClose: func() { s.streams.Add(-1) }}
	m := newMeter(raw)
	m.attach(s.ctr, s.lim)
	return &meteredQUICStream{meter: m, stream: raw}
}
func (s *quicTunnelSession) OpenStream() (tunnelStream, error) {
	ctx, cancel := context.WithTimeout(s.conn.Context(), dialTimeout)
	defer cancel()
	st, err := s.conn.OpenStreamSync(ctx)
	if err != nil {
		return nil, err
	}
	return s.stream(st), nil
}
func (s *quicTunnelSession) AcceptStream() (tunnelStream, error) {
	st, err := s.conn.AcceptStream(s.conn.Context())
	if err != nil {
		return nil, err
	}
	return s.stream(st), nil
}

func (g *group) dialQUIC(port uint16, timeout time.Duration) (tunnelSession, error) {
	s := g.spec
	addr := net.JoinHostPort(s.Remote.String(), strconv.Itoa(int(port)))
	ctx, cancel := context.WithTimeout(context.Background(), timeout)
	defer cancel()
	conn, err := quic.DialAddr(ctx, addr, quicClientTLS(s.SNI), quicConfig())
	if err != nil {
		return nil, fmt.Errorf("QUIC to %s: %w", addr, err)
	}
	st, err := conn.OpenStreamSync(ctx)
	if err != nil {
		conn.CloseWithError(0, "stream unavailable")
		return nil, err
	}
	raw := &quicStreamConn{Stream: st, conn: conn, closeConn: true}
	state := conn.ConnectionState().TLS
	ekm, err := state.ExportKeyingMaterial(ekmLabel, nil, 32)
	if err != nil {
		raw.Close()
		return nil, err
	}
	raw.SetDeadline(time.Now().Add(handshakeTimeout))
	m := newMeter(raw)
	m.attach(g.ctr, g.lim)
	if _, err := m.Write(preamble(s.Tunnel, "")); err != nil {
		raw.Close()
		return nil, err
	}
	k, err := tcptun.NewStreamKeys(purpose(s.Kind, "", ekm), s.Secret, s.Tunnel, "", s.Side)
	if err != nil {
		raw.Close()
		return nil, err
	}
	_, err = k.Dial(m)
	if err != nil {
		raw.Close()
		if errors.Is(err, tcptun.ErrAuth) {
			return nil, fmt.Errorf("%s does not hold this tunnel's secret: %w", addr, err)
		}
		return nil, fmt.Errorf("QUIC session handshake with %s: %w", addr, err)
	}
	raw.SetDeadline(time.Time{})
	raw.closeConn = false
	if err := raw.CloseWrite(); err != nil {
		conn.CloseWithError(0, "authentication stream failed")
		return nil, err
	}
	return &quicTunnelSession{conn: conn, ctr: g.ctr, lim: g.lim}, nil
}

func (h *Hub) syncQUICListenersLocked() error {
	want := map[uint16]bool{}
	for _, g := range h.all() {
		if !g.spec.Dial && g.spec.Kind == config.KindStreamQUIC {
			for _, p := range g.spec.PortList() {
				want[p] = true
			}
		}
	}
	for p, l := range h.quic {
		if !want[p] {
			l.Close()
			delete(h.quic, p)
		}
	}
	if len(want) == 0 {
		return nil
	}
	base, err := h.serverConfig()
	if err != nil {
		return err
	}
	var errs []error
	for p := range want {
		if h.quic[p] != nil {
			continue
		}
		l, err := quic.ListenAddr(net.JoinHostPort("", strconv.Itoa(int(p))), quicServerTLS(base), quicConfig())
		if err != nil {
			errs = append(errs, fmt.Errorf("QUIC listener on UDP %d: %w", p, err))
			continue
		}
		h.quic[p] = l
		go h.serveQUIC(l)
	}
	return errors.Join(errs...)
}

func (h *Hub) serveQUIC(l *quic.Listener) {
	for {
		conn, err := l.Accept(context.Background())
		if err != nil {
			return
		}
		go h.acceptQUIC(conn)
	}
}

func (h *Hub) acceptQUIC(conn *quic.Conn) {
	ctx, cancel := context.WithTimeout(conn.Context(), handshakeTimeout)
	defer cancel()
	st, err := conn.AcceptStream(ctx)
	if err != nil {
		conn.CloseWithError(0, "session stream missing")
		return
	}
	c := &quicStreamConn{Stream: st, conn: conn, closeConn: true}
	state := conn.ConnectionState().TLS
	ekm, err := state.ExportKeyingMaterial(ekmLabel, nil, 32)
	if err != nil {
		c.Close()
		return
	}
	c.SetDeadline(time.Now().Add(handshakeTimeout))
	m := newMeter(c)
	if !h.accept(m, m, c, ekm, config.KindStreamQUIC) {
		c.Close()
	}
}

func quicRemoteIP(addr net.Addr) netip.Addr {
	switch a := addr.(type) {
	case *net.UDPAddr:
		if ip, ok := netip.AddrFromSlice(a.IP); ok {
			return ip.Unmap()
		}
	case *net.TCPAddr:
		if ip, ok := netip.AddrFromSlice(a.IP); ok {
			return ip.Unmap()
		}
	}
	return netip.Addr{}
}
