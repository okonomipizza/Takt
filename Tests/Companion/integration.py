import sys, json, os, subprocess, tempfile, time, signal
from pathlib import Path
signal.alarm(45)
out=Path(__file__).resolve().parents[3]
server=str(out/'takt-companion-server')
with tempfile.TemporaryDirectory(dir="/private/tmp") as tmp:
    root=Path(tmp)/'fixture'
    root.mkdir()
    sock=tmp+'/view.sock'
    path=root/'sample.go'
    def git(*args):
        subprocess.run(['git',*args],cwd=root,check=True,stdout=subprocess.DEVNULL)
    git('init','-q')
    path.write_text('package demo\nfunc Next() int {return 1}\n')
    git('add','sample.go')
    git('-c','user.email=test@example.invalid','-c','user.name=Test','-c','commit.gpgsign=false','commit','-qm','base')
    path.write_text('package demo\nfunc Next() int {return 2}\n')
    app=subprocess.Popen([out/'TaktReader',server,'viewer',root,sock],env=dict(os.environ,TAKT_TEST_HOME=tmp))
    real='--codex' in sys.argv
    home=Path(tmp)/'home'
    home.mkdir()
    (home/'config.toml').write_text('[mcp_servers.takt]\ncommand = '+json.dumps(server)+'\nargs = '+json.dumps(['mcp',str(root),sock])+'\n')
    cmd=['codex','app-server'] if real else [server,'mcp',root,sock]
    mcp=subprocess.Popen(cmd,stdin=subprocess.PIPE,stdout=subprocess.PIPE,text=True,cwd=root,env=dict(os.environ,CODEX_HOME=str(home)))
    seq=0
    def rpc(method,params):
        global seq
        seq+=1
        print(json.dumps(dict(jsonrpc='2.0',id=seq,method=method,params=params)),file=mcp.stdin,flush=True)
        for raw in mcp.stdout:
            obj=json.loads(raw)
            if obj.get('id')==seq and 'method' not in obj:
                assert 'result' in obj,obj.get('error')
                return obj['result']
        raise RuntimeError('disconnected')
    try:
        for i in range(100):
            if Path(sock).exists():break
            time.sleep(.1)
        if real:
            rpc('initialize',dict(clientInfo=dict(name='takt_integration',version='1'),capabilities=dict(experimentalApi=True)))
            print(json.dumps(dict(method='initialized')),file=mcp.stdin,flush=True)
            ids={k:rpc('thread/start',dict(cwd=str(root),ephemeral=True,sandbox='read-only',approvalPolicy='never'))['thread']['id'] for k in 'AB'}
        else:
            assert len(rpc('tools/list',{})['tools'])==7
        def call(name,thread='A',fail=False,**args):
            params={'name':name,'arguments':args,'_meta':{'threadId':thread}}
            res=rpc('mcpServer/tool/call',dict(threadId=ids[thread],server='takt',tool=name,arguments=args)) if real else rpc('tools/call',params)
            data=json.loads(res['content'][0]['text'])
            print(name,thread,data,flush=True)
            assert bool(res.get('isError'))==fail
            return data
        call('open_view')
        assert call('show_code',path='sample.go',line=2)['path']=='sample.go'
        call('show_code','B',path='sample.go',line=1)
        call('show_code','A',fail=True,path='sample.go',line=999)
        assert call('get_view_state','B')['path']=='sample.go'
        assert call('open_view','A')['path']=='sample.go'
        call('get_selection',fail=True)
        call('show_code',fail=True,path='../file')
        d=json.dumps(dict(schemaVersion=1,type='artifact',format='diagram',id='a',title='Demo',content=dict(nodes=[dict(id='one',label='Next',file='sample.go',line=2)],edges=[])))
        first=call('show_diagram',diagram=d)['diagramId']
        second=call('show_diagram',parent=first,diagram=d)['diagramId']
        assert first!=second
        assert call('show_diff','B',path='sample.go')['tab']==2
        call('get_selection','A',fail=True)
        call('show_diagram','B',parent=first,diagram=d,fail=True)
        restored=call('open_view')
        assert restored['diagramId']==second and restored['count']==2 and restored['tab']==0
        examples=json.loads((out/'Takt/Skills/takt-diagrams/references/examples.json').read_text())
        assert len(examples)==10
        for count,example in enumerate(examples,3):
            example['content']['nodes'][0].update(file='sample.go',line=2)
            result=call('show_diagram',diagram=json.dumps(example,ensure_ascii=False))
            assert result['diagramId'] and call('open_view')['count']==count
        if real:
            import sqlite3
            with sqlite3.connect(str(Path(tmp)/'reader.sqlite')) as db:
                saved={r[0] for r in db.execute('select substr(scope,37) from views')}
                assert set(ids.values()).issubset(saved), 'Codex session IDs changed'
        if '--agents' in sys.argv:
            from agents import probe
            probe(server, root, sock, tmp, d)
            assert call('open_view')['count']==12
        print('PASS')
    finally:
        mcp.stdin.close()
        mcp.wait(3)
        app.terminate()
        app.wait(5)
