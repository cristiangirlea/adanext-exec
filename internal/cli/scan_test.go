package cli

import (
	"context"
	"encoding/json"
	"os"
	"path/filepath"
	"regexp"
	"strings"
	"testing"
	"time"
)

func TestScan(t *testing.T) {
	dir := t.TempDir()
	now := time.Now().UTC()
	row := func(age int, outcome string, args []string, shell, script string) string {
		b, err := json.Marshal(map[string]any{"time": now.AddDate(0, 0, -age).Format(time.RFC3339Nano), "outcome": outcome, "args": args, "shell": shell, "script": script})
		if err != nil {
			t.Fatal(err)
		}
		return string(b) + "\n"
	}
	argv := func(body string) string { return row(0, "exited", []string{"python", "-c", body}, "", "") }
	body := "read2('private/path', 42)"
	one := argv(body)
	data := "private torn\n" + one + row(0, "exited", []string{"C:\\bin\\PY.EXE", "-c", "read2 ( \"a\\\"b\" ,1 )"}, "", "") +
		row(0, "exited", nil, "bash", "/bin/python3 - <<'PY'\nread2('a\\'b',2)\nPY\n") +
		row(3, "exited", nil, "sh", "py <<EOF\n"+body+"\nEOF") +
		argv("read3('x',1)") + argv("read3('y',3)") + argv("f(1)") + argv("f(2)") + argv("f('1')") +
		row(31, "exited", []string{"python", "-c", body}, "", "") +
		row(0, "refused", []string{"python", "-c", body}, "", "") +
		row(0, "exited", []string{"python", "file.py", "-c", body}, "", "") +
		row(0, "exited", nil, "bash", "python <<PY\n"+body+"\nPY\necho private") +
		row(0, "exited", nil, "sh", "python <<PY\n"+body+"\nOTHER") +
		strings.Replace(one, now.Format(time.RFC3339Nano), "invalid", 1) + one[:len(one)/2]
	write := func(name, content string) {
		if err := os.WriteFile(filepath.Join(dir, name), []byte(content), 0600); err != nil {
			t.Fatal(err)
		}
	}
	write("2000-01-01.jsonl", strings.Repeat("x", 1<<20+1)+"\n"+data)
	write("2000-02-31.jsonl", one)
	write("other.jsonl", one)
	if err := os.Symlink(filepath.Join(dir, "2000-01-01.jsonl"), filepath.Join(dir, "2000-01-02.jsonl")); err != nil {
		t.Log("symlink unavailable", err)
	}
	for _, tc := range []struct {
		flags []string
		count int
	}{{nil, 4}, {[]string{"--since", "2d"}, 3}} {
		code, out, diag := main(t, context.Background(), "", "", append([]string{"scan", "--audit-dir", dir}, tc.flags...)...)
		var got []struct {
			Shape string `json:"shape"`
			Count int    `json:"count"`
		}
		if code != 0 || diag != "" || json.Unmarshal([]byte(out), &got) != nil || len(got) != 3 || got[0].Count != tc.count || got[1].Count != 2 || got[2].Count != 2 || got[1].Shape >= got[2].Shape {
			t.Fatalf("scan: %d %q %q", code, out, diag)
		}
		for _, r := range got {
			if !regexp.MustCompile("^[0-9a-f]{64}$").MatchString(r.Shape) {
				t.Fatal("invalid fingerprint")
			}
		}
		if b, _ := json.Marshal(got); string(b) != strings.TrimSpace(out) {
			t.Fatal("unexpected output fields")
		}
	}
}

func TestScanDefaultDirectory(t *testing.T) {
	base := t.TempDir()
	for _, key := range []string{"HOME", "XDG_STATE_HOME", "LocalAppData"} {
		t.Setenv(key, base)
	}
	code, out, diag := main(t, context.Background(), "", "", "scan")
	if code != 0 || out != "[]\n" || diag != "" {
		t.Fatalf("default: %d %q %q", code, out, diag)
	}
	if entries, err := os.ReadDir(base); err != nil || len(entries) != 0 {
		t.Fatal("scan changed the temporary state directory")
	}
}

func TestScanSyntax(t *testing.T) {
	for _, body := range []string{"f('unfinished)", "f(1.5)", "f(.5)", "f(f'{value}')", "f(0xff)", "f('''x''')"} {
		if pythonShape(body) != "" {
			t.Error("accepted unsupported Python syntax")
		}
	}
	for _, script := range []string{"python <<'X\"\nf(1)\nX", "python <<X\nf('$HOME')\nX", "echo python <<X\nf(1)\nX"} {
		if pythonHeredoc(script) != "" {
			t.Error("accepted ambiguous shell input")
		}
	}
	if pythonHeredoc("python3 << \"END\"\r\nf(1)\r\nEND") != "f(1)\n" {
		t.Error("missed double-quoted delimiter")
	}
}

func TestScanUsageAndEmpty(t *testing.T) {
	dir := t.TempDir()
	private := filepath.Join(t.TempDir(), "private")
	if err := os.WriteFile(private, nil, 0600); err != nil {
		t.Fatal(err)
	}
	code, out, diag := main(t, context.Background(), "", "", "scan", "--audit-dir", private)
	if code != ExitCannotRun || out != "" || strings.Contains(diag, "private") {
		t.Fatalf("read error: %d %q %q", code, out, diag)
	}
	for _, s := range []string{"0d", "-1d", "1.5d", "1h", "private", "999999999999999999999d"} {
		code, out, diag := main(t, context.Background(), "", "", "scan", "--audit-dir", dir, "--since", s)
		if code != ExitUsage || out != "" || strings.Contains(diag, "private") || strings.Contains(diag, dir) {
			t.Fatalf("usage: %d %q %q", code, out, diag)
		}
	}
	for _, path := range []string{dir, filepath.Join(dir, "missing")} {
		code, out, diag := main(t, context.Background(), "", "", "scan", "--audit-dir", path)
		if code != 0 || out != "[]\n" || diag != "" {
			t.Fatalf("empty: %d %q %q", code, out, diag)
		}
	}
}
