"""Six-role risk floors, native Gemini boundary and v2 wire regressions, all offline."""
from copy import deepcopy
from io import BytesIO
import json
import os
from pathlib import Path
import runpy
import sys
import tempfile
import unittest
from unittest.mock import Mock, patch
from urllib.error import HTTPError

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0,str(ROOT/'automation/omni-loop'))
from contracts import (TIERS, TIER_ORDER, TIER_ALIASES, FALLBACKS, canonical_tier,
                       validate_routing, member_identity, v2_payload, wire_tier)
from magpie_router import MagpieAutoRouter, RouteWaiting, empty_groups
from review import ModelExecutor, invoke_routed
from router import classify_task, main_reviewer
from store import Store
from workflow_planner import TaskPlan, WorkflowOrchestrator, enqueue
import test_omni_workflow as workflow_fixture
node = workflow_fixture.node


class YetoneTierTests(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory(); self.addCleanup(tmp.cleanup)
        self.home = Path(tmp.name)
        self.s = Store(self.home/'state')
        self.clock = 100
        groups = empty_groups()
        def fetch(path):
            if path == '/api/groups':
                return dict(groups=[dict(id=gid,members=list(g['members']),
                    memberInfo=[dict(id=m,ready=True) for m in g['members']]) for gid,g in groups.items()])
            return {}
        self.router = MagpieAutoRouter(self.s,fetch,cooldown=5,clock=lambda:self.clock)

    def test_six_deterministic_floors_and_chinese_intent(self):
        cases = [('orchestration',[],0,False,'architecture'),
            ('orchestration',['automation/a.py','deploy/a.py'],0,False,'review'),
            ('hard_deep',['src/a.py'],0,True,'review'),
            ('hard_deep',[],0,False,'concurrent race root cause'),
            ('hard_deep',[],0,False,'deploy_failure_self_heal'),
            ('hard_deep',['src/security/auth.py'],0,False,'documentation'),
            ('hard_coding',['Packages/DSHCore/Task.swift'],0,False,'implement'),
            ('hard_coding',['src/a.py'],128000,False,'implement'),
            ('medium_review',['src/a.py'],127999,False,'review'),
            ('medium_daily',['docs/guide.md'],0,False,'implement'),
            ('medium_daily',['automation/tests/test_rule.py'],0,False,'implement'),
            ('medium_daily',['ui/zh.strings'],0,False,'implement'),
            ('medium_daily',[],0,False,'\u4e2d\u6587 UI \u6587\u6848'),
            ('fast_triage',['upstream/memory/dsh.json'],0,False,'memory'),
            ('fast_triage',[],0,False,'digest')]
        for expected,files,size,conflict,action in cases:
            with self.subTest(expected=expected,action=action):
                self.assertEqual(classify_task({},files,size,conflict,[],action),expected)
        self.assertEqual(classify_task({},['src/f'+str(i) for i in range(20)],0,False,[],'execute'),'hard_coding')
        self.assertEqual(classify_task({'disagreement':True},[],0,False,[],'digest'),'orchestration')

    def test_bookkeeping_words_cannot_downgrade_a_core_change(self):
        for title in ('Repair memory cache','Update summary output','Archive storage implementation'):
            tier=classify_task(dict(title=title),['automation/omni-loop/store.py'],100,False,[],'review')
            self.assertEqual(tier,'hard_coding')
        self.assertEqual(classify_task(dict(title='Memory corruption'),['src/pool.c'],100,False,[],'review'),'hard_deep')
        self.assertEqual(classify_task({},['automation/omni-loop/store.py'],100,False,[],'triage'),'fast_triage')
        self.assertEqual(classify_task({},[],0,False,[],'subsystem-design'),'orchestration')

    def test_dag_routes_every_role_and_preserves_dependencies(self):
        rows = [node('arch','fast',files=['docs/design.md']),
                node('race','fast',['arch'],['src/state.py']),
                node('core','fast',['arch'],['Packages/DSHCore/Task.swift']),
                node('review','medium',['core'],['src/panel.py']),
                node('docs','fast',['core'],['docs/guide.md']),
                node('digest','fast',['review','docs'],['upstream/memory/dsh.json'])]
        rows[0]['description']='Architecture and DAG design'
        rows[1]['description']='Fix concurrency race'
        rows[-1]['description']='Daily digest and memory archive'
        tasks=TaskPlan.validate(rows,'general_task',['*'])
        self.assertEqual([t['difficultyRole'] for t in tasks],
            ['orchestration','hard_deep','hard_coding','medium_review','medium_daily','fast_triage'])
        self.assertEqual(tasks[-1]['dependsOn'],['review','docs'])
        for task in tasks:
            route=TIERS[task['difficultyRole']]
            self.assertEqual((task['assignedHost'],task['assignedModel'],task['magpieRouteGroup']),
                             (route['host'],route['model'],route['magpieRouteGroup']))
            self.assertIn(task['difficultyTier'],('orchestration','hard','medium','fast'))

    def test_dag_never_lowers_declared_risk_and_incidents_escalate(self):
        for tier in ('hard_deep','hard_coding','orchestration'):
            task=TaskPlan.validate([node('docs',tier)],'general_task',['*'])[0]
            self.assertEqual(task['difficultyRole'],tier)
        task=TaskPlan.validate([node('docs','fast')],'incident_repair',['*'])[0]
        self.assertEqual(task['difficultyRole'],'hard_deep')
        self.assertEqual(main_reviewer('fast'),'medium_review')
        self.assertEqual(main_reviewer('orchestration'),'hard_deep')

    def test_retry_preserves_hard_deep(self):
        ws=workflow_fixture.WorkflowTests.workspace(self)
        seen=[]
        class Model:
            def invoke(inner,role,action,e):
                if action=='workflow_plan':
                    return dict(approved=True,summary='plan',subTasks=[node('deep','hard_deep')])
                if action=='workflow_execute':
                    seen.append(e['tier'])
                    if len(seen)==1: raise RuntimeError('retry request')
                return dict(approved=True,summary='verified')
        row=enqueue(self.s,dict(title='Deep repair',goal='Inspect behavior',kind='general_task'))
        WorkflowOrchestrator(self.s,Model(),{'default':ws},dict(maxRepairs=1)).tick()
        result=self.s.get()['workflows'][row['id']]
        self.assertEqual(result['status'],'completed',result)
        self.assertEqual(seen,['hard_deep','hard_deep'])
        self.assertEqual(result['subTasks'][0]['assignedModel'],'gpt-6.2-astra')

    def test_legacy_alias_calls_and_routing_configs(self):
        for alias,tier in TIER_ALIASES.items():
            self.assertEqual(canonical_tier(alias),tier)
            self.assertEqual(self.router.select(alias),self.router.select(tier))
        routes={t:TIERS[t] for t in TIER_ORDER}
        validate_routing(routes)
        validate_routing({t:TIERS[t] for t in ('orchestration','hard','medium','fast')})
        for alias in ('hard','medium','fast','loop-hard-backend','loop-medium-review','loop-fast-triage'):
            row=node('alias',alias,files=['src/file.py'])
            task=TaskPlan.validate([row],'general_task',['*'])[0]
            self.assertEqual(task['difficultyRole'],max((canonical_tier(alias),'medium_review'),key=TIER_ORDER.index))

    def test_gemini_relay_configs_are_rejected(self):
        routes={t:dict(TIERS[t]) for t in TIER_ORDER}
        for field,value in [('provider','newapi'),('host','magpie'),('magpieRouteGroup','loop-orchestration'),
                            ('model','gemini-other'),('reasoningEffort','low')]:
            invalid=deepcopy(routes); invalid['orchestration'][field]=value
            with self.subTest(field=field),self.assertRaisesRegex(ValueError,'Gemini.*ACP'):
                validate_routing(invalid)
        invalid=deepcopy(routes); invalid['medium_daily']['model']='gemini-4-neon'
        with self.assertRaisesRegex(ValueError,'Gemini.*ACP'): validate_routing(invalid)

    def test_gemini_ignores_global_magpie_and_rejects_transport_overrides(self):
        with patch.dict(os.environ,{'OMNI_MAGPIE_URL':'https://relay.example.invalid/v1'},clear=True):
            self.assertFalse(ModelExecutor.via_gateway('orchestration'))
        for mode in ('magpie','direct','newapi'):
            with patch.dict(os.environ,{'OMNI_ORCHESTRATION_TRANSPORT':mode},clear=True),self.assertRaisesRegex(ValueError,'ACP'):
                ModelExecutor.via_gateway('orchestration')
        with self.assertRaisesRegex(ValueError,'ACP'): self.router.select('orchestration')

    def test_gemini_external_adapter_and_relay_member_fail_before_network(self):
        executor=ModelExecutor(self.router)
        e=dict(tier='orchestration',responsibilities=[])
        with patch('review.build_opener') as send:
            with self.assertRaisesRegex(ValueError,'relay'): executor.request('review',e,'relay/gemini-4-neon')
            with patch.dict(os.environ,{'OMNI_T3CODE_GEMINI_ACP_URL':'https://relay.example.invalid/v1'},clear=True):
                with self.assertRaisesRegex(ValueError,'local'): executor.request('review',e,None)
            send.assert_not_called()

    def test_gemini_workflow_uses_acp_without_magpie_router(self):
        e=ModelExecutor()
        reply=dict(approved=True,summary='planned',findings={})
        with patch.object(e,'request',return_value=reply) as request,patch.dict(os.environ,{},clear=True):
            result=WorkflowOrchestrator(self.s,e,{},dict(maxRepairs=1)).call('orchestration','workflow_plan')
        self.assertTrue(result['approved']); self.assertIsNone(request.call_args.args[2])

    def test_five_group_priority_projection_and_gemini_exclusion(self):
        policy=json.loads((ROOT/'deploy/cloud/magpie/loop-routing-groups.example.json').read_bytes())
        project=runpy.run_path(str(ROOT/'deploy/cloud/magpie/magpie-config-sync.py'))['project']
        self.assertEqual(project(policy),policy)
        groups=empty_groups(policy); self.assertEqual(len(groups),5)
        for tier,models in FALLBACKS.items():
            members=list(groups[TIERS[tier]['magpieRouteGroup']]['members'])
            self.assertEqual([member_identity(m)[0] for m in members],[m[0] for m in models])
        for section,key in [('routingGroups','members'),('fallbackPolicies','order')]:
            invalid=deepcopy(policy); invalid[section][0][key].reverse()
            with self.assertRaises(ValueError): empty_groups(invalid)
        invalid=deepcopy(policy)
        invalid['routingGroups'].append(dict(id='loop-orchestration',members=['relay/gemini-4-neon']))
        invalid['fallbackPolicies'].append(dict(id='loop-orchestration',order=['relay/gemini-4-neon']))
        with self.assertRaisesRegex(ValueError,'Gemini'): empty_groups(invalid)

    def test_effort_suffixes_are_optional_but_must_match_the_member(self):
        policy=json.loads((ROOT/'deploy/cloud/magpie/loop-routing-groups.example.json').read_bytes())
        plain=deepcopy(policy)
        for section,key in [('routingGroups','members'),('fallbackPolicies','order')]:
            for row in plain[section]: row[key]=[m.split(':')[0] for m in row[key]]
        self.assertEqual(len(empty_groups(plain)),5)
        for suffix in (':low',':bogus',':xhigh:high'):
            invalid=deepcopy(plain)
            invalid['routingGroups'][0]['members'][0]+=suffix
            invalid['fallbackPolicies'][0]['order'][0]+=suffix
            with self.subTest(suffix=suffix),self.assertRaises(ValueError): empty_groups(invalid)

    def test_every_group_three_member_failover_and_recovery(self):
        for tier in FALLBACKS:
            with self.subTest(tier=tier):
                members=list(self.router.groups[TIERS[tier]['magpieRouteGroup']]['members']); seen=[]
                def request(member):
                    seen.append(member)
                    if member != members[-1]: raise HTTPError('',429,'limited',{},None)
                    return member
                self.assertEqual(self.router.invoke(tier,request),members[-1]); self.assertEqual(seen,members)
                self.clock+=6
                self.assertEqual(self.router.select(tier),members[0])

    def test_strong_groups_exhaust_then_wait_and_weak_groups_borrow_upwards(self):
        for tier in ('hard_deep','hard_coding','medium_review'):
            members=list(self.router.groups[TIERS[tier]['magpieRouteGroup']]['members'])
            for member in members:
                self.assertEqual(self.router.select(tier),member); self.router.observe(tier,member,402,1)
            with self.assertRaises(RouteWaiting): self.router.select(tier)
            for weak in ('medium_daily','fast_triage'):
                with self.assertRaisesRegex(RouteWaiting,'downgrade'):
                    self.router.served_tier(tier,self.router.select(weak))
            self.clock+=6
        for tier in ('fast_triage','medium_daily'):
            for member in list(self.router.groups[TIERS[tier]['magpieRouteGroup']]['members']):
                self.router.observe(tier,member,402,1)
            member=self.router.select(tier)
            self.assertEqual(member,self.router.select('medium_review'))
            self.assertEqual(self.router.served_tier(tier,member),'medium_review')

    def test_member_reasoning_and_actual_model_are_reported(self):
        executor=ModelExecutor(self.router)
        for tier,models in FALLBACKS.items():
            for member,(model,effort) in zip(self.router.groups[TIERS[tier]['magpieRouteGroup']]['members'],models):
                def send(req,timeout):
                    body=json.loads(req.data); contract=json.loads(body['messages'][1]['content'])['contract']
                    self.assertEqual((body['model'],contract['model'],contract['reasoningEffort']),(member,model,effort))
                    if effort!='default': self.assertEqual(body['reasoning_effort'],effort)
                    text=json.dumps(dict(approved=True,summary='verified',findings={}))
                    return BytesIO(json.dumps(dict(choices=[dict(message=dict(content=text))])).encode())
                with patch.dict(os.environ,{'OMNI_MAGPIE_URL':'https://gateway.example.invalid/v1'},clear=True),patch('review.build_opener') as opener:
                    opener.return_value.open.side_effect=send
                    result=executor.request('review',dict(tier=tier,responsibilities=[]),member)
                self.assertEqual((result['servedModel'],result['servedReasoningEffort']),(model,effort))

    def test_v2_snapshot_events_nested_enums_and_legacy_counters(self):
        for tier in TIER_ORDER:
            result=Mock(); result.invoke.return_value=dict(approved=True,summary='verified',servedTier=tier)
            with patch.dict(os.environ,{},clear=True):
                invoke_routed(self.s,result,dict(key='test#1'),'codexReviewer',tier,'review',{})
        public=self.s.get(); self.assertEqual(public['schemaVersion'],2)
        self.assertTrue({'orchestration','hard','medium','fast'} <= public['routing'].keys())
        self.assertEqual(public['routing']['hard']['calls'],2)
        self.assertEqual(public['routing']['medium']['calls'],2)
        for row in public['decisions']:
            self.assertEqual(row['tier'],wire_tier(row['difficultyRole']))
        for group in public['magpieAutoRouting']['groups'].values():
            self.assertEqual(group['tier'],wire_tier(group['difficultyRole']))
        self.assertEqual(Store(self.s.dir).get(),public)
        rows=self.s.batch(0)
        for row in rows:
            if row['type']=='decision':
                self.assertEqual(row['data']['tier'],wire_tier(row['data']['difficultyRole']))
        nested=v2_payload(dict(difficultyTier='hard_deep',evidenceSummary=dict(routes=[dict(tier='medium_daily')]),
                              subTasks=[dict(difficultyTier='fast_triage')]))
        self.assertEqual(nested['difficultyTier'],'hard')
        self.assertEqual(nested['evidenceSummary']['routes'][0]['tier'],'medium')
        self.assertEqual(nested['subTasks'][0]['difficultyTier'],'fast')

    def test_old_four_tier_snapshot_migrates_without_losing_history(self):
        public=self.s.get()
        public['routing']={t:public['routing'][t] for t in ('orchestration','hard','medium','fast')}
        public['routing']['hard']['calls']=7
        public['routing']['hard']['model']='previous-model'
        public['magpieAutoRouting']['groups']={}
        self.s.snapshot.write_text(json.dumps(public),encoding='utf-8')
        restored=Store(self.s.dir).get()
        self.assertEqual(restored['schemaVersion'],2)
        self.assertEqual(restored['routing']['hard']['calls'],7)
        self.assertTrue(set(TIER_ORDER) <= restored['routing'].keys())
        self.assertEqual(len(restored['magpieAutoRouting']['groups']),5)
        self.assertEqual(restored['routing']['hard']['model'],'gpt-6.2-sol')

    def test_recovery_preserves_operator_provider_names_and_health(self):
        gid=TIERS['hard_deep']['magpieRouteGroup']
        group=deepcopy(empty_groups()[gid])
        group['members']={'operator-'+str(i)+'/'+member.partition('/')[2]:dict(health,status='healthy')
                          for i,(member,health) in enumerate(group['members'].items())}
        group.update(activeMember=next(iter(group['members'])),status='ready')
        self.s.append('route_health',gid,dict(group=group,oldMember=None,newMember=group['activeMember'],reason='probe'))
        restored=Store(self.s.dir).get()['magpieAutoRouting']['groups'][gid]
        self.assertEqual(restored,group)

    def test_executor_cannot_claim_a_weaker_served_tier(self):
        model=Mock(); model.invoke.return_value=dict(approved=True,servedTier='fast_triage')
        with patch.dict(os.environ,{},clear=True),self.assertRaisesRegex(ValueError,'downgrade'):
            invoke_routed(self.s,model,{},'codexReviewer','hard_deep','review',{})


if __name__=='__main__': unittest.main()
