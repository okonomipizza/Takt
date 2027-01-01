package main

import (
	"bufio"
	"context"
	"crypto/rand"
	"crypto/sha256"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"syscall"
	"time"
)

type object = map[string]any

var actions = map[string]string{"open_view": "Restore this conversation", "get_view_state": "Inspect active view", "get_selection": "Read shared line range", "show_code": "Display file at 1-based line", "show_diff": "Display HEAD vs worktree", "show_diagram": "Display Takt artifact JSON string, optional parent UUID", "resolve_symbol": "Go definition at 1-based line and byte column"}

// One MCP process normally belongs to one conversation. Multiplexing hosts
// must supply a stable ID per call. Keep old Codex IDs intact for existing DBs.
type clientScope struct {
	agent, fixed, ephemeral string
}

func (s clientScope) thread(meta object) string {
	agent, id := s.agent, s.fixed
	if id == "" {
		keys := []string{"takt.dev/sessionId", "sessionId", "threadId"}
		if agent == "" {
			keys = []string{"threadId", "takt.dev/sessionId", "sessionId"}
		}
		for _, key := range keys {
			if raw, ok := meta[key]; ok {
				value, valid := raw.(string)
				if !valid || strings.TrimSpace(value) == "" || len(value) > 1024 || strings.ContainsRune(value, 0) {
					return ""
				}
				if key == "threadId" && agent == "" {
					if value == "local-browser" || strings.HasPrefix(value, "takt:") {
						return ""
					}
					return value
				}
				id = value
				break
			}
		}
	}
	if agent == "" {
		agent = "mcp"
	}
	if id == "" {
		id = s.ephemeral
	}
	return fmt.Sprintf("takt:mcp:%x", sha256.Sum256([]byte(agent+"\x00"+id)))
}

