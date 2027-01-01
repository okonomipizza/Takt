package main

import (
	"bytes"
	"context"
	"crypto/sha256"
	"errors"
	"fmt"
	"io"
	"os"
	"os/exec"
	"path/filepath"
	"slices"
	"strconv"
	"strings"
	"time"
	"unicode/utf8"
)

func digest(t string) string { return fmt.Sprintf("%x", sha256.Sum256([]byte(t))) }

func (s server) git(ctx context.Context, args ...string) (string, error) {
	cmd := exec.CommandContext(ctx, "git", append([]string{"--literal-pathspecs", "--no-optional-locks", "-c", "core.fsmonitor=false"}, args...)...)
	cmd.Dir = s.root.Name()
	cmd.Env = append(os.Environ(), "GIT_TERMINAL_PROMPT=0", "GIT_NO_LAZY_FETCH=1")
	out, err := cmd.StdoutPipe()
	if err != nil {
		return "", err
	}
	if err = cmd.Start(); err != nil {
		return "", err
	}
	data, err := io.ReadAll(io.LimitReader(out, 1<<20+1))
	out.Close()
	wait := cmd.Wait()
	if len(data) > 1<<20 {
		return "", errors.New("Git output too large")
	}
	if err != nil {
		return "", err
	}
	if wait != nil {
		return "", wait
	}
	return string(data), nil
}

func (s server) permitted(path string, gone bool) bool {
	if !utf8.ValidString(path) || !filepath.IsLocal(path) {
		return false
	}
	current := "."
	for _, part := range strings.Split(path, "/") {
		if !allowed(part) {
			return false
		}
		current = filepath.Join(current, part)
		st, err := s.root.Lstat(current)
		if err != nil {
			if gone && os.IsNotExist(err) {
				continue
			}
			return false
		}
		if st.Mode()&os.ModeSymlink != 0 || (!st.IsDir() && !st.Mode().IsRegular()) {
			return false
		}
		if current == path && !st.Mode().IsRegular() {
			return false
		}
	}
	return true
}

type change struct {
	Path  string `json:"path"`
	From  string `json:"from,omitempty"`
	State string `json:"state"`
	Plus  *int   `json:"plus,omitempty"`
	Minus *int   `json:"minus,omitempty"`
	Note  string `json:"note,omitempty"`
}

func (s server) changes(ctx context.Context) ([]change, error) {
	prefix, err := s.git(ctx, "rev-parse", "--show-prefix")
	if err != nil {
		return nil, errors.New("Git リポジトリを確認できません")
	}
	prefix = strings.TrimSuffix(prefix, "\n")
	raw, err := s.git(ctx, "status", "--porcelain=v1", "-z", "--untracked-files=all", "--renames", "--", ".")
	if err != nil {
		return nil, err
	}
	parts := strings.Split(raw, "\x00")
	var rows = []change{}
	index := map[string]int{}
	for i := 0; i < len(parts); i++ {
		v := parts[i]
		if len(v) < 4 {
			continue
		}
		r := change{State: v[:2]}
		if strings.ContainsAny(r.State, "RC") {
			i++
			if i >= len(parts) || !strings.HasPrefix(parts[i], prefix) {
				continue
			}
			r.From = strings.TrimPrefix(parts[i], prefix)
			if !s.permitted(r.From, true) {
				continue
			}
		}
		if !strings.HasPrefix(v[3:], prefix) {
			continue
		}
		r.Path = strings.TrimPrefix(v[3:], prefix)
		if !s.permitted(r.Path, true) {
			continue
		}
		if strings.Contains(r.State, "U") || r.State == "AA" || r.State == "DD" {
			r.Note = "競合"
		}
		index[r.Path] = len(rows)
		rows = append(rows, r)
	}
	stats, err := s.git(ctx, "diff", "--relative", "--no-ext-diff", "--no-textconv", "--numstat", "-z", "HEAD", "--", ".")
	if err == nil {
		data := strings.Split(stats, "\x00")
		for i := 0; i < len(data); i++ {
			f := strings.SplitN(data[i], "\t", 3)
			if len(f) != 3 {
				continue
			}
			path := f[2]
			if path == "" && i+2 < len(data) {
				i += 2
				path = data[i]
			}
			j, ok := index[path]
			if !ok {
				continue
			}
			a, ea := strconv.Atoi(f[0])
			d, ed := strconv.Atoi(f[1])
			if ea != nil || ed != nil {
				rows[j].Note = "バイナリ"
				continue
			}
			rows[j].Plus = &a
			rows[j].Minus = &d
		}
		for i, r := range rows {
			if r.Plus == nil && r.State != "??" && r.Note == "" {
				rows[i].Note = "合算差分なし"
			}
		}
	}
	slices.SortFunc(rows, func(a, b change) int { return strings.Compare(a.Path, b.Path) })
	return rows, nil
}

