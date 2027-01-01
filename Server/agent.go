package main

import (
	"crypto/rand"
	"io"
	"os"
	"os/exec"
	"path/filepath"
	"slices"
	"sync"
	"syscall"
	"time"
)

// Agent RPC is not a terminal. Keep stdout byte-exact and never merge stderr.
type agentProcess struct {
	dispatch               []byte
	from, consumed         int64
	mu                     sync.Mutex
	cmd                    *exec.Cmd
	in                     io.WriteCloser
	path, kind, owner, key string
	log                    []byte
	sequence               int64
	done, overflow         bool
	deadline               *time.Timer
}
type agentFrame struct {
	Dispatch []byte `json:"dispatch,omitempty"`
	From     int64  `json:"from"`
	Consumed int64  `json:"consumed"`
	Token    string `json:"token"`
	Data     []byte `json:"data"`
	Done     bool   `json:"done"`
	Next     int64  `json:"next"`
}

func (a *agentProcess) Write(p []byte) (int, error) {
	a.mu.Lock()
	defer a.mu.Unlock()
	if len(a.log)+len(p) > 32000000 {
		a.overflow = true
		return 0, io.ErrShortWrite
	}
	a.log = append(a.log, p...)
	return len(p), nil
}
func (a *agentProcess) stop() {
	a.mu.Lock()
	defer a.mu.Unlock()
	if !a.done {
		syscall.Kill(-a.cmd.Process.Pid, syscall.SIGKILL)
	}
}
func (r *registry) agent(q request, owner string) (any, string) {
	if q.Run == "" || len(q.Run) > 128 || !filepath.IsAbs(q.Path) || q.Path == "/" || owner == "" || q.Kind != "Pi" && q.Kind != "Codex" {
		return nil, "invalid_agent"
	}
	r.mu.Lock()
	if r.agents == nil {
		r.agents = map[string]*agentProcess{}
	}
	a := r.agents[q.Run]
	if q.Method == "agent.start" {
		if a != nil || len(r.agents) >= 16 || len(q.Args) == 0 || !filepath.IsAbs(q.Args[0]) {
			r.mu.Unlock()
			return nil, "agent_conflict"
		}
		cmd := exec.Command(q.Args[0], q.Args[1:]...)
		cmd.Dir = q.Path
		cmd.Env = append(os.Environ(), "PATH="+filepath.Dir(q.Args[0])+":/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:"+os.Getenv("PATH"))
		cmd.SysProcAttr = &syscall.SysProcAttr{Setpgid: true}
		cmd.WaitDelay = time.Second
		input, err := cmd.StdinPipe()
		if err != nil {
			r.mu.Unlock()
			return nil, "pipe_failed"
		}
		a = &agentProcess{cmd: cmd, in: input, kind: q.Kind, path: q.Path, owner: owner, key: rand.Text()}
		cmd.Stdout = a
		if err = cmd.Start(); err != nil {
			input.Close()
			r.mu.Unlock()
			return nil, "launch_failed"
		}
		r.agents[q.Run] = a
		run := q.Run
		a.deadline = time.AfterFunc(12*time.Minute, func() {
			r.mu.Lock()
			if r.agents[run] == a {
				delete(r.agents, run)
			}
			r.mu.Unlock()
			a.stop()
		})
		go func() {
			cmd.Wait()
			a.mu.Lock()
			a.done = true
			a.mu.Unlock()
		}()
	}
	if a == nil || a.path != q.Path || a.kind != q.Kind {
		r.mu.Unlock()
		return nil, "agent_unavailable"
	}
	a.mu.Lock()
	if q.Method == "agent.attach" && a.owner == "" {
		a.owner = owner
		a.key = rand.Text()
	}
	if a.owner != owner || q.Method != "agent.start" && q.Method != "agent.attach" && a.key != q.Token {
		a.mu.Unlock()
		r.mu.Unlock()
		return nil, "agent_busy"
	}
	if q.Method == "agent.close" {
		delete(r.agents, q.Run)
		a.deadline.Stop()
		a.mu.Unlock()
		r.mu.Unlock()
		a.stop()
		return agentFrame{Done: true}, ""
	}
	r.mu.Unlock()
	if q.Method == "agent.write" {
		if q.Offset < a.consumed || q.Offset > int64(len(a.log)) || len(q.Dispatch) > 8192 || (len(q.Dispatch) > 0 && a.dispatch != nil) || a.done || a.sequence != q.Sequence || len(q.Input) == 0 || len(q.Input) > 512000 {
			a.mu.Unlock()
			return nil, "input_rejected"
		}
		a.sequence++
		a.consumed = q.Offset
		if len(q.Dispatch) > 0 {
			a.dispatch = slices.Clone(q.Dispatch)
			a.from = q.Offset
		}
		a.mu.Unlock()
		timer := time.AfterFunc(10*time.Second, a.stop)
		_, err := a.in.Write(q.Input)
		timer.Stop()
		if err != nil {
			return nil, "write_failed"
		}
		a.mu.Lock()
	}
	defer a.mu.Unlock()
	if a.overflow {
		return nil, "output_limit"
	}
	frame := agentFrame{Token: a.key, Next: a.sequence, From: a.from, Consumed: a.consumed}
	if q.Method == "agent.attach" {
		frame.Dispatch = a.dispatch
	}
	switch q.Method {
	case "agent.read":
		if q.Offset < 0 || q.Offset > int64(len(a.log)) {
			return nil, "offset_invalid"
		}
		end := min(len(a.log), int(q.Offset)+65536)
		frame.Data = slices.Clone(a.log[q.Offset:end])
		frame.Done = a.done && end == len(a.log)
	case "agent.start", "agent.attach", "agent.write":
	default:
		return nil, "unknown_method"
	}
	return frame, ""
}
func (r *registry) detach(owner string) {
	r.mu.Lock()
	defer r.mu.Unlock()
	for _, a := range r.agents {
		a.mu.Lock()
		if a.owner == owner {
			a.owner = ""
		}
		a.mu.Unlock()
	}
}
