"""DSH handoff wire contract, validated at the trusted receiver before advancing a DAG."""
import hashlib
import json
import re
import stat
from uuid import uuid4

from contracts import atomic, public_text, sha
from store import lock, utc


NAME = re.compile(r'[a-zA-Z0-9][a-zA-Z0-9_.-]{0,79}')


def delegation(row):
    if 'delegateEngine' not in row:
        return {}
    names = row.get('expectedArtifacts')
    mode = row.get('permissionMode','read-only')
    if (row['delegateEngine'] != 'dsh' or mode not in ('read-only','workspace-write')
            or not isinstance(names,list) or len(names) > 16
            or not all(isinstance(n,str) and NAME.fullmatch(n) and not n.endswith('.')
                       and not re.fullmatch(r'(con|prn|aux|nul|com[1-9]|lpt[1-9])',n.split('.')[0],re.I) for n in names)
            or len({n.casefold() for n in names}) != len(names)):
        raise ValueError('invalid DSH handoff')
    return dict(delegateEngine='dsh',permissionMode=mode,expectedArtifacts=names)


class EngineBridge:
    def __init__(self, orchestrator):
        self.owner = orchestrator
        self.store = orchestrator.store

    def issue(self, wf, task, revision, command):
        ticket = dict(ticketId=uuid4().hex, workflowId=wf['id'], subTaskId=task['id'],
                      gitSha=sha(revision),permissionMode=task['permissionMode'],
                      verificationCommand=command,expectedArtifacts=task['expectedArtifacts'],issuedAt=utc().isoformat())
        self.owner.update(wf,task,status='awaiting-dsh',handoff=ticket)
        self.publish(ticket)
        return ticket

    def publish(self,ticket):
        # The journal is authoritative. Recreate a missing file after an interrupted issue.
        path = self.store.dir/'dsh-outbox'/(ticket['ticketId']+'.json')
        if not path.exists(): atomic(path,json.dumps(ticket)+'\n')

    def poll(self):
        for wf in self.store.get()['workflows'].values():
            if wf['status'] not in ('running','awaiting-dsh'): continue
            for task in wf['subTasks']:
                if task['status']!='awaiting-dsh': continue
                ticket = task['handoff']
                self.publish(ticket)
                # Separate operator-owned inboxes bind the authenticated worker identity.
                for node in ('desktop','cloud'):
                    path = self.store.dir/'dsh-inbox'/node/(ticket['ticketId']+'.json')
                    if not path.is_file(): continue
                    try:
                        with path.open('rb') as stream: raw = stream.read(16385)
                        if len(raw)>16384: raise ValueError('receipt too large')
                        self.accept_dsh_receipt(ticket['ticketId'],json.loads(raw),execution_node=node)
                    except (ValueError,OSError):
                        # Quarantine only the rejected envelope, never publish its contents.
                        path.rename(path.with_suffix('.rejected-'+uuid4().hex))
                    else:
                        break

    def accept_dsh_receipt(self,ticket_id,receipt,*,execution_node=None):
        if not isinstance(ticket_id,str) or not re.fullmatch('[0-9a-f]{32}',ticket_id):
            raise ValueError('invalid ticket ID')
        workflow_id = next((w['id'] for w in self.store.get()['workflows'].values()
                            if any(t.get('handoff',{}).get('ticketId')==ticket_id for t in w['subTasks'])), None)
        if not workflow_id: raise ValueError('unknown ticket')
        with lock(self.store.dir/(workflow_id+'.lock')):
            wf = self.store.get()['workflows'][workflow_id]
            task = next(t for t in wf['subTasks'] if t.get('handoff',{}).get('ticketId')==ticket_id)
            ticket = task['handoff']
            if (not isinstance(receipt,dict) or set(receipt) != {'ticketId','gitSha','exitCode','summary','executionNode','artifacts'}
                    or receipt['ticketId'] != ticket_id or receipt['gitSha'] != ticket['gitSha']
                    or type(receipt['exitCode']) is not int or not 0 <= receipt['exitCode'] <= 255
                    or receipt['executionNode'] not in ('desktop','cloud')
                    or execution_node is not None and receipt['executionNode'] != execution_node
                    or not isinstance(receipt['summary'],str) or not receipt['summary'].strip()
                    or public_text(receipt['summary']) != receipt['summary'] or receipt['summary']=='[redacted]'
                    or not isinstance(receipt['artifacts'],dict) or set(receipt['artifacts'])!=set(ticket['expectedArtifacts'])):
                raise ValueError('invalid DSH receipt')
            fingerprint = hashlib.sha256(json.dumps(receipt,sort_keys=True).encode()).hexdigest()
            if task.get('receiptHash'):
                if task['receiptHash'] != fingerprint: raise ValueError('conflicting receipt')
                return False
            if task['status'] != 'awaiting-dsh' or wf['status'] in ('budget-paused','blocked','completed'):
                raise ValueError('ticket no longer active')
            root = self.store.dir/'dsh-artifacts'/ticket_id
            for name,digest in receipt['artifacts'].items():
                path = root/name
                if (not isinstance(digest,str) or not re.fullmatch('[0-9a-f]{64}',digest)
                        or path.resolve() != (self.store.dir.resolve()/'dsh-artifacts'/ticket_id/name)
                        or not stat.S_ISREG(path.stat().st_mode)):
                    raise ValueError('invalid DSH artifact')
                with path.open('rb') as stream:
                    h = hashlib.sha256()
                    for block in iter(lambda:stream.read(65536),b''): h.update(block)
                if h.hexdigest()!=digest: raise ValueError('DSH artifact digest mismatch')
            failed = receipt['exitCode'] != 0
            status = ('retrying' if task['attempts'] <= self.owner.guard['maxRepairs'] else 'failed') if failed else 'done'
            from workflow_planner import assign
            wf['status'] = 'running'
            self.owner.update(wf,task,status=status,receiptHash=fingerprint,dshReceipt=receipt,
                              evidence=[*task['evidence'],receipt['summary']],artifactOnly=not failed,
                              **(assign('hard') if failed else {}))
        self.owner.run(wf)
        return True
