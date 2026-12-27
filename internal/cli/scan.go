package cli

import (
	"bufio"
	"context"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"flag"
	"fmt"
	"io"
	"os"
	"regexp"
	"sort"
	"strconv"
	"strings"
	"time"
	"unicode/utf8"

	"github.com/cristiangirlea/adanext-exec/broker"
)

type repetition struct {
	Shape string `json:"shape"`
	Count int    `json:"count"`
}

func scan(ctx context.Context, args []string, stdout, stderr io.Writer) int {
	const help = "usage: adanext-exec scan [--since Nd] [--audit-dir DIR]"
	fs := flag.NewFlagSet("scan", flag.ContinueOnError)
	fs.SetOutput(io.Discard) // Flag errors can quote private arguments.
	since := fs.String("since", "30d", "")
	var dir string
	fs.Func("audit-dir", "", func(value string) error {
		if value == "" {
			return errors.New("empty directory")
		}
		dir = value
		return nil
	})
	err := fs.Parse(args)
	if err == flag.ErrHelp {
		fmt.Fprintln(stdout, help)
		return 0
	}
	digits, ok := strings.CutSuffix(*since, "d")
	days, parseErr := strconv.ParseUint(digits, 10, 31)
	if err != nil || fs.NArg() != 0 || !ok || parseErr != nil || days == 0 {
		fmt.Fprintln(stderr, help)
		return ExitUsage
	}
	if dir == "" {
		dir, err = broker.DefaultAuditDir()
		if err != nil {
			fmt.Fprintln(stderr, "adanext-exec: audit directory unavailable")
			return ExitCannotRun
		}
	}
	rows, err := scanLogs(ctx, dir, time.Now().UTC().AddDate(0, 0, -int(days)))
	if errors.Is(err, context.Canceled) || errors.Is(err, context.DeadlineExceeded) {
		return ExitInterrupted
	}
	if errors.Is(err, errScanLimit) {
		fmt.Fprintln(stderr, "adanext-exec: audit scan limit exceeded")
		return ExitCannotRun
	}
	if err != nil {
		fmt.Fprintln(stderr, "adanext-exec: cannot read audit")
		return ExitCannotRun
	}
	if json.NewEncoder(stdout).Encode(rows) != nil {
		fmt.Fprintln(stderr, "adanext-exec: cannot write scan results")
		return ExitBrokerFailed
	}
	return 0
}

// Bounds include malformed rows and nonmatching directory entries. The byte
// limit is charged from each opened file's size before any read. A limit
// violation refuses the whole result rather than returning partial counts.
const (
	maxScanRow     = 1 << 20
	maxScanBytes   = 256 << 20
	maxScanEntries = 10000
	maxScanRows    = 200000
	maxScanShapes  = 100000
)

var errScanLimit = errors.New("audit scan limit exceeded")
var errScanChanged = errors.New("audit changed during scan")

type scanBudget struct {
	bytes         int64
	entries, rows int
}

func scanLogs(ctx context.Context, dir string, cutoff time.Time) ([]repetition, error) {
	result := []repetition{}
	if err := ctx.Err(); err != nil {
		return nil, err
	}
	abs, err := scanAbsolutePath(dir)
	if err != nil {
		return nil, err
	}
	root, err := openScanDirectory(abs)
	if errors.Is(err, os.ErrNotExist) {
		return result, nil
	}
	if err != nil {
		return nil, err
	}
	defer root.Close()
	counts := make(map[[sha256.Size]byte]int)
	var budget scanBudget
	for {
		if err := ctx.Err(); err != nil {
			return nil, err
		}
		entries, readErr := root.ReadDir(128)
		for _, entry := range entries {
			budget.entries++
			if budget.entries > maxScanEntries {
				return nil, errScanLimit
			}
			if err := ctx.Err(); err != nil {
				return nil, err
			}
			if _, err := time.Parse("2006-01-02.jsonl", entry.Name()); err != nil || !entry.Type().IsRegular() {
				continue
			}
			f, err := root.OpenLog(entry.Name())
			if errors.Is(err, os.ErrNotExist) {
				continue
			}
			if err != nil {
				return nil, err
			}
			err = scanLog(ctx, f, cutoff, counts, &budget)
			f.Close()
			if err != nil {
				return nil, err
			}
		}
		if readErr == io.EOF {
			break
		}
		if readErr != nil {
			return nil, readErr
		}
	}
	if err := ctx.Err(); err != nil {
		return nil, err
	}
	for hash, n := range counts {
		if n >= 2 {
			result = append(result, repetition{hex.EncodeToString(hash[:]), n})
		}
	}
	sort.Slice(result, func(i, j int) bool {
		if result[i].Count != result[j].Count {
			return result[i].Count > result[j].Count
		}
		return result[i].Shape < result[j].Shape
	})
	return result, nil
}

