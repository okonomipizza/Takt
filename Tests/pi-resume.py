"""Optional Pi CLI check in an isolated home. No prompt or provider credentials."""
import tempfile,os,subprocess,json,uuid,pathlib,shutil,select
with tempfile.TemporaryDirectory() as tmp:
 d=pathlib.Path(tmp).resolve()
 env=dict(HOME=str(d),PI_CODING_AGENT_DIR=str(d/'agent'),PATH=os.environ['PATH'],PI_SKIP_VERSION_CHECK='1')
 def rpc(args,requests):
  p=subprocess.Popen([shutil.which('pi'),'--mode','rpc','--no-extensions','--no-skills','--no-tools']+args,env=env,cwd=d,stdin=subprocess.PIPE,stdout=subprocess.PIPE,stderr=subprocess.PIPE,text=True)
  try:
   for q in requests:
    p.stdin.write(json.dumps(q)+'\n');p.stdin.flush()
    assert select.select([p.stdout],[],[],12)[0]
    line=p.stdout.readline()
    if not line:raise Exception(p.stderr.read()[:350])
    x=json.loads(line)
    assert x['success'],x.get('error')
    yield x['data']
  finally:
   p.kill();p.wait()
 state={'type':'get_state','id':'takt'}
 first,=rpc([], [state])
 print(first['messageCount'],first['pendingMessageCount'],first['isStreaming'])
 f=pathlib.Path(first['sessionFile'])
 assert d in f.parents
 f.parent.mkdir(parents=True,exist_ok=True)
 stamp='2026-05-01T00:00:00.000Z'
 entries=[dict(type='session',id=first['sessionId'],version=3,timestamp=stamp,cwd=str(d)),dict(type='thinking_level_change',id='ff11ff11',parentId=None,timestamp=stamp,thinkingLevel=first['thinkingLevel']),dict(type='message',id='abcd1234',parentId='ff11ff11',timestamp=stamp,message=dict(role='user',content='fixture',timestamp=1777593600000))]
 f.write_text(''.join(json.dumps(x)+'\n' for x in entries))
 second,tail=rpc(['--session',first['sessionId']],[state,dict(type='get_entries',id='check',since='abcd1234')])
 assert second['sessionId']==first['sessionId'] and tail['leafId']=='abcd1234' and tail['entries']==[]
 print('PASS Pi real session resume and get_entries')
 entries.append(dict(type='message',id='dddd2222',parentId='abcd1234',timestamp=stamp,message=dict(role='assistant',content=[dict(type='text',text='fixture reply')],stopReason='stop',timestamp=1777593600001)))
 f.write_text(''.join(json.dumps(x)+'\n' for x in entries))
 state2,history=rpc(['--session',first['sessionId']],[state,dict(type='get_entries',id='recover')])
 assert state2['sessionId']==first['sessionId'] and history['leafId']=='dddd2222'
 assert history['entries'][-2:]==entries[-2:]
 print('PASS Pi real get_entries user / assistant / parent chain')
 (d/'agent/models.json').write_text(json.dumps({'providers':{'fixture':dict(api='openai-completions',baseUrl='http://127.0.0.1:1/v1',apiKey='fixture',models=[dict(id='demo')])}}))
 model=dict(provider='fixture',id='demo')
 selected,=rpc(['--provider',model['provider'],'--model',model['id']],[state])
 assert all(model[k]==selected['model'][k] for k in ('provider','id'))
 print('PASS Pi explicit provider and model match')
