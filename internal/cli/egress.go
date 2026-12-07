package cli

import (
	"context"
	"errors"
	"flag"
	"fmt"
	"io"
	"net"
	"strings"
	"time"

	"github.com/cristiangirlea/adanext-exec/broker"
	"github.com/cristiangirlea/adanext-exec/internal/egress"
)

// egressCmd is "adanext-exec egress": the allowlist proxy a container job reaches the hosts it
// lists through, and nothing else. It is the binary's only network code, meant for a container
// of its own on the job's network, and it serves until it is stopped.
func egressCmd(ctx context.Context, args []string, stdout, stderr io.Writer) int {
	flags := flag.NewFlagSet("egress", flag.ContinueOnError)
	flags.SetOutput(stderr)
	listen := flags.String("listen", "127.0.0.1:3128", "the address to listen on")
	audit := flags.String("audit-dir", "", "the audit directory (default: the user's state directory)")
	var hosts []string
	flags.Func("host", "a host the job may reach, an exact name or *.domain (repeat)", func(h string) error {
		if err := egress.Check(h); err != nil {
			return err
		}
		hosts = append(hosts, h)
		return nil
	})
	if err := flags.Parse(args); err != nil {
		if errors.Is(err, flag.ErrHelp) {
			return 0
		}
		return ExitUsage
	}
	if flags.NArg() > 0 || len(hosts) == 0 {
		fmt.Fprintln(stderr, "adanext-exec egress: usage: egress [--listen ADDR] [--audit-dir DIR] --host HOST [--host HOST...]")
		return ExitUsage
	}
	dir := *audit
	if dir == "" {
		var err error
		if dir, err = auditDir(); err != nil {
			fmt.Fprintf(stderr, "adanext-exec egress: %v\n", err)
			return ExitCannotRun
		}
	}
	log := &broker.Audit{Dir: dir}
	l, err := net.Listen("tcp", *listen)
	if err != nil {
		fmt.Fprintf(stderr, "adanext-exec egress: %v\n", err)
		return ExitCannotRun
	}
	defer l.Close()
	// The first line proves the audit can be written before any connection is let through.
	if err := log.Connection(broker.Connection{Begin: time.Now(), Target: strings.Join(hosts, " "),
		Address: l.Addr().String(), Outcome: "listening"}); err != nil {
		fmt.Fprintf(stderr, "adanext-exec egress: %v\n", err)
		return ExitCannotRun
	}
	if _, err := fmt.Fprintln(stdout, egress.ReadyLine+l.Addr().String()+" for "+strings.Join(hosts, " ")); err != nil {
		return ExitCannotRun
	}
	if err := (&egress.Proxy{Hosts: hosts, Log: stderr, Audit: log.Connection}).Serve(ctx, l); err != nil {
		fmt.Fprintf(stderr, "adanext-exec egress: %v\n", err)
		return ExitCannotRun
	}
	return 0
}
