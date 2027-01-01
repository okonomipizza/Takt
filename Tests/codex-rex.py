"""Local Rex + installed Codex, isolated config and synthetic Responses SSE."""
import json
import select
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
        messages = data['input']
        assert self.path == '/v1/responses' and data['model'] == 'gpt-5'
        assert n <= 7 and f'fixture-question-{n}' in str(messages[-1]['content'])
        if n == 2:
            assert any(m.get('role') == 'assistant' and 'fixture-answer-1' in str(m['content']) for m in messages)
        self.send_response(200)
        self.send_header('Content-Type', 'text/event-stream')
        self.end_headers()

        def send(event, **fields):
            payload = json.dumps(dict(type=event, **fields))
            self.wfile.write(f'event: {event}\ndata: {payload}\n\n'.encode())

        response = dict(id=f'resp_{n}', object='response', model='gpt-5')
        item = dict(id=f'msg_{n}', type='message', role='assistant', phase='final_answer')
        answer = (root / f'answer-{n}').read_text()
        send('response.created', response=dict(response, status='in_progress', output=[]))
        send('response.output_item.added', output_index=0, item=dict(item, content=[]))
        send('response.output_text.delta', output_index=0, content_index=0, item_id=item['id'], delta=answer)
        if n == 7:
            return await_disconnect(self.connection)
        item.update(content=[dict(type='output_text', text=answer, annotations=[])], status='completed')
        send('response.output_item.done', output_index=0, item=item)
        send('response.completed', response=dict(response, status='completed', output=[item]))


with tempfile.TemporaryDirectory(prefix='takt-codex-') as tmp, ThreadingHTTPServer(('127.0.0.1', 0), Model) as server:
    root = Path(tmp).resolve()
    agent = root / 'agent'
    agent.mkdir()
    (agent / 'config.toml').write_text(f'''
model = "gpt-5"
model_provider = "fixture"
check_for_update_on_startup = false
[analytics]
enabled = false
[model_providers.fixture]
name = "Fixture"
base_url = "http://127.0.0.1:{server.server_port}/v1"
wire_api = "responses"
request_max_retries = 0
stream_max_retries = 0
''')
    launch = root / 'launch'
    command = ['/usr/bin/env', '-i', f'HOME={root}', f'CODEX_HOME={agent}',
               'PATH=/usr/bin:/bin:/usr/sbin:/sbin', shutil.which('codex')]
    launch.write_text('#!/bin/bash\nexec ' + ' '.join(map(shlex.quote, command)) + ' "$@"\n')
    launch.chmod(0o700)
    threading.Thread(target=server.serve_forever, daemon=True).start()
    try:
        subprocess.run([sys.argv[1], '--live-codex-local', root], check=True, timeout=120)
        subprocess.run([sys.argv[1], '--live-codex-local', '--verify-visuals', root], check=True, timeout=20)
        assert disconnected.wait(10), "model stream still open after cancellation"
        assert len(calls) == 7
    finally:
        server.shutdown()
