"""Run viewer requests against a disposable workspace. No user project needed."""
import json
import pathlib
import subprocess
import sys
import tempfile
import time

binary = pathlib.Path(sys.argv[1]).resolve()
with tempfile.TemporaryDirectory(dir="/tmp") as tmp:
    root = pathlib.Path(tmp).resolve()
    def git(*args):
        subprocess.run(["git", *args], cwd=root, check=True)
    git("init", "-q")
    (root / "go.mod").write_text("module fixture.local/takt\n\ngo 1.22\n")
    sample = root / "main.go"
    sample.write_text("package main\nfunc Hello() {}\nfunc main() { Hello() }\n")
    git("add", ".")
    git("-c", "user.name=Test", "-c", "user.email=test@example.invalid",
        "-c", "commit.gpgsign=false", "commit", "-qm", "test")
    sample.write_text('package main\nfunc Hello() {}\nfunc main() { println("日本"); Hello() }\n')
    (root / ".env").write_text("Hello")
    (root / "link").symlink_to(".env")
    with subprocess.Popen([binary, "viewer", root, root / "sock"], stdin=subprocess.PIPE,
                          stdout=subprocess.PIPE, text=True) as proc:
        def receive():
            result = json.loads(proc.stdout.readline())
            assert "error" not in result, result.get("error")
            return result
        def request(action, **args):
            args.update(requestID=str(time.monotonic_ns()),lane="test")
            print(json.dumps(dict(action=action, args=args, thread="fixture")),file=proc.stdin,flush=True)
            return receive()
        try:
            print(receive()["features"])
            hit = request("search",query="Hello",body=True)
            assert [(h["path"],h["line"]) for h in hit["hits"]] == [("main.go",2),("main.go",3)]
            diff = request("show_diff",path="main.go")
            assert "+func main()" in diff["text"]
            info = request("observe",changes=True,path="main.go")
            assert info["patchVersion"] == diff["version"]
            print("PASS search, privacy, diff, observation")
            code = request("show_code",path="main.go")
            col = code["text"].splitlines()[2].encode().index(b"Hello")+1
            result = request("resolve_symbol",path="main.go",line=3,column=col,
                             originVersion=code["version"])["target"]
            assert result["line"] == 2 and result["path"] == "main.go",result
            request("show_code", path=result["path"],line=2,expected=result["version"],
                    origin="main.go",originVersion=code["version"])
            print("PASS definition, Japanese UTF-8 column, version check")
            names = [str(i)+".txt" for i in range(40)]
            for path in names:
                (root/path).write_bytes(b"A"*(1<<20))
            samples = []
            for i in range(0,40,4):
                start = time.monotonic()
                observed = request("observe",paths=names[i:i+4])
                assert len(observed["versions"]) == 4 and "unavailable" not in observed["versions"].values()
                samples.append(round(1000*(time.monotonic()-start),1))
            print("PASS 40 MiB, 10 batches, p95 ms",max(samples))
        finally:
            proc.stdin.close()
            proc.wait(timeout=5)
