"""Run release gates in the checkout or in an independently unpacked git archive."""
import argparse
import os
from pathlib import Path
import shlex
import subprocess
import sys
import tarfile
import tempfile

ROOT = Path(__file__).resolve().parents[1]


def run(cwd, args, env):
    print('$ '+shlex.join(args),flush=True)
    result = subprocess.run(args,cwd=cwd,env=env,capture_output=True,encoding='utf-8',errors='replace')
    for line in (result.stdout+'\n'+result.stderr).splitlines():
        if line and not line.startswith(('✔','ℹ duration_ms')):
            print(line.encode(sys.stdout.encoding,errors='replace').decode(sys.stdout.encoding))
    print('exit='+str(result.returncode),flush=True)
    result.check_returncode()


def gates(cwd,install):
    env = {**os.environ,'PYTHONUTF8':'1','GIT_CEILING_DIRECTORIES':str(cwd.parent)}
    python = 'python' if os.name=='nt' else 'python3'
    npm = 'npm.cmd' if os.name=='nt' else 'npm'
    for script in ('check-privacy.mjs','check-ios-compat.mjs','test-gates.mjs'):
        run(cwd,['node','scripts/'+script],env)
    run(cwd,[python,'scripts/check-omni-project.py'],env)
    run(cwd,[python,'scripts/bench-omni.py','--assert-budget'],env)
    run(cwd,[python,'deploy/cloud/verify-omni-stack.py','--self-test'],env)
    for suite in ('deploy/tests','automation/tests'):
        run(cwd,[python,'-m','unittest','discover','-s',suite,'-v'],env)
    run(cwd,[python,'scripts/check-workflows.py'],env)
    for host in ('hosts/dsh-mobile-link','hosts/t3-mobile-link'):
        if install:
            run(cwd,[npm,'--prefix',host,'ci','--ignore-scripts','--no-audit','--no-fund'],env)
        run(cwd,[npm,'--prefix',host,'test'],env)


def archive():
    # Keep verification artifacts inside the checkout and outside the file scanners.
    gitdir = subprocess.check_output(['git','rev-parse','--absolute-git-dir'],cwd=ROOT,text=True).strip()
    with tempfile.TemporaryDirectory(dir=gitdir,prefix='proof-') as tmp:
        tar = Path(tmp)/'HEAD.tar'
        work = Path(tmp)/'src'
        work.mkdir()
        run(ROOT,['git','archive','--format=tar','-o',str(tar),'HEAD'],os.environ)
        with tarfile.open(tar) as f:
            for member in f:
                if not (member.isdir() or member.isfile()) or not (work/member.name).resolve().is_relative_to(work):
                    raise ValueError('unexpected archive member')
                f.extract(member,work)
        gates(work,True)
    print('archive gates passed; temporary checkout removed')


if __name__=='__main__':
    cli=argparse.ArgumentParser(description=__doc__)
    cli.add_argument('--worktree',action='store_true')
    if cli.parse_args().worktree:
        gates(ROOT,False)
    else:
        archive()
