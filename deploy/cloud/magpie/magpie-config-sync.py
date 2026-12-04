#!/usr/bin/env python3
"""Project a Magpie policy export into a dedicated, revision-checked exchange file."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile
from urllib.parse import urlsplit

LIMIT = 1024 * 1024
FIELDS = {
    'routingGroups': {'id': 'id', 'members': 'ids', 'routing': 'id'},
    'fallbackPolicies': {'id': 'id', 'order': 'ids'},
    'maskingRules': {'id': 'id', 'kind': 'id', 'enabled': 'bool'},
    'agentModelPreferences': {'agent': 'id', 'models': 'ids'},
    'providers': {'id': 'id', 'baseURL': 'url'},
}
SENSITIVE = ('apikey', 'secret', 'token', 'password', 'cookie', 'authorization', 'privatekey', 'credential')


def unique(pairs):
    result = dict(pairs)
    if len(result) != len(pairs):
        raise ValueError('Duplicate JSON field')
    return result


def load(stream):
    data = stream.read(LIMIT + 1)
    if len(data) > LIMIT:
        raise ValueError('Policy exceeds size limit')
    return json.loads(data, object_pairs_hook=unique)


def canonical(value):
    return json.dumps(value, sort_keys=True, separators=(',', ':'), ensure_ascii=True).encode()


def identifier(value):
    if (not isinstance(value, str) or len(value)>96 or not re.fullmatch(
            r'[A-Za-z0-9][A-Za-z0-9._/-]{0,95}(?::(?:default|low|medium|high|xhigh))?', value)):
        raise ValueError('Expected a policy identifier')
    if re.search(r'(?i)(?:^|/)(?:sk-|gh[pousr]_|github_pat_|eyJ|AKIA)|[a-fA-F0-9]{32}', value):
        raise ValueError('Credential-like identifier')
    return value


def field(kind, value):
    if kind == 'id':
        return identifier(value)
    if kind == 'ids' and isinstance(value, list):
        return [identifier(i) for i in value]
    if kind == 'bool' and type(value) is bool:
        return value
    if kind == 'url' and isinstance(value, str):
        # Accept origins and conventional API prefixes only. No opaque path tokens,
        # userinfo, query, fragment, escapes, redirects or control characters.
        if not re.fullmatch(r'https://[a-zA-Z0-9.-]+(?::[0-9]{1,5})?(?:/(?:api|openai|anthropic|v[0-9]+))*/?', value):
            raise ValueError('Unsafe provider base URL')
        parts = urlsplit(value)
        if not parts.hostname or parts.port == 0:
            raise ValueError('Invalid provider endpoint')
        return value
    raise ValueError('Invalid policy field')


def project(raw):
    if not isinstance(raw, dict) or not FIELDS.keys() <= raw.keys():
        raise ValueError('Expected all five policy sections in an export')
    result = {}
    for name, schema in FIELDS.items():
        rows = raw[name]
        if not isinstance(rows, list):
            raise ValueError('Expected a list of policy records')
        selected, seen = [], set()
        for row in rows:
            if not isinstance(row, dict) or not schema.keys() <= row.keys():
                raise ValueError('Incomplete policy record')
            # Unknown keys, nested objects and credential fields never enter the wire object.
            clean = {k: field(kind, row[k]) for k, kind in schema.items()
                     if not any(tag in k.lower().replace('_', '') for tag in SENSITIVE)}
            key = clean.get('id', clean.get('agent'))
            if key in seen:
                raise ValueError('Duplicate policy identity')
            seen.add(key)
            selected.append(clean)
        result[name] = selected
    return result


def snapshot(path):
    if path.is_symlink():
        raise ValueError('Destination must be a policy file')
    try:
        with path.open('rb') as stream:
            raw = load(stream)
    except FileNotFoundError:
        return None, 'absent'
    policy = project(raw)
    if policy != raw:
        raise ValueError('Destination contains non-policy data')
    return policy, hashlib.sha256(canonical(policy)).hexdigest()


def apply(path, incoming, expected, dry):
    policy = project(incoming)
    def check():
        _, current = snapshot(path)
        if expected != current:
            raise ValueError('Revision conflict: destination unchanged')
    revision = hashlib.sha256(canonical(policy)).hexdigest()
    if dry:
        check()
        return revision
    lock = path.with_name(path.name + '.lock')
    fd = os.open(lock, os.O_EXCL | os.O_CREAT | os.O_WRONLY, 0o600)
    try:
        os.close(fd)
        check()
        temp = None
        try:
            with tempfile.NamedTemporaryFile(dir=path.parent, delete=False) as out:
                temp = out.name
                out.write(canonical(policy) + b'\n')
                out.flush()
                os.fsync(out.fileno())
            os.replace(temp, path)
        finally:
            if temp:
                Path(temp).unlink(missing_ok=True)
    finally:
        lock.unlink()
    return revision


def exchange(path, request):
    if request == {'op': 'read'}:
        policy, revision = snapshot(path)
        return {'policy': policy, 'revision': revision}
    if (not isinstance(request, dict) or set(request) != {'op','policy','expect','dry'} or
            request['op'] != 'write' or type(request['dry']) != bool):
        raise ValueError('Invalid policy request')
    return {'revision': apply(path, request['policy'], request['expect'], request['dry'])}


def remote(args, request):
    if not re.fullmatch(r'(?:[a-z_][a-z0-9_-]*@)?[a-zA-Z0-9][a-zA-Z0-9.-]*', args.peer):
        raise ValueError('Invalid SSH destination')
    known = args.known_hosts.resolve(strict=True)
    if not known.is_file() or any(c in str(known) for c in '\n\r%\x22$'):
        raise ValueError('Invalid known-hosts file')
    cmd = ['ssh', '-T', '-F', 'none', '-o', 'BatchMode=yes', '-o', 'StrictHostKeyChecking=yes',
           '-o', 'GlobalKnownHostsFile=none', '-o', f'UserKnownHostsFile="{known.as_posix()}"',
           '-o', 'UpdateHostKeys=no', '-o', 'ClearAllForwardings=yes', '-o', 'ForwardAgent=no',
           '-o', 'IdentitiesOnly=yes', '-i', str(args.identity.resolve(strict=True)), '--', args.peer, 'magpie-policy-v1']
    with tempfile.TemporaryFile() as out:
        subprocess.run(cmd, input=canonical(request), stdout=out, stderr=subprocess.DEVNULL, check=True, timeout=20)
        out.seek(0)
        return load(out)


def main():
    cli = argparse.ArgumentParser(description=__doc__)
    subs = cli.add_subparsers(dest='command', required=True)
    for name in ('revision','sync','push','pull','serve'):
        cmd = subs.add_parser(name)
        if name in ('sync','push'):
            cmd.add_argument('--source', type=Path, required=True)
        if name != 'push':
            cmd.add_argument('--policy', type=Path, required=True)
        if name in ('push','pull'):
            cmd.add_argument('--peer', required=True)
            cmd.add_argument('--known-hosts', type=Path, required=True)
            cmd.add_argument('--identity', type=Path, required=True)
        if name in ('sync','push','pull'):
            cmd.add_argument('--expect', required=True, help='Last agreed destination SHA-256, or absent for creation')
            cmd.add_argument('--dry-run', action='store_true')
    args = cli.parse_args()
    if args.command == 'revision':
        print(snapshot(args.policy)[1]); return
    if args.command == 'serve':
        if os.environ.get('SSH_ORIGINAL_COMMAND') != 'magpie-policy-v1':
            raise ValueError('Invalid forced command')
        sys.stdout.buffer.write(canonical(exchange(args.policy, load(sys.stdin.buffer)))); return
    if args.command == 'pull':
        policy = project(remote(args, {'op':'read'})['policy'])
    else:
        with args.source.open('rb') as stream:
            policy = project(load(stream))
    req = {'op':'write', 'policy':policy, 'expect':args.expect, 'dry':args.dry_run}
    result = remote(args, req) if args.command == 'push' else exchange(args.policy, req)
    revision = result['revision']
    if revision != hashlib.sha256(canonical(policy)).hexdigest():
        raise ValueError('Unexpected receipt')
    print(('preview ' if args.dry_run else 'revision ') + revision)


if __name__ == '__main__':
    try:
        main()
    except (KeyError, OSError, TypeError, ValueError, RecursionError, subprocess.SubprocessError) as err:
        # Never echo input, paths, remote stderr or user-supplied keys.
        conflict = type(err) is ValueError and err.args == ('Revision conflict: destination unchanged',)
        sys.exit('Revision conflict: destination unchanged' if conflict else 'Policy exchange refused')
