// Isolated stdio MCP fixture. Only the two synthetic functions may be displayed.
package main

import (
	"bufio"
	"bytes"
	"context"
	"encoding/json"
	"fmt"
	"net"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"time"
)

type M = map[string]any

func main() {
	exe, _ := os.Executable()
	dir := filepath.Dir(exe)
	socket := filepath.Join(dir, "viewer.sock")
	if len(os.Args) == 2 && os.Args[1] == "viewer" {
		listener, err := net.Listen("unix", socket)
		if err != nil {
			panic(err)
		}
		defer listener.Close()
		fmt.Println("ready")
		acks := bufio.NewScanner(os.Stdin)
		for i := 0; i < 3; i++ {
			listener.(*net.UnixListener).SetDeadline(time.Now().Add(45 * time.Second))
			c, err := listener.Accept()
			if err != nil {
				return
			}
			c.SetDeadline(time.Now().Add(8 * time.Second))
			var event M
			if json.NewDecoder(c).Decode(&event) == nil {
				json.NewEncoder(os.Stdout).Encode(event)
				if acks.Scan() && acks.Text() == "ok" {
					fmt.Fprintln(c, "ok")
				}
			}
			c.Close()
		}
		return
	}
	enc := json.NewEncoder(os.Stdout)
	scan := bufio.NewScanner(os.Stdin)
	for scan.Scan() {
		var q M
		if json.Unmarshal(scan.Bytes(), &q) != nil {
			continue
		}
		p, _ := q["params"].(M)
		if q["id"] == nil {
			f, e := os.OpenFile(filepath.Join(dir, "events"), os.O_CREATE|os.O_WRONLY|os.O_APPEND, 0600)
			if e == nil {
				fmt.Fprintln(f, q["method"])
				f.Close()
			}
			continue
		}
		r := M{"id": q["id"], "jsonrpc": "2.0"}
		switch q["method"] {
		case "initialize":
			r["result"] = M{"protocolVersion": p["protocolVersion"], "capabilities": M{"tools": M{}}, "serverInfo": M{"name": "takt_probe", "version": "1"}}
		case "tools/list":
			r["result"] = M{"tools": []M{{"name": "show_code", "description": "Show fixture", "inputSchema": M{"type": "object", "properties": M{"line": M{"type": "integer", "enum": []int{3, 4}}}, "required": []string{"line"}}}}}
		case "tools/call":
			args, _ := p["arguments"].(M)
			line, _ := args["line"].(float64)
			if p["name"] != "show_code" || !(line == 3 || line == 4) {
				r["error"] = M{"code": -32602, "message": "unsupported fixture"}
				break
			}
			ctx, cancel := context.WithTimeout(context.Background(), 4*time.Second)
			c := exec.CommandContext(ctx, filepath.Join(dir, "takt-server"), "stdio", filepath.Join(dir, "fixture"))
			c.Stdin = strings.NewReader(`{"id":"1","method":"hello"}
{"id":"2","method":"read","path":"sample.go"}
`)
			out, err := c.Output()
			cancel()
			dec := json.NewDecoder(bytes.NewReader(out))
			var hello, res M
			if err != nil || dec.Decode(&hello) != nil || dec.Decode(&res) != nil {
				r["error"] = M{"code": -32603, "message": "read failed"}
				break
			}
			src, _ := res["result"].(string)
			rows := strings.Split(src, "\n")
			if len(rows) < 4 {
				r["error"] = M{"code": -32603, "message": "fixture unavailable"}
				break
			}
			meta, _ := p["_meta"].(M)
			keys := []string{}
			for k := range meta {
				keys = append(keys, k)
			}
			// Only compare identifiers inside the isolated test; never return arbitrary metadata.
			data := M{"body": src, "src": rows[int(line)-1], "keys": keys, "pid": os.Getpid(), "thread": meta["threadId"], "line": line}
			conn, err := net.DialTimeout("unix", socket, time.Second)
			if err != nil {
				return
			}
			conn.SetDeadline(time.Now().Add(8 * time.Second))
			json.NewEncoder(conn).Encode(data)
			ack, err := bufio.NewReader(conn).ReadString('\n')
			conn.Close()
			if err != nil || ack != "ok\n" {
				return
			}
			delete(data, "thread")
			delete(data, "body")
			raw, _ := json.Marshal(data)
			r["result"] = M{"content": []M{{"type": "text", "text": string(raw)}}}
		default:
			r["error"] = M{"code": -32601, "message": "unknown"}
		}
		if enc.Encode(r) != nil {
			return
		}
	}
}
