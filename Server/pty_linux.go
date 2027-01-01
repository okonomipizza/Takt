package main

import (
	"fmt"
	"os"
	"syscall"
	"unsafe"
)

func openPTY() (*os.File, *os.File, error) {
	master, err := os.OpenFile("/dev/ptmx", os.O_RDWR|syscall.O_NOCTTY, 0)
	if err != nil {
		return nil, nil, err
	}
	var number uint32
	for _, op := range []uintptr{syscall.TIOCSPTLCK, syscall.TIOCGPTN} {
		if _, _, e := syscall.Syscall(syscall.SYS_IOCTL, master.Fd(), op, uintptr(unsafe.Pointer(&number))); e != 0 {
			master.Close()
			return nil, nil, e
		}
	}
	slave, err := os.OpenFile(fmt.Sprintf("/dev/pts/%d", number), os.O_RDWR|syscall.O_NOCTTY, 0)
	if err != nil {
		master.Close()
		return nil, nil, err
	}
	return master, slave, nil
}
