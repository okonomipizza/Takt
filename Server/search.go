package main

import (
	"bytes"
	"context"
	"errors"
	"io"
	"path/filepath"
	"strings"
	"time"
	"unicode/utf8"
)

type searchHit struct {
	Path    string `json:"path"`
	Line    int    `json:"line"`
	Excerpt string `json:"excerpt,omitempty"`
	Version string `json:"version,omitempty"`
}

func (s server) search(parent context.Context, args, m object) error {
	term, _ := args["query"].(string)
	if strings.TrimSpace(term) == "" || len(term) > 1024 {
		return errors.New("invalid search")
	}
	body := args["body"] == true
	term = strings.ToLower(term)
	ctx, cancel := context.WithTimeout(parent, 5*time.Second)
	defer cancel()
	budget := 32 << 20
	remaining := 10000
	hits := []searchHit{}
	partial := false
	var walk func(string) bool
	walk = func(dir string) bool {
		if ctx.Err() != nil {
			return false
		}
		v, reason := s.handle(request{Method: "list", Path: dir})
		if reason != "" {
			partial = true
			return true
		}
		for _, item := range v.([]entry) {
			if ctx.Err() != nil || remaining == 0 || len(hits) >= 100 {
				return false
			}
			remaining--
			path := filepath.Join(dir, item.Name)
			if !item.File {
				if !walk(path) {
					return false
				}
				continue
			}
			if !s.permitted(path, false) {
				continue
			}
			if !body {
				if strings.Contains(strings.ToLower(path), term) {
					hits = append(hits, searchHit{Path: path, Line: 1})
				}
				continue
			}
			if budget <= 0 {
				return false
			}
			f, e := s.root.Open(path)
			if e != nil {
				partial = true
				continue
			}
			st, e := f.Stat()
			if e != nil || !st.Mode().IsRegular() || st.Size() > 1<<20 {
				f.Close()
				partial = true
				continue
			}
			data, e := io.ReadAll(io.LimitReader(f, int64(min(budget, 1<<20+1))))
			f.Close()
			budget -= len(data)
			if ctx.Err() != nil {
				return false
			}
			if e != nil || len(data) > 1<<20 || int64(len(data)) != st.Size() {
				partial = true
				continue
			}
			if bytes.IndexByte(data, 0) >= 0 || !utf8.Valid(data) {
				continue
			}
			version := ""
			n := 0
			for line := range strings.SplitSeq(string(data), "\n") {
				n++
				if ctx.Err() != nil {
					return false
				}
				if strings.Contains(strings.ToLower(line), term) {
					if version == "" {
						version = digest(string(data))
					}
					text := []rune(strings.TrimSpace(line))
					hits = append(hits, searchHit{path, n, string(text[:min(len(text), 160)]), version})
					if len(hits) == 100 {
						return false
					}
				}
			}
		}
		return true
	}
	complete := walk("")
	if parent.Err() != nil {
		return parent.Err()
	}
	m["hits"] = hits
	m["partial"] = partial || !complete
	m["readBytes"] = 32<<20 - budget
	return nil
}
