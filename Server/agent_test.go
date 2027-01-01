package main

import (
	"bytes"
	"encoding/json"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

func TestAgentDisconnect(t *testing.T) {
	d := t.TempDir()
	r := &registry{}
	s := server{jobs: r, boot: "server"}
	req := request{ID: "r", Boot: s.boot, Run: "example", Kind: "Codex", Path: d, Method: "agent.start",
		Args: []string{"/bin/sh", "-c", "echo start >> launches; read line; echo \"$line\"; echo err >&2; sleep 0.2; echo done; read next; echo \"$next\""}}
	owner := "original"
	call := func(method string) agentFrame {
		t.Helper()
		req.Method = "agent." + method
		value, e := r.agent(req, owner)
		if e != "" {
			t.Fatal(e)
		}
		f := value.(agentFrame)
		req.Token = f.Token
		return f
	}
	call("start")
	defer func() { call("close") }()
	if _, e := r.agent(req, "other"); e != "agent_conflict" {
		t.Fatal(e)
	}
	req.Method = "agent.attach"
	if _, e := r.agent(req, "other"); e != "agent_busy" {
		t.Fatal(e)
	}
	req.Input = []byte("question\n")
	call("write")
	if _, e := r.agent(req, owner); e != "input_rejected" {
		t.Fatal(e)
	}
	r.detach(owner)
	time.Sleep(300 * time.Millisecond)
	owner = "next"
	req.Method = "agent.attach"
	bad := req
	bad.Path = t.TempDir()
	if _, e := r.agent(bad, owner); e != "agent_unavailable" {
		t.Fatal(e)
	}
	if f := call("attach"); f.Next != 1 {
		t.Fatal("wrong sequence")
	}
	if f := call("read"); string(f.Data) != "question\ndone\n" {
		t.Fatal("detach lost output")
	}
	req.Input = []byte("continue\n")
	req.Sequence = 1
	call("write")
	for i := 0; i < 100; i++ {
		frame := call("read")
		if frame.Done {
			data, _ := os.ReadFile(filepath.Join(d, "launches"))
			if string(frame.Data) != "question\ndone\ncontinue\n" || string(data) != "start\n" {
				t.Fatal("duplicate")
			}
			return
		}
		time.Sleep(20 * time.Millisecond)
	}
	t.Fatal("did not exit")
}

func TestLargeInput(t *testing.T) {
	s := server{jobs: &registry{}, boot: "test"}
	q := request{ID: "1", Boot: s.boot, Run: "big", Kind: "Pi", Path: t.TempDir(), Method: "agent.start", Args: []string{"/usr/bin/true", strings.Repeat("a", 70000)}}
	data, _ := json.Marshal(q)
	var out bytes.Buffer
	if err := s.serve(strings.NewReader("{\"id\":\"h\",\"method\":\"hello\"}\n"+string(data)+"\n"), &out); err != nil {
		t.Fatal(err)
	}
	if !strings.Contains(out.String(), "\"token\"") {
		t.Fatal("launch failed")
	}
	q.Method = "agent.attach"
	v, e := s.jobs.agent(q, "next")
	if e != "" {
		t.Fatal(e)
	}
	q.Token = v.(agentFrame).Token
	q.Method = "agent.close"
	s.jobs.agent(q, "next")
}
