// Takt's local and SSH endpoints use the same bounded JSON lines protocol.
package main

import (
	"bufio"
	"bytes"
	"crypto/rand"
	"encoding/json"
	"errors"
	"fmt"
	"io"

	"net"
	"os"
	"os/signal"
	"path/filepath"
	"slices"
	"strings"
	"syscall"
	"unicode"
	"unicode/utf8"
)

type request struct {
	Dispatch   []byte
	Kind       string
	Sequence   int64
	owner      string
	Token      string
	Cols, Rows uint16
	Input      []byte
	Offset     int64
	ID         string   `json:"id"`
	Method     string   `json:"method"`
	Path       string   `json:"path"`
	Run        string   `json:"run"`
	Args       []string `json:"args"`
	Boot       string   `json:"boot"`
}
type entry struct {
	Name string `json:"name"`
	File bool   `json:"file"`
}
type response struct {
	ID     string `json:"id"`
	Result any    `json:"result,omitempty"`
	Error  string `json:"error,omitempty"`
}
type server struct {
	root *os.Root
	boot string
	jobs *registry
}

func allowed(name string) bool {
	name = strings.ToLower(name)
	if name == "" || strings.HasPrefix(name, ".") || strings.Contains(name, "/") || strings.IndexFunc(name, unicode.IsControl) >= 0 {
		return false
	}
	switch name {
	case "id_rsa", "id_ed25519", "id_dsa", "id_ecdsa", "credentials", "credentials.json", "secrets.json":
		return false
	}
	switch filepath.Ext(name) {
	case ".pem", ".key", ".p12", ".pfx", ".mobileprovision":
		return false
	}
	return true
}
func (s server) handle(q request) (any, string) {
	if q.Method == "hello" {
		methods := []string{"list", "read"}
		if s.jobs != nil {
			methods = append(methods, "start", "status", "cancel", "shell.open", "shell.read", "shell.write", "shell.resize", "shell.close", "agent.start", "agent.attach", "agent.read", "agent.write", "agent.close")
		}
		return map[string]any{"protocol": 1, "boot": s.boot, "methods": methods}, ""
	}
	if strings.HasPrefix(q.Method, "agent.") || strings.HasPrefix(q.Method, "shell.") || q.Method == "start" || q.Method == "status" || q.Method == "cancel" {
		if s.jobs == nil {
			return nil, "daemon_required"
		}
		if q.Boot != s.boot {
			return nil, "stale_boot"
		}
		if strings.HasPrefix(q.Method, "shell.") {
			return s.jobs.terminal(q)
		}
		if strings.HasPrefix(q.Method, "agent.") {
			return s.jobs.agent(q, q.owner)
		}
		return s.jobs.operation(s.root.Name(), q)
	}
	if q.Method != "list" && q.Method != "read" {
		return nil, "unknown_method"
	}
	name := q.Path
	if name == "" && q.Method == "list" {
		name = "."
	} else {
		current := "."
		for _, part := range strings.Split(name, "/") {
			if !allowed(part) {
				return nil, "denied"
			}
			current = filepath.Join(current, part)
			info, err := s.root.Lstat(current)
			if err != nil || (!info.IsDir() && !info.Mode().IsRegular()) {
				return nil, "denied"
			}
		}
	}
	f, err := s.root.Open(name)
	if err != nil {
		return nil, "open_failed"
	}
	defer f.Close()
	info, err := f.Stat()
	if err != nil {
		return nil, "stat_failed"
	}
	if q.Method == "list" {
		if !info.IsDir() {
			return nil, "not_directory"
		}
		rows, err := f.ReadDir(4097)
		if err != nil && err != io.EOF {
			return nil, "list_failed"
		}
		if len(rows) > 4096 {
			return nil, "too_many_entries"
		}
		out := []entry{}
		for _, r := range rows {
			if utf8.ValidString(r.Name()) && allowed(r.Name()) && (r.IsDir() || r.Type().IsRegular()) {
				out = append(out, entry{r.Name(), !r.IsDir()})
			}
		}
		slices.SortFunc(out, func(a, b entry) int { return strings.Compare(a.Name, b.Name) })
		return out, ""
	}
	if !info.Mode().IsRegular() {
		return nil, "not_file"
	}
	b, err := io.ReadAll(io.LimitReader(f, 1<<20+1))
	if err != nil || len(b) > 1<<20 || !utf8.Valid(b) || bytes.IndexByte(b, 0) >= 0 {
		return nil, "unsupported_content"
	}
	return string(b), ""
}
func (s server) serve(in io.Reader, out io.Writer) error {
	scan := bufio.NewScanner(in)
	scan.Buffer(make([]byte, 4096), 1<<20)
	owner := rand.Text()
	if s.jobs != nil {
		defer s.jobs.detach(owner)
	}
	enc := json.NewEncoder(out)
	ready := false
	for scan.Scan() {
		var q request
		var r response
		if !utf8.Valid(scan.Bytes()) || json.Unmarshal(scan.Bytes(), &q) != nil || q.ID == "" {
			r.Error = "invalid_request"
		} else {
			r.ID = q.ID
			if !ready && q.Method != "hello" {
				r.Error = "hello_required"
			} else {
				q.owner = owner
				r.Result, r.Error = s.handle(q)
				ready = true
			}
		}
		if err := enc.Encode(r); err != nil {
			return err
		}
	}
	return scan.Err()
}
func run() error {
	args := os.Args[1:]
	if len(args) == 3 && (args[0] == "viewer" || args[0] == "mcp") {
		return companion(args)
	}
	if len(args) >= 2 && args[0] == "local" {
		return localClient(args)
	}
	if len(args) < 2 {
		return errors.New("usage: takt-server stdio ROOT | daemon SOCKET ROOT | connect SOCKET")
	}
	if args[0] == "connect" && len(args) == 2 {
		c, err := net.DialUnix("unix", nil, &net.UnixAddr{Name: args[1], Net: "unix"})
		if err != nil {
			return err
		}
		defer c.Close()
		go func() { io.Copy(c, os.Stdin); c.CloseWrite() }()
		_, err = io.Copy(os.Stdout, c)
		return err
	}
	local := args[0] == "stdio" && len(args) == 2
	if !local && (args[0] != "daemon" || len(args) != 3) {
		return errors.New("invalid arguments")
	}
	path, err := filepath.EvalSymlinks(args[len(args)-1])
	if err != nil || !filepath.IsAbs(path) || path == "/" {
		return errors.New("explicit workspace required")
	}
	root, err := os.OpenRoot(path)
	if err != nil {
		return err
	}
	defer root.Close()
	s := server{root, rand.Text(), nil}
	if !local {
		s.jobs = &registry{items: make(map[string]*job)}
	}
	if local {
		return s.serve(os.Stdin, os.Stdout)
	}
	dir, err := os.Lstat(filepath.Dir(args[1]))
	if err != nil || !dir.IsDir() || dir.Mode().Perm()&0077 != 0 || int(dir.Sys().(*syscall.Stat_t).Uid) != os.Getuid() {
		return errors.New("private socket directory required")
	}
	l, err := net.Listen("unix", args[1])
	if err != nil {
		return err
	}
	defer l.Close()
	stop := make(chan os.Signal, 1)
	signal.Notify(stop, os.Interrupt, syscall.SIGTERM)
	go func() { <-stop; l.Close() }()
	for {
		c, err := l.Accept()
		if errors.Is(err, net.ErrClosed) {
			return nil
		}
		if err != nil {
			return err
		}
		go func() { defer c.Close(); s.serve(c, c) }()
	}
}
func main() {

	if err := run(); err != nil {
		fmt.Fprintln(os.Stderr, err)
		os.Exit(1)
	}
}
