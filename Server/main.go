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
	"os"
	"path/filepath"
	"slices"
	"strings"
	"unicode"
	"unicode/utf8"
)

type request struct {
	ID     string `json:"id"`
	Method string `json:"method"`
	Path   string `json:"path"`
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
		return map[string]any{"protocol": 1, "boot": s.boot, "methods": methods}, ""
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
	if (len(args) == 3 && args[0] == "viewer") || (len(args) >= 3 && len(args) <= 5 && args[0] == "mcp") {
		return companion(args)
	}
	if len(args) != 2 || args[0] != "stdio" {
		return errors.New("usage: takt-reader viewer ROOT SOCKET | mcp ROOT SOCKET [CLIENT [SESSION]] | stdio ROOT")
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
	return (server{root: root, boot: rand.Text()}).serve(os.Stdin, os.Stdout)
}

func main() {

	if err := run(); err != nil {
		fmt.Fprintln(os.Stderr, err)
		os.Exit(1)
	}
}
