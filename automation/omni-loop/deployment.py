"""Idempotent per-service release receiver. Each host owns its verified build recipe."""
import argparse
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile

from canary_probe import CanaryError, probe
from contracts import PROJECTS, public_text, sha
from store import lock
from state_server import ssh_request


class Deployment:
    def call(self,node,service,action,**kwargs):
        peer = os.environ['OMNI_DEPLOY_'+('PRIMARY' if node=='aliyun-primary' else 'MIRROR')]
        result = ssh_request(peer,'omni-deploy-v1',dict(service=service,action=action,**kwargs))
        if result.get('ok') is not True:
            raise RuntimeError(public_text(result.get('error','receiver failed')))
        return result


def run(argv,cwd,env):
    result = subprocess.run(argv,cwd=cwd,env=env,capture_output=True,text=True,errors='replace',timeout=600)
    if result.returncode:
        lines = (result.stderr or result.stdout).splitlines()
        raise RuntimeError(public_text(lines[-1]) if lines else 'command failed')


def checkout(repo,revision,dest,env):
    run(['git','init','-q',str(dest)],dest.parent,env)
    run(['git','fetch','-q','--depth=1','https://github.com/'+repo+'.git',sha(revision)],dest,env)
    run(['git','checkout','-q','--detach','FETCH_HEAD'],dest,env)


def active_revision(current,releases):
    if not current.is_symlink() or current.resolve().parent!=releases.resolve():
        raise ValueError('provision a known-good baseline')
    return sha(current.resolve().name)


def switch(current,dest):
    pending = current.with_name('current.next')
    pending.unlink(missing_ok=True)
    pending.symlink_to(dest.resolve(),target_is_directory=True)
    os.replace(pending,current)


def receive(msg,config,root,invoke=run,fetch=checkout,canary=probe):
    service = msg['service']
    if service not in ('magpie','dsh','t3'):
        raise ValueError('unknown service')
    repo = config['repository']
    if not re.fullmatch(r'[\w.-]+/[\w.-]+',repo):
        raise ValueError('invalid release repository')
    recipe = config['services'][service]
    project = next(v for v in PROJECTS.values() if service in v[3])
    home = Path(root)/service
    releases = home/'releases'
    releases.mkdir(parents=True,exist_ok=True)
    current = home/'current'
    # Build process receives no manager API, Bark or SSH credentials.
    env = {k:v for k,v in os.environ.items() if k in ('PATH','HOME','LANG','XDG_RUNTIME_DIR','DBUS_SESSION_BUS_ADDRESS')}
    with lock(home/'release.lock'):
        old = active_revision(current,releases)
        action = msg['action']
        if action=='inspect':
            return dict(ok=True,revision=old)
        if action=='health':
            if old!=sha(msg['revision']):
                raise ValueError('wrong running revision')
            invoke(recipe['smoke'],home,env)
            if msg.get('protocolCanary') is True:
                canary(service)
            return dict(ok=True)
        if action not in ('activate','rollback'):
            raise ValueError('unknown release action')
        revision = sha(msg['revision'])
        if old not in (sha(msg['expected']),revision):
            raise ValueError('release changed concurrently')
        dest = releases/revision
        if action=='activate' and not dest.is_dir():
            with tempfile.TemporaryDirectory(dir=releases) as tmp:
                stage = Path(tmp)
                fetch(repo,revision,stage/'omni',env)
                upstream_sha = sha(msg['upstreamSha'])
                fetch(project[0],upstream_sha,stage/'upstream',env)
                (stage/'artifact').mkdir()
                env.update(OMNI_SOURCE=str(stage/'upstream'),OMNI_OUTPUT=str(stage/'artifact'))
                for cmd in recipe['build']:
                    invoke(cmd,stage/'omni',env)
                if not any((stage/'artifact').iterdir()):
                    raise ValueError('empty release artifact')
                (stage/'artifact').rename(dest)
        if not dest.is_dir():
            raise ValueError('missing rollback revision')
        switch(current,dest)
        invoke(recipe['restart'],home,env)
        return dict(ok=True,revision=revision)


if __name__=='__main__':
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument('--config',required=True,type=Path)
    cli.add_argument('--root',required=True,type=Path)
    args = cli.parse_args()
    try:
        if os.environ.get('SSH_ORIGINAL_COMMAND')!='omni-deploy-v1':
            raise ValueError('unexpected protocol')
        result = receive(json.loads(sys.stdin.buffer.read(8192)),json.loads(args.config.read_bytes()),args.root)
    except Exception as exc:
        result = dict(ok=False,error=public_text(str(exc)) if isinstance(exc,RuntimeError) else type(exc).__name__)
    print(json.dumps(result))
