"""Build the reviewed upstream checkout and stage a self-contained release directory."""
import argparse
import os
from pathlib import Path
import shutil
import subprocess


def build(service,source,output):
    def run(*args):
        subprocess.run(args,cwd=source,check=True)
    if service=='magpie':
        run('make','cli')
        shutil.copy2(source/'magpie',output/'magpie')
        return
    run('pnpm','install','--frozen-lockfile')
    if service=='dsh':
        run('pnpm','run','build')
        package='@deepseek-ai/dsh'
    else:
        run('pnpm','exec','vp','run','--filter','t3','build')
        package='t3'
    run('pnpm','--filter',package,'deploy','--prod',str(output/'app'))


if __name__=='__main__':
    cli=argparse.ArgumentParser(description=__doc__)
    cli.add_argument('service',choices=['magpie','t3','dsh'])
    build(cli.parse_args().service,Path(os.environ['OMNI_SOURCE']),Path(os.environ['OMNI_OUTPUT']))
