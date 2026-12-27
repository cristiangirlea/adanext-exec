//go:build windows

package cli

import (
	"os"
	"syscall"
	"unsafe"
)

var scanDriveType = syscall.NewLazyDLL("kernel32.dll").NewProc("GetDriveTypeW")

func scanVolumeAllowed(root string) bool {
	name, err := syscall.UTF16PtrFromString(root)
	if err != nil {
		return false
	}
	kind, _, _ := scanDriveType.Call(uintptr(unsafe.Pointer(name)))
	// Removable, fixed, CD-ROM or RAM disk only; never a mapped remote drive.
	return kind == 2 || kind == 3 || kind == 5 || kind == 6
}
func scanPlain(info os.FileInfo) bool {
	attrs, ok := info.Sys().(*syscall.Win32FileAttributeData)
	return ok && attrs.FileAttributes&syscall.FILE_ATTRIBUTE_REPARSE_POINT == 0 && info.Mode()&os.ModeSymlink == 0
}
func openScanLog(root *os.Root, name string) (*os.File, error) {
	// The rooted open targets the reparse point itself. OpenLog rejects all
	// reparse attributes, including junctions and non-symlink reparse types.
	return root.OpenFile(name, os.O_RDONLY|syscall.FILE_FLAG_OPEN_REPARSE_POINT, 0)
}
