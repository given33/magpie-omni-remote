"""Exercise the public queue, actual Git DAG artifacts and exact member model transport offline."""
from http.client import HTTPConnection
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
import os
from pathlib import Path
import sys
import tempfile
import threading
import unittest
from unittest.mock import patch
from urllib.error import HTTPError
from uuid import uuid4

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0,str(ROOT/'automation/omni-loop'))
from contracts import TIERS
from github_ops import git
from magpie_router import AdminSession, MagpieAutoRouter, RouteWaiting, empty_groups
from review import ModelExecutor
from state_server import server, mirror_receive, mirror_sync
from store import Store
from workflow_planner import KINDS, RULES, InvalidPlan, TaskPlan, Workspace, WorkflowOrchestrator, enqueue, submission


def node(name, tier, deps=(), files=None):
    return dict(id=name,title=name,description='Update '+name,dependsOn=list(deps),difficultyTier=tier,
                files=files or ['docs/'+name+'.md'],acceptanceCriteria=['Check '+name])


def add_file(path,content):
    return f'diff --git a/{path} b/{path}\nnew file mode 100644\n--- /dev/null\n+++ b/{path}\n@@ -0,0 +1 @@\n+{content}\n'


class WorkflowTests(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.home = Path(tmp.name)
        self.s = Store(self.home/'state')
        self.order = [node('plan','orchestration'),node('docs','fast'),node('core','medium',['plan','docs']),
                      node('fix','medium',['core'],['automation/fix.py'])]
        self.clock = 100
        self.groups = empty_groups()
        self.metrics = {}
        self.seen = []
        def fetch(path):
            self.seen.append(path)
            if path=='/api/groups':
                return dict(groups=[dict(id=g,members=list(row['members']),memberInfo=[{'id':m,'ready':True} for m in row['members']])
                                    for g,row in self.groups.items()])
            return {'members':self.metrics} if path=='/api/usage' else {}
        self.router = MagpieAutoRouter(self.s,fetch,cooldown=5,latency=10,clock=lambda:self.clock)

    def test_validation_and_tier_floor(self):
        for kind in KINDS:
            self.assertEqual(submission({'title':'Test','goal':'Check forms','kind':kind})['kind'],kind)
        for rows,error in (([node('a','fast',['a'])],'cyclic'),([node('a','fast',['b'])],'unknown'),
                           ([node('a','fast')]*25,'count'),([node('a','fast')]*2,'duplicate')):
            with self.subTest(error=error),self.assertRaisesRegex(InvalidPlan,error):
                TaskPlan.validate(rows,'general_task',['*'])
        ordered=TaskPlan.validate(self.order,'general_task',['*'])
        self.assertEqual([n['difficultyTier'] for n in ordered],['orchestration','medium','medium','hard'])
        for n in ordered:
            self.assertEqual(n['assignedModel'],TIERS[n['difficultyRole']]['model'])
        with self.assertRaises(InvalidPlan): TaskPlan.validate([node('x','fast',files=['../outside'])],'general_task',['*'])

    def workspace(self):
        repo = self.home/'repo'; repo.mkdir(); git(repo,'init')
        for name in RULES:
            p=repo/name; p.parent.mkdir(exist_ok=True); p.write_text('Follow project rules.')
        git(repo,'add','.'); git(repo,'commit','-m','Base')
        script=self.home/'gate.py'
        script.write_text("import json,pathlib,sys\ncriteria=json.load(sys.stdin)\nif 'Deliver docs' in criteria: assert pathlib.Path('docs/docs.md').read_text().strip()=='docs'\n")
        return Workspace(repo,self.home/'trees',['docs/*','automation/*'],[sys.executable,str(script)])

    def test_parallel_dag_artifacts_retry_independent_acceptance(self):
        ws=self.workspace(); testcase=self
        barrier=threading.Barrier(2); calls=[]
        class Model:
            def invoke(self,role,action,e):
                out=dict(approved=True,findings={},summary='verified')
                calls.append((action,e['tier']))
                if action=='workflow_plan':
                    testcase.assertEqual(set(e['rules']),set(RULES)); out['subTasks']=testcase.order
                elif action=='workflow_execute':
                    t=e['subTask']; key=t['id']
                    if key in ('docs','plan'):
                        barrier.wait(12)
                        testcase.assertGreaterEqual(len(list(ws.directory.glob('*/src/.git'))),2)
                    if key=='core' and t['attempts']==1: raise RuntimeError('retry requested')
                    if key=='core': testcase.assertEqual({p[0] for p in e['prerequisites']},{'docs','plan'})
                    out['patch']=add_file(t['files'][0],key)
                else:
                    testcase.assertEqual(e['tier'],'orchestration')
                    for n in testcase.order: testcase.assertIn('b/'+n['files'][0],e['diff'])
                return out
        wf=enqueue(self.s,dict(title='Example',goal='Deliver docs',kind='general_task'))
        worker=WorkflowOrchestrator(self.s,Model(),{'default':ws},{'maxRepairs':2})
        worker.tick(); done=self.s.get()['workflows'][wf['id']]
        self.assertEqual(done['status'],'completed',done)
        self.assertEqual([t['attempts'] for t in done['subTasks']],[1,1,2,1])
        self.assertEqual(done['subTasks'][2]['assignedModel'],'gpt-6.2-sol')
        self.assertEqual(git(ws.repo,'show',done['revision']+':docs/docs.md').stdout.strip(),'docs')
        self.assertEqual(git(ws.repo,'status','--porcelain').stdout,'')
        self.assertEqual(calls[-1],('workflow_accept','orchestration'))
        worker.tick(); self.assertEqual(calls.count(calls[-1]),1)

    def test_real_gate_failure_repair_and_final_rejection(self):
        ws=self.workspace()
        ws=Workspace(ws.repo,ws.directory,ws.scope)
        actions=[]
        class Model:
            def invoke(self,role,action,e):
                actions.append((action,e['tier']))
                if action=='workflow_plan':
                    return dict(approved=True,subTasks=[node('format','medium',files=['docs/data.json'])])
                if action=='workflow_accept': return dict(approved=False,summary='requires live receipt')
                contents='{' if not e['priorVerifiedScopeDiff'] else '{}'
                return dict(approved=True,summary='edited',patch=add_file('docs/data.json',contents))
        row=enqueue(self.s,dict(title='Format',goal='Check behavior',kind='general_task'))
        WorkflowOrchestrator(self.s,Model(),{'default':ws},{'maxRepairs':1}).tick()
        result=self.s.get()['workflows'][row['id']]
        self.assertEqual(result['status'],'blocked'); task=result['subTasks'][0]
        self.assertEqual((task['status'],task['assignedModel'],task['attempts']),('done','gpt-6.2-sol',2),task)
        self.assertIn('verification exit 1',task['evidence'])
        self.assertIn(('workflow_accept','orchestration'),actions)
        self.assertNotIn('revision',result)

    def test_native_admin_cookie_without_redirect(self):
        visited=[]
        class Handler(BaseHTTPRequestHandler):
            def log_message(self,*args): pass
            def do_GET(self):
                path=self.path.partition('?')[0]; visited.append(path)
                if path=='/':
                    self.send_response(302); self.send_header('Set-Cookie','magpie_web_test=synthetic; Path=/')
                    self.send_header('Location','/forbidden')
                elif path=='/api/state' and self.headers.get('Cookie'):
                    self.send_response(200); self.end_headers(); self.wfile.write(b'{}'); return
                else:
                    self.send_response(302); self.send_header('Location','/forbidden')
                self.end_headers()
        srv=ThreadingHTTPServer(('127.0.0.1',0),Handler)
        threading.Thread(target=srv.serve_forever,daemon=True).start()
        try:
            admin=AdminSession('http://127.0.0.1:'+str(srv.server_port))
            with patch.dict(os.environ,{'OMNI_MAGPIE_ADMIN_KEY':uuid4().hex}):
                self.assertEqual(admin('/api/state'),{})
                with self.assertRaises(RouteWaiting): admin('/api/groups')
                self.assertEqual(visited,['/','/api/state','/api/groups'])
        finally: srv.shutdown(); srv.server_close()
        for origin in ('http://example.invalid','https://example.invalid/?k=x','https://example.invalid@other.invalid'):
            with self.assertRaises(ValueError): AdminSession(origin)

    def test_harm_and_exhaustion_leave_dependents_blocked(self):
        ws=self.workspace()
        for harmful in (False,True):
            class Model:
                def invoke(self,role,action,e):
                    if action=='workflow_plan': return dict(approved=True,subTasks=[node('a','fast'),node('b','fast',['a'])])
                    if harmful: return dict(approved=True,patch=add_file('other.txt','bad'))
                    raise RuntimeError('gate failure')
            row=enqueue(self.s,dict(title='Stop',goal='Check dependency',kind='general_task'))
            WorkflowOrchestrator(self.s,Model(),{'default':ws},{'maxRepairs':1}).tick()
            result=self.s.get()['workflows'][row['id']]
            self.assertEqual(result['status'],'blocked'); a,b=result['subTasks']
            self.assertEqual((a['attempts'],b['status']),(1 if harmful else 2,'blocked'))

    def test_switch_cooldown_exact_member_and_no_weak_downgrade(self):
        for tier in ('hard_deep','hard','medium_review'):
            gid=TIERS[tier]['magpieRouteGroup']; members=list(self.groups[gid]['members'])
            seen=[]
            def request(member):
                seen.append(member)
                if member != members[-1]: raise HTTPError('',429,'limited',{},None)
                return member
            with patch.dict(os.environ,{'OMNI_'+tier.upper()+'_TRANSPORT':'magpie'}),patch.object(ModelExecutor,'request',side_effect=lambda a,e,m:request(m)):
                self.assertEqual(ModelExecutor(self.router).invoke('', 'review',{'tier':tier}),members[-1])
            self.assertEqual(seen,members); self.router.observe(tier,members[-1],402,1)
            with self.assertRaises(RouteWaiting): self.router.select(tier)
            self.clock+=6
            self.assertEqual(self.router.select(tier),members[0])
        self.assertTrue({'/api/state','/api/groups','/api/routing','/api/usage'}.issubset(self.seen))

    def test_fast_temporarily_uses_healthy_medium_and_recovers(self):
        primary = self.router.select('fast')
        self.router.observe('fast',primary,429,1)
        self.router.observe('fast',self.router.select('fast'),402,1)
        self.router.observe('fast',self.router.select('fast'),402,1)
        fallback = self.router.select('fast')
        self.assertEqual(fallback,self.router.select('medium'))
        with patch.dict(os.environ,{'OMNI_FAST_TRANSPORT':'magpie'}), patch.object(ModelExecutor,'request',return_value={}) as send:
            ModelExecutor(self.router).invoke('workflowWorker','workflow_execute',{'tier':'fast'})
            self.assertEqual(send.call_args.args[1]['tier'],'medium')
            self.assertEqual(send.call_args.args[2],fallback)
        self.clock += 6
        self.assertEqual(self.router.select('fast'),primary)

    def test_consecutive_error_latency_and_restart(self):
        for tier,code,ms,reason in [('medium',503,1,'service-error'),('fast',200,11,'high-latency')]:
            primary=self.router.select(tier)
            self.router.observe(tier,primary,code,ms); self.assertEqual(self.router.select(tier),primary)
            self.router.observe(tier,primary,code,ms); self.assertNotEqual(self.router.select(tier),primary)
            self.assertEqual(self.s.get()['magpieAutoRouting']['switches'][-1]['reason'],reason)
            restored=MagpieAutoRouter(self.s,self.router.fetch,clock=lambda:self.clock)
            self.assertNotEqual(restored.select(tier),primary)

    def test_live_quota_and_switch_sse_mirror(self):
        primary=self.router.select('hard'); self.metrics[primary]={'quotaExhausted':True}
        self.router.refresh(force=True)
        last=self.s.get()['magpieAutoRouting']['switches'][-1]
        self.assertEqual(last['reason'],'quota-exhausted')
        read=uuid4().hex
        with patch.dict(os.environ,{'OMNI_WORKFLOW_WRITE_TOKEN':''}): srv=server(self.s,read,0)
        threading.Thread(target=srv.serve_forever,daemon=True).start()
        try:
            conn=HTTPConnection(*srv.server_address,timeout=5)
            conn.request('GET','/api/v1/loop/events',headers={'Authorization':'Bearer '+read,'Last-Event-ID':str(last['id']-1)})
            response=conn.getresponse(); self.assertEqual(response.readline().strip(),f"id: {last['id']}".encode())
            self.assertEqual(response.readline().strip(),b'event: route_switch'); response.close(); conn.close()
        finally: srv.shutdown(); srv.server_close()
        mirror=Store(self.home/'mirror'); mirror_sync(self.s,lambda msg:mirror_receive(mirror,msg))
        self.assertEqual(mirror.get()['magpieAutoRouting'],self.s.get()['magpieAutoRouting'])

    def test_write_authentication_input_and_replication(self):
        read,write=uuid4().hex,uuid4().hex
        body=dict(title='Run checks',goal='Inspect package',kind='general_task')
        for configured in ('',write):
            with patch.dict(os.environ,{'OMNI_WORKFLOW_WRITE_TOKEN':configured}): srv=server(self.s,read,0)
            threading.Thread(target=srv.serve_forever,daemon=True).start()
            def send(credential,data=body,method='POST',path='workflows'):
                conn=HTTPConnection(*srv.server_address,timeout=4)
                try:
                    headers={'Content-Type':'application/json'}
                    if credential: headers['Authorization']='Bearer '+credential
                    conn.request(method,'/api/v1/loop/'+path,json.dumps(data),headers)
                    r=conn.getresponse(); return r.status,r.read()
                finally: conn.close()
            try:
                if not configured: self.assertEqual(send(write)[0],403); continue
                self.assertEqual(send('')[0],401); self.assertEqual(send(uuid4().hex)[0],401)
                self.assertEqual(send(read)[0],403); self.assertEqual(send(write,method='GET')[0],401)
                for bad in (dict(goal='x'*2001),dict(title='bad\r\nheader'),dict(targetRepo='../private'),dict(goal='$(command)')):
                    self.assertEqual(send(write,dict(body,**bad))[0],400)
                status,data=send(write); self.assertEqual(status,201); key=json.loads(data)['id']
                self.assertEqual(json.loads(send(read,method='GET')[1])[key]['status'],'queued')
                self.assertEqual(len(json.loads(send(read,method='GET',path='routing?view=auto')[1])['groups']),5)
                mirror=Store(self.home/'replica'); mirror_sync(self.s,lambda msg:mirror_receive(mirror,msg))
                self.assertEqual(mirror.get()['workflows'],self.s.get()['workflows'])
            finally: srv.shutdown(); srv.server_close()
