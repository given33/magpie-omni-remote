"""Loopback HTTP reader and a cursor-based forced-command SSH replica."""
import argparse
import hmac
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import time
from urllib.parse import urlsplit

from workflow_planner import enqueue
from store import ROOT, Store


def ssh_request(peer, command, payload):
    if not re.fullmatch(r'[A-Za-z0-9][\w.@-]*', peer):
        raise ValueError('invalid SSH alias')
    cmd = ['ssh','-F','/dev/null','-o','IdentitiesOnly=yes','-o','StrictHostKeyChecking=yes',
           '-o','BatchMode=yes','-o','ForwardAgent=no','-o','ClearAllForwardings=yes','-o',
           'UserKnownHostsFile='+os.environ['OMNI_KNOWN_HOSTS'],'-i',os.environ['OMNI_SSH_IDENTITY'],peer,command]
    result = subprocess.run(cmd, input=json.dumps(payload).encode(), capture_output=True, timeout=900)
    if result.returncode:
        raise RuntimeError('SSH receiver unavailable')
    return json.loads(result.stdout)


def mirror_receive(store, msg):
    if 'events' in msg:
        store.replicate(msg['cursor'], msg['events'])
    return store.cursor()


def mirror_sync(store, transport=None):
    rpc = transport or (lambda msg: ssh_request(os.environ['OMNI_MIRROR_PEER'], 'omni-mirror-v1', msg))
    cursor = rpc({})
    target = store.cursor()['eventId']
    if cursor['eventId'] > target:
        raise ValueError('mirror ahead of primary')
    while cursor['eventId'] < target:
        events = store.batch(cursor['eventOffset'])
        if not events or events[0]['id'] != cursor['eventId']+1:
            raise ValueError('mirror cursor mismatch')
        # The forced-command receiver bounds a single message to 8 MiB.
        budget = 8*1024*1024-1024
        batch = []
        for event in events:
            size = len(json.dumps(event).encode())+2
            if size>budget:
                break
            batch.append(event)
            budget -= size
        if not batch:
            raise ValueError('mirror event exceeds receiver limit')
        events = batch
        cursor = rpc(dict(cursor=cursor['eventId'], events=events))
        if cursor['eventId'] != events[-1]['id']:
            raise ValueError('mirror acknowledgement mismatch')
    return cursor


def server(store, token, port):
    if not token or not token.isascii() or len(token)<16:
        raise ValueError('configure bearer credential')
    writer = os.environ.get('OMNI_WORKFLOW_WRITE_TOKEN','')
    if writer and (not writer.isascii() or len(writer)<16 or not writer.isprintable()):
        raise ValueError('invalid workflow credential configuration')
    class Handler(BaseHTTPRequestHandler):
        def log_message(self, *args):
            pass

        def do_POST(self):
            if self.path != '/api/v1/loop/workflows':
                self.send_error(404)
                return
            auth = self.headers.get('Authorization','').encode('latin-1')
            if not writer or hmac.compare_digest(auth, ('Bearer '+token).encode()):
                self.send_error(403)
                return
            if not hmac.compare_digest(auth, ('Bearer '+writer).encode()):
                self.send_error(401)
                return
            try:
                size = int(self.headers.get('Content-Length','0'))
                if self.headers.get_content_type() != 'application/json' or not 0<size<=16384 or self.headers.get('Transfer-Encoding'):
                    raise ValueError()
                row = enqueue(store,json.loads(self.rfile.read(size)))
            except (ValueError,TypeError,RecursionError):
                self.send_error(400)
                return
            raw = json.dumps(row).encode()
            self.send_response(201)
            self.send_header('Content-Type','application/json')
            self.send_header('Cache-Control','no-store')
            self.send_header('Content-Length',str(len(raw)))
            self.end_headers()
            self.wfile.write(raw)

        def do_GET(self):
            auth = self.headers.get('Authorization','').encode('latin-1')
            if not hmac.compare_digest(auth, ('Bearer '+token).encode()):
                self.send_response(401)
                self.send_header('WWW-Authenticate','Bearer')
                self.end_headers()
                return
            route = urlsplit(self.path).path
            root = '/api/v1/loop/'
            if route == root+'events':
                try:
                    since = int(self.headers.get('Last-Event-ID','0'))
                    offset = store.offset_after(since)
                except ValueError:
                    self.send_error(400)
                    return
                self.send_response(200)
                self.send_header('Content-Type','text/event-stream; charset=utf-8')
                self.send_header('Cache-Control','no-store')
                self.send_header('X-Accel-Buffering','no')
                self.end_headers()
                try:
                    while True:
                        events = store.batch(offset)
                        for e in events:
                            raw = json.dumps(e,ensure_ascii=False,separators=(',', ':')).encode()
                            offset += len(raw)+1
                            if e['id']>since:
                                self.wfile.write(f"id: {e['id']}\nevent: {e['type']}\ndata: ".encode()+raw+b'\n\n')
                        self.wfile.write(b': heartbeat\n\n')
                        self.wfile.flush()
                        if len(events)<128:
                            time.sleep(2)
                except (ConnectionError, OSError):
                    return
            elif route in {root+k for k in ('snapshot','workflows','prs','lessons','digests','routing','decisions','promotionCandidates')}:
                part = route[len(root):]
                if part == 'snapshot':
                    buf = store.snapshot_bytes()
                else:
                    s = store.get()
                    value = s['magpieAutoRouting'] if part == 'routing' and urlsplit(self.path).query == 'view=auto' else s[part]
                    buf = json.dumps(value,ensure_ascii=False).encode()
                self.send_response(200)
                self.send_header('Content-Type','application/json; charset=utf-8')
                self.send_header('Cache-Control','no-store')
                self.send_header('Content-Length',str(len(buf)))
                self.end_headers()
                self.wfile.write(buf)
            else:
                self.send_error(404)
    return ThreadingHTTPServer(('127.0.0.1',port),Handler)


if __name__ == '__main__':
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument('mode',choices=['serve','mirror-send','mirror-receive'])
    cli.add_argument('--state',default='state')
    args = cli.parse_args()
    try:
        store = Store(args.state)
        if args.mode == 'serve':
            ports = json.loads((ROOT/'deploy/cloud/gateway/ports.json').read_bytes())['ports']
            server(store,os.environ['OMNI_STATE_TOKEN'],ports['loopStatusPort']).serve_forever()
        elif args.mode == 'mirror-receive':
            if os.environ.get('SSH_ORIGINAL_COMMAND') != 'omni-mirror-v1':
                raise ValueError('unexpected protocol')
            print(json.dumps(mirror_receive(store,json.loads(sys.stdin.buffer.read(8*1024*1024+1)))))
        else:
            mirror_sync(store)
    except Exception as exc:
        sys.exit('state transport: '+type(exc).__name__)
