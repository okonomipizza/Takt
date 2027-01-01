package main

import (
	"context"
	"fmt"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func TestWorkspaceChanges(t *testing.T) {
	d := t.TempDir()
	r, err := os.OpenRoot(d)
	if err != nil {
		t.Fatal(err)
	}
	defer r.Close()
	s := server{root: r}
	ctx := context.Background()
	git := func(a ...string) {
		if _, e := s.git(ctx, a...); e != nil {
			t.Fatal(a, e)
		}
	}
	write := func(path, text string) {
		if e := os.WriteFile(filepath.Join(d, path), []byte(text), 0600); e != nil {
			t.Fatal(e)
		}
	}
	git("init", "-q")
	write("元 file.go", "x\n")
	write("remove", "gone\n")
	write("both", "base\n")
	write(".env", "test")
	git("add", ".")
	if b, e := s.patch(ctx, "元 file.go", false); e != nil || !strings.Contains(b, "+x") {
		t.Fatal(e, b)
	}
	git("-c", "user.email=a@example.invalid", "-c", "user.name=Test", "-c", "commit.gpgsign=false", "commit", "-qm", "base")
	agent := object{"action": "show_diff", "args": object{"path": "both"}}
	if err := s.prepareView(ctx, agent, false); err != nil || agent["head"] == nil || agent["head"] == "" {
		t.Fatal(err, agent)
	}
	git("mv", "元 file.go", "new name.go")
	git("rm", "remove")
	write("both", "index\n")
	git("add", "both")
	write("both", "base\n")
	write(".env", "other")
	write("extra", "a\nb")
	if e := os.Symlink(".env", filepath.Join(d, "alias")); e != nil {
		t.Fatal(e)
	}
	rows, e := s.changes(ctx)
	if e != nil || len(rows) != 4 {
		t.Fatal(e, rows)
	}
	for _, row := range rows {
		switch row.Path {
		case "new name.go":
			if row.From != "元 file.go" {
				t.Fatal(row)
			}
		case "both":
			if row.Note != "合算差分なし" {
				t.Fatal(row)
			}
		case "extra", "remove":
		default:
			t.Fatal(row)
		}
	}
	for name, expect := range map[string]string{"remove": "-gone", "extra": "+b", "new name.go": "rename from"} {
		if b, e := s.patch(ctx, name, false); e != nil || !strings.Contains(b, expect) {
			t.Fatal(name, e, b)
		}
	}
	write("new name.go", "x\ny\n")
	if b, e := s.patch(ctx, "new name.go", false); e != nil || strings.Contains(b, "\n+x") || !strings.Contains(b, "\n+y") {
		t.Fatal(e, b)
	}
	for _, name := range []string{".env", "alias", "../x"} {
		if _, e := s.patch(ctx, name, false); e == nil {
			t.Fatal(name)
		}
	}
}

func TestSearchBudgetAndIsolation(t *testing.T) {
	d := t.TempDir()
	r, e := os.OpenRoot(d)
	if e != nil {
		t.Fatal(e)
	}
	defer r.Close()
	s := server{root: r}
	for _, name := range []string{"a.go", "b.go", "id_rsa", ".env", "secret.pem"} {
		if e := os.WriteFile(filepath.Join(d, name), []byte("a\n日本語\n"), 0600); e != nil {
			t.Fatal(e)
		}
	}
	if e := os.Symlink("a.go", filepath.Join(d, "link")); e != nil {
		t.Fatal(e)
	}
	args := object{"query": "日本語", "body": true}
	m := object{}
	if e := s.search(context.Background(), args, m); e != nil {
		t.Fatal(e)
	}
	hits := m["hits"].([]searchHit)
	if len(hits) != 2 || hits[0].Line != 2 || hits[0].Path != "a.go" || hits[1].Path != "b.go" {
		t.Fatal(hits)
	}
	ctx, cancel := context.WithCancel(context.Background())
	cancel()
	if s.search(ctx, args, m) == nil {
		t.Fatal("missed cancellation")
	}
	for i := 0; i < 35; i++ {
		if e := os.WriteFile(filepath.Join(d, fmt.Sprint("data", i)), make([]byte, 1<<20), 0600); e != nil {
			t.Fatal(e)
		}
	}
	if e := s.search(context.Background(), args, m); e != nil || m["partial"] != true || m["readBytes"].(int) > 32<<20 {
		t.Fatal(e, m)
	}
}

func TestDefinitionScope(t *testing.T) {
	d := t.TempDir()
	r, e := os.OpenRoot(d)
	if e != nil {
		t.Fatal(e)
	}
	defer r.Close()
	s := server{root: r}
	name := "dir: 日本.go"
	body := "package main\nfunc Foo() {}"
	os.WriteFile(filepath.Join(d, name), []byte(body), 0600)
	read := func(path string) (string, error) {
		if path != name {
			t.Fatalf("unexpected read %s", path)
		}
		return body, nil
	}
	m := object{}
	if e := s.definition(filepath.Join(d, name)+":2:6-9: defined here as x", read, m); e != nil {
		t.Fatal(e)
	}
	if m["target"].(object)["version"] != digest(body) {
		t.Fatal(m)
	}
	for _, bad := range []string{"../outside.go:1:1", "/etc/passwd:1:1", "missing", name + ":20:1"} {
		if s.definition(bad, read, m) == nil {
			t.Fatal(bad)
		}
	}
	for _, field := range []string{"originVersion", "expected"} {
		args := object{"origin": name, "path": name, "originVersion": digest(body), "expected": digest(body)}
		args[field] = "old"
		if s.prepareView(context.Background(), object{"action": "show_code", "args": args}, true) == nil {
			t.Fatal(field)
		}
	}
}
