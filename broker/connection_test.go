package broker

import (
	"encoding/json"
	"errors"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

func TestConnectionLineGoesToTheDayFile(t *testing.T) {
	dir := filepath.Join(t.TempDir(), "audit")
	a := &Audit{Dir: dir}
	begin := time.Date(2026, 12, 7, 23, 30, 0, 0, time.FixedZone("east", 2*3600))
	if err := a.Connection(Connection{Begin: begin, Target: "api.example.com:443", Address: "8.8.8.8:443",
		Outcome: "closed", Duration: 1500 * time.Millisecond, Sent: 10, Received: 20}); err != nil {
		t.Fatal(err)
	}
	// The day is the begin's in UTC.
	data, err := os.ReadFile(filepath.Join(dir, "2026-12-07.jsonl"))
	if err != nil {
		t.Fatal(err)
	}
	var line map[string]any
	if err := json.Unmarshal(data, &line); err != nil {
		t.Fatalf("%q: %v", data, err)
	}
	want := map[string]any{"time": "2026-12-07T21:30:00Z", "kind": "connection", "target": "api.example.com:443",
		"address": "8.8.8.8:443", "outcome": "closed", "duration_ms": 1500.0, "bytes_sent": 10.0, "bytes_received": 20.0}
	for k, v := range want {
		if line[k] != v {
			t.Errorf("%s = %v, want %v", k, line[k], v)
		}
	}
	if len(line) != len(want) {
		t.Errorf("line %v has other fields", line)
	}
}

func TestConnectionLinesLeaveOutWhatTheyDoNotHave(t *testing.T) {
	dir := t.TempDir()
	a := &Audit{Dir: dir}
	begin := time.Now()
	for _, c := range []Connection{
		{Begin: begin, Target: "a.example.com b.example.com", Address: "0.0.0.0:3128", Outcome: "listening"},
		{Begin: begin, Target: "other.example.com:443", Outcome: "refused", Reason: "the job does not list this host"},
		{Begin: begin, Outcome: "refused", Reason: "too many clients at once"},
		{Begin: begin, Target: "api.example.com:443", Address: "8.8.8.8:443", Outcome: "opened"},
	} {
		if err := a.Connection(c); err != nil {
			t.Fatal(err)
		}
	}
	files, _ := filepath.Glob(filepath.Join(dir, "*.jsonl"))
	if len(files) != 1 {
		t.Fatalf("files %v", files)
	}
	data, _ := os.ReadFile(files[0])
	want := [][]string{
		{"time", "kind", "target", "address", "outcome"},
		{"time", "kind", "target", "outcome", "reason"},
		{"time", "kind", "target", "outcome", "reason"},
		{"time", "kind", "target", "address", "outcome"},
	}
	lines := strings.Split(strings.TrimSpace(string(data)), "\n")
	if len(lines) != len(want) {
		t.Fatalf("lines %q", lines)
	}
	for i, l := range lines {
		var m map[string]any
		if err := json.Unmarshal([]byte(l), &m); err != nil {
			t.Fatal(err)
		}
		if len(m) != len(want[i]) {
			t.Errorf("line %d %v, want only %v", i, m, want[i])
		}
		for _, k := range want[i] {
			if _, ok := m[k]; !ok {
				t.Errorf("line %d %v lacks %s", i, m, k)
			}
		}
	}
}

func TestConnectionTargetIsRedacted(t *testing.T) {
	dir := t.TempDir()
	a := &Audit{Dir: dir}
	secret := "ghp_" + strings.Repeat("a", 36)
	if err := a.Connection(Connection{Begin: time.Now(), Target: secret + "@api.example.com:443", Outcome: "refused", Reason: "x"}); err != nil {
		t.Fatal(err)
	}
	files, _ := filepath.Glob(filepath.Join(dir, "*.jsonl"))
	if len(files) != 1 {
		t.Fatalf("files %v", files)
	}
	data, _ := os.ReadFile(files[0])
	if strings.Contains(string(data), secret) {
		t.Fatalf("line keeps the token: %s", data)
	}
}

func TestConnectionWithoutADirectoryIsAnAuditError(t *testing.T) {
	if err := (&Audit{}).Connection(Connection{Begin: time.Now(), Outcome: "refused"}); !errors.Is(err, ErrAudit) {
		t.Fatalf("err %v, want ErrAudit", err)
	}
}
