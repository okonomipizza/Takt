package main

import (
	"bytes"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func TestRoot(t *testing.T) {
	d := t.TempDir()
	for _, name := range []string{"hello.swift", ".env", "secret.pem"} {
		if err := os.WriteFile(filepath.Join(d, name), []byte("日本語"), 0600); err != nil {
			t.Fatal(err)
		}
	}
	if err := os.Symlink(".env", filepath.Join(d, "alias")); err != nil {
		t.Fatal(err)
	}
	root, err := os.OpenRoot(d)
	if err != nil {
		t.Fatal(err)
	}
	defer root.Close()
	s := server{root: root, boot: "test"}
	for _, name := range []string{"../hello.swift", ".env", "secret.pem", "alias", "/tmp/x"} {
		if _, e := s.handle(request{Method: "read", Path: name}); e != "denied" {
			t.Fatal(name, e)
		}
	}
	if v, e := s.handle(request{Method: "read", Path: "hello.swift"}); e != "" || v != "日本語" {
		t.Fatal(v, e)
	}
	if v, e := s.handle(request{Method: "list"}); e != "" || len(v.([]entry)) != 1 {
		t.Fatal(v, e)
	}
	var out bytes.Buffer
	if err := s.serve(strings.NewReader(`{"id":"x","method":"list"}`), &out); err != nil || !strings.Contains(out.String(), "hello_required") {
		t.Fatal(out.String())
	}
}