func scanLog(ctx context.Context, f *os.File, cutoff time.Time, counts map[[sha256.Size]byte]int, budget *scanBudget) error {
	info, err := f.Stat()
	if err != nil {
		return err
	}
	if !info.Mode().IsRegular() {
		return errScanPath
	}
	if info.Size() < 0 || info.Size() > maxScanBytes-budget.bytes {
		return errScanLimit
	}
	budget.bytes += info.Size()
	snapshot := &io.LimitedReader{R: f, N: info.Size()}
	r := bufio.NewReader(snapshot)
	var line []byte
	for {
		if err := ctx.Err(); err != nil {
			return err
		}
		fragment, err := r.ReadSlice('\n')
		if len(line) <= maxScanRow {
			line = append(line, fragment...)
		}
		if err == bufio.ErrBufferFull {
			continue
		}
		if err != nil && err != io.EOF {
			return err
		}
		if len(line) > 0 {
			budget.rows++
			if budget.rows > maxScanRows {
				return errScanLimit
			}
			if len(line) <= maxScanRow {
				countScanRow(line, cutoff, counts)
				if len(counts) > maxScanShapes {
					return errScanLimit
				}
			}
		}
		if err == io.EOF {
			if snapshot.N != 0 {
				return errScanChanged
			}
			return nil
		}
		line = line[:0]
	}
}

// Unlike json.Unmarshal into string, null is not a valid JSON string here.
type scanString string

func (s *scanString) UnmarshalJSON(b []byte) error {
	if len(b) == 0 || b[0] != '"' {
		return errors.New("invalid audit string")
	}
	return json.Unmarshal(b, (*string)(s))
}

type scanArgs []scanString

func (a *scanArgs) UnmarshalJSON(b []byte) error {
	// Historic shell rows may represent the absent argv list as null.
	// A null element within an argv array is still not a string.
	if string(b) == "null" {
		*a = nil
		return nil
	}
	if len(b) == 0 || b[0] != '[' {
		return errors.New("invalid audit arguments")
	}
	return json.Unmarshal(b, (*[]scanString)(a))
}

var scanTimeRE = regexp.MustCompile(`^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(?:\.\d{1,9})?(?:Z|\+00:00)$`)

func countScanRow(line []byte, cutoff time.Time, counts map[[sha256.Size]byte]int) {
	var row struct {
		Time                         scanString
		Outcome, Kind, Shell, Script scanString
		Args                         scanArgs
	}
	if !utf8.Valid(line) || json.Unmarshal(line, &row) != nil {
		return
	}
	if row.Kind != "" || row.Outcome != "exited" || !scanTimeRE.MatchString(string(row.Time)) {
		return
	}
	at, err := time.Parse(time.RFC3339Nano, string(row.Time))
	if err != nil || at.IsZero() || at.Before(cutoff) {
		return
	}
	var body string
	switch {
	case len(row.Args) >= 3 && row.Shell == "" && row.Script == "" && pythonExe(string(row.Args[0])) && row.Args[1] == "-c":
		body = string(row.Args[2])
	case len(row.Args) == 0 && (row.Shell == "sh" || row.Shell == "bash"):
		body = pythonHeredoc(string(row.Script))
	}
	if shape := pythonShape(body); shape != "" {
		counts[sha256.Sum256([]byte(shape))]++
	}
}
