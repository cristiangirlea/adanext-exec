//go:build !windows

package broker

import (
	"errors"
	"os"
	"path/filepath"
	"strings"
	"syscall"
	"testing"
	"time"
)

// Whoever can change the policy decides what runs: a file others can write is refused.
func TestLoadPolicyRefusesAFileOthersCanWrite(t *testing.T) {
	path := filepath.Join(t.TempDir(), "policy.json")
	if err := os.WriteFile(path, []byte(`{"version": 1}`), 0o600); err != nil {
		t.Fatal(err)
	}
	for _, mode := range []os.FileMode{0o620, 0o602, 0o666} {
		if err := os.Chmod(path, mode); err != nil {
			t.Fatal(err)
		}
		if _, err := LoadPolicy(path); !errors.Is(err, ErrPolicy) {
			t.Errorf("mode %v: LoadPolicy = %v, want ErrPolicy", mode, err)
		}
	}
	if err := os.Chmod(path, 0o644); err != nil {
		t.Fatal(err)
	}
	if _, err := LoadPolicy(path); err != nil {
		t.Errorf("mode 0644: LoadPolicy = %v, want it read", err)
	}
}

// A pipe with no writer is refused at once, not waited on, also through a link; a link to a
// policy file reads that file.
func TestLoadPolicyRefusesAPipeWithoutWaiting(t *testing.T) {
	dir := t.TempDir()
	fifo := filepath.Join(dir, "fifo")
	if err := syscall.Mkfifo(fifo, 0o600); err != nil {
		t.Fatal(err)
	}
	link := filepath.Join(dir, "link")
	if err := os.Symlink(fifo, link); err != nil {
		t.Fatal(err)
	}
	for _, path := range []string{fifo, link} {
		done := make(chan error, 1)
		go func() {
			_, err := LoadPolicy(path)
			done <- err
		}()
		select {
		case err := <-done:
			if !errors.Is(err, ErrPolicy) {
				t.Errorf("LoadPolicy(%s) = %v, want ErrPolicy", path, err)
			}
		case <-time.After(5 * time.Second):
			t.Fatalf("LoadPolicy(%s) still waits on the pipe", path)
		}
	}
	file := filepath.Join(dir, "policy.json")
	if err := os.WriteFile(file, []byte(`{"version": 1, "default": "refuse"}`), 0o600); err != nil {
		t.Fatal(err)
	}
	toFile := filepath.Join(dir, "to-file")
	if err := os.Symlink(file, toFile); err != nil {
		t.Fatal(err)
	}
	p, err := LoadPolicy(toFile)
	if err != nil {
		t.Fatal(err)
	}
	if v, _ := p.Check(Command{Args: []string{"ls"}}); v != (Verdict{Refuse, ""}) {
		t.Errorf("Check = %+v, want the linked file's default", v)
	}
}

// Root can already replace the gate, so a policy only root can write is trusted like the user's
// own: a caller can then keep the policy where the commands it runs cannot change it.
func TestAPolicyOwnerIsTheUserOrRoot(t *testing.T) {
	const self, other = 1000, 12345
	for _, c := range []struct {
		name  string
		owner uint32
		mode  os.FileMode
		ok    bool
	}{
		{"the user's own", self, 0o644, true},
		{"root's", 0, 0o644, true},
		{"root's, read by root alone", 0, 0o600, true},
		{"another user's", other, 0o644, false},
		{"root's, written by its group", 0, 0o664, false},
		{"root's, written by others", 0, 0o646, false},
		{"the user's own, written by its group", self, 0o664, false},
	} {
		err := ownerWrites("policy.json", c.owner, self, c.mode)
		if (err == nil) != c.ok {
			t.Errorf("%s (mode %v): %v, want accepted %v", c.name, c.mode, err, c.ok)
		}
	}
}

// A file root owns gets past the owner check on a real system: what stops this one is its text.
func TestLoadPolicyReadsAFileRootOwns(t *testing.T) {
	if os.Getuid() == 0 {
		t.Skip("as root every file root owns is the user's own")
	}
	for _, path := range []string{"/etc/hosts", "/etc/passwd"} {
		fi, err := os.Stat(path)
		if err != nil {
			continue
		}
		st, ok := fi.Sys().(*syscall.Stat_t)
		if !ok || st.Uid != 0 || !fi.Mode().IsRegular() || fi.Mode().Perm()&0o022 != 0 {
			continue
		}
		if err := onlyOwnerWrites(path, fi); err != nil {
			t.Fatalf("onlyOwnerWrites(%s) = %v, want root's file accepted", path, err)
		}
		_, err = LoadPolicy(path)
		if !errors.Is(err, ErrPolicy) {
			t.Fatalf("LoadPolicy(%s) = %v, want ErrPolicy for its text", path, err)
		}
		if strings.Contains(err.Error(), "another user") {
			t.Fatalf("LoadPolicy(%s) = %v, want root's file read", path, err)
		}
		return
	}
	t.Skip("no file here that root owns and only root writes")
}

func TestLoadPolicyRefusesAFileOfAnotherUser(t *testing.T) {
	if os.Getuid() != 0 {
		t.Skip("making files of another user needs root")
	}
	path := filepath.Join(t.TempDir(), "policy.json")
	if err := os.WriteFile(path, []byte(`{"version": 1}`), 0o644); err != nil {
		t.Fatal(err)
	}
	if err := os.Chown(path, 12345, 12345); err != nil {
		t.Fatal(err)
	}
	if _, err := LoadPolicy(path); !errors.Is(err, ErrPolicy) || !strings.Contains(err.Error(), "another user") {
		t.Fatalf("LoadPolicy = %v, want ErrPolicy naming another user", err)
	}
}

type noOwner struct{ os.FileInfo }

func (noOwner) Sys() any { return nil }

// A file whose owner cannot be read is refused, not taken on its mode alone.
func TestAPolicyWithoutAReadableOwnerIsRefused(t *testing.T) {
	path := filepath.Join(t.TempDir(), "policy.json")
	if err := os.WriteFile(path, []byte(`{"version": 1}`), 0o600); err != nil {
		t.Fatal(err)
	}
	fi, err := os.Stat(path)
	if err != nil {
		t.Fatal(err)
	}
	if err := onlyOwnerWrites(path, fi); err != nil {
		t.Fatalf("the user's own file: %v", err)
	}
	if err := onlyOwnerWrites(path, noOwner{fi}); err == nil {
		t.Fatal("a file with no readable owner was accepted")
	}
}
