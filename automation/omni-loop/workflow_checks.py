"""Trusted data-only gate for operator-approved repositories. No candidate program is imported."""
import ast
import json
import os
import plistlib
import subprocess
from pathlib import PurePosixPath
import sys
import xml.etree.ElementTree as ET

from contracts import sha


def output(*args):
    return subprocess.check_output(['git','--no-replace-objects',*args],timeout=45)


def verify():
    base = sha(os.environ['OMNI_WORKFLOW_BASE'])
    criteria = json.load(sys.stdin)
    if not isinstance(criteria,list) or not criteria:
        raise ValueError('missing acceptance criteria')
    paths = output('diff','--cached','--no-renames','--diff-filter=AM','--name-only','-z',base).split(b'\0')
    for raw in filter(None, paths):
        path = raw.decode()
        if int(output('cat-file','-s',':'+path)) > 2*1024*1024:
            raise ValueError('blob too large')
        data = output('show',':'+path)
        suffix = PurePosixPath(path).suffix.lower()
        if suffix == '.py':
            ast.parse(data,filename=path)
            compile(data,path,'exec')
        elif suffix == '.json':
            json.loads(data)
        elif suffix in ('.plist','.entitlements'):
            plistlib.loads(data)
        elif suffix in ('.svg','.xml'):
            ET.fromstring(data)
        elif suffix in ('.mjs','.cjs'):
            subprocess.run(['node','--check','--input-type='+('module' if suffix=='.mjs' else 'commonjs')],
                           input=data,check=True,timeout=30)
        else:
            data.decode('utf-8')


if __name__=='__main__':
    try:
        verify()
    except Exception as exc:
        sys.exit(type(exc).__name__)
