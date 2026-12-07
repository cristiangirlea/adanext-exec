package cli

import (
	"bufio"
	"bytes"
	"context"
	"io"
	"net"
	"net/http"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/cristiangirlea/adanext-exec/internal/egress"
)

type lockedBuffer struct {
	mu sync.Mutex
	b  bytes.Buffer
}

func (l *lockedBuffer) Write(p []byte) (int, error) {
	l.mu.Lock()
	defer l.mu.Unlock()
	return l.b.Write(p)
}

func (l *lockedBuffer) String() string {
	l.mu.Lock()
	defer l.mu.Unlock()
	return l.b.String()
}

func TestEgressRefusesBadArguments(t *testing.T) {
	setup(t)
	for _, args := range [][]string{nil, {"--host", "*.com"}, {"--host", "10.0.0.1"}, {"--host", "api.example.com", "extra"}, {"--listen", "127.0.0.1:0"}} {
		var stderr bytes.Buffer
		if code := Main(context.Background(), append([]string{"egress"}, args...), nil, io.Discard, &stderr); code != ExitUsage {
			t.Errorf("egress %q: code %d, want %d; %s", args, code, ExitUsage, stderr.String())
		}
	}
}

func TestEgressRefusesToRunElevated(t *testing.T) {
	e := setup(t)
	isElevated = func() bool { return true }
	defer func() { isElevated = func() bool { return false } }()
	var stdout, stderr bytes.Buffer
	code := Main(context.Background(), []string{"egress", "--listen", "127.0.0.1:0", "--host", "api.example.com"}, nil, &stdout, &stderr)
	if code != ExitCannotRun || stdout.Len() > 0 || !strings.Contains(stderr.String(), "elevated") {
		t.Fatalf("code %d, stdout %q, stderr %q; want 126 and no proxy", code, stdout.String(), stderr.String())
	}
	if lines := auditLines(t, e.audit); len(lines) != 0 {
		t.Fatalf("audit %v", lines)
	}
}

func TestEgressWithoutAnAuditDoesNotListen(t *testing.T) {
	setup(t)
	// A file where the audit directory should be: no line can be written.
	blocked := filepath.Join(t.TempDir(), "file")
	if err := os.WriteFile(blocked, nil, 0o600); err != nil {
		t.Fatal(err)
	}
	var stdout, stderr bytes.Buffer
	code := Main(context.Background(), []string{"egress", "--listen", "127.0.0.1:0", "--audit-dir", blocked, "--host", "api.example.com"}, nil, &stdout, &stderr)
	if code != ExitCannotRun || stdout.Len() > 0 {
		t.Fatalf("code %d, stdout %q, stderr %q; want 126 and no ready line", code, stdout.String(), stderr.String())
	}
}

func TestEgressServesAndAuditsUntilStopped(t *testing.T) {
	e := setup(t)
	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	var stdout, stderr lockedBuffer
	done := make(chan int, 1)
	go func() {
		done <- Main(ctx, []string{"egress", "--listen", "127.0.0.1:0", "--host", "api.example.com", "--host", "*.example.net"}, nil, &stdout, &stderr)
	}()
	var addr string
	for deadline := time.Now().Add(10 * time.Second); ; time.Sleep(10 * time.Millisecond) {
		if line, ok := strings.CutPrefix(stdout.String(), egress.ReadyLine); ok {
			addr, _, _ = strings.Cut(line, " ")
			break
		}
		if time.Now().After(deadline) {
			t.Fatalf("no ready line: %q, %q", stdout.String(), stderr.String())
		}
	}
	if !strings.HasSuffix(strings.TrimSpace(stdout.String()), " for api.example.com *.example.net") {
		t.Fatalf("ready line %q", stdout.String())
	}
	// A host it does not list is refused without any lookup, so no network is needed here.
	c, err := net.Dial("tcp", addr)
	if err != nil {
		t.Fatal(err)
	}
	defer c.Close()
	c.SetDeadline(time.Now().Add(10 * time.Second))
	io.WriteString(c, "CONNECT other.example.com:443 HTTP/1.1\r\nHost: other.example.com:443\r\n\r\n")
	resp, err := http.ReadResponse(bufio.NewReader(c), nil)
	if err != nil || resp.StatusCode != http.StatusForbidden {
		t.Fatalf("answer %v, %v; want 403", resp, err)
	}
	cancel()
	select {
	case code := <-done:
		if code != 0 {
			t.Fatalf("code %d; %s", code, stderr.String())
		}
	case <-time.After(10 * time.Second):
		t.Fatal("egress did not stop")
	}
	if !strings.Contains(stderr.String(), `refused "other.example.com:443": the job does not list this host`) {
		t.Fatalf("stderr %q", stderr.String())
	}
	lines := auditLines(t, e.audit)
	if len(lines) != 2 {
		t.Fatalf("audit %v, want a listening and a refused line", lines)
	}
	if l := lines[0]; l["kind"] != "connection" || l["outcome"] != "listening" || l["address"] != addr || l["target"] != "api.example.com *.example.net" {
		t.Errorf("first line %v", l)
	}
	if l := lines[1]; l["kind"] != "connection" || l["outcome"] != "refused" || l["target"] != "other.example.com:443" || l["reason"] != "the job does not list this host" {
		t.Errorf("second line %v", l)
	}
}
