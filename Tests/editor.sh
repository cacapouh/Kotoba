#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
swiftc -swift-version 5 -target "$(uname -m)-apple-macos15.0" Sources/Format.swift Tests/Editor.swift -o "$work/test"
python3 - "$work/test" <<'PY'
from http.server import BaseHTTPRequestHandler, HTTPServer
import threading, subprocess, sys, json
calls = []
class Mock(BaseHTTPRequestHandler):
    def log_message(self,*args): pass
    def reply(self,*items):
        self.send_response(200)
        self.end_headers()
        for item in items:
            self.wfile.write((json.dumps(item)+'\n').encode())
    def do_GET(self):
        calls.append(self.path)
        assert self.path == '/api/tags'
        model = dict(name='gemma3:4b',size=3400000000,details={'family':'gemma3'})
        if len(calls)==1: model['remote_host']='cloud'
        self.reply(dict(models=[model]))
    def do_POST(self):
        calls.append(self.path)
        req=json.loads(self.rfile.read(int(self.headers['Content-Length'])))
        assert req['model']=='gemma3:4b'
        if self.path=='/api/pull':
            self.reply(dict(status='pulling',completed=2,total=4),dict(status='success'))
            return
        assert self.path=='/api/chat'
        assert req['messages'][-1]==dict(role='user',content='原文：GitHubを開いて')
        assert req['messages'][-2]['role']=='assistant'
        assert not req['stream'] and req['options']['num_ctx']==4096
        n=calls.count('/api/chat')
        if n==4:
            self.send_response(307)
            self.send_header('Location','/unexpected')
            self.end_headers()
            return
        content=json.dumps(dict(text='GitLabを開いて。' if n==2 else 'GitHubを開いて。'))
        self.reply(dict(done=True,done_reason='length' if n==3 else 'stop',message=dict(content=content)))
with HTTPServer(('127.0.0.1',0),Mock) as server:
    threading.Thread(target=server.serve_forever,daemon=True).start()
    subprocess.run([sys.argv[1],str(server.server_port)],check=True,timeout=25)
    assert calls==['/api/tags','/api/pull','/api/tags']+['/api/tags','/api/chat']*4
PY
