"""Durable upstream review, merge and rolling release coordinator."""
import argparse
from contextlib import redirect_stdout
from contextlib import contextmanager
from concurrent.futures import ThreadPoolExecutor
import hashlib
import json
import os
from pathlib import Path
import sys
import threading
import time

from contracts import validate_routing, PROJECTS, ROLES, TIERS, atomic, initial, public_text, read, sha, validate_memory
from deployment import Deployment
from github_ops import GitHub
from review import DEFAULT_TOKEN_BUDGET, BudgetPaused, ModelExecutor, invoke_routed
from router import classify_task, main_reviewer
from state_server import mirror_sync
from magpie_router import MagpieAutoRouter, RouteWaiting
from workflow_planner import WorkflowOrchestrator, Workspace
from store import NODES, ROOT, Store, lock, utc


class Loop:
    def __init__(self,store,platform,executor,deployment,config):
        self.s, self.git, self.model, self.cloud = store, platform, executor, deployment
        self.guard = config['loop_guard']
        self.token_budget = self.guard.get('tokenBudget',DEFAULT_TOKEN_BUDGET)
        if type(self.token_budget) is not int or self.token_budget < 1:
            raise ValueError('invalid token budget')
        legacy = {'codexReviewer':dict(ROLES['codexReviewer'], provider='codex', model='gpt-6.1-sol', reasoningEffort='xhigh'),
                  'dshReviewer':dict(ROLES['dshReviewer'], provider='dsh', model='default')}
        roles = {k:config[k] for k in ROLES}
        if 'routing' in config:
            validate_routing(config['routing'])
            if roles != ROLES:
                raise ValueError('unexpected tier or review contract')
        elif roles != legacy:
            raise ValueError('incomplete routing config')
        if tuple(config['nodes']) != NODES:
            raise ValueError('unexpected node contract')
        if not all(type(self.guard[k]) is int and self.guard[k]>0 for k in ('maxRepairs','maxDeployAttempts','cooldownSeconds')):
            raise ValueError('invalid retry budget')

        self.auto_router = None
        if isinstance(executor, ModelExecutor):
            self.auto_router = executor.router or MagpieAutoRouter.configured(store,self.guard['cooldownSeconds'])
            executor.router = self.auto_router
        repositories = {k:Workspace(v['path'],store.dir/'workflow-trees',v['scope'],v.get('verifier'),v.get('handoffCommand','workflow-verify'))
                        for k,v in config.get('workflowRepositories',{}).items()}
        self.workflows = WorkflowOrchestrator(store,executor,repositories,self.guard)

    def state(self,p):
        return self.s.get()['prs'].get(p['key'],{})

    def mark(self,p,**fields):
        self.s.append('pr',p['key'],fields)

    def budget(self,p,name,limit):
        value = self.state(p).get(name,0)
        if value>=limit:
            self.mark(p,status='circuit-open',reason=name)
            return False
        self.mark(p,**{name:value+1})
        return True

    def review(self,p,role,action,evidence,tier):
        fields = dict(role=role,action=action,head=p['head'],tier=tier,**TIERS[tier])
        self.s.append('review',p['key'],dict(fields,step='started'))
        try:
            result = invoke_routed(self.s,self.model,p,role,tier,action,evidence,self.token_budget)
        except Exception as exc:
            self.s.append('review',p['key'],dict(fields,step='error',reason=type(exc).__name__))
            raise
        self.s.append('review',p['key'],dict(fields,step='finished',**{k:result[k] for k in ('approved','summary','findings')}))
        return result

    def review_changes(self,p,role,evidence,tier):
        patch = evidence['diff']
        chunks = [patch[i:i+64000] for i in range(0,len(patch),64000)] or ['']
        reports = []
        for i,chunk in enumerate(chunks):
            report = self.review(p,role,'review',dict(evidence,diff=chunk,part=i+1,parts=len(chunks),
                                                       taskType='triage' if tier=='fast' else 'review'),tier)
            reports.append({k:v for k,v in report.items() if k!='patch'})
        return dict(approved=all(r['approved'] for r in reports),reports=reports)

    def repair(self,p,path,evidence,reason,followup=False):
        if not self.budget(p,'repairs',self.guard['maxRepairs']):
            return
        self.mark(p,status='healing',reason=reason)
        result = self.review(p,'codexReviewer','repair',dict(evidence,reason=reason),'hard_deep')
        if not result['approved'] or not result['patch']:
            self.mark(p,status='heal-deploy' if followup else 'retry',retryAfter=time.time()+self.guard['cooldownSeconds'])
            return
        if followup:
            with lock(self.s.dir/'lessons.lock'):
                lessons = read(self.s.dir/'LESSONS.md')
                promotions = self.s.get()['promotionCandidates']
            child = self.git.followup(dict(p,promotions=promotions),path,result['patch'],lessons)
            parent = self.state(p)
            self.mark(child,**child,status='await-ci',parent=p['key'],memory=parent['memory'],
                      deployAttempts=parent['deployAttempts'],repairs=parent['repairs'])
            self.mark(p,status='superseded',replacement=child['key'])
        else:
            revision = self.git.publish(dict(p,repairScope=True),path,result['patch'])
            self.mark(p,status='await-ci',head=revision,repairHead=revision)

    def memory(self,p,path):
        if p['fork']:
            return initial('t3code',p['head'])
        m = json.loads(read(path/'upstream/memory'/(p['project']+'.json')))
        return validate_memory(p['project'],m)

    @contextmanager
    def checkout(self,p):
        self.mark(p,worktreeStatus='opening')
        try:
            with self.git.worktree(p) as path:
                self.mark(p,worktreeStatus='detached')
                yield path
        except Exception:
            self.mark(p,worktreeStatus='error')
            raise
        else:
            self.mark(p,worktreeStatus='released')

    def process(self,p):
        last = self.state(p)
        if last.get('status') in ('complete','circuit-open','superseded','budget-paused') or last.get('retryAfter',0)>time.time():
            return
        if last.get('status') == 'harm-blocked' and (last['head'],last['base']) == (p['head'],p['base']):
            return
        if last.get('status')=='merging' and last['head']==p['head'] and last['base']==p['base'] and last.get('evidenceSummary'):
            self.finish_merge(p)
            return
        if last.get('mergeSha'):
            self.deploy(p)
            return
        p = dict(p, repairScope=bool(last.get('parent') or last.get('repairHead') == p['head']))
        self.mark(p,**p,status='preflight',harmCheck={'status':'unknown'},evidenceSummary=None,difficultyTier=None)
        with self.checkout(p) as path:
            try:
                evidence = self.git.evidence(p,path)
            except Exception as exc:
                self.mark(p,harmCheck=dict(status='unknown',reviewedHeadSha=p['head'],reason=type(exc).__name__))
                raise
            check = evidence['harmCheck']
            self.mark(p,harmCheck=check)
            if check['status'] != 'pass' or check['reviewedHeadSha'] != p['head']:
                self.mark(p,status='harm-blocked',reason='diff safety precheck')
                return
            m = self.memory(p,path)
            conflict = self.git.preflight(p,path)
            files, size = evidence['changedFiles'], len(evidence['diff'].encode())
            tier = classify_task(p,files,size,conflict,m['services'],'review')
            self.mark(p,memory=m,conflictPreflight=conflict,difficultyTier=tier)
            if conflict=='needs-base':
                revision = self.git.publish(p,path,'',merge_base=True)
                self.mark(p,status='await-ci',head=revision)
                return
            ci, detail = self.git.ci(p)
            self.mark(p,ci=ci)
            if conflict=='clean' and ci in ('pending','missing'):
                if ci=='missing' and last.get('dispatched')!=p['head']:
                    self.git.dispatch(p)
                    self.mark(p,dispatched=p['head'])
                self.mark(p,status='await-ci')
                return
            evidence.update(memory=m,ci=ci,ciDetail=detail,preflight=conflict)
            if conflict!='clean' or ci!='green':
                evidence['conflicts'] = self.git.conflicts(path) if conflict=='conflict' else ''
                if tier=='orchestration':
                    decision = self.review(p,'codexReviewer','arbitrate',evidence,tier)
                    if not decision['approved']:
                        self.mark(p,status='needs-orchestration')
                        return
                    evidence['arbitration'] = decision['summary']
                self.repair(p,path,evidence,'conflict' if conflict!='clean' else 'ci')
                return
            with lock(Path(os.environ.get('OMNI_SUITE_LOCK',self.s.dir/'suite.lock'))):
                proof = self.git.gates(p,path)
            evidence['gates'] = proof
            primary = main_reviewer(tier)
            lanes = {'dshReviewer':'fast','codexReviewer':primary}
            with ThreadPoolExecutor(max_workers=2) as pool:
                jobs = {r:pool.submit(self.review_changes,p,r,evidence,t) for r,t in lanes.items()}
                reviews = {r:j.result() for r,j in jobs.items()}
            if size > 64000:
                evidence['diff'] = 'See all segmented reviews.'
            evidence['reviews'] = reviews
            approvals = {r['approved'] for r in reviews.values()}
            final_tier = 'orchestration' if len(approvals)>1 or tier=='orchestration' else primary
            if final_tier == 'orchestration':
                self.mark(p,difficultyTier=final_tier)
            final = self.review(p,'codexReviewer','final',evidence,final_tier)
            if not final['approved'] or approvals == {False}:
                self.repair(p,path,evidence,'review')
                return
            summary = dict(proof, reviewedHeadSha=p['head'], reviewedBaseSha=p['base'], harmCheck=check['status'],
                           routes=[dict(TIERS[t],tier=t,role=r,
                                        approved=reviews[r]['approved'],summaries=[v['summary'] for v in reviews[r]['reports']])
                                   for r,t in lanes.items()], final=dict(TIERS[final_tier],tier=final_tier,
                                   approved=final['approved'],summary=final['summary']))
            body = 'Automated review evidence\n\n```json\n'+json.dumps(summary,indent=2,ensure_ascii=False)+'\n```'
            summary['commentId'] = self.git.comment(p,body)
            self.mark(p,status='merging',evidenceSummary=summary)
            self.finish_merge(p)

    def finish_merge(self,p):
        proof = self.state(p)['evidenceSummary']
        if not proof['commentId'] or (proof['reviewedHeadSha'],proof['reviewedBaseSha']) != (p['head'],p['base']):
            raise ValueError('review evidence is stale')
        revision = self.git.merge(p)
        self.mark(p,mergeSha=revision,status='merged',mergedAt=utc().isoformat())
        if not p['fork']:
            self.s.append('upstream',p['project'],self.state(p)['memory'])
        self.deploy(p)

    def deploy_event(self,p,node,svc,status,revision=None):
        self.s.append('deploy',p['key'],dict(node=node,service=svc,status=status,revision=revision or self.state(p)['mergeSha']))

    def rollback(self,p):
        last = self.state(p)
        pending = list(last.get('undo',[]))
        while pending:
            node,svc,old = pending[-1]
            self.cloud.call(node,svc,'rollback',revision=old,expected=last['mergeSha'])
            self.cloud.call(node,svc,'health',revision=old)
            self.deploy_event(p,node,svc,'rolled-back',old)
            pending.pop()
            self.mark(p,undo=list(pending))
        self.mark(p,status='heal-deploy')

    def deploy(self,p):
        last = self.state(p)
        m = last['memory']
        if not m['requiresCloudDeploy']:
            self.mark(p,status='complete')
            return
        if last.get('undo') or last['status']=='rolling-back':
            self.mark(p,status='rolling-back')
            self.rollback(p)
        if self.state(p)['status'] in ('heal-deploy','healing'):
            with self.checkout(dict(p,head=last['mergeSha'],mergedWorktree=True)) as path:
                context = self.git.evidence(dict(p,head=last['mergeSha'],repairScope=True),path)
                if context['harmCheck']['status'] != 'pass':
                    self.mark(p,status='circuit-open',reason='unsafe deployment repair input',harmCheck=context['harmCheck'])
                    return
                self.repair(p,path,dict(context,memory=m,diagnostic=last.get('diagnostic','interrupted rollout')),
                            'deploy_failure_self_heal',followup=True)
            return
        if not self.budget(p,'deployAttempts',self.guard['maxDeployAttempts']):
            return
        revision = last['mergeSha']
        undo = []
        for node in NODES:
            for svc in m['services']:
                try:
                    old = sha(self.cloud.call(node,svc,'inspect')['revision'])
                    undo.append([node,svc,old])
                    self.mark(p,status='deploying',undo=list(undo))
                    self.deploy_event(p,node,svc,'deploying')
                    self.cloud.call(node,svc,'activate',revision=revision,expected=old,upstreamSha=m['newSha'])
                    self.cloud.call(node,svc,'health',revision=revision,protocolCanary=node==NODES[0])
                    self.deploy_event(p,node,svc,'healthy')
                except Exception as exc:
                    detail = public_text(str(exc)) if isinstance(exc,RuntimeError) else type(exc).__name__
                    self.mark(p,status='rolling-back',diagnostic=detail)
                    self.rollback(p)
                    book = self.s.dir/'LESSONS.md'
                    if not book.exists():
                        atomic(book,read(ROOT/'LESSONS.md'))
                    self.s.lesson(svc+'-'+type(exc).__name__+'-'+hashlib.sha256(detail.encode()).hexdigest()[:8],detail,book)
                    self.deploy(p)
                    return
        self.mark(p,status='complete',undo=[],deployedAt=utc().isoformat())

    def tick(self):
        self.tick_errors = []
        if self.auto_router:
            try:
                self.auto_router.refresh(force=True)
            except RouteWaiting:
                pass  # The affected lanes also fail closed at dispatch.
        self.workflows.tick()
        s = self.s.get()
        tasks = {key:p for key,p in s['prs'].items() if p.get('mergeSha') or p.get('status')=='merging'}
        try:
            for p in self.git.discover(s['upstreams']):
                tasks[p['key']] = p
        except Exception as exc:
            self.tick_errors.append(error_category(type(exc).__name__))
            print('discovery:',error_category(type(exc).__name__),file=sys.stderr,flush=True)
            if not tasks:
                raise
        for p in tasks.values():
            p = {k:p[k] for k in ('key','repo','number','project','branch','fork','head','base')}
            try:
                self.process(p)
            except BudgetPaused:
                self.mark(p,status='budget-paused',reason='token-budget')
            except RouteWaiting:
                self.mark(p,reason='degraded-waiting',retryAfter=time.time()+self.guard['cooldownSeconds'])
            except Exception as exc:
                last = self.state(p)
                count = last.get('errors',0)+1
                fields = dict(errors=count,diagnostic=type(exc).__name__,retryAfter=time.time()+self.guard['cooldownSeconds'])
                if count>=self.guard['maxRepairs']:
                    fields['status']='circuit-open'
                self.mark(p,**fields)
        return len(tasks)


