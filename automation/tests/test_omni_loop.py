"""Offline end-to-end state transitions with injected transport and model boundaries."""
from contextlib import contextmanager
from datetime import datetime, timedelta, timezone
from http.client import HTTPConnection
import json
import os
from pathlib import Path
import runpy
import shutil
import subprocess
import sys
import tempfile
import threading
import unittest
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0,str(ROOT/'automation/omni-loop'))
from bark_digest import daily, send, ipa
from contracts import PROJECTS, ROLES, dump, initial, read
from deployment import receive
from github_ops import GitHub, git
from loop_runner import Loop
from state_server import server, mirror_sync, mirror_receive, ssh_request
from store import Store, NODES, next_ipa, utc

A,B,C,D,E = [c*40 for c in 'abcde']


class Platform:
    def __init__(self,home):
        self.home = home
        self.conflict = 'clean'
        self.check = 'green'
        self.merges = []
        self.sent = []
        self.comments = []

    @contextmanager
    def worktree(self,p):
        with tempfile.TemporaryDirectory(dir=self.home) as tmp:
            path = Path(tmp)
            project = p['project']
            m = initial(project,A)
            services = PROJECTS[project][3]
            m.update(newSha=B,requiresCloudDeploy=bool(services),services=services)
            dump(path/'upstream/memory'/(project+'.json'),m)
            yield path

    def preflight(self,p,path):
        return self.conflict

    def ci(self,p):
        return self.check,'synthetic gate diagnostic'

    def merge(self,p):
        assert self.comments and self.comments[-1][0] == p['head']
        self.merges.append(p['head'])
        return C if p['number']==1 else D

    def evidence(self,p,path):
        return dict(diff='reviewed fixture',changedFiles=['Panel.swift'],
                    harmCheck=dict(status='pass',reviewedHeadSha=p['head'],findings=[]))

    def conflicts(self,path):
        return 'content conflict'

    def gates(self,p,path):
        return dict(ran=['fixture CI'],counterexamples=['fixture invalid ledger rejected'],notRun=['device'])

    def comment(self,p,body):
        self.comments.append((p['head'],body))
        return len(self.comments)

    def publish(self,p,path,patch,**kwargs):
        self.conflict,self.check = 'clean','pending'
        return E

    def dispatch(self,p):
        self.sent.append(p['head'])

    def followup(self,p,path,patch,lessons):
        assert 'RuntimeError' in lessons
        return dict(p,number=2,key='test#2',head=E,base=C)


class Model:
    def __init__(self):
        self.actions=[]
        self.barrier=threading.Barrier(2)
        self.patch='fixture repair'

    def invoke(self,role,action,evidence):
        self.actions.append((role,action))
        if action=='review':
            self.barrier.wait(4)  # both roles must actually be in flight
        return dict(approved=True,summary='ok',findings=dict.fromkeys(ROLES[role]['responsibilities'],'ok'),patch=self.patch)


class Cloud:
    def __init__(self):
        self.calls=[]
        self.live=dict.fromkeys(NODES,A)
        self.fail=False

    def call(self,node,svc,action,**opts):
        self.calls.append((node,svc,action))
        if action=='inspect':
            return dict(revision=self.live[node])
        if action=='health':
            assert self.live[node]==opts['revision']
            if self.fail and node==NODES[1]:
                self.fail=False
                raise RuntimeError('startup failed')
        else:
            assert self.live[node]==opts['expected']
            self.live[node]=opts['revision']
        return dict(ok=True)


