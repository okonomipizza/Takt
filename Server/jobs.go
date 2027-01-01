package main

import (
	"os/exec"
	"slices"
	"sync"
	"syscall"
	"time"
)

// Run IDs are scoped to one daemon boot. Reject stale requests after a restart.
type registry struct {
	agents map[string]*agentProcess
	shells map[string]*shell
	mu     sync.Mutex
	items  map[string]*job
}
type job struct {
	mu    sync.Mutex
	cmd   *exec.Cmd
	state snapshot
}
type snapshot struct {
	Output    []byte `json:"output"`
	Truncated bool   `json:"truncated"`
	Exit      *int   `json:"exit"`
}

func (j *job) Write(p []byte) (int, error) {
	j.mu.Lock()
	defer j.mu.Unlock()
	const limit = 256 << 10
	j.state.Output = append(j.state.Output, p...)
	if n := len(j.state.Output); n > limit {
		j.state.Output = j.state.Output[n-limit:]
		j.state.Truncated = true
	}
	return len(p), nil
}
func (j *job) wait() {
	j.cmd.Wait()
	j.mu.Lock()
	defer j.mu.Unlock()
	code := j.cmd.ProcessState.ExitCode()
	j.state.Exit = &code
}
func (r *registry) operation(root string, q request) (any, string) {
	if q.Run == "" || len(q.Run) > 128 {
		return nil, "invalid_run"
	}
	r.mu.Lock()
	defer r.mu.Unlock()
	j := r.items[q.Run]
	if q.Method == "start" {
		if len(q.Args) == 0 || q.Args[0] == "" {
			return nil, "invalid_args"
		}
		if j != nil && !slices.Equal(j.cmd.Args, q.Args) {
			return nil, "run_conflict"
		}
		if j == nil {
			if len(r.items) >= 256 {
				return nil, "run_limit"
			}
			cmd := exec.Command(q.Args[0], q.Args[1:]...)
			cmd.Dir = root
			cmd.SysProcAttr = &syscall.SysProcAttr{Setpgid: true}
			cmd.WaitDelay = 2 * time.Second
			j = &job{cmd: cmd}
			cmd.Stdout = j
			cmd.Stderr = j
			if err := cmd.Start(); err != nil {
				return nil, "start_failed"
			}
			r.items[q.Run] = j
			go j.wait()
		}
	}
	if j == nil {
		return nil, "unknown_run"
	}
	j.mu.Lock()
	defer j.mu.Unlock()
	if q.Method == "cancel" && j.state.Exit == nil {
		if err := syscall.Kill(-j.cmd.Process.Pid, syscall.SIGTERM); err != nil {
			return nil, "stop_failed"
		}
	}
	out := j.state
	out.Output = slices.Clone(out.Output)
	return out, ""
}