func companion(a []string) error {
	client := clientScope{ephemeral: rand.Text()}
	if len(a) >= 4 {
		client.agent = strings.TrimSpace(a[3])
		if client.agent == "" {
			return fmt.Errorf("missing MCP client name")
		}
	}
	if len(a) == 5 {
		client.fixed = strings.TrimSpace(a[4])
		if client.fixed == "" {
			return fmt.Errorf("missing MCP session ID")
		}
	}
	root, e := filepath.Abs(a[1])
	if e != nil {
		return e
	}
	r, e := os.OpenRoot(root)
	if e != nil {
		return e
	}
	defer r.Close()
	s := server{root: r}
	dir := filepath.Dir(a[2])
	if e = os.MkdirAll(dir, 0700); e != nil {
		return e
	}
	st, e := os.Lstat(dir)
	if e != nil || !st.IsDir() || st.Mode().Perm()&0077 != 0 {
		return fmt.Errorf("private socket directory required")
	}
	out := json.NewEncoder(os.Stdout)
	in := bufio.NewScanner(os.Stdin)
	in.Buffer(nil, 8<<20)
	if a[0] == "viewer" {
		if info, err := os.Lstat(a[2]); err == nil && info.Mode()&os.ModeSocket != 0 {
			c, e := net.DialTimeout("unix", a[2], time.Second)
			if e == nil {
				c.Close()
				return fmt.Errorf("viewer already running")
			}
			if errors.Is(e, syscall.ECONNREFUSED) {
				os.Remove(a[2])
			}
		}
		l, e := net.Listen("unix", a[2])
		if e != nil {
			return e
		}
		defer l.Close()
		pending := make(chan net.Conn)
		done := make(chan struct{})
		defer close(done)
		go func() {
			for {
				c, e := l.Accept()
				if e != nil {
					return
				}
				select {
				case pending <- c:
				case <-done:
					c.Close()
					return
				}
			}
		}()
		lines := make(chan object)
		go func() {
			defer close(lines)
			for in.Scan() {
				var m object
				if json.Unmarshal(in.Bytes(), &m) == nil {
					lines <- m
				}
			}
		}()
		out.Encode(object{"ready": root})
		for {
			select {
			case m, ok := <-lines:
				if !ok {
					return nil
				}
				if m["reply"] != nil {
					continue
				}
				if err := s.prepareView(m, true); err != nil {
					m["error"] = err.Error()
				}
				out.Encode(m)
			case c := <-pending:
				c.SetDeadline(time.Now().Add(20 * time.Second))
				var m object
				if json.NewDecoder(io.LimitReader(c, 2<<20)).Decode(&m) == nil && m["root"] == root {
					if err := s.prepareView(m, false); err != nil {
						json.NewEncoder(c).Encode(object{"error": err.Error()})
					} else {
						token := rand.Text()
						m["ack"] = token
						out.Encode(m)
						wait := time.NewTimer(15 * time.Second)
					loop:
						for {
							select {
							case reply, ok := <-lines:
								if !ok {
									c.Close()
									return nil
								}
								if reply["reply"] != nil {
									if reply["reply"] != token {
										continue
									}
									delete(reply, "reply")
									if reply["checkVersion"] == true {
										path, _ := reply["path"].(string)
										text, reason := s.handle(request{Method: "read", Path: path})
										if reason != "" || reply["version"] != fmt.Sprintf("%x", sha256.Sum256([]byte(text.(string)))) {
											reply = object{"error": "selection stale"}
										}
										delete(reply, "checkVersion")
									}
									json.NewEncoder(c).Encode(reply)
									break loop
								}
								if err := s.prepareView(reply, true); err != nil {
									reply["error"] = err.Error()
								}
								out.Encode(reply)
							case <-wait.C:
								break loop
							}
						}
						wait.Stop()
					}
				}
				c.Close()
			}
		}
	}
	for in.Scan() {
		var q object
		if json.Unmarshal(in.Bytes(), &q) != nil || q["id"] == nil {
			continue
		}
		p, _ := q["params"].(object)
		res := object{"jsonrpc": "2.0", "id": q["id"]}
		switch q["method"] {
		case "initialize":
			if len(a) == 3 && client.agent == "" {
				info, _ := p["clientInfo"].(object)
				name, _ := info["name"].(string)
				name = strings.TrimSpace(name)
				if name != "" && !strings.Contains(strings.ToLower(name), "codex") {
					client.agent = name
				}
			}
			res["result"] = object{"protocolVersion": p["protocolVersion"], "capabilities": object{"tools": object{}}, "serverInfo": object{"name": "takt", "version": "0.1"}}
		case "ping":
			res["result"] = object{}
		case "tools/list":
			var tools []object
			for name, desc := range actions {
				props := object{}
				for _, k := range strings.Fields(map[string]string{"show_code": "path line end", "show_diff": "path", "show_diagram": "diagram parent", "resolve_symbol": "path line column"}[name]) {
					typ := "string"
					if k == "line" || k == "end" || k == "column" {
						typ = "integer"
					}
					props[k] = object{"type": typ}
				}
				schema := object{"type": "object", "properties": props, "additionalProperties": false}
				if required := map[string][]string{"show_code": {"path"}, "show_diff": {"path"}, "show_diagram": {"diagram"}, "resolve_symbol": {"path", "line", "column"}}[name]; required != nil {
					schema["required"] = required
				}
				tools = append(tools, object{"name": name, "description": desc, "inputSchema": schema})
			}
			res["result"] = object{"tools": tools}
		case "tools/call":
			meta, _ := p["_meta"].(object)
			thread := client.thread(meta)
			name, _ := p["name"].(string)
			args, _ := p["arguments"].(object)
			if args == nil {
				args = object{}
			}
			ret := object{"error": "Open this exact workspace in Takt Reader and check the socket and session ID"}
			if thread != "" && thread != "local-browser" && actions[name] != "" {
				for k := range args {
					if !strings.Contains(" path diagram parent line end column ", " "+k+" ") || strings.Contains(k, " ") {
						delete(args, k)
					}
				}
				c, err := net.DialTimeout("unix", a[2], time.Second)
				if err == nil {
					c.SetDeadline(time.Now().Add(20 * time.Second))
					json.NewEncoder(c).Encode(object{"root": root, "thread": thread, "action": name, "args": args})
					var answer object
					if json.NewDecoder(c).Decode(&answer) == nil {
						ret = answer
					}
					c.Close()
				}
			}
			b, _ := json.Marshal(ret)
			res["result"] = object{"content": []object{{"type": "text", "text": string(b)}}, "isError": ret["error"] != nil}
		default:
			res["error"] = object{"code": -32601, "message": "unknown"}
		}
		out.Encode(res)
	}
	return in.Err()
}
func (s server) prepareView(m object, local bool) error {
	a, _ := m["action"].(string)
	p, _ := m["args"].(object)
	path, _ := p["path"].(string)
	if a == "list" && local {
		v, e := s.handle(request{Method: "list", Path: path})
		if e != "" {
			return fmt.Errorf("%s", e)
		}
		m["files"] = v
		return nil
	}
	if actions[a] == "" {
		return fmt.Errorf("unknown action")
	}
	read := func(path string) (string, error) {
		v, e := s.handle(request{Method: "read", Path: path})
		if e != "" {
			return "", fmt.Errorf("%s", e)
		}
		return v.(string), nil
	}
	version := func(t string) string { return fmt.Sprintf("%x", sha256.Sum256([]byte(t))) }
	if a == "show_diagram" {
		var d struct {
			Content struct{ Nodes []struct{ File string } }
		}
		raw, _ := p["diagram"].(string)
		if len(raw) > 65536 || json.Unmarshal([]byte(raw), &d) != nil || len(d.Content.Nodes) > 40 {
			return fmt.Errorf("invalid diagram")
		}
		vs := map[string]string{}
		for _, n := range d.Content.Nodes {
			if n.File != "" {
				t, e := read(n.File)
				if e != nil {
					return e
				}
				vs[n.File] = version(t)
			}
		}
		m["versions"] = vs
		return nil
	}
	if a != "show_code" && a != "show_diff" && a != "resolve_symbol" {
		return nil
	}
	t, e := read(path)
	if e != nil {
		return e
	}
	m["version"] = version(t)
	if a == "show_code" {
		m["text"] = t
		return nil
	}
	ctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
	defer cancel()
	cmd := exec.CommandContext(ctx, "git", "--literal-pathspecs", "diff", "--no-ext-diff", "--no-textconv", "--no-color", "HEAD", "--", path)
	if a == "resolve_symbol" {
		if !strings.HasSuffix(path, ".go") {
			return fmt.Errorf("Go only")
		}
		cmd = exec.CommandContext(ctx, "gopls", "definition", fmt.Sprintf("./%s:%v:%v", path, p["line"], p["column"]))
	}
	cmd.Dir = s.root.Name()
	pipe, err := cmd.StdoutPipe()
	if err != nil {
		return err
	}
	if err = cmd.Start(); err != nil {
		return err
	}
	b, err := io.ReadAll(io.LimitReader(pipe, 1<<20+1))
	pipe.Close()
	if cmd.Wait() != nil || err != nil || len(b) > 1<<20 {
		return fmt.Errorf("command failed or too large")
	}
	m["text"] = string(b)
	return nil
}
