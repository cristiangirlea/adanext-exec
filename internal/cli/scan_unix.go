//go:build linux

package cli

import (
	"io/fs"
	"os"
	"strings"
	"syscall"
)

// Linux uses descriptor-relative, no-follow directory and leaf opens. The
// root stays the original directory even if its pathname changes mid-scan.
type linuxScanDirectory struct{ *os.File }

func openScanDirectory(abs string) (scanDirectory, error) {
	flags := syscall.O_RDONLY | syscall.O_DIRECTORY | syscall.O_NOFOLLOW | syscall.O_NONBLOCK | syscall.O_CLOEXEC
	fd, err := syscall.Open("/", flags, 0)
	if err != nil {
		return nil, err
	}
	for _, part := range strings.Split(strings.TrimPrefix(abs, "/"), "/") {
		if part == "" {
			continue
		}
		next, err := syscall.Openat(fd, part, flags, 0)
		_ = syscall.Close(fd)
		if err != nil {
			return nil, err
		}
		fd = next
	}
	return &linuxScanDirectory{os.NewFile(uintptr(fd), "scan directory")}, nil
}

func (d *linuxScanDirectory) OpenLog(name string) (*os.File, error) {
	if !fs.ValidPath(name) || strings.Contains(name, "/") || name == "." {
		return nil, errScanPath
	}
	fd, err := syscall.Openat(int(d.Fd()), name, syscall.O_RDONLY|syscall.O_NOFOLLOW|syscall.O_NONBLOCK|syscall.O_CLOEXEC, 0)
	if err != nil {
		return nil, err
	}
	return os.NewFile(uintptr(fd), "scan log"), nil
}
