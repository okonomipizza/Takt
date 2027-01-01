package main

import (
	"crypto/rand"
	"encoding/json"
	"errors"
	"fmt"
	"net"
	"os"
	"os/exec"
	"path/filepath"
	"syscall"
	"time"
)

// A client never removes a live socket. Serialize cold starts across app windows.
func localConn(dir string) (net.Conn, error) {
	if !filepath.IsAbs(dir) {
		return nil, errors.New("absolute runtime path required")
	}
	if err := os.Mkdir(dir, 0700); err != nil && !os.IsExist(err) {
		return nil, err
	}
	st, err := os.Lstat(dir)
	if err != nil || !st.IsDir() || st.Mode().Perm()&0077 != 0 || int(st.Sys().(*syscall.Stat_t).Uid) != os.Getuid() {
		return nil, errors.New("private runtime required")
	}
	lock, err := os.OpenFile(filepath.Join(dir, "startup.lock"), os.O_CREATE|os.O_RDWR, 0600)
	if err != nil {
		return nil, err
	}
	defer lock.Close()
	if err = syscall.Flock(int(lock.Fd()), syscall.LOCK_EX); err != nil {
		return nil, err
	}
	socket := filepath.Join(dir, "server.sock")
	dial := func() (net.Conn, error) { return net.DialTimeout("unix", socket, time.Second) }
	c, err := dial()
	if err == nil {
		return c, nil
	}
	if errors.Is(err, syscall.ECONNREFUSED) {
		info, e := os.Lstat(socket)
		if e != nil || info.Mode()&os.ModeSocket == 0 {
			return nil, err
		}
		if e = os.Remove(socket); e != nil {
			return nil, e
		}
	} else if !errors.Is(err, os.ErrNotExist) {
		return nil, err
	}
	exe, err := os.Executable()
	if err != nil {
		return nil, err
	}
	cmd := exec.Command(exe, "daemon", socket, dir)
	cmd.Dir = dir
	cmd.SysProcAttr = &syscall.SysProcAttr{Setsid: true}
	if err = cmd.Start(); err != nil {
		return nil, err
	}
	cmd.Process.Release()
	for i := 0; i < 100; i++ {
		time.Sleep(20 * time.Millisecond)
		if c, err = dial(); err == nil {
			return c, nil
		}
	}
	return nil, err
}

func localClient(args []string) error {
	c, err := localConn(args[1])
	if err != nil {
		return err
	}
	defer c.Close()
	enc, dec := json.NewEncoder(c), json.NewDecoder(c)
	query := func(q request, out any) error {
		c.SetDeadline(time.Now().Add(5 * time.Second))
		if err := enc.Encode(q); err != nil {
			return err
		}
		var r struct {
			ID     string
			Result json.RawMessage
			Error  string
		}
		if err := dec.Decode(&r); err != nil {
			return err
		}
		if r.ID != q.ID || r.Error != "" {
			return fmt.Errorf("server request failed %s", r.Error)
		}
		return json.Unmarshal(r.Result, out)
	}
	var hello struct {
		Boot     string
		Protocol int
	}
	if err = query(request{ID: "1", Method: "hello"}, &hello); err != nil {
		return err
	}
	if hello.Boot == "" || hello.Protocol != 1 {
		return errors.New("incompatible server")
	}
	if len(args) == 2 {
		return json.NewEncoder(os.Stdout).Encode(hello)
	}
	if len(args) < 4 || (args[2] != "wait" && args[2] != "launch") {
		return errors.New("invalid launch")
	}
	q := request{ID: "2", Method: "start", Boot: hello.Boot, Run: rand.Text(), Args: args[3:]}
	var result snapshot
	if err = query(q, &result); err != nil {
		return err
	}
	if args[2] == "launch" {
		return json.NewEncoder(os.Stdout).Encode(q.Run)
	}
	q.Method = "status"
	q.Args = nil
	for result.Exit == nil {
		time.Sleep(40 * time.Millisecond)
		if err = query(q, &result); err != nil {
			return err
		}
	}
	if *result.Exit != 0 {
		return fmt.Errorf("command exited %d", *result.Exit)
	}
	return nil
}
