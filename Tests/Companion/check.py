"""Run against a throwaway CODEX_HOME only. No turn/start, login or model request."""
import json, os, subprocess, sys, signal, re
from pathlib import Path

signal.alarm(55)
root = sys.argv[1]
fixture=Path(__file__).resolve().with_name('sample.txt').read_text()
reader=subprocess.Popen([sys.argv[2]],stdin=subprocess.PIPE,stdout=subprocess.PIPE,text=True)
assert re.fullmatch(r'/[a-zA-Z0-9./_-]+',root)
prefix = sys.argv[3:]
cmd = prefix+[f'cd {root}/fixture; env CODEX_HOME={root}/home codex app-server'] if prefix else ['codex','app-server']
if not prefix:
    os.environ['CODEX_HOME']=root+'/home'
    os.chdir(root+'/fixture')
viewer=subprocess.Popen(prefix+[root+'/probe','viewer'],stdin=subprocess.PIPE,stdout=subprocess.PIPE,text=True)
assert viewer.stdout.readline().strip()=='ready'
p = subprocess.Popen(cmd, stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True)
seq = 0
def send(data):
    print(json.dumps(data), file=p.stdin, flush=True)
def rpc(name, **args):
    global seq
    seq += 1
    send(dict(id=seq, method=name, params=args))
    if name=='mcpServer/tool/call':
        view=json.loads(viewer.stdout.readline())
        n=args['arguments']['line']
        assert view['body']==fixture and view['line']==n and view['src']==fixture.splitlines()[n-1]
        match='matched' if view['thread']==args['threadId'] else 'different' if view['thread'] else 'absent'
        print('Mac viewer', n, view['src'], 'threadId',match,flush=True)
        assert match=='matched'
        print(json.dumps(view),file=reader.stdin,flush=True)
        assert reader.stdout.readline().strip()=='rendered'
        print('ok',file=viewer.stdin,flush=True)
    for line in p.stdout:
        r=json.loads(line)
        if r.get('id') == seq and 'method' not in r:
            if 'error' in r: raise RuntimeError(name, r['error']['message'][:220])
            return r['result']
    raise RuntimeError("Disconnected")
try:
    rpc('initialize', clientInfo=dict(name='takt_probe',version='1'), capabilities=dict(experimentalApi=True))
    send(dict(method='initialized'))
    def start():
        return rpc('thread/start', cwd=root+'/fixture', ephemeral=True, approvalPolicy='never', sandbox='read-only')['thread']['id']
    a,b=start(),start()
    assert a!=b
    print('Two distinct threads',flush=True)
    def show(t,n):
        res=rpc('mcpServer/tool/call', threadId=t, server='takt_probe', tool='show_code', arguments={'line':n})
        assert not res.get('isError'), str(res.get('content'))[:120]
        data=json.loads(res['content'][0]['text'])
        assert data['src']==fixture.splitlines()[n-1]
        print('AB'[int(t==b)],n,'meta keys',data['keys'],flush=True)
        return data['pid']
    x=show(a,3)
    y=show(b,4)
    z=show(a,3)
    assert reader.wait(3)==0
    print('SourceReader selection restored')
    print('A/B different process',x!=y,'A reused',x==z)
finally:
    reader.stdin.close()
    if reader.poll() is None: reader.terminate()
    viewer.stdin.close()
    if viewer.poll() is None: viewer.terminate()
    p.stdin.close()
    try: p.wait(3)
    except subprocess.TimeoutExpired: p.terminate()
