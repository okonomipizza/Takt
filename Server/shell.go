package main

import (
	"crypto/rand"
	"io"
	"os"
	"os/exec"
	"path/filepath"
	"runtime"
	"slices"
	"sync"
	"syscall"
	"unsafe"
)

type shell struct {
	mu       sync.Mutex
	path, id string
	master   *os.File
	cmd      *exec.Cmd
	buf      []byte
	end      int64
	exit     *int
}
type shellFrame struct {
	Token string `json:"token"`
	Data  []byte `json:"data"`
	End   int64  `json:"end"`
	Exit  *int   `json:"exit"`
	Reset bool   `json:"reset"`
}

func (t *shell) Write(data []byte) (int, error) {
	t.mu.Lock()
	defer t.mu.Unlock()
	t.end += int64(len(data))
	t.buf = append(t.buf, data...)
	if len(t.buf) > 256<<10 {
		t.buf = t.buf[len(t.buf)-(256<<10):]
	}
	return len(data), nil
}
func resize(f *os.File, q request) error {
	dims := [4]uint16{q.Rows, q.Cols}
	if _, _, e := syscall.Syscall(syscall.SYS_IOCTL, f.Fd(), syscall.TIOCSWINSZ, uintptr(unsafe.Pointer(&dims))); e != 0 {
		return e
	}
	return nil
}
func newShell(q request) (*shell, error) {
	master, slave, err := openPTY()
	if err != nil {
		return nil, err
	}
	defer slave.Close()
	if err = resize(master, q); err != nil {
		master.Close()
		return nil, err
	}
	program := "/bin/zsh"
	if runtime.GOOS != "darwin" {
		program = "/bin/sh"
	}
	cmd := exec.Command(program, "-i")
	cmd.Dir = q.Path
	cmd.Env = append(os.Environ(), "TERM=xterm-256color", "TERM_PROGRAM=Takt")
	cmd.Stdin = slave
	cmd.Stdout = slave
	cmd.Stderr = slave
	cmd.SysProcAttr = &syscall.SysProcAttr{Setsid: true, Setctty: true, Ctty: 0}
	if err = cmd.Start(); err != nil {
		master.Close()
		return nil, err
	}
	t := &shell{path: q.Path, id: rand.Text(), master: master, cmd: cmd}
	go func() {
		io.Copy(t, master)
		cmd.Wait()
		t.mu.Lock()
		defer t.mu.Unlock()
		master.Close()
		code := cmd.ProcessState.ExitCode()
		t.exit = &code
	}()
	return t, nil
}
func (r *registry) terminal(q request) (any, string) {
	if q.Run == "" || len(q.Run) > 128 || !filepath.IsAbs(q.Path) || q.Path == "/" {
		return nil, "invalid_target"
	}
	if q.Method == "shell.open" || q.Method == "shell.resize" {
		if q.Cols < 2 || q.Cols > 512 || q.Rows < 2 || q.Rows > 256 {
			return nil, "invalid_size"
		}
	}
	r.mu.Lock()
	if r.shells == nil {
		r.shells = make(map[string]*shell)
	}
	t := r.shells[q.Run]
	if q.Method == "shell.open" && t == nil {
		if len(r.shells) >= 32 {
			r.mu.Unlock()
			return nil, "shell_limit"
		}
		var err error
		t, err = newShell(q)
		if err != nil {
			r.mu.Unlock()
			return nil, "shell_start_failed"
		}
		r.shells[q.Run] = t
	}
	if t == nil || q.Path != t.path || (q.Method != "shell.open" && t.id != q.Token) {
		r.mu.Unlock()
		return nil, "shell_changed"
	}
	if q.Method == "shell.close" {
		delete(r.shells, q.Run)
	}
	r.mu.Unlock()
	if q.Method == "shell.write" {
		if _, err := t.master.Write(q.Input); err != nil {
			return nil, "write_failed"
		}
	}
	t.mu.Lock()
	defer t.mu.Unlock()
	switch q.Method {
	case "shell.close":
		t.master.Close()
		if t.exit == nil {
			t.cmd.Process.Signal(syscall.SIGHUP)
		}
	case "shell.open", "shell.resize":
		if t.exit == nil && resize(t.master, q) != nil {
			return nil, "resize_failed"
		}
	case "shell.read", "shell.write":
	default:
		return nil, "unknown_method"
	}
	off := q.Offset - (t.end - int64(len(t.buf)))
	reset := off < 0 || off > int64(len(t.buf))
	if reset {
		off = 0
	}
	return shellFrame{t.id, slices.Clone(t.buf[off:]), t.end, t.exit, reset}, ""
}
