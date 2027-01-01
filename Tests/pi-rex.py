"""Optional local Rex + installed Pi round trip with a loopback-only model."""
import json
import select
import os
from pathlib import Path
import shlex
import shutil
import subprocess
import sys
import tempfile
import threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

calls = []
disconnected = threading.Event()


def await_disconnect(sock):
    if select.select([sock], [], [], 15)[0]:
        try:
            if not sock.recv(1):
                disconnected.set()
        except ConnectionResetError:
            disconnected.set()


class Model(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def do_POST(self):
        data = json.loads(self.rfile.read(int(self.headers['Content-Length'])))
        calls.append(self.path)
        n = len(calls)
        messages = data['messages']
        if n > 7:
            provider_id = ['ollama-cloud', 'deepseek'][n - 8]
            assert self.path == f'/{provider_id}/v1/chat/completions'
            assert data['model'] == 'deepseek-takt-fixture'
            assert f'fixture-{provider_id}' in str(messages[-1]['content'])
            assert not any(m['role'] == 'assistant' for m in messages)
            answer = 'reply-' + provider_id
        else:
            assert self.path == '/v1/chat/completions' and data['model'] == 'demo'
            assert f'fixture-question-{n}' in str(messages[-1]['content'])
            if n == 2:
                assert any(m['role'] == 'assistant' and 'fixture-answer-1' in str(m['content']) for m in messages)
            answer = (root / f'answer-{n}').read_text()
        self.send_response(200)
        self.send_header('Content-Type', 'text/event-stream')
        self.end_headers()
        for delta, finish in [({'role':'assistant','content':answer}, None), ({}, 'stop')]:
            chunk = dict(id=f'chatcmpl-{n}', object='chat.completion.chunk', model=data['model'],
                         choices=[dict(index=0, delta=delta, finish_reason=finish)])
            self.wfile.write(('data: ' + json.dumps(chunk) + '\n\n').encode())
            if n == 7:
                return await_disconnect(self.connection)
        self.wfile.write(b'data: [DONE]\n\n')


with tempfile.TemporaryDirectory(prefix='takt-pi-') as tmp, ThreadingHTTPServer(('127.0.0.1', 0), Model) as server:
    root = Path(tmp).resolve()
    agent = root / 'agent'
    agent.mkdir()
    provider = dict(api='openai-completions', baseUrl=f'http://127.0.0.1:{server.server_port}/v1',
                    apiKey='fixture', models=[dict(id='demo')])
    (agent / 'models.json').write_text(json.dumps(dict(providers=dict(fixture=provider))))
    launch = root / 'launch'
    command = ['/usr/bin/env','-i',f'HOME={root}',f'PI_CODING_AGENT_DIR={agent}',
               'PATH=' + os.environ['PATH'],'PI_OFFLINE=1','PI_SKIP_VERSION_CHECK=1',shutil.which('pi')]
    launch.write_text('#!/bin/bash\nexec ' + ' '.join(map(shlex.quote, command)) + ' "$@"\n')
    launch.chmod(0o700)
    threading.Thread(target=server.serve_forever, daemon=True).start()
    try:
        subprocess.run([sys.argv[1], '--live-pi-local', root], check=True, timeout=120)
        subprocess.run([sys.argv[1], '--live-pi-local', '--verify-visuals', root], check=True, timeout=20)
        assert disconnected.wait(10), "model stream still open after cancellation"
        assert len(calls) == 7
        providers = {
            name: dict(api='openai-completions', baseUrl=f'http://127.0.0.1:{server.server_port}/{name}/v1',
                       apiKey='fixture', models=[dict(id='deepseek-takt-fixture')])
            for name in ('ollama-cloud', 'deepseek')
        }
        (agent / 'models.json').write_text(json.dumps(dict(providers=providers)))
        subprocess.run([sys.argv[1], '--live-pi-local', '--provider-pair', root], check=True, timeout=90)
        assert len(calls) == 9
    finally:
        server.shutdown()
