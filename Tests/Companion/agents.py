"""Helpers used only inside integration.py's disposable workspace."""
import json, os, shutil, subprocess, time
from pathlib import Path

def probe(server,root,sock,tmp,diagram):
    def client(*options):
        return subprocess.Popen([server,'mcp',root,sock,*options],text=True,
                                stdin=subprocess.PIPE,stdout=subprocess.PIPE)
    def call(p,name,meta=None,**args):
        params=dict(name=name,arguments=args)
        if meta is not None: params['_meta']=meta
        print(json.dumps(dict(jsonrpc="2.0",method="tools/call",id=4,params=params)),file=p.stdin,flush=True)
        reply=json.loads(p.stdout.readline())['result']
        return json.loads(reply['content'][0]['text'])
    def close(p):
        p.stdin.close()
        assert p.wait(3)==0
    a=client('first','A')
    b=client('second','A')
    assert call(a,'open_view')['count']==0
    parent=call(a,'show_diagram',diagram=diagram)['diagramId']
    assert call(b,'open_view')['count']==0
    assert 'error' in call(b,'show_diagram',diagram=diagram,parent=parent)
    close(a)
    close(b)
    a=client('first','A')
    assert call(a,'open_view')['diagramId']==parent
    close(a)
    for _ in range(2):
        p=client()
        assert call(p,'open_view')['count']==0
        assert call(p,'show_diagram',diagram=diagram)['count']==1
        assert call(p,'open_view',{'sessionId':'A'})['count']==0
        assert 'error' in call(p,'get_selection')
        close(p)
    for agent in ['test-agent-one','test-agent-two']:
        p=client()
        print(json.dumps(dict(jsonrpc="2.0",method="initialize",id=1,params=dict(clientInfo=dict(name=agent,version="1"),protocolVersion="2025-06-18"))),file=p.stdin,flush=True)
        assert 'tools' in json.loads(p.stdout.readline())['result']['capabilities']
        assert call(p,'open_view',{'threadId':'A'})['count']==0
        assert call(p,'show_diagram',{'threadId':'A'},diagram=diagram)['count']==1
        close(p)
    print("PASS generic MCP / separate clients / restart / no threadId",flush=True)
    home=Path(tmp)/'pi-home'
    ext=home/'extensions'
    home.mkdir()
    here=Path(__file__).resolve().parent
    shutil.copy(here.parents[1]/'Companion/Pi/takt.ts',home/'takt.ts')
    shutil.copy(here/'PiProbe.ts',home/'probe.ts')
    result=home/'probe-result'
    env=dict(os.environ,PI_CODING_AGENT_DIR=str(home),TAKT_SOCKET=sock,PROBE_RESULT=str(result))
    args=['pi','--offline','--mode','rpc','--no-session','--no-context-files','--no-skills','--no-mcp']
    for test in (True,False):
        if not test: subprocess.run(['bash',here.parents[1]/'Companion/Pi/install.sh'],env=env,check=True)
        pi=subprocess.Popen(args+(['-e',str(home/'probe.ts')] if test else []),cwd=root,env=env,
                            stdin=subprocess.PIPE,stdout=subprocess.PIPE,text=True)
        try:
            if test:
                for _ in range(300):
                    if result.exists() or pi.poll() is not None:break
                    time.sleep(.05)
                assert result.exists(), 'Pi probe timed out'
                assert result.read_text()=='PASS',result.read_text()
            else:
                print(json.dumps(dict(type="get_commands",id="test")),file=pi.stdin,flush=True)
                response=json.loads(pi.stdout.readline())
                assert any(x['name']=='takt' for x in response['data']['commands']),response
                print(json.dumps(dict(type="prompt",message="/takt sample.go:2")),file=pi.stdin,flush=True)
                for raw in pi.stdout:
                    msg=json.loads(raw)
                    if msg.get('method')=='notify':
                        assert 'Takt · sample.go' in msg['message'],msg
                        break
                else: raise AssertionError('no Pi command response')
        finally:
            pi.terminate()
            pi.wait(5)
    print("PASS Pi session / tool handlers / automatic discovery / offline command")
