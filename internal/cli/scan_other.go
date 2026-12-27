//go:build !linux && !windows

package cli

import (
	"os"
	"syscall"
)

func scanVolumeAllowed(string) bool   { return true }
func scanPlain(info os.FileInfo) bool { return info.Mode()&os.ModeSymlink == 0 }
func openScanLog(root *os.Root, name string) (*os.File, error) {
	// The Root confines resolution and OpenLog checks the actual inode before
	// reading. O_NONBLOCK prevents a swapped FIFO from waiting for a writer.
	return root.OpenFile(name, os.O_RDONLY|syscall.O_NOFOLLOW|syscall.O_NONBLOCK, 0)
}