def replicate(store):
    """Replicate independently of runner.lock, config, model clients and ticks."""
    while True:
        try:
            mirror_sync(store)
        except Exception as exc:
            print('mirror:',public_text(type(exc).__name__),file=sys.stderr,flush=True)
        time.sleep(2)


def error_category(name):
    # Never publish exception messages or user-defined class names.
    if name in ('PermissionError',):
        return 'permission'
    if name in ('KeyError','ValueError','TypeError','FileNotFoundError','JSONDecodeError'):
        return 'configuration'
    if name in ('TimeoutError','ConnectionError','ConnectionResetError','ConnectionRefusedError','URLError','HTTPError'):
        return 'network'
    return 'runtime'


def tick_summary(store, before, candidates=0, error=None, categories=()):
    result = dict(result='no-change',candidates=candidates,ci=0,merged=0,deployed=0,
                  circuitOpen=False,circuitOpenCount=0,errorCategories=[])
    errors = set(categories)
    ci, merged, deployed = set(), set(), set()
    if error is not None:
        errors.add(error_category(type(error).__name__))
    if store is not None and before is not None:
        after = store.get()
        rows = list(after['prs'].values())
        result['circuitOpenCount'] = sum(row.get('status')=='circuit-open' for row in rows)
        result['circuitOpen'] = result['circuitOpenCount'] > 0
        offset = before['eventOffset']
        while offset < after['eventOffset']:
            batch = store.batch(offset)
            if not batch:
                raise ValueError('summary cursor stalled')
            for event in batch:
                if event['id'] > after['eventId']:
                    break
                kind, data = event['type'], event['data']
                if kind == 'pr':
                    if 'ci' in data:
                        ci.add(event['key'])
                    if data.get('mergeSha'):
                        merged.add((event['key'],data['mergeSha']))
                    if data.get('diagnostic'):
                        errors.add(error_category(data['diagnostic']))
                elif kind == 'deploy' and data.get('status')=='healthy':
                    deployed.add((event['key'],data.get('node'),data.get('service'),data.get('revision')))
                elif kind == 'decision' and data.get('status')=='error':
                    errors.add('runtime')
                if kind in ('pr','deploy','workflow','upstream'):
                    result['result'] = 'success'
                if kind == 'workflow' and data.get('status') in ('failed','blocked','circuit-open'):
                    errors.add('runtime')
            offset = store.offset_after(min(batch[-1]['id'],after['eventId']))
    result.update(ci=len(ci),merged=len(merged),deployed=len(deployed))
    result['errorCategories'] = [public_text(value) for value in sorted(errors)]
    if errors:
        result['result'] = 'failed'
    return result


