#!/usr/bin/python3
"""Root-owned fixed SSH entry: start one unit and return only its public summary."""
import fcntl
import json
import os
from pathlib import Path
import subprocess
import sys

SUMMARY = Path('/run/omni-loop-once/summary.json')
FIELDS = {'result','candidates','ci','merged','deployed','circuitOpen','circuitOpenCount','errorCategories'}
CATEGORIES = {'configuration','permission','network','runtime','trigger'}


def validate(value):
    if not isinstance(value,dict) or set(value) != FIELDS:
        raise ValueError('invalid summary fields')
    if value['result'] not in ('success','no-change','failed') or type(value['circuitOpen']) is not bool:
        raise ValueError('invalid summary result')
    if any(type(value[k]) is not int or value[k]<0 for k in ('candidates','ci','merged','deployed','circuitOpenCount')):
        raise ValueError('invalid summary count')
    if not isinstance(value['errorCategories'],list) or any(e not in CATEGORIES for e in value['errorCategories']):
        raise ValueError('invalid summary category')
    if value['circuitOpen'] != (value['circuitOpenCount']>0):
        raise ValueError('inconsistent circuit status')
    if bool(value['errorCategories']) != (value['result']=='failed'):
        raise ValueError('inconsistent error status')
    return value


def main():
    if len(sys.argv)!=1 or os.environ.get('SSH_ORIGINAL_COMMAND','') != 'omni-loop-tick-v1':
        return 64
    try:
        # Serialize callers; discard previous output before starting so failure cannot replay success.
        with open('/run/omni-loop-trigger.lock','a') as guard:
            fcntl.flock(guard,fcntl.LOCK_EX)
            SUMMARY.unlink(missing_ok=True)
            proc = subprocess.run(['/usr/bin/systemctl','start','omni-loop-once.service'],
                                  stdin=subprocess.DEVNULL,stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL,
                                  env={'PATH':'/usr/bin:/bin','LANG':'C.UTF-8'})
            with SUMMARY.open('rb') as stream:
                raw = stream.read(8193)
            if len(raw)>8192:
                raise ValueError('summary too large')
            value = validate(json.loads(raw))
            if proc.returncode and value['result']!='failed':
                raise ValueError('unit failed without failure summary')
            print(json.dumps(value,separators=(',',':')),flush=True)
            return 1 if proc.returncode or value['result']=='failed' else 0
    except Exception:
        # Do not emit systemctl/journal output, exception messages, hosts or paths.
        value = dict(result='failed',candidates=0,ci=0,merged=0,deployed=0,
                     circuitOpen=False,circuitOpenCount=0,errorCategories=['trigger'])
        print(json.dumps(value,separators=(',',':')),flush=True)
        return 1


if __name__=='__main__':
    sys.exit(main())
