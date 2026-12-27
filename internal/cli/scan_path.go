package cli

import (
	"errors"
	"io/fs"
	"os"
	"path/filepath"
	"runtime"
	"strings"
)

var errScanPath = errors.New("unsupported audit path")

// scanLocalPath is lexical only, before any lookup in the supplied directory.
// A local path may be relative, but UNC/device namespaces and drive-relative
// paths are never used. Windows drive letters are checked separately.
func scanLocalPath(path string, windows bool) bool {
	if path == "" || strings.IndexByte(path, 0) >= 0 {
		return false
	}
	if strings.HasPrefix(path, "\\") || strings.HasPrefix(path, "//") || strings.HasPrefix(path, "/\\") {
		return false
	}
	if windows {
		if strings.HasPrefix(path, "/") {
			return false
		}
		if len(path) >= 2 && path[1] == ':' {
			if len(path) < 3 || !((path[0] >= 'A' && path[0] <= 'Z') || (path[0] >= 'a' && path[0] <= 'z')) || path[2] != '\\' && path[2] != '/' {
				return false
			}
			path = path[3:]
		}
		if strings.ContainsAny(path, ":?") {
			return false
		}
	}
	for _, component := range strings.FieldsFunc(path, func(c rune) bool { return c == '/' || windows && c == '\\' }) {
		if component == ".." {
			return false
		}
		if windows && component != "." && (strings.HasSuffix(component, ".") || strings.HasSuffix(component, " ")) {
			return false
		}
	}
	return true
}

func scanAbsolutePath(dir string) (string, error) {
	if !scanLocalPath(dir, runtime.GOOS == "windows") {
		return "", errScanPath
	}
	abs, err := filepath.Abs(dir)
	if err != nil {
		return "", err
	}
	if !scanLocalPath(abs, runtime.GOOS == "windows") {
		return "", errScanPath
	}
	// macOS's system-provided /var, /tmp and /etc aliases lead to /private.
	// Resolve only these fixed top-level aliases lexically, not arbitrary links.
	if runtime.GOOS == "darwin" {
		for _, alias := range []string{"/var", "/tmp", "/etc"} {
			if abs == alias || strings.HasPrefix(abs, alias+"/") {
				abs = "/private" + abs
				break
			}
		}
	}
	return abs, nil
}

type scanDirectory interface {
	ReadDir(int) ([]fs.DirEntry, error)
	OpenLog(string) (*os.File, error)
	Close() error
}
