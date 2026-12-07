package egress

import (
	"context"
	"errors"
	"io"
	"net"
	"net/http"
	"net/netip"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/cristiangirlea/adanext-exec/broker"
)

// recorder keeps the audit's connections.
type recorder struct {
	mu   sync.Mutex
	got  []broker.Connection
	seen chan broker.Connection
}

func newRecorder() *recorder { return &recorder{seen: make(chan broker.Connection, 256)} }

func (r *recorder) audit(c broker.Connection) error {
	r.mu.Lock()
	r.got = append(r.got, c)
	r.mu.Unlock()
	r.seen <- c
	return nil
}

// wait returns the first connection with outcome, or fails after ten seconds.
func (r *recorder) wait(t *testing.T, outcome string) broker.Connection {
	t.Helper()
	timeout := time.After(10 * time.Second)
	for {
		select {
		case c := <-r.seen:
			if c.Outcome == outcome {
				return c
			}
		case <-timeout:
			t.Fatalf("no %s line", outcome)
		}
	}
}

// serve runs p on loopback; stop ends it and returns Serve's error.
func serve(t *testing.T, p *Proxy) (addr string, stop func() error) {
	t.Helper()
	l, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	ctx, cancel := context.WithCancel(context.Background())
	served := make(chan error, 1)
	go func() { served <- p.Serve(ctx, l) }()
	var once sync.Once
	var serr error
	stop = func() error {
		once.Do(func() {
			cancel()
			select {
			case serr = <-served:
			case <-time.After(10 * time.Second):
				serr = errors.New("Serve did not return")
			}
		})
		return serr
	}
	t.Cleanup(func() { stop() })
	return l.Addr().String(), stop
}

func public8888(context.Context, string) ([]netip.Addr, error) {
	return []netip.Addr{netip.MustParseAddr("8.8.8.8")}, nil
}

// unanswered reports whether the proxy closes c without a byte of answer.
func unanswered(t *testing.T, c net.Conn) bool {
	t.Helper()
	c.SetDeadline(time.Now().Add(10 * time.Second))
	got, err := io.ReadAll(c)
	if ne, ok := err.(net.Error); ok && ne.Timeout() {
		t.Fatal("the proxy keeps the connection open")
	}
	return len(got) == 0
}

func TestProxyTurnsAwayClientsOverTheLimit(t *testing.T) {
	release := make(chan struct{})
	entered := make(chan struct{}, clientLimit)
	rec := newRecorder()
	addr, _ := serve(t, &Proxy{Hosts: []string{"api.example.com"}, Audit: rec.audit,
		Resolve: func(ctx context.Context, _ string) ([]netip.Addr, error) {
			entered <- struct{}{}
			select {
			case <-release:
			case <-ctx.Done():
			}
			return nil, errors.New("released")
		},
	})
	defer close(release)
	request := "CONNECT api.example.com:443 HTTP/1.1\r\nHost: api.example.com:443\r\n\r\n"
	for range clientLimit {
		c, err := net.Dial("tcp", addr)
		if err != nil {
			t.Fatal(err)
		}
		defer c.Close()
		io.WriteString(c, request)
	}
	for range clientLimit {
		select {
		case <-entered:
		case <-time.After(10 * time.Second):
			t.Fatal("the first clients are not all being served")
		}
	}
	c, err := net.Dial("tcp", addr)
	if err != nil {
		t.Fatal(err)
	}
	defer c.Close()
	io.WriteString(c, request)
	if !unanswered(t, c) {
		t.Fatal("a client over the limit got an answer")
	}
	if r := rec.wait(t, "refused"); r.Reason != "too many clients at once" || r.Target != "" {
		t.Fatalf("refused %+v", r)
	}
}

func TestProxyClosesAClientThatSendsNoRequest(t *testing.T) {
	old := requestTime
	requestTime = 200 * time.Millisecond
	defer func() { requestTime = old }()
	rec := newRecorder()
	addr, _ := serve(t, &Proxy{Hosts: []string{"api.example.com"}, Audit: rec.audit})
	c, err := net.Dial("tcp", addr)
	if err != nil {
		t.Fatal(err)
	}
	defer c.Close()
	io.WriteString(c, "CONNECT api.exa")
	if !unanswered(t, c) {
		t.Fatal("half a request got an answer")
	}
	if r := rec.wait(t, "refused"); r.Reason != "no request read" {
		t.Fatalf("refused %+v", r)
	}
}

