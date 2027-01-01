package main

import (
	"context"
	"testing"
	"time"
)

func TestViewerQueue(t *testing.T) {
	started := make(chan string, 10)
	result := make(chan string, 10)
	release := make(chan struct{})
	q := newViewQueue(func(ctx context.Context, m object) error {
		id := m["id"].(string)
		started <- id
		if id == "a" || id == "b" {
			select {
			case <-ctx.Done():
				return ctx.Err()
			case <-release:
			}
		}
		return nil
	}, func(m object) { result <- m["id"].(string) })
	defer q.close()
	send := func(id, lane, action string) {
		q.submit(object{"id": id, "action": action, "args": object{"lane": lane, "requestID": id}})
	}
	next := func(c chan string) string {
		select {
		case s := <-c:
			return s
		case <-time.After(3 * time.Second):
			t.Fatal("worker stalled")
			return ""
		}
	}
	send("a", "doc", "load")
	send("b", "tree", "load")
	next(started)
	next(started)
	send("old", "other", "load")
	send("new", "other", "load")
	send("a", "doc", "cancel")
	if next(result) != "new" {
		t.Fatal("obsolete response")
	}
	send("c", "tree", "load")
	send("b", "tree", "cancel")
	if next(result) != "c" {
		t.Fatal("stale cancel")
	}
	close(release)
}
