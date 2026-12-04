"""Offline end-to-end receipts, quota controls, isolation and staged rollout regressions."""
import base64
from copy import deepcopy
import hashlib
import io
import os
import json
from pathlib import Path
import socket
import struct
import sys
import tempfile
import threading
import unittest
from unittest.mock import Mock, patch

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0,str(ROOT/'automation/omni-loop'))
from canary_probe import CanaryError, exchange, probe
from contracts import TIERS
from loop_runner import Loop
from magpie_brain import MemoryIsolationError, sync_shared_memory_entries, validate_bindings
from magpie_router import MagpieAutoRouter, empty_groups
from review import BudgetPaused, ModelExecutor, invoke_routed, token_usage
from store import NODES, Store
from workflow_planner import WorkflowOrchestrator, enqueue
import test_omni_loop as pr_fixture
import test_omni_workflow as dag_fixture


def group_rows():
    return dict(groups=[dict(id=gid,members=list(group['members']),memberInfo=[dict(id=m,ready=True) for m in group['members']])
                        for gid,group in empty_groups().items()])


class SynergyTests(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory(); self.addCleanup(tmp.cleanup)
        self.home = Path(tmp.name)
        self.s = Store(self.home/'state')
        self.cfg = json.loads((ROOT/'automation/omni-loop/config.example.json').read_bytes())

    def test_brain_all_clients_and_approved_projection(self):
        cfg = json.loads((ROOT/'deploy/cloud/magpie/brain-bindings.example.json').read_bytes())
        validate_bindings(cfg)
        cfg['clients']['dsh']['skills']='other'
        with self.assertRaises(ValueError): validate_bindings(cfg)
        project = Mock(); row=dict(type='knowledge',scope='cross-project',source='manual',text='Reuse build reports')
        self.assertEqual(sync_shared_memory_entries([row],authorize=lambda e:e==row,project=project),1)
        project.assert_called_once_with('magpie-memory',[row]); project.reset_mock()
        with self.assertLogs('magpie_brain'), self.assertRaises(MemoryIsolationError):
            sync_shared_memory_entries([row],authorize=lambda _:False,project=project)
        project.assert_not_called()

    def test_lessons_isolation_is_atomic_even_with_user_approval(self):
        row=dict(type='knowledge',scope='cross-project',source='manual',text='Private fixture content')
        project = Mock()
        for fields in [dict(source='LESSONS.md'),dict(source='docs/archive/LeSsOnS.Md'),
                       dict(metadata={'path':'repo/LESSONS.md'}),*(dict(type=t) for t in ('lesson','promotionCandidate','retrospective'))]:
            with self.subTest(fields=fields),self.assertLogs('magpie_brain') as log,self.assertRaises(MemoryIsolationError):
                sync_shared_memory_entries([row,dict(row,**fields)],authorize=lambda _:True,project=project)
            self.assertNotIn(row['text'],str(log.output))
            project.assert_not_called()

    def workflow(self,usage=None,budget=100):
        ws = dag_fixture.WorkflowTests.workspace(self)
        task = dict(dag_fixture.node('build','medium'),delegateEngine='dsh',permissionMode='read-only',expectedArtifacts=['report.txt'])
        model=Mock()
        def invoke(role,action,e):
            return dict(approved=True,summary='verified',findings={},usage=usage or {},
                        subTasks=[task,dag_fixture.node('next','medium',['build'])])
        model.invoke.side_effect=invoke
        orch=WorkflowOrchestrator(self.s,model,{'default':ws},dict(maxRepairs=1,tokenBudget=budget))
        wf=enqueue(self.s,dict(title='Check',kind='general_task',goal='Verify output'))
        orch.run(wf)
        return orch,wf,model

    def handoff(self):
        orch,wf,model=self.workflow()
        self.assertEqual(wf['status'],'awaiting-dsh')
        ticket=wf['subTasks'][0]['handoff']; tid=ticket['ticketId']
        self.assertEqual(ticket,json.loads((self.s.dir/'dsh-outbox'/(tid+'.json')).read_bytes()))
        folder=self.s.dir/'dsh-artifacts'/tid; folder.mkdir(parents=True)
        (folder/'report.txt').write_bytes(b'report')
        receipt=dict(ticketId=tid,gitSha=ticket['gitSha'],executionNode='cloud',exitCode=0,summary='build verified',
                     artifacts={'report.txt':hashlib.sha256(b'report').hexdigest()})
        return orch,wf,model,tid,receipt

    def test_receipt_sha_artifacts_identity_replay_and_dag_wake(self):
        orch,wf,model,tid,receipt=self.handoff()
        for fields in [dict(ticketId='0'*32),dict(gitSha='0'*40),dict(artifacts={'report.txt':'0'*64}),
                       dict(artifacts={}),dict(executionNode='desktop'),dict(exitCode=False),dict(summary='secret diagnostic')]:
            with self.subTest(fields=fields),self.assertRaises(ValueError):
                orch.bridge.accept_dsh_receipt(tid,dict(receipt,**fields),execution_node='cloud')
        inbox=self.s.dir/'dsh-inbox/cloud'; inbox.mkdir(parents=True)
        (inbox/(tid+'.json')).write_text(json.dumps(receipt))
        orch.tick()
        state=self.s.get()['workflows'][wf['id']]
        self.assertEqual((state['status'],[t['status'] for t in state['subTasks']]),('completed',['done','done']))
        calls=[(c.args[1],c.args[2]['tier']) for c in model.invoke.call_args_list]
        self.assertEqual(calls,[('workflow_plan','orchestration'),('workflow_execute','medium_review'),('workflow_accept','orchestration')])
        before=self.s.get()['eventId']
        self.assertFalse(orch.bridge.accept_dsh_receipt(tid,receipt))
        self.assertEqual(before,self.s.get()['eventId'])
        with self.assertRaises(ValueError): orch.bridge.accept_dsh_receipt(tid,dict(receipt,summary='other'))

    def test_failed_dsh_receipt_uses_repair_budget(self):
        orch,wf,model,tid,receipt=self.handoff()
        orch.bridge.accept_dsh_receipt(tid,dict(receipt,exitCode=2))
        self.assertEqual(model.invoke.call_args_list[1].args[2]['tier'],'hard_coding')
        self.assertEqual(self.s.get()['workflows'][wf['id']]['subTasks'][0]['attempts'],2)

    def test_quota_watermark_with_native_quota_windows(self):
        group=TIERS['hard']['magpieRouteGroup']; first,second=list(empty_groups()[group]['members'])[:2]
        stats={second:dict(utilizationRatio=.75)}; quotas=[]
        def fetch(path):
            return {'/api/groups':group_rows(),'/api/usage':{'members':stats},'/api/usage/quotas':quotas}.get(path,{})
        router=MagpieAutoRouter(self.s,fetch)
        self.assertEqual(router.select('hard'),first)
        quotas.append(dict(provider=first.split('/')[0],windows=[dict(remaining=15,limit=100)]))
        router.refresh(True); self.assertEqual(router.select('hard'),first)
        stats[second]['utilizationRatio']=.74
        router.refresh(True); self.assertEqual(router.select('hard'),second)
        self.assertEqual(self.s.get()['magpieAutoRouting']['switches'][-1]['reason'],'proactive_quota_watermark')
        router.refresh(True); self.assertEqual(router.select('hard'),second)
        self.assertFalse(router.groups[group]['members'][first]['rateLimited'])

    def test_workflow_spend_pauses_before_execution_and_survives_restart(self):
        orch,wf,model=self.workflow(dict(prompt_tokens=5,completion_tokens=6,total_tokens=11),10)
        state=self.s.get()['workflows'][wf['id']]
        self.assertEqual((state['status'],state['tokenBudget'],state['tokenUsage']['totalTokens']),('budget-paused',10,11))
        orch.store=Store(self.s.dir); orch.tick(); self.assertEqual(model.invoke.call_count,1)

    def test_pr_budget_blocks_next_model_call(self):
        self.cfg['loop_guard']['tokenBudget']=4
        model=Mock(); model.invoke.return_value=dict(approved=True,summary='ok',findings={},usage={'input_tokens':3,'output_tokens':2})
        loop=Loop(self.s,Mock(),model,Mock(),self.cfg); pr=dict(key='case#1',head='a'*40)
        for _ in range(2):
            with self.assertRaises(BudgetPaused): loop.review(pr,'codexReviewer','repair',{},'hard')
        self.assertEqual(model.invoke.call_count,1)
        self.assertEqual(loop.state(pr)['tokenUsage'],token_usage({'inputTokens':3,'outputTokens':2}))
        self.assertEqual(loop.state(pr)['status'],'budget-paused')

    def test_malformed_but_billed_provider_reply_still_pauses(self):
        pr = dict(key='case#2',head='b'*40)
        wire = dict(choices=[{'message':{'content':'not a verdict'}}],usage=dict(prompt_tokens=4,completion_tokens=6))
        executor=ModelExecutor()
        with patch.dict(os.environ,{'OMNI_HARD_TRANSPORT':'magpie','OMNI_MAGPIE_URL':'https://gateway.invalid'}), patch('review.build_opener') as opener:
            opener.return_value.open.return_value = io.BytesIO(json.dumps(wire).encode())
            for _ in range(2):
                with self.assertRaises(BudgetPaused):
                    invoke_routed(self.s,executor,pr,'codexReviewer','hard','repair',{},10)
            self.assertEqual(opener.return_value.open.call_count,1)
        row=self.s.get()['prs'][pr['key']]
        self.assertEqual((row['tokenUsage']['totalTokens'],row['status']),(10,'budget-paused'))

    def test_protocol_checks_reject_correlated_errors_and_200_error_objects(self):
        responses={'/api/state':{'agents':[]},'/api/groups':group_rows(),'/mobile/v1/hello':{'protocol':1},
                   '/api/remote.mux':dict(type='item',streamId='probe',value=dict(type='ready')),
                   '/mobile/v1/sync':dict(upstreamOk=True),'/ws':dict(_tag='Exit',requestId='1',exit={'_tag':'Success'})}
        def wire(path,packet=None):
            if path=='/ws': self.assertEqual(packet['tag'],'server.probe')
            if path=='/api/remote.mux': self.assertEqual(packet['endpoint'],'$events')
            return responses[path]
        for svc in ('magpie','dsh','t3'): probe(svc,wire)
        for svc,path,bad in [('magpie','/api/state',{}),('magpie','/api/groups',{'groups':[]}),('dsh','/mobile/v1/hello',{'protocol':True}),
                             ('dsh','/api/remote.mux',{'type':'error'}),('t3','/mobile/v1/sync',dict(upstreamOk=False)),
                             ('t3','/ws',dict(_tag='Exit',requestId='9',exit={'_tag':'Success'}))]:
            with self.subTest(svc=svc,path=path),patch.dict(responses,{path:bad}),self.assertRaises(CanaryError): probe(svc,wire)

    def test_actual_websocket_upgrade_masked_request_and_reply(self):
        client,peer=socket.socketpair(); self.addCleanup(client.close); self.addCleanup(peer.close)
        client.settimeout(3); peer.settimeout(3)
        captured=[]
        def serve():
            with peer.makefile('rb') as src:
                lines=[]
                while (line:=src.readline())!=b'\r\n': lines.append(line)
                key=next(line.split(b':',1)[1].strip() for line in lines if line.startswith(b'Sec-WebSocket-Key:'))
                accept=base64.b64encode(hashlib.sha1(key+b'258EAFA5-E914-47DA-95CA-C5AB0DC85B11').digest())
                peer.sendall(b'HTTP/1.1 101 Switching Protocols\r\nConnection: Upgrade\r\nUpgrade: websocket\r\nSec-WebSocket-Accept: '+accept+b'\r\n\r\n')
                flag,n=src.read(2); size=n&127
                if size==126: size=struct.unpack('!H',src.read(2))[0]
                mask=src.read(4); captured.append((flag,n>>7,json.loads(bytes(v^mask[i%4] for i,v in enumerate(src.read(size))))))
                frame=b'{"type":"item","streamId":"probe","value":{"type":"ready"}}'
                peer.sendall(bytes((129,len(frame)))+frame)
        worker=threading.Thread(target=serve); worker.start()
        packet=dict(type='open',streamId='probe',endpoint='$events',payload={'args':{}})
        self.assertEqual(exchange(client,'/api/remote.mux','fixture',packet)['value'],{'type':'ready'})
        worker.join(3); self.assertEqual(captured,[(129,1,packet)])

    def test_primary_canary_failure_rolls_back_before_hk_and_repairs_silently(self):
        for svc,project in [('magpie','magpie'),('dsh','dsh'),('t3','t3code')]:
            with self.subTest(svc=svc):
                state=Store(self.home/svc); model=pr_fixture.Model(); model.patch=''
                cloud=pr_fixture.Cloud(); real_call=cloud.call
                def call(node,service,action,**opts):
                    result=real_call(node,service,action,**opts)
                    if opts.get('protocolCanary'): probe(service,lambda *args:{})
                    return result
                cloud.call=call
                loop=Loop(state,pr_fixture.Platform(self.home),model,cloud,self.cfg)
                pr=dict(key='case#1',number=1,repo='example/omni',head=pr_fixture.B,base=pr_fixture.A,
                        branch='upstream/'+project,project=project,fork=False)
                with patch('bark_digest.send') as notify: loop.process(pr); notify.assert_not_called()
                self.assertTrue(all(node==NODES[0] for node,_,_ in cloud.calls))
                self.assertIn((NODES[0],svc,'rollback'),cloud.calls)
                self.assertEqual(cloud.live,dict.fromkeys(NODES,pr_fixture.A))
                repair=state.get()['decisions'][-1]
                self.assertEqual((repair['taskType'],repair['model'],repair['reasoningEffort']),('repair','gpt-6.2-astra','xhigh'))
                self.assertIn('expected=',loop.state(pr)['diagnostic'])
