package main

import (
	"strings"
	"testing"
	"time"
)

func TestShell(t *testing.T) {
	dir := t.TempDir()
	t.Setenv("ZDOTDIR", dir)
	t.Setenv("HISTFILE", "/dev/null")
	r := &registry{}
	q := request{Run: "test", Path: dir, Cols: 80, Rows: 23}
	call := func(method string, input string) shellFrame {
		t.Helper()
		q.Method = "shell." + method
		q.Input = []byte(input)
		v, e := r.terminal(q)
		if e != "" {
			t.Fatal(e)
		}
		frame := v.(shellFrame)
		q.Token = frame.Token
		q.Offset = frame.End
		return frame
	}
	start := call("open", "")
	defer func() { q.Token = start.Token; call("close", "") }()
	call("write", "export TAKT_VALUE=123\r")
	q.Offset = 0
	q.Token = ""
	q.Cols = 97
	q.Rows = 28
	if call("open", "").Token != start.Token {
		t.Fatal("duplicate")
	}
	frame := call("write", "stty size; printf 'value=%s\\n' \"$TAKT_VALUE\"; exit 7\r")
	var out strings.Builder
	for i := 0; i < 150; i++ {
		out.Write(frame.Data)
		if frame.Exit != nil {
			break
		}
		time.Sleep(20 * time.Millisecond)
		frame = call("read", "")
	}
	if frame.Exit == nil || *frame.Exit != 7 || !strings.Contains(out.String(), "value=123") || !strings.Contains(out.String(), "28 97") {
		t.Fatalf("unexpected terminal result %q", out.String())
	}
	q.Token = "old"
	q.Method = "shell.write"
	if _, e := r.terminal(q); e != "shell_changed" {
		t.Fatal(e)
	}
}

func TestShellIsolation(t *testing.T) {
	dir := t.TempDir()
	t.Setenv("ZDOTDIR", dir)
	t.Setenv("HOME", dir)
	r := &registry{}
	q := request{Run: "one", Path: dir, Cols: 80, Rows: 24, Method: "shell.open"}
	first, e := r.terminal(q)
	if e != "" {
		t.Fatal(e)
	}
	q.Token = first.(shellFrame).Token
	wrong := q
	wrong.Path = t.TempDir()
	wrong.Method = "shell.write"
	if _, e = r.terminal(wrong); e != "shell_changed" {
		t.Fatal("wrong path", e)
	}
	wrong = q
	wrong.Method = "shell.close"
	wrong.Run = "two"
	if _, e = r.terminal(wrong); e != "shell_changed" {
		t.Fatal("wrong session", e)
	}
	q.Method = "shell.close"
	if _, e = r.terminal(q); e != "" {
		t.Fatal(e)
	}
	old := q
	q.Method = "shell.open"
	q.Token = ""
	second, e := r.terminal(q)
	if e != "" {
		t.Fatal(e)
	}
	q.Token = second.(shellFrame).Token
	q.Method = "shell.close"
	defer r.terminal(q)
	if q.Token == old.Token {
		t.Fatal("reused token")
	}
	if _, e = r.terminal(old); e != "shell_changed" {
		t.Fatal("stale close", e)
	}
}
