//go:build linux

package cli

import (
	"context"
	"path/filepath"
	"syscall"
	"testing"
	"time"
)

func TestScanSkipsSyntheticFIFO(t *testing.T) {
	dir := t.TempDir()
	if err := syscall.Mkfifo(filepath.Join(dir, "2000-01-01.jsonl"), 0600); err != nil {
		t.Skipf("FIFO unavailable: %v", err)
	}
	ctx, cancel := context.WithTimeout(context.Background(), time.Second)
	defer cancel()
	got, err := scanLogs(ctx, dir, time.Time{})
	if err != nil || len(got) != 0 {
		t.Fatalf("FIFO was not skipped: %v,%v", got, err)
	}
}