func (s server) patch(ctx context.Context, path string, ignore bool) (string, error) {
	if !s.permitted(path, true) {
		return "", errors.New("denied")
	}
	_, err := s.git(ctx, "rev-parse", "--show-prefix")
	if err != nil {
		return "", errors.New("Git リポジトリを確認できません")
	}
	_, headErr := s.git(ctx, "rev-parse", "--verify", "HEAD")
	old, oldErr := s.git(ctx, "ls-tree", "-z", "HEAD", "--", path)
	exists := oldErr == nil && old != ""
	if exists && !strings.HasPrefix(old, "100") {
		return "", errors.New("unsupported base")
	}
	if headErr == nil && oldErr != nil {
		return "", oldErr
	}
	v, reason := s.handle(request{Method: "read", Path: path})
	if reason != "" {
		if _, e := s.root.Lstat(path); !exists || !os.IsNotExist(e) {
			return "", errors.New(reason)
		}
	}
	if !exists && headErr == nil {
		rows, e := s.changes(ctx)
		if e != nil {
			return "", e
		}
		for _, r := range rows {
			if r.Path != path || r.From == "" || !strings.Contains(r.State, "R") {
				continue
			}
			base, e := s.git(ctx, "ls-tree", "-z", "HEAD", "--", r.From)
			if e != nil || !strings.HasPrefix(base, "100") {
				return "", errors.New("unsupported rename base")
			}
			args := []string{"diff", "--relative", "--no-ext-diff", "--no-textconv", "--no-color", "--find-renames=1%"}
			if ignore {
				args = append(args, "-w")
			}
			diff, e := s.git(ctx, append(args, "HEAD", "--", r.From, path)...)
			if e != nil || !utf8.ValidString(diff) || strings.IndexByte(diff, 0) >= 0 {
				return "", errors.New("unsupported rename")
			}
			return diff, nil
		}
	}
	if !exists {
		if v == nil {
			return "", errors.New("missing file")
		}
		text := v.(string)
		if text == "" {
			return "新規の空ファイル", nil
		}
		lines := strings.Split(strings.TrimSuffix(text, "\n"), "\n")
		result := fmt.Sprintf("--- /dev/null\n+++ b/%s\n@@ -0,0 +1,%d @@\n+", path, len(lines)) + strings.Join(lines, "\n+") + "\n"
		if !strings.HasSuffix(text, "\n") {
			result += "\\ No newline at end of file\n"
		}
		if len(result) > 1<<20 {
			return "", errors.New("diff too large")
		}
		return result, nil
	}
	args := []string{"diff", "--relative", "--no-ext-diff", "--no-textconv", "--no-color", "--no-renames"}
	if ignore {
		args = append(args, "-w")
	}
	patch, err := s.git(ctx, append(args, "HEAD", "--", path)...)
	if err != nil {
		return "", err
	}
	if !utf8.ValidString(patch) || bytes.IndexByte([]byte(patch), 0) >= 0 {
		return "", errors.New("unsupported diff")
	}
	return patch, nil
}

func (s server) observe(ctx context.Context, p, m object) error {
	ctx, stop := context.WithTimeout(ctx, 6*time.Second)
	defer stop()
	branch, _ := s.git(ctx, "symbolic-ref", "--quiet", "--short", "HEAD")
	head, _ := s.git(ctx, "rev-parse", "--verify", "HEAD")
	if branch == "" && len(head) >= 8 {
		branch = "HEAD · " + head[:8]
	}
	m["branch"] = strings.TrimSpace(branch)
	m["head"] = strings.TrimSpace(head)
	paths, _ := p["paths"].([]any)
	if len(paths) > 4 {
		return errors.New("too many revisions")
	}
	revisions := map[string]string{}
	for _, name := range paths {
		if ctx.Err() != nil {
			return ctx.Err()
		}
		if path, ok := name.(string); ok {
			if v, e := s.handle(request{Method: "read", Path: path}); e == "" {
				revisions[path] = digest(v.(string))
			} else {
				revisions[path] = "unavailable"
			}
		}
	}
	m["versions"] = revisions
	if p["changes"] == true {
		rows, err := s.changes(ctx)
		if err != nil {
			m["gitError"] = err.Error()
		} else {
			m["changes"] = rows
		}
		if path, _ := p["path"].(string); path != "" {
			if patch, err := s.patch(ctx, path, p["ignore"] == true); err == nil {
				m["patchVersion"] = digest(patch)
			} else {
				m["patchVersion"] = "unavailable"
			}
		}
	}
	return ctx.Err()
}
