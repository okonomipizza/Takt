package main

import (
	"context"
	"crypto/rand"
	"sync"
)

// Only local viewer commands supersede each other. Agent requests retain their
// own acknowledgments; a shared writer preserves JSON line framing.
type viewTask struct {
	key     string
	id      string
	message object
	ctx     context.Context
	cancel  context.CancelFunc
}

type viewQueue struct {
	mu      sync.Mutex
	wake    *sync.Cond
	closed  bool
	pending []*viewTask
	latest  map[string]*viewTask
	workers sync.WaitGroup
}

func newViewQueue(run func(context.Context, object) error, emit func(object)) *viewQueue {
	q := &viewQueue{latest: make(map[string]*viewTask)}
	q.wake = sync.NewCond(&q.mu)
	for range 2 {
		q.workers.Go(func() {
			for {
				t := q.take()
				if t == nil {
					return
				}
				if err := run(t.ctx, t.message); err != nil {
					t.message["error"] = err.Error()
				}
				q.mu.Lock()
				current := q.latest[t.key] == t
				if current {
					delete(q.latest, t.key)
				}
				q.mu.Unlock()
				t.cancel()
				if current {
					emit(t.message)
				}
			}
		})
	}
	return q
}

func (q *viewQueue) take() *viewTask {
	q.mu.Lock()
	defer q.mu.Unlock()
	for !q.closed && len(q.pending) == 0 {
		q.wake.Wait()
	}
	if q.closed {
		return nil
	}
	t := q.pending[0]
	q.pending[0] = nil
	q.pending = q.pending[1:]
	return t
}

func (q *viewQueue) submit(m object) {
	a, _ := m["args"].(object)
	key, _ := a["lane"].(string)
	id, _ := a["requestID"].(string)
	q.mu.Lock()
	defer q.mu.Unlock()
	if q.closed {
		return
	}
	if key == "" {
		key = rand.Text()
	}
	old := q.latest[key]
	if m["action"] == "cancel" && (old == nil || old.id != id) {
		return
	}
	if old != nil {
		old.cancel()
		delete(q.latest, key)
		for i, t := range q.pending {
			if t == old {
				q.pending = append(q.pending[:i], q.pending[i+1:]...)
				break
			}
		}
	}
	if m["action"] == "cancel" {
		return
	}
	ctx, cancel := context.WithCancel(context.Background())
	task := &viewTask{key, id, m, ctx, cancel}
	q.latest[key] = task
	q.pending = append(q.pending, task)
	q.wake.Signal()
}

func (q *viewQueue) close() {
	q.mu.Lock()
	q.closed = true
	for _, t := range q.latest {
		t.cancel()
	}
	clear(q.latest)
	q.pending = nil
	q.wake.Broadcast()
	q.mu.Unlock()
	q.workers.Wait()
}
