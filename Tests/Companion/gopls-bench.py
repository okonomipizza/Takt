import os, subprocess as sp, tempfile, time, statistics
with tempfile.TemporaryDirectory(dir="/tmp") as root:
    os.chdir(root)
    open("go.mod","w").write("module test.local/sample\n\ngo 1.22\n")
    open("main.go","w").write("package main\nfunc hello() {}\nfunc main() { hello() }\n")
    expected = None
    for remote in [False,True]:
        first, warm, rss = [], [], []
        for trial in range(10):
            start = time.monotonic()
            sock = root + "/sock"+str(trial)
            addr = "unix;"+sock
            if remote:
                proc = sp.Popen(["gopls","-listen="+addr,"-listen.timeout=60s"],stderr=sp.DEVNULL)
            try:
                while remote and not os.path.exists(sock):
                    time.sleep(.01)
                    assert time.monotonic()-start < 5
                for i in range(31 if trial==9 else 1):
                    cmd = ["gopls"]+(["-remote="+addr] if remote else [])
                    result = sp.check_output(cmd+["definition","./main.go:3:16"],timeout=10)
                    elapsed = time.monotonic()-start
                    expected = expected or result
                    assert expected==result
                    (warm if i else first).append(round(elapsed*1000,1))
                    if remote: rss.append(int(sp.check_output(["ps","-o","rss=","-p",str(proc.pid)])))
                    start = time.monotonic()
            finally:
                if remote:
                    proc.terminate()
                    proc.wait(timeout=5)
        print(remote,statistics.median(first),statistics.median(warm),sorted(warm)[28],max(rss or [0]))