def main():
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument('--state',type=Path,default=Path('state'))
    cli.add_argument('--config',type=Path,default=Path(__file__).with_name('config.example.json'))
    mode = cli.add_mutually_exclusive_group()
    mode.add_argument('--once',action='store_true')
    mode.add_argument('--mirror-only',action='store_true')
    cli.add_argument('--summary',action='store_true',help='with --once, emit one public JSON summary and a failure exit status')
    cli.add_argument('--accept-dsh-receipt',choices=['desktop','cloud'],help='trusted DSH receiver identity; read one receipt from stdin')
    args = cli.parse_args()
    if args.summary and not args.once:
        cli.error('--summary requires --once')
    if args.accept_dsh_receipt and (args.once or args.mirror_only):
        cli.error('receipt mode cannot be combined with runner modes')
    store = before = engine = summary = None
    candidates = 0
    error = None
    try:
        # Summary stdout is a machine-readable channel even if a dependency prints.
        with redirect_stdout(sys.stderr if args.summary else sys.stdout):
            store = Store(args.state)
            if args.mirror_only:
                replicate(store)
                return
            config = json.loads(read(args.config))
            engine = Loop(store,GitHub(os.environ['OMNI_REPOSITORY'],store.dir.parent/'worktrees'),ModelExecutor(),Deployment(),config)
            if args.accept_dsh_receipt:
                raw = sys.stdin.buffer.read(16385)
                if len(raw)>16384: raise ValueError('receipt too large')
                receipt = json.loads(raw)
                engine.workflows.bridge.accept_dsh_receipt(receipt['ticketId'],receipt,execution_node=args.accept_dsh_receipt)
                return
            if not args.once:
                threading.Thread(target=replicate,args=(store,),daemon=True).start()
            while True:
                # Serialize actual ticks, allowing the scheduled entry to take over
                # while the legacy daemon is still enabled during migration.
                with lock(store.dir/'runner.lock'):
                    before = store.cursor()
                    try:
                        candidates = engine.tick()
                    except Exception as exc:
                        if args.summary:
                            error = exc
                        elif args.once:
                            raise
                        else:
                            print('loop:',error_category(type(exc).__name__),file=sys.stderr,flush=True)
                    if args.summary:
                        summary = tick_summary(store,before,candidates,error,categories=engine.tick_errors)
                if args.once:
                    break
                time.sleep(config['pollSeconds'])
    except Exception as exc:
        if not args.summary:
            raise
        error = exc
    if args.summary:
        try:
            if summary is None:
                summary = tick_summary(store,before,candidates,error,categories=getattr(engine,'tick_errors',()))
        except Exception as exc:
            summary = tick_summary(None,None,error=exc)
        print(json.dumps(summary,separators=(',',':')),flush=True)
        return int(summary['result']=='failed')


if __name__=='__main__':
    sys.exit(main())
