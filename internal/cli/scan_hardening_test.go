package cli

import (
	"context"
	"crypto/sha256"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

func TestScanRejectsNonLocalPathSyntaxBeforeLookup(t *testing.T) {
	// This is a purely lexical test: no network or device path is ever passed to an FS call.
	for _, path := range []string{`\\host\share\audit`, `//host/share/audit`, `/\host/share`, `\\?\UNC\host\share`, `\\.\device`, `C:relative`, `\rooted`, `C:\local\..\audit`, `C:\local\file:stream`, `C:\local\trailing.`, `C:\local\trailing `} {
		if scanLocalPath(path, true) {
			t.Errorf("accepted nonlocal or ambiguous syntax: %q", path)
		}
	}
	for _, path := range []string{`C:\local\audit`, `D:/local/audit`, `relative/audit`} {
		if !scanLocalPath(path, true) {
			t.Errorf("rejected local syntax: %q", path)
		}
	}
	for _, path := range []string{`//network/share`, `\\network\share`, `relative/../audit`} {
		if scanLocalPath(path, false) {
			t.Errorf("accepted ambiguous Unix syntax: %q", path)
		}
	}
}

func TestScanStrictUTCAndArgvStrings(t *testing.T) {
	cutoff := time.Date(2026, 1, 1, 0, 0, 0, 0, time.UTC)
	count := map[[sha256.Size]byte]int{}
	for _, stamp := range []string{"2026-01-02T03:04:05Z", "2026-01-02T03:04:05.123456789+00:00"} {
		countScanRow([]byte(fmt.Sprintf(`{"time":%q,"outcome":"exited","args":["python","-c","print(1)","extra"]}`, stamp)), cutoff, count)
	}
	for _, stamp := range []string{"2026-01-02T3:04:05Z", "2026-01-02T03:04:05,123Z", "2026-01-02T03:04:05+01:00", "2026-01-02T03:04:05-00:00", "2026-01-02T03:04:05.1234567890Z"} {
		countScanRow([]byte(fmt.Sprintf(`{"time":%q,"outcome":"exited","args":["python","-c","print(2)"]}`, stamp)), cutoff, count)
	}
	for _, arg := range []string{"null", "false", "1", "{}", "[]"} {
		countScanRow([]byte(`{"time":"2026-01-02T03:04:05Z","outcome":"exited","args":["python","-c","print(3)",`+arg+`]}`), cutoff, count)
	}
	// An absent or historical null argv list is allowed for a shell row only.
	countScanRow([]byte(`{"time":"2026-01-02T03:04:05Z","outcome":"exited","args":null,"shell":"bash","script":"python <<'PY'\nprint(7)\nPY\n"}`), cutoff, count)
	if len(count) != 1 {
		t.Fatalf("unexpected shapes: %d", len(count))
	}
	for _, n := range count {
		if n != 3 {
			t.Fatalf("want 3 valid UTC/string rows, got %d", n)
		}
	}
}

func TestScanBudgetRefusesRatherThanReturnsPartial(t *testing.T) {
	dir := t.TempDir()
	path := filepath.Join(dir, "2000-01-01.jsonl")
	f, err := os.Create(path)
	if err != nil {
		t.Fatal(err)
	}
	if err = f.Truncate(maxScanBytes + 1); err != nil {
		f.Close()
		t.Fatal(err)
	}
	f.Close()
	code, out, diag := main(t, context.Background(), "", "", "scan", "--audit-dir", dir)
	if code != ExitCannotRun || out != "" || !strings.Contains(diag, "limit exceeded") || strings.Contains(diag, dir) {
		t.Fatalf("budget result: code=%d output=%q diag=%q", code, out, diag)
	}
	// Logical row count is independently bounded, including malformed rows.
	f, err = os.OpenFile(path, os.O_WRONLY|os.O_TRUNC, 0600)
	if err != nil {
		t.Fatal(err)
	}
	if _, err = f.WriteString("malformed\n"); err != nil {
		f.Close()
		t.Fatal(err)
	}
	f.Close()
	f, err = os.Open(path)
	if err != nil {
		t.Fatal(err)
	}
	defer f.Close()
	counts := map[[sha256.Size]byte]int{}
	if err := scanLog(context.Background(), f, time.Time{}, counts, &scanBudget{rows: maxScanRows}); !errors.Is(err, errScanLimit) {
		t.Fatalf("row budget: %v", err)
	}
}

func TestScanPinnedDirectoryCannotBeRedirected(t *testing.T) {
	dir := t.TempDir()
	original := filepath.Join(dir, "audit")
	replacement := filepath.Join(dir, "replacement")
	for _, p := range []string{original, replacement} {
		if err := os.Mkdir(p, 0700); err != nil {
			t.Fatal(err)
		}
	}
	name := "2000-01-01.jsonl"
	if err := os.WriteFile(filepath.Join(original, name), []byte("original"), 0600); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(replacement, name), []byte("replacement"), 0600); err != nil {
		t.Fatal(err)
	}
	abs, err := scanAbsolutePath(original)
	if err != nil {
		t.Fatal(err)
	}
	root, err := openScanDirectory(abs)
	if err != nil {
		t.Fatal(err)
	}
	defer root.Close()
	// Where renaming an open directory is permitted, the pinned root must still
	// see the original file, not a new directory at the old string pathname.
	if err := os.Rename(original, filepath.Join(dir, "parked")); err != nil {
		t.Skipf("open directory rename unavailable: %v", err)
	}
	if err := os.Rename(replacement, original); err != nil {
		t.Fatal(err)
	}
	f, err := root.OpenLog(name)
	if err != nil {
		t.Fatal(err)
	}
	defer f.Close()
	info, err := f.Stat()
	if err != nil || info.Size() != int64(len("original")) {
		t.Fatalf("redirected scan root: %v, %v", info, err)
	}
}

func TestScanSnapshotAndCancellation(t *testing.T) {
	dir := t.TempDir()
	path := filepath.Join(dir, "2000-01-01.jsonl")
	if err := os.WriteFile(path, []byte("{}\n"), 0600); err != nil {
		t.Fatal(err)
	}
	f, err := os.Open(path)
	if err != nil {
		t.Fatal(err)
	}
	defer f.Close()
	// A short read relative to the captured size must not be a successful scan.
	if _, err = f.Seek(1, 0); err != nil {
		t.Fatal(err)
	}
	if err := scanLog(context.Background(), f, time.Time{}, map[[sha256.Size]byte]int{}, &scanBudget{}); !errors.Is(err, errScanChanged) {
		t.Fatalf("short snapshot: %v", err)
	}
	ctx, cancel := context.WithCancel(context.Background())
	cancel()
	if got, err := scanLogs(ctx, dir, time.Time{}); got != nil || !errors.Is(err, context.Canceled) {
		t.Fatalf("cancel: %v,%v", got, err)
	}
}

func TestScanConservativePythonBodies(t *testing.T) {
	for _, body := range []string{`print(f'{value}')`, `print(fr"{value}")`, `print(1e2)`, `print(1.5)`, `print(.5)`, `print('''private''')`} {
		if pythonShape(body) != "" {
			t.Error("accepted unsupported Python literal")
		}
	}
	body := `print('a\\b', 42)`
	if pythonHeredoc("python <<END\n"+body+"\nEND\n") != "" {
		t.Error("accepted shell backslash expansion in unquoted heredoc")
	}
	if got := pythonShape(pythonHeredoc("python <<'END'\n" + body + "\nEND\n")); got == "" || got != pythonShape(body) {
		t.Fatal("quoted simple heredoc lost literal identity")
	}
}