class LoopTests(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.home = Path(tmp.name)
        self.s = Store(self.home/'state')
        self.platform,self.model,self.cloud = Platform(self.home),Model(),Cloud()
        self.config=json.loads(read(ROOT/'automation/omni-loop/config.example.json'))
        self.loop=Loop(self.s,self.platform,self.model,self.cloud,self.config)
        self.p=dict(key='test#1',number=1,repo='example/omni',head=B,base=A,branch='upstream/magpie',project='magpie',fork=False)

    def test_independent_ledgers_and_fork_health(self):
        runpy.run_path(str(ROOT/'scripts/test-upstream-sync.py'))['self_test']()

    def test_parallel_review_merge_rollout_idempotence(self):
        self.loop.process(self.p)
        self.loop.process(self.p)
        self.assertEqual(self.platform.merges,[B])
        self.assertEqual(self.cloud.live,dict.fromkeys(NODES,C))
        self.assertEqual([a for _,_,a in self.cloud.calls],['inspect','activate','health']*2)
        state=self.s.get()
        self.assertEqual(state['prs']['test#1']['status'],'complete')
        self.assertEqual(len(state['reviews']),6)
        self.assertEqual(state['reviews'][-1]['data']['action'],'final')
        self.assertEqual(state['reviews'][-1]['data']['model'],'gpt-6.1-sol')
        self.assertEqual(state['reviews'][-1]['data']['reasoningEffort'],'high')
        self.assertFalse(set(ROLES['codexReviewer']['responsibilities']) & set(ROLES['dshReviewer']['responsibilities']))

    def test_ci_failure_and_conflict_require_new_review(self):
        for number,conflict,ci in [(1,'clean','failed'),(2,'conflict','green')]:
            p=dict(self.p,number=number,key='case#'+str(number),fork=True)
            self.platform.conflict,self.platform.check=conflict,ci
            self.loop.process(p)
            self.assertEqual(self.loop.state(p)['status'],'await-ci')
            self.loop.process(dict(p,head=E))
            self.assertNotIn(B,self.platform.merges)
            self.platform.check='green'
            self.loop.process(dict(p,head=E))
            self.assertEqual(self.loop.state(p)['status'],'complete')
        self.assertEqual(self.platform.merges,[E,E])
        self.assertEqual(self.cloud.calls,[])

    def test_missing_ci_dispatched_once(self):
        self.platform.check='missing'
        for _ in range(2):
            self.loop.process(self.p)
        self.assertEqual(self.platform.sent,[B])
        self.assertFalse(self.model.actions)

    def test_rollback_then_review_rebuild_and_silent_redeploy(self):
        self.cloud.fail=True
        with patch('bark_digest.send',side_effect=AssertionError('unexpected alert')):
            self.loop.process(self.p)
            self.assertEqual(self.cloud.live,dict.fromkeys(NODES,A))
            self.assertEqual([n for n,_,a in self.cloud.calls if a=='rollback'],list(reversed(NODES)))
            self.assertEqual(self.loop.state(self.p)['replacement'],'test#2')
            self.assertEqual(self.s.get()['digests'],{})
            child=dict(self.p,number=2,key='test#2',head=E,base=C)
            self.loop.process(child)
            self.assertEqual(self.cloud.live,dict.fromkeys(NODES,D))
            self.assertEqual(self.loop.state(child)['deployAttempts'],2)

    def test_budget_persists_across_restart(self):
        self.platform.check='failed'
        self.model.patch=''
        self.loop.process(self.p)
        self.loop.process(self.p)
        self.assertEqual(len(self.model.actions),1)  # cooling down
        for _ in range(3):
            self.loop.mark(self.p,retryAfter=0)
            Loop(Store(self.s.dir),self.platform,self.model,self.cloud,self.config).process(self.p)
        self.assertEqual(len(self.model.actions),3)
        self.assertEqual(self.loop.state(self.p)['status'],'circuit-open')

    def test_lesson_promotes_on_three_distinct_days(self):
        book=self.home/'LESSONS.md'
        book.write_text('# Lessons\n',encoding='utf-8')
        now=utc()
        for days in (0,0,1,2):
            self.s.lesson('startup','port busy',book,now+timedelta(days=days))
        self.assertTrue(read(book).startswith('# Lessons'))
        self.assertEqual(len(self.s.get()['lessons']['startup']['days']),3)
        self.assertTrue(self.s.get()['lessons']['startup']['promote'])

    def test_bearer_snapshot_sse_and_readonly_collections(self):
        self.s.append('pr','p',dict(status='reviewing'))
        secret=os.urandom(24).hex()
        srv=server(self.s,secret,0)
        thread=threading.Thread(target=srv.serve_forever,daemon=True)
        thread.start()
        self.addCleanup(srv.server_close)
        self.addCleanup(srv.shutdown)
        def get(route,cred=None,extra=None):
            c=HTTPConnection(*srv.server_address,timeout=3)
            self.addCleanup(c.close)
            c.request('GET','/api/v1/loop/'+route,headers=dict({'Authorization':'Bearer '+cred} if cred else {},**(extra or {})))
            return c.getresponse()
        self.assertEqual(get('snapshot').status,401)
        self.assertEqual(get('events','wrong').status,401)
        for key in ('snapshot','prs','lessons','digests'):
            r=get(key,secret)
            self.assertEqual(r.status,200)
            data=json.load(r)
            if key=='snapshot':
                self.assertEqual(set(data['upstreams']),set(PROJECTS))
        stream=get('events',secret)
        self.assertEqual(stream.readline(),b'id: 1\n')
        self.assertEqual(stream.readline(),b'event: pr\n')
        self.assertEqual(get('events',secret,{'Last-Event-ID':'4'}).status,400)

    def test_incremental_mirror_and_crash_replay(self):
        mirror=Store(self.home/'mirror')
        counts=[]
        def rpc(msg):
            counts.append(len(msg.get('events',[])))
            return mirror_receive(mirror,msg)
        self.s.append('pr','one',{'status':'open'})
        mirror_sync(self.s,rpc)
        self.s.append('pr','two',{'status':'merged'})
        mirror_sync(self.s,rpc)
        mirror_sync(self.s,rpc)
        self.assertEqual(counts,[0,1,0,1,0])
        self.assertEqual(mirror.get(),self.s.get())
        mirror.snapshot.unlink()
        with mirror.log.open('ab') as f:
            f.write(b'{')
        self.assertEqual(Store(mirror.dir).get(),self.s.get())
        with self.assertRaises(ValueError):
            mirror_receive(mirror,dict(cursor=0,events=[]))

    def test_ssh_host_key_pinning(self):
        with patch.dict(os.environ,OMNI_KNOWN_HOSTS='fixture-hosts',OMNI_SSH_IDENTITY='fixture-identity'), patch('state_server.subprocess.run') as call:
            call.return_value.returncode=0
            call.return_value.stdout=b'{}'
            ssh_request('mirror.example.invalid','omni-mirror-v1',{})
            argv=call.call_args.args[0]
            for option in ('StrictHostKeyChecking=yes','IdentitiesOnly=yes','ClearAllForwardings=yes','UserKnownHostsFile=fixture-hosts'):
                self.assertIn(option,argv)

    def test_digest_dedup_and_bark_privacy(self):
        self.cloud.fail=True
        self.loop.process(self.p)
        sent=[]
        def publish(kind,body):
            sent.append(body)
            return 'sent'
        self.assertEqual(daily(self.s,publish),'sent')
        self.assertEqual(daily(self.s,publish),'already-sent')
        self.assertNotIn('startup failed',sent[0])
        for project in PROJECTS:
            self.assertIn(project,sent[0])
        with patch.dict(os.environ,{},clear=True):
            self.assertEqual(send('digest','fixture'),'unconfigured')
            self.assertEqual(ipa(),'unconfigured')
            with self.assertRaises(ValueError):
                send('failure','deploy failed')
            with self.assertRaises(ValueError):
                send('digest','Bearer '+'x'*24)

    def test_weekly_boundary(self):
        slot=datetime(2026,12,6,2,15,tzinfo=timezone.utc)
        self.assertEqual(next_ipa(slot-timedelta(seconds=1)),slot.isoformat())
        self.assertEqual(next_ipa(slot),(slot+timedelta(days=7)).isoformat())

    def test_real_isolated_worktrees_and_conflicting_histories(self):
        work=self.home/'source'
        work.mkdir()
        git(work,'init','-b','main')
        (work/'file').write_text('initial\n')
        git(work,'add','file')
        git(work,'commit','-m','baseline')
        git(work,'switch','-c','upstream/magpie')
        (work/'file').write_text('candidate\n')
        git(work,'commit','-am','candidate')
        head=git(work,'rev-parse','HEAD').stdout.strip()
        git(work,'switch','main')
        (work/'file').write_text('base\n')
        git(work,'commit','-am','base advanced')
        base=git(work,'rev-parse','HEAD').stdout.strip()
        platform=GitHub('example/omni',self.home/'cache')
        git(platform.root,'clone','--bare',str(work),'example--omni.git')
        p=dict(self.p,head=head,base=base)
        with platform.worktree(p) as one, platform.worktree(p) as two:
            self.assertNotEqual(one,two)
            self.assertEqual(platform.preflight(p,one),'conflict')
            self.assertEqual((two/'file').read_text(),'candidate\n')
            self.assertEqual((work/'file').read_text(),'base\n')
        self.assertFalse(one.exists() or two.exists())

    def test_receiver_build_only_pinned_revisions_and_rollback(self):
        root=self.home/'host'
        releases=root/'magpie/releases'
        (releases/A).mkdir(parents=True)
        conf={'repository':'example/omni','services':{'magpie':dict(build=[['build']],restart=['restart'],smoke=['check'])}}
        operations=[]
        def invoke(argv,cwd,env):
            operations.append(argv[0])
            if argv==['build']:
                (Path(env['OMNI_OUTPUT'])/'magpie').write_text('built')
        def fetch(repo,revision,dest,env):
            operations.append((repo,revision))
            dest.mkdir()
        def call(action,**args):
            return receive(dict(service='magpie',action=action,**args),conf,root,invoke,fetch)
        from contextlib import ExitStack
        with ExitStack() as scope:
            current=root/'magpie/current'
            if os.name=='nt':
                # Windows CI has no symlink privilege. Substitute the pointer only.
                current.write_text(A)
                scope.enter_context(patch('deployment.active_revision',side_effect=lambda ptr,_:ptr.read_text()))
                scope.enter_context(patch('deployment.switch',side_effect=lambda ptr,dest:ptr.write_text(dest.name)))
            else:
                current.symlink_to(releases/A)
            self.assertEqual(call('inspect')['revision'],A)
            call('activate',expected=A,revision=C,upstreamSha=B)
            self.assertEqual((releases/C/'magpie').read_text(),'built')
            call('health',revision=C)
            with self.assertRaises(ValueError):
                call('rollback',expected=D,revision=A)
            call('rollback',expected=C,revision=A)
            call('health',revision=A)
            self.assertEqual(call('inspect')['revision'],A)
        self.assertEqual(operations,[('example/omni',C),('yetone/magpie',B),'build','restart','check','restart','check'])

    def test_candidate_identity_and_stale_merge_refusal(self):
        from unittest.mock import Mock
        platform=GitHub(self.p['repo'],self.home/'git')
        pr=dict(base={'ref':'main','sha':A},head={'ref':'upstream/magpie','sha':B,'repo':{'full_name':self.p['repo']}},
                draft=False,title='[upstream:magpie] update',labels=[{'name':'upstream/magpie'}],number=1)
        self.assertEqual(platform.candidate(self.p['repo'],pr,'magpie')['head'],B)
        self.assertIsNone(platform.candidate(self.p['repo'],dict(pr,labels=[]),'magpie'))
        pr.update(merged=False,mergeable=True)
        pr['base']['sha']=D
        with patch('github_ops.api',return_value=pr) as api, self.assertRaises(RuntimeError):
            platform.merge(self.p)
        self.assertEqual(api.call_count,1)
        pr['base']['sha']=A
        with patch('github_ops.api',side_effect=[pr,dict(merged=True,sha=C)]) as api, patch.object(platform,'ci',return_value=('green','')):
            self.assertEqual(platform.merge(self.p),C)
            self.assertEqual(api.call_args.kwargs['sha'],B)

    def test_bark_https_post_and_release_link(self):
        from io import BytesIO
        from unittest.mock import Mock
        fake=Mock()
        fake.open.return_value=BytesIO(b'{"code":200}')
        with patch.dict(os.environ,OMNI_BARK_URL='https://push.example.invalid',OMNI_BARK_KEY='test-device-placeholder',
                        GITHUB_REPOSITORY='example/omni',GITHUB_RUN_ID='45',GITHUB_REF_TYPE='branch',RELEASE_RESULT='success'), patch('bark_digest.build_opener',return_value=fake):
            self.assertEqual(ipa(),'sent')
            req=fake.open.call_args.args[0]
            self.assertEqual(req.method if hasattr(req,'method') else req.get_method(),'POST')
            self.assertEqual(req.full_url,'https://push.example.invalid/push')
            self.assertTrue(json.loads(req.data)['url'].endswith('/releases/tag/manual-45'))
            with self.assertRaises(ValueError):
                send('digest','test-device-placeholder')

    def test_deploy_budget_inherited_by_child(self):
        self.loop.guard['maxDeployAttempts']=1
        self.cloud.fail=True
        self.loop.process(self.p)
        self.loop.process(dict(self.p,number=2,key='test#2',head=E,base=C))
        self.assertEqual(self.s.get()['prs']['test#2']['status'],'circuit-open')
        self.assertEqual(self.cloud.live,dict.fromkeys(NODES,A))

    def test_cloud_recovers_actions_candidate_issue(self):
        platform=GitHub(self.p['repo'],self.home/'git')
        branch='upstream/dsh'
        pr=dict(number=7,draft=False,head={'ref':branch,'sha':B,'repo':{'full_name':self.p['repo']}},base={'ref':'main','sha':A},
                title='[upstream:dsh] refresh tracking memory',labels=[{'name':branch}])
        writes=[]
        def rpc(repo,route,method='GET',**kwargs):
            if method!='GET':
                writes.append((route,method))
                return pr if route=='pulls' else {}
            if route=='issues?state=open&labels=upstream%2Fdsh':
                return [dict(user={'login':'github-actions[bot]'},title='[upstream:dsh] candidate awaiting PR',number=4,body='ledger')]
            if route.startswith('compare/'):
                return {'ahead_by':1}
            if route=='pulls/7':
                return pr
            return []
        with patch('github_ops.api',side_effect=rpc):
            candidates=list(platform.discover(self.s.get()['upstreams']))
        self.assertEqual([p['project'] for p in candidates],['dsh'])
        self.assertEqual(writes,[('pulls','POST'),('issues/7/labels','POST'),('issues/4','PATCH')])

    def test_tier_matrix_and_siblings(self):
        from router import classify_task
        from contracts import TIERS
        cases = [('orchestration',['automation/a.py','deploy/bin'],False,[],'review'),
                 ('orchestration',['Panel.swift'],True,['magpie','dsh'],'repair'),
                 ('orchestration',[],False,[],'architecture'),('orchestration',[],False,[],'disagreement'),
                 ('hard_coding',['hosts/new/lib/sync/run.c'],False,[],'review'),
                 ('hard_coding',['Sources/Connection/a'],False,[],'review'),
                 ('hard_coding',['Packages/DSHCore/a'],False,[],'review'),
                 ('hard_deep',[],False,[],'deploy_failure_self_heal'),
                 ('medium_review',['Panel.swift','en.lproj/Localizable.strings'],False,[],'review'),
                 ('medium_daily',['upstream/memory/t3code.json','docs/MEMORY.md'],False,[],'review')]
        for tier,files,conflict,services,action in cases:
            with self.subTest(files=files, action=action):
                self.assertEqual(classify_task({},files,12,conflict,services,action),tier)
        self.assertEqual({k:(v['model'],v['reasoningEffort']) for k,v in TIERS.items()}, {
            'orchestration':('gemini-4-neon','high'), 'hard_deep':('gpt-6.2-astra','xhigh'),
            'hard_coding':('gpt-6.2-sol','xhigh'), 'medium_review':('gpt-6.1-sol','high'),
            'medium_daily':('glm-5.4','medium'), 'fast_triage':('deepseek-v4.1-flash','default'),
            'hard':('gpt-6.2-sol','xhigh'), 'medium':('gpt-6.1-sol','high'),
            'fast':('deepseek-v4.1-flash','default')})

    def test_disagreement_and_evidence_before_merge(self):
        invoke = self.model.invoke
        def disagreement(role,action,evidence):
            result = invoke(role,action,evidence)
            if role=='dshReviewer':
                result['approved'] = False
            return result
        with patch.object(self.model,'invoke',side_effect=disagreement):
            self.loop.process(self.p)
        pr = self.loop.state(self.p)
        self.assertEqual(pr['worktreeStatus'],'released')
        self.assertEqual(pr['difficultyTier'],'orchestration')
        self.assertEqual(pr['evidenceSummary']['reviewedHeadSha'],B)
        body = self.platform.comments[0][1]
        for text in (B, 'gemini-4-neon','deepseek-v4.1-flash','counterexamples','notRun','harmCheck'):
            self.assertIn(text,body)
        snap = self.s.get()
        self.assertEqual(snap['routing']['orchestration']['calls'],1)
        self.assertEqual(snap['routing']['orchestration']['completed'],1)
        self.assertEqual(snap['decisions'][-1]['status'],'approved')
        self.assertEqual(snap['decisions'][-1]['taskType'],'final')
        self.assertEqual(pr['orchestrationSteps'][-1],snap['decisions'][-1])
        mirror=Store(self.home/'replay')
        mirror.replicate(0,self.s.batch(0))
        self.assertEqual(mirror.get(),snap)

    def test_six_gateway_direct_and_acp_wire_requests(self):
        from io import BytesIO
        from unittest.mock import Mock
        from contracts import TIERS
        from review import ModelExecutor, invoke_routed
        for tier,route in TIERS.items():
            for gateway in ((False,) if tier=='orchestration' else (True,False)):
                with self.subTest(tier=tier,gateway=gateway):
                    opener=Mock()
                    def respond(req,timeout):
                        payload=json.loads(req.data)
                        self.assertEqual(payload['model'],'group/'+route['magpieRouteGroup'] if gateway else route['model'])
                        responses=not gateway and route['provider']=='codex'
                        context=json.loads(payload['input'] if responses else payload['messages'][1]['content'])
                        expected=context['contract']['responsibilities']
                        if route['reasoningEffort']!='default':
                            self.assertEqual(payload['reasoning']['effort'] if responses else payload['reasoning_effort'],route['reasoningEffort'])
                        text=json.dumps(dict(approved=True,summary='checked',findings=dict.fromkeys(expected,'ok')))
                        data={'output':[dict(type='message',content=[dict(type='output_text',text=text)])]} if responses else {'choices':[{'message':{'content':text}}]}
                        return BytesIO(json.dumps(data).encode())
                    opener.open.side_effect=respond
                    name = 'T3CODE_GEMINI_ACP' if tier=='orchestration' else 'MAGPIE' if gateway else route['provider'].upper()
                    with patch.dict(os.environ,{'OMNI_'+name+'_URL': 'http://127.0.0.1:4321/acp' if tier=='orchestration' else 'https://model.example.invalid/v1'},clear=True), patch('review.build_opener',return_value=opener):
                        invoke_routed(self.s,ModelExecutor(),self.p,'codexReviewer',tier,'review',{})
                    event=self.s.get()['decisions'][-1]
                    self.assertEqual(event['host'],'magpie' if gateway else route['host'])
                    self.assertEqual(event['magpieRouteGroup'],route['magpieRouteGroup'])
                    self.assertGreaterEqual(event['durationMs'],0)

    def test_harm_rules_scope_and_dispatch_order(self):
        from harm_guard import inspect_diff
        def scan(path,line,scope=None):
            diff=f'diff --git a/{path} b/{path}\n+++ b/{path}\n@@ -0,0 +1 @@\n+{line}\n'
            return inspect_diff(diff,[path],allowed=scope,head=B)
        cases=[('.github/workflows/ci.yml','  contents: write','workflow-authority'),
               ('code','fetch("https://'+'unknown.'+'org")','unrecognized-host'),
               ('code','key = "'+'ghp_'+'Q'*30+'"','credential-pattern'),
               ('package.json','"new-lib": "1"','dependency-or-install'),
               ('code','A'*500,'encoded-block')]
        for path,line,rule in cases:
            checked=scan(path,line)
            self.assertEqual(checked['findings'][0]['rule'],rule)
            self.assertNotIn(line,json.dumps(checked))
        allowed=['upstream/memory/magpie.json']
        self.assertEqual(scan(allowed[0],'"modules": []',allowed)['status'],'pass')
        blocked=scan('upstream/memory/dsh.json','new line',allowed)
        self.assertEqual(blocked['findings'][0]['rule'],'outside-scope')
        for check in (blocked,inspect_diff(None,allowed,head=B)):
            with patch.object(self.platform,'evidence',return_value={'harmCheck':check}), patch.object(self.platform,'gates',side_effect=AssertionError), patch.object(self.platform,'preflight',side_effect=AssertionError):
                self.loop.process(self.p)
                self.assertEqual(self.loop.state(self.p)['status'],'harm-blocked')
                self.assertFalse(self.platform.sent or self.model.actions or self.platform.merges)
                self.loop.mark(self.p,status='preflight')

    def test_file_suite_lock_serializes_review(self):
        from store import lock
        mutex=self.s.dir/'suite.lock'
        started,entered=threading.Event(),threading.Event()
        gates=self.platform.gates
        def local(*args):
            entered.set()
            return gates(*args)
        def run():
            started.set()
            self.loop.process(self.p)
        from concurrent.futures import ThreadPoolExecutor
        with patch.object(self.platform,'gates',side_effect=local),ThreadPoolExecutor(1) as pool:
            with lock(mutex):
                job=pool.submit(run)
                self.assertTrue(started.wait(2))
                self.assertFalse(entered.wait(.2))
            job.result(timeout=15)
            self.assertTrue(entered.is_set())

    def test_draft_change_and_comment_failure_stop_merge(self):
        platform=GitHub(self.p['repo'],self.home/'git')
        current=dict(merged=False,draft=True,head={'sha':B},base={'sha':A},mergeable=True)
        with patch('github_ops.api',return_value=current) as api,self.assertRaises(RuntimeError):
            platform.merge(self.p)
        self.assertEqual(api.call_count,1)
        with patch.object(self.platform,'comment',side_effect=RuntimeError),self.assertRaises(RuntimeError):
            self.loop.process(self.p)
        self.assertFalse(self.platform.merges)
        self.assertIsNone(self.loop.state(self.p)['evidenceSummary'])

    def test_rate_limits_honor_headers_and_refuse_permissions(self):
        from github_ops import api
        from types import SimpleNamespace
        def response(code,headers='',body='{}'):
            return SimpleNamespace(returncode=int(code>=400),stdout=f'HTTP/2.0 {code} test\n{headers}\n{body}')
        limited=[response(429,'Retry-After: 3\n'),response(403,'X-RateLimit-Remaining: 0\nX-RateLimit-Reset: 105\n')]
        with patch('github_ops.command',side_effect=limited+[response(200)]), patch('github_ops.time.sleep') as sleep,patch('github_ops.time.time',return_value=100):
            self.assertEqual(api('example/unit','pulls'),{})
            self.assertEqual([c.args[0] for c in sleep.call_args_list],[3,6])
        for r in (response(403),response(429,'Retry-After: 4000\n')):
            with patch('github_ops.command',return_value=r) as request,patch('github_ops.time.sleep') as sleep,self.assertRaises(RuntimeError):
                api('example/unit','pulls')
            self.assertEqual(request.call_count,1)
            sleep.assert_not_called()

    def test_three_utc_days_nightly_projection_and_fast_digest(self):
        from store import promote_standards
        book=self.s.dir/'LESSONS.md'
        book.write_text('# Human\n')
        day=datetime(2026,1,1,23,tzinfo=timezone.utc)
        for stamp in (day,day.astimezone(timezone(timedelta(hours=8))),day+timedelta(days=1)):
            self.s.lesson('startup','health probe refused',book,stamp)
        self.assertFalse(self.s.get()['promotionCandidates'])
        self.s.lesson('startup','health probe refused',book,day+timedelta(days=2))
        daily(self.s,lambda *args:'sent',now=day,executor=self.model)
        state=self.s.get()
        c=state['promotionCandidates']['startup']
        self.assertEqual(c['firstQualifiedOn'],'2026-01-03')
        self.assertIn('promotionCandidate',read(book))
        rules=self.s.dir/'docs/code-standards.md'
        promote_standards(rules,state['promotionCandidates'])
        self.assertEqual(read(rules).count('<!-- omni-rule startup -->'),1)
        self.assertEqual(state['decisions'][-1]['tier'],'fast')
        self.assertIsNone(state['decisions'][-1]['pr'])
        self.assertEqual(state['digests']['2026-01-01']['retrospectiveDraft'],'ok')

    def test_real_object_diff_gates_and_read_failure(self):
        work = self.home/'candidate'
        work.mkdir()
        git(work,'init','-b','main')
        for project in PROJECTS:
            dump(work/'upstream/memory'/(project+'.json'),initial(project,A))
        git(work,'add','upstream')
        git(work,'commit','-m','baseline','-m','Create four fixture ledgers.')
        base = git(work,'rev-parse','HEAD').stdout.strip()
        name = work/'upstream/memory/magpie.json'
        memory = json.loads(read(name))
        memory.update(release='fixture')
        dump(name,memory)
        git(work,'commit','-am','Record fixture release','-m','Exercise ledger-only review.')
        head = git(work,'rev-parse','HEAD').stdout.strip()
        git(work,'checkout','--detach',head)
        p = dict(self.p,base=base,head=head)
        platform = GitHub(p['repo'],self.home/'git')
        evidence = platform.evidence(p,work)
        self.assertEqual(evidence['harmCheck']['status'],'pass')
        self.assertEqual(evidence['changedFiles'],['upstream/memory/magpie.json'])
        proof = platform.gates(p,work)
        self.assertTrue(any('sibling' in c for c in proof['counterexamples']))
        self.assertTrue(any('ancestry' in c for c in platform.gates(dict(p,fork=True),work)['counterexamples']))
        name.write_text('{')
        git(work,'commit','-am','Break ledger','-m','Exercise the parser failure path.')
        p['head']=git(work,'rev-parse','HEAD').stdout.strip()
        with self.assertRaises(ValueError):
            platform.evidence(p,work)

    def test_snapshot_collections_and_decision_sse_resume(self):
        self.loop.process(self.p)
        snap = self.s.get()
        srv = server(self.s,'fixture-read-access',0)
        thread=threading.Thread(target=srv.serve_forever,daemon=True)
        thread.start()
        self.addCleanup(thread.join,3)
        self.addCleanup(srv.server_close)
        self.addCleanup(srv.shutdown)
        def request(name,**headers):
            conn=HTTPConnection(*srv.server_address,timeout=4)
            self.addCleanup(conn.close)
            conn.request('GET','/api/v1/loop/'+name,headers=dict(Authorization='Bearer fixture-read-access',**headers))
            return conn.getresponse()
        for field in ('routing','decisions','promotionCandidates'):
            self.assertEqual(json.load(request(field)),snap[field])
        row=snap['decisions'][-1]
        response=request('events',**{'Last-Event-ID':str(row['id']-1)})
        self.assertEqual(response.readline().strip(),f"id: {row['id']}".encode())
        self.assertEqual(response.readline().strip(),b'event: decision')
        data=json.loads(response.readline().decode().removeprefix('data: '))
        self.assertEqual(data['data']['callId'],row['callId'])
