//go:build !linux

package cli

import (
	"errors"
	"io/fs"
	"os"
	"path/filepath"
	"strings"
)

// Use rooted operations and compare each opened directory with its no-follow
// observation before descending. This pins identity, not an adversarial
// same-user filesystem security boundary. No audit bytes are read unless the
// opened leaf is regular and its identity matches the inspected entry.
type rootedScanDirectory struct {
	root   *os.Root
	reader *os.File
}

func openScanDirectory(abs string) (scanDirectory, error) {
	volume := filepath.VolumeName(abs)
	base := volume + string(filepath.Separator)
	if !scanVolumeAllowed(base) {
		return nil, errScanPath
	}
	root, err := os.OpenRoot(base)
	if err != nil {
		return nil, err
	}
	for _, part := range strings.Split(strings.TrimPrefix(abs, base), string(filepath.Separator)) {
		if part == "" {
			continue
		}
		before, err := root.Lstat(part)
		if err != nil {
			root.Close()
			return nil, err
		}
		if !before.IsDir() || !scanPlain(before) {
			root.Close()
			return nil, errScanPath
		}
		next, err := root.OpenRoot(part)
		root.Close()
		if err != nil {
			return nil, err
		}
		opened, err := next.Stat(".")
		if err != nil || !scanPlain(opened) || !os.SameFile(before, opened) {
			next.Close()
			return nil, errScanPath
		}
		root = next
	}
	reader, err := root.Open(".")
	if err != nil {
		root.Close()
		return nil, err
	}
	return &rootedScanDirectory{root, reader}, nil
}
func (d *rootedScanDirectory) ReadDir(n int) ([]fs.DirEntry, error) { return d.reader.ReadDir(n) }
func (d *rootedScanDirectory) Close() error                         { return errors.Join(d.reader.Close(), d.root.Close()) }
func (d *rootedScanDirectory) OpenLog(name string) (*os.File, error) {
	if !fs.ValidPath(name) || strings.ContainsAny(name, "/\\") || name == "." {
		return nil, errScanPath
	}
	before, err := d.root.Lstat(name)
	if err != nil {
		return nil, err
	}
	if !before.Mode().IsRegular() || !scanPlain(before) {
		return nil, errScanPath
	}
	f, err := openScanLog(d.root, name)
	if err != nil {
		return nil, err
	}
	after, err := f.Stat()
	if err != nil || !after.Mode().IsRegular() || !scanPlain(after) || !os.SameFile(before, after) {
		f.Close()
		return nil, errScanPath
	}
	return f, nil
}
