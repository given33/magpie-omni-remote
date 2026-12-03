"""Read-only release probes. Only bounded, non-sensitive failure codes leave the receiver."""
import base64
import hashlib
import hmac
import http.client
import json
import os
import re
import socket
import ssl
import struct
from urllib.error import HTTPError

from magpie_router import AdminSession, ManagementHTTPError, empty_groups


class CanaryError(RuntimeError):
    pass


class WireError(ValueError):
    pass


def exact(stream, size):
    data = stream.read(size)
    if len(data) != size: raise WireError('short-frame')
    return data


def send_frame(sock, opcode, data):
    mask = os.urandom(4)
    length = len(data)
    prefix = bytes([0x80 | opcode, 0x80 | min(length,126)])
    sock.sendall(prefix + (struct.pack('!H',length) if length>=126 else b'') + mask + bytes(
        b ^ mask[i%4] for i,b in enumerate(data)))


def exchange(sock, path, token, packet):
    key = base64.b64encode(os.urandom(16)).decode()
    headers = f'Host: localhost\r\nConnection: Upgrade\r\nUpgrade: websocket\r\nSec-WebSocket-Key: {key}\r\nSec-WebSocket-Version: 13\r\n'
    sock.sendall(f'GET {path} HTTP/1.1\r\n{headers}Authorization: Bearer {token}\r\n\r\n'.encode('ascii'))
    with http.client.HTTPResponse(sock) as res:
        res.begin()
        if res.status != 101: raise WireError('http-'+str(res.status))
        accept = base64.b64encode(hashlib.sha1((key+'258EAFA5-E914-47DA-95CA-C5AB0DC85B11').encode()).digest()).decode()
        if (res.getheader('Upgrade','').lower()!='websocket' or 'upgrade' not in res.getheader('Connection','').lower().split(', ')
                or res.getheader('Sec-WebSocket-Accept')!=accept): raise WireError('invalid-upgrade')
        send_frame(sock,1,json.dumps(packet,separators=(',',':')).encode())
        for _ in range(12):
            flag,size = exact(res.fp,2)
            if flag not in (0x81,0x89,0x8a) or size & 128: raise WireError('invalid-frame')
            if size==126: size=struct.unpack('!H',exact(res.fp,2))[0]
            elif size==127: raise WireError('oversize-frame')
            data = exact(res.fp,size)
            if flag==0x89: send_frame(sock,10,data)
            if flag==0x81:
                messages=json.loads(data)
                for message in messages if isinstance(messages,list) else [messages]:
                    if isinstance(message,dict) and ('streamId' in message or message.get('_tag')=='Exit'):
                        return message
        raise WireError('missing-reply')


class LocalTransport:
    def __init__(self,service):
        self.service=service
        if service=='magpie': self.admin=AdminSession('http://127.0.0.1:3426')

    def __call__(self,path,packet=None):
        if self.service=='magpie': return self.admin(path)
        prefix='OMNI_CANARY_'+self.service.upper()
        pin=os.environ.get(prefix+'_CERT_SHA256','')
        token=os.environ.get(prefix+'_TOKEN','')
        if not re.fullmatch('[0-9a-f]{64}',pin) or not re.fullmatch('[A-Za-z0-9._~-]+',token):
            raise WireError('missing-peer-config')
        # These link services mint their own certificates. Verify the operator's full leaf
        # digest on the same local TLS socket before sending the read credential.
        ctx=ssl.SSLContext(ssl.PROTOCOL_TLS_CLIENT)
        ctx.check_hostname=False
        ctx.verify_mode=ssl.CERT_NONE
        with socket.create_connection(('127.0.0.1',13081 if self.service=='dsh' else 13082),timeout=6) as raw:
            with ctx.wrap_socket(raw,server_hostname='localhost') as sock:
                if not hmac.compare_digest(pin,hashlib.sha256(sock.getpeercert(binary_form=True)).hexdigest()):
                    raise WireError('peer-mismatch')
                if packet is not None: return exchange(sock,path,token,packet)
                sock.sendall(f'GET {path} HTTP/1.1\r\nHost: localhost\r\nAuthorization: Bearer {token}\r\nConnection: close\r\n\r\n'.encode())
                with http.client.HTTPResponse(sock) as res:
                    res.begin()
                    if res.status!=200: raise WireError('http-'+str(res.status))
                    body=res.read(65537)
                    if len(body)>65536: raise WireError('oversize-response')
                    return json.loads(body)


def probe(service, transport=None):
    wire = transport or LocalTransport(service)
    def check(stage,expected,read,valid):
        try:
            if valid(read()): return
            actual='schema-mismatch'
        except ManagementHTTPError as error:
            actual='http-'+str(error.code)
        except HTTPError as error:
            actual='http-'+str(error.code); error.close()
        except WireError as error:
            actual=str(error)
        except Exception as error:
            actual=type(error).__name__
        raise CanaryError(f'{service} {stage} expected={expected} actual={actual}')
    if service=='magpie':
        check('state','agents-array',lambda:wire('/api/state'),lambda v:isinstance(v['agents'],list))
        def groups_ok(v):
            groups = {g.get('ref',g['id']).removeprefix('group/'):g for g in v['groups']}
            return all(not groups[k].get('disabled') and any(m in spec['members'] and m in groups[k]['members']
                       and m not in groups[k].get('off',[]) and row.get('ready') is True and not row.get('providerOff')
                       for row in groups[k]['memberInfo'] for m in [row['id']]) for k,spec in empty_groups().items())
        check('groups','four-ready-loop-groups',lambda:wire('/api/groups'),groups_ok)
    elif service=='dsh':
        check('hello','protocol-1',lambda:wire('/mobile/v1/hello'),lambda v:type(v['protocol']) is int and v['protocol']==1)
        packet=dict(type='open',streamId='probe',endpoint='$events',payload={'args':{}})
        check('remote.mux','events-ready',lambda:wire('/api/remote.mux',packet),
              lambda v:v['type']=='item' and v['streamId']=='probe' and v['value']['type']=='ready')
    elif service=='t3':
        check('sync','upstream-ok',lambda:wire('/mobile/v1/sync'),lambda v:v['upstreamOk'] is True)
        packet=dict(_tag='Request',id='1',tag='server.probe',payload={},headers=[])
        check('server.probe','correlated-success',lambda:wire('/ws',packet),lambda v:v['_tag']=='Exit' and
              str(v['requestId'])=='1' and v['exit']['_tag']=='Success')
    else: raise ValueError('unknown canary service')