func TestProxyGivesUpOnADialThatHangs(t *testing.T) {
	old := dialTime
	dialTime = 200 * time.Millisecond
	defer func() { dialTime = old }()
	addr, _ := serve(t, &Proxy{Hosts: []string{"api.example.com"}, Resolve: public8888,
		Dial: func(ctx context.Context, _, _ string) (net.Conn, error) {
			<-ctx.Done()
			return nil, ctx.Err()
		},
	})
	start := time.Now()
	if got := status(t, addr, "CONNECT api.example.com:443 HTTP/1.1\r\nHost: api.example.com:443\r\n\r\n"); got != http.StatusBadGateway {
		t.Fatalf("status %d, want 502", got)
	}
	if d := time.Since(start); d > 5*time.Second {
		t.Fatalf("answered after %s", d)
	}
}

// lateHost is a host that reads everything, then answers "late" and closes.
func lateHost(t *testing.T) string {
	t.Helper()
	l, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { l.Close() })
	go func() {
		for {
			c, err := l.Accept()
			if err != nil {
				return
			}
			go func() {
				defer c.Close()
				io.Copy(io.Discard, c)
				io.WriteString(c, "late")
			}()
		}
	}()
	return l.Addr().String()
}

func TestProxyKeepsAHalfClosedTunnelOpen(t *testing.T) {
	host := lateHost(t)
	rec := newRecorder()
	addr, _ := serve(t, &Proxy{Hosts: []string{"api.example.com"}, Audit: rec.audit, Resolve: public8888,
		Dial: func(ctx context.Context, network, _ string) (net.Conn, error) {
			return (&net.Dialer{}).DialContext(ctx, network, host)
		},
	})
	resp, c, br := connect(t, addr, "CONNECT api.example.com:443 HTTP/1.1\r\nHost: api.example.com:443\r\n\r\n")
	if resp.StatusCode != http.StatusOK {
		t.Fatalf("status %d", resp.StatusCode)
	}
	io.WriteString(c, "ab")
	// The client is done sending; the host still has its answer to give.
	c.(*net.TCPConn).CloseWrite()
	got, err := io.ReadAll(br)
	if err != nil || string(got) != "late" {
		t.Fatalf("after closing its half the client got %q, %v", got, err)
	}
	if cl := rec.wait(t, "closed"); cl.Sent != 2 || cl.Received != 4 {
		t.Fatalf("closed %+v, want 2 bytes sent and 4 received", cl)
	}
}

func TestProxyAuditsATunnelEndedByStop(t *testing.T) {
	upstream, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	defer upstream.Close()
	go func() {
		if c, err := upstream.Accept(); err == nil {
			defer c.Close()
			io.Copy(io.Discard, c)
		}
	}()
	rec := newRecorder()
	addr, stop := serve(t, &Proxy{Hosts: []string{"api.example.com"}, Audit: rec.audit, Resolve: public8888,
		Dial: func(ctx context.Context, network, _ string) (net.Conn, error) {
			return (&net.Dialer{}).DialContext(ctx, network, upstream.Addr().String())
		},
	})
	if resp, _, _ := connect(t, addr, "CONNECT api.example.com:443 HTTP/1.1\r\nHost: api.example.com:443\r\n\r\n"); resp.StatusCode != http.StatusOK {
		t.Fatalf("status %d", resp.StatusCode)
	}
	rec.wait(t, "opened")
	if err := stop(); err != nil {
		t.Fatal(err)
	}
	// Serve returns only once every handler is done, so its closed line is already there.
	rec.mu.Lock()
	defer rec.mu.Unlock()
	if last := rec.got[len(rec.got)-1]; last.Outcome != "closed" {
		t.Fatalf("audit %+v ends without a closed line", rec.got)
	}
}

func TestProxyKeepsSecretsOutOfItsLog(t *testing.T) {
	token := "ghp_" + strings.Repeat("a", 36)
	log := &syncBuffer{}
	rec := newRecorder()
	addr, _ := serve(t, &Proxy{Hosts: []string{"api.example.com"}, Log: log, Audit: rec.audit})
	for _, request := range []string{
		"CONNECT / HTTP/1.1\r\nHost: " + token + "@other.example.com:443\r\n\r\n",
		"CONNECT " + token + ":443 HTTP/1.1\r\nHost: x\r\n\r\n",
		// A token across the cut is taken out before the line is cut.
		"CONNECT " + strings.Repeat("a", targetLimit-10) + "." + token + ":443 HTTP/1.1\r\nHost: x\r\n\r\n",
	} {
		status(t, addr, request)
		r := rec.wait(t, "refused")
		if strings.Contains(r.Target, "ghp_") {
			t.Errorf("audit target %q keeps the token", r.Target)
		}
	}
	if strings.Contains(log.String(), "ghp_") {
		t.Fatalf("log keeps the token: %q", log.String())
	}
}
