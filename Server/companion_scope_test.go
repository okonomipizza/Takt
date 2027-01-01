package main

import "testing"

func TestClientScope(t *testing.T) {
	base := clientScope{ephemeral: "first"}
	if base.thread(object{"threadId": "legacy"}) != "legacy" {
		t.Fatal("lost history")
	}
	for _, id := range []any{"", nil, "local-browser", "takt:pi:secret", 123} {
		if base.thread(object{"threadId": id}) != "" {
			t.Fatal("accepted invalid legacy ID")
		}
	}
	a, b := clientScope{agent: "a", ephemeral: "one"}, clientScope{agent: "b", ephemeral: "two"}
	meta := object{"threadId": "same"}
	if a.thread(meta) == b.thread(meta) || a.thread(meta) == base.thread(meta) || a.thread(nil) == a.thread(meta) {
		t.Fatal("session collision")
	}
	if base.thread(nil) == (clientScope{ephemeral: "second"}).thread(nil) {
		t.Fatal("process collision")
	}
	a.fixed = "same"
	if a.thread(nil) != a.thread(object{"sessionId": "other"}) {
		t.Fatal("fixed session overridden")
	}
}

func TestCodexThreadWithinSession(t *testing.T) {
	for _, id := range []string{"first", "second"} {
		if (clientScope{}).thread(object{"sessionId": "shared", "threadId": id}) != id {
			t.Fatal("lost Codex thread identity")
		}
	}
}
