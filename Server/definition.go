package main

import (
	"context"
	"os"
	"os/exec"
	"sync"

	"errors"
	"path/filepath"
	"regexp"
	"strconv"
	"strings"
)

var locationPattern = regexp.MustCompile("^(.+):([0-9]+):([0-9]+)(-[0-9:]+)?(:.*)?$")

func (s server) definition(raw string, read func(string) (string, error), m object) error {
	first, _, _ := strings.Cut(raw, "\n")
	parts := locationPattern.FindStringSubmatch(first)
	if parts == nil {
		return errors.New("定義がありません")
	}
	path := parts[1]
	if filepath.IsAbs(path) {
		var e error
		path, e = filepath.Rel(s.root.Name(), path)
		if e != nil {
			return e
		}
	}
	if !filepath.IsLocal(path) || !s.permitted(path, false) {
		return errors.New("ワークスペース外または保護対象の定義です")
	}
	body, e := read(path)
	if e != nil {
		return e
	}
	lines := strings.Split(body, "\n")
	n, _ := strconv.Atoi(parts[2])
	col, _ := strconv.Atoi(parts[3])
	if n < 1 || n > len(lines) || col < 1 || col > len(lines[n-1])+1 {
		return errors.New("定義の位置が無効です")
	}
	excerpt := []rune(strings.Join(lines[n-1:min(n+5, len(lines))], "\n"))
	m["target"] = object{"path": path, "line": n, "column": col, "version": digest(body), "excerpt": string(excerpt[:min(len(excerpt), 1200)])}
	return nil
}

// Resolve the tool outside the workspace. Never evaluate a project's shell.nix.
var goBin struct {
	sync.Mutex
	dir string
}

func definitionEnv(ctx context.Context) []string {
	if _, err := exec.LookPath("go"); err == nil {
		return nil
	}
	shell, err := exec.LookPath("nix-shell")
	if err != nil {
		return nil
	}
	goBin.Lock()
	defer goBin.Unlock()
	if goBin.dir == "" {
		dir, err := os.UserHomeDir()
		if err != nil {
			return nil
		}
		cmd := exec.CommandContext(ctx, shell, "-p", "go", "--run", "command -v go")
		cmd.Dir = dir
		b, err := cmd.Output()
		name := strings.TrimSpace(string(b))
		if err != nil || !filepath.IsAbs(name) || filepath.Base(name) != "go" || strings.ContainsAny(name, "\n:") {
			return nil
		}
		goBin.dir = filepath.Dir(name)
	}
	return append(os.Environ(), "PATH="+goBin.dir+":"+os.Getenv("PATH"))
}
