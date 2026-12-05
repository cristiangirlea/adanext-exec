//go:build !windows

package broker

import (
	"fmt"
	"os"
	"syscall"
)

// openNoFollow: a link at the audit's name is refused, and a pipe does not block the open.
const openNoFollow = syscall.O_NOFOLLOW | syscall.O_NONBLOCK

// ownerOnly makes sure only the user can reach path: it must be the user's own, and any access
// for the group or others is taken away.
func ownerOnly(path string, mode os.FileMode) error {
	fi, err := os.Stat(path)
	if err != nil {
		return err
	}
	if st, ok := fi.Sys().(*syscall.Stat_t); ok && int(st.Uid) != os.Getuid() {
		return fmt.Errorf("%s belongs to another user", path)
	}
	if fi.Mode().Perm()&0o077 != 0 {
		return os.Chmod(path, mode)
	}
	return nil
}

// onlyOwnerWrites refuses a policy file that anyone but its owner can write, or that neither the
// user nor root owns.
func onlyOwnerWrites(path string, fi os.FileInfo) error {
	st, ok := fi.Sys().(*syscall.Stat_t)
	if !ok {
		return fmt.Errorf("%s: its owner cannot be read", path)
	}
	return ownerWrites(path, st.Uid, os.Getuid(), fi.Mode().Perm())
}

// ownerWrites: root can already replace the gate, so a file only root writes is trusted too.
func ownerWrites(path string, owner uint32, self int, perm os.FileMode) error {
	if int(owner) != self && owner != 0 {
		return fmt.Errorf("%s belongs to another user", path)
	}
	if perm&0o022 != 0 {
		return fmt.Errorf("%s can be written by others (mode %v)", path, perm)
	}
	return nil
}

// openNonBlock: a pipe at the policy's name does not block the open.
const openNonBlock = syscall.O_NONBLOCK
