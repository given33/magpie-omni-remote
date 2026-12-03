#!/usr/bin/env python3
"""OpenSSH forced command, installed root-owned and run as the DSH state owner."""
import os
import sys

PREFIX = ['sudo', '-n', '-u', 'dsh-cloud', '/usr/bin/python3', '/opt/dsh-cloud/task-transfer.py',
          '--peer', '/var/lib/dsh-cloud/.dsh/mobile-task-sync']
CAPABILITIES = {'failover-v1','watch-v1','progress-v1','sources-v1','results-v1','catalog-v1',
                'models-v1','turns-v1','receipts-v1','relay-v1'}

if __name__ == '__main__':
    args = os.environ.get('SSH_ORIGINAL_COMMAND', '').split()
    options = args[len(PREFIX):]
    if args[:len(PREFIX)] != PREFIX or len(options) != len(set(options)) or not set(options) <= CAPABILITIES:
        sys.exit('Unsupported transfer request')
    os.execv(PREFIX[4], [PREFIX[4], '-E', '-s', *PREFIX[5:], *options])
