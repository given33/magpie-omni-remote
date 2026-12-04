"""Plan bounded DAGs and retain verified artifacts in local refs, independent of a user's checkout."""
from concurrent.futures import FIRST_COMPLETED, ThreadPoolExecutor, wait
from contextlib import contextmanager
from copy import deepcopy
from fnmatch import fnmatchcase
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile
import threading
from uuid import uuid4

from contracts import TIERS, TIER_ORDER, canonical_tier, wire_tier, public_text, sensitive, sha
from engine_bridge import EngineBridge, delegation
from github_ops import git
from harm_guard import CREDENTIAL, inspect_diff
from magpie_router import RouteWaiting
from review import DEFAULT_TOKEN_BUDGET, BudgetPaused, token_usage, ModelExecutor, invoke_routed
from router import classify_task
from store import lock, utc

KINDS = ('general_task','upstream_pr','incident_repair','scheduled_goal')
RULES = ('AGENTS.md','docs/code-standards.md','LESSONS.md')
TIERS_ASC = TIER_ORDER
ID = re.compile(r'[A-Za-z][A-Za-z0-9_-]{0,47}')
MAX_TASKS = 24


class InvalidPlan(ValueError):
    pass


def text(value, limit):
    if (not isinstance(value,str) or not 0 < len(value.strip()) <= limit or not value.isprintable()
            or sensitive(value) or any(c in value for c in '<>`') or '$(' in value):
        raise InvalidPlan('invalid or sensitive text')
    return value.strip()


def strings(values, maximum, size):
    if not isinstance(values,list) or len(values)>maximum:
        raise InvalidPlan('invalid list size')
    return [text(v,size) for v in values]


def submission(body):
    if not isinstance(body,dict) or set(body)-{'title','goal','kind','constraints','targetRepo'}:
        raise InvalidPlan('invalid workflow fields')
    kind,repo = body.get('kind'),body.get('targetRepo','default')
    if kind not in KINDS or not isinstance(repo,str) or not ID.fullmatch(repo):
        raise InvalidPlan('unknown kind or repository identifier')
    return dict(title=text(body.get('title'),120),goal=text(body.get('goal'),2000),kind=kind,targetRepo=repo,
                constraints=strings(body.get('constraints',[]),12,180))


def enqueue(store, body):
    row = dict(submission(body),id=uuid4().hex,status='queued',subTasks=[],tokenBudget=DEFAULT_TOKEN_BUDGET,tokenUsage=token_usage({}),createdAt=utc().isoformat())
    store.append('workflow',row['id'],row)
    return row


def assign(tier):
    tier = canonical_tier(tier)
    route = TIERS[tier]
    return dict(difficultyTier=wire_tier(tier),difficultyRole=tier,assignedHost=route['host'],assignedModel=route['model'],
                magpieRouteGroup=route['magpieRouteGroup'])


def file_allowed(path,scope):
    return (isinstance(path,str) and len(path)<=180 and re.fullmatch(r'[\w./ -]+',path) and
            all(part and not part.startswith(('.', '-')) for part in path.split('/')) and
            not re.search(r'(?:^|/)(?:id_rsa|credentials|secrets)(?:[./]|$)|\.(?:pem|key|p12)$',path,re.I) and
            any(fnmatchcase(path,pattern) for pattern in scope))


class TaskPlan:
    @staticmethod
    def validate(rows, kind, scope):
        if not isinstance(rows,list) or not 1<=len(rows)<=MAX_TASKS:
            raise InvalidPlan('invalid subtask count (1-24)')
        tasks = {}
        for row in rows:
            if not isinstance(row,dict): raise InvalidPlan('invalid subtask')
            key = row.get('id')
            if not isinstance(key,str) or not ID.fullmatch(key) or key in tasks:
                raise InvalidPlan('invalid or duplicate subtask ID')
            deps = strings(row.get('dependsOn'),MAX_TASKS,48)
            files = strings(row.get('files',[]),20,180)
            tier = row.get('difficultyRole', row.get('difficultyTier'))
            criteria = strings(row.get('acceptanceCriteria'),8,200)
            if (not isinstance(tier,str) or not criteria or len(set(deps))!=len(deps)
                    or any(not file_allowed(path,scope) for path in files)):
                raise InvalidPlan('invalid tier, criteria, dependencies or file scope')
            title = text(row.get('title'),120)
            description = text(row.get('description'),600)
            try:
                tier = canonical_tier(tier)
            except ValueError as exc:
                raise InvalidPlan('invalid difficulty tier') from exc
            floor = classify_task(dict(title=title,description=description),files,0,False,[],
                                  'repair' if kind=='incident_repair' else 'execute')
            tier = max((floor,tier),key=TIERS_ASC.index)
            tasks[key] = dict(id=key,title=title,description=description,
                              dependsOn=deps,files=files,acceptanceCriteria=criteria,status='pending',attempts=0,
                              evidence=[],**delegation(row),**assign(tier))
        ordered = []
        for task in tasks.values():
            if set(task['dependsOn'])-tasks.keys(): raise InvalidPlan('unknown dependency ID')
        while len(ordered)<len(tasks):
            layer = [k for k,v in tasks.items() if k not in ordered and set(v['dependsOn']).issubset(ordered)]
            if not layer: raise InvalidPlan('cyclic subtask dependencies')
            ordered.extend(layer)
        return [tasks[k] for k in ordered]


class Workspace:
    def __init__(self, repository, directory, scope, verifier=None, handoff_command="workflow-verify"):
        if not isinstance(handoff_command,str) or not ID.fullmatch(handoff_command):
            raise InvalidPlan("invalid DSH verification command alias")
        self.handoff_command = handoff_command
        self.repo, self.directory = Path(repository).resolve(),Path(directory).resolve()
        self.scope = scope
        self.verifier = verifier if verifier is not None else [sys.executable, str(Path(__file__).with_name('workflow_checks.py'))]

    @contextmanager
    def checkout(self, base):
        self.directory.mkdir(parents=True,exist_ok=True)
        with tempfile.TemporaryDirectory(dir=self.directory) as tmp:
            path = Path(tmp)/'src'
            git(self.repo,'worktree','add','--detach',str(path),sha(base))
            try:
                yield path
            finally:
                git(self.repo,'worktree','remove','--force',str(path))

    def blob(self,rev,name):
        # Read a regular Git blob, never follow a symlink into a host filesystem.
        entry = git(self.repo,'ls-tree',sha(rev),'--',name).stdout
        if not entry: return None
        if not entry.startswith(('100644 blob ','100755 blob ')): raise InvalidPlan('opaque source file')
        spec = rev+':'+name
        if int(git(self.repo,'cat-file','-s',spec).stdout)>65536: raise InvalidPlan('source file too large')
        value = git(self.repo,'show',spec).stdout
        if CREDENTIAL.search(value): raise InvalidPlan('sensitive repository input')
        return value

    def prepare(self, path, base, nodes):
        for node in nodes:
            if node.get('artifactOnly'): continue
            revision = sha(node['revision'])
            patch = git(self.repo,'diff','--binary',revision+'^',revision,raw=True).stdout
            if patch:
                git(path,'apply','--index','-',data=patch,raw=True)
        if nodes:
            self.commit(path,'Integrate prerequisite artifacts')
        return sha(git(path,'rev-parse','HEAD').stdout.strip())

    @staticmethod
    def commit(path,title):
        git(path,'commit','--allow-empty','-m',title,'-m','Retain the verified workflow artifact for dependent tasks and independent acceptance.')
        return sha(git(path,'rev-parse','HEAD').stdout.strip())

    @staticmethod
    def inspect(path,base,allowed):
        diff = git(path,'diff','--cached','--binary','--no-renames',base).stdout
        files = git(path,'diff','--cached','--no-renames','--name-only','-z',base).stdout.split('\0')[:-1]
        result = inspect_diff(diff,files,allowed=allowed,head=base)
        if result['status']!='pass': raise InvalidPlan('harm preflight blocked')
        return diff

    def verify(self,path,base,suite,criteria):
        with lock(suite):
            git(path,'diff','--cached','--check',base)
            if not self.verifier: raise InvalidPlan('isolated verification adapter not configured')
            # Only the operator supplies argv. The adapter runs the designated suite in isolation.
            env = {k:v for k,v in os.environ.items() if k.upper() in ('PATH','SYSTEMROOT','TMP','TEMP','LANG')}
            env['OMNI_WORKFLOW_BASE'] = sha(base)
            tree = git(path,'write-tree').stdout
            run = subprocess.run(self.verifier,cwd=path,env=env,input=json.dumps(criteria).encode(),
                                 stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL,timeout=600)
            if run.returncode: raise RuntimeError('verification exit '+str(run.returncode))
            if git(path,'write-tree').stdout != tree:
                raise InvalidPlan('verified tree changed')
            git(path,'diff','--exit-code')
            return ['harm_guard: pass','git diff --cached --check: exit 0',Path(self.verifier[-1]).name+': exit 0']


class WorkflowOrchestrator:
    def __init__(self,store,model,repositories,guard):
        self.store,self.model,self.repositories,self.guard = store,model,repositories,guard
        self.bridge = EngineBridge(self)
        self.mutex = threading.RLock()
        self.suite = Path(os.environ.get('OMNI_SUITE_LOCK',store.dir/'suite.lock'))

    def update(self,wf,obj=None,**fields):
        with self.mutex:
            (wf if obj is None else obj).update(fields)
            self.store.append('workflow',wf['id'],deepcopy(wf))

    def call(self,tier,action,**data):
        if (isinstance(self.model,ModelExecutor) and canonical_tier(tier) != 'orchestration'
                and (not self.model.router or not self.model.via_gateway(tier))):
            raise RouteWaiting('workflow gateway unavailable')
        role = {'workflow_plan':'workflowPlanner','workflow_execute':'workflowWorker','workflow_accept':'workflowAcceptor'}[action]
        result = invoke_routed(self.store,self.model,{},role,tier,action,data,self.guard.get("tokenBudget",DEFAULT_TOKEN_BUDGET))
        if not result['approved']: raise RuntimeError('model rejected '+action)
        return result

    def execute(self,wf,task,ws):
        needed = set(task['dependsOn'])
        for node in reversed(wf['subTasks']):
            if node['id'] in needed: needed.update(node['dependsOn'])
        parents = [n for n in wf['subTasks'] if n['id'] in needed]
        prior_diff = ''
        while task['attempts'] <= self.guard['maxRepairs']:
            attempt = task['attempts']+1
            if attempt>1 and task.get('difficultyRole', task['difficultyTier'])!='orchestration':
                self.update(wf,task,**assign(max(('hard_coding', canonical_tier(task.get('difficultyRole', task['difficultyTier']))),key=TIERS_ASC.index)))
            self.update(wf,task,status='running',attempts=attempt)
            try:
                with ws.checkout(wf['base']) as path:
                    base = ws.prepare(path,wf['base'],parents)
                    ws.inspect(path,wf['base'],ws.scope)
                    if task.get('delegateEngine') == 'dsh' and not task.get('dshReceipt'):
                        git(ws.repo,'update-ref','refs/omni/handoffs/'+wf['id']+'/'+task['id'],base)
                        self.bridge.issue(wf,task,base,ws.handoff_command)
                        return
                    source = {f:ws.blob(base,f) for f in task['files']}
                    result = self.call(task.get('difficultyRole', task['difficultyTier']),'workflow_execute',workflowId=wf['id'],goal=wf['goal'],constraints=wf['constraints'],
                                       subTask=task,source=source,priorVerifiedScopeDiff=prior_diff,prerequisites=[(n['id'],n['evidence']) for n in parents])
                    patch = result.get('patch','')
                    if patch:
                        if len(patch)>256000: raise InvalidPlan('patch too large')
                        # Check declared paths and content before writing even inside the detached worktree.
                        names = re.findall(r'^diff --git a/.+? b/(.+)$',patch,re.M)
                        if not names or inspect_diff(patch,names,allowed=task['files'])['status']!='pass':
                            raise InvalidPlan('harm preflight blocked')
                        git(path,'apply','--index','-',data=patch.encode(),raw=True)
                    prior_diff = ws.inspect(path,base,task['files'])
                    self.update(wf,task,status='verifying')
                    proof = ws.verify(path,base,self.suite,task['acceptanceCriteria'])
                    revision = ws.commit(path,'Record workflow subtask '+task['id'])
                    git(ws.repo,'update-ref','refs/omni/workflows/'+wf['id']+'/'+task['id'],revision)
                self.update(wf,task,status='done',revision=revision,**assign(result.get('servedTier', task.get('difficultyRole', task['difficultyTier']))),evidence=task['evidence']+proof+[public_text(result['summary'])])
                return
            except BudgetPaused:
                self.update(wf,task,status="budget-paused")
                raise
            except RouteWaiting:
                self.update(wf,task,status='pending',attempts=attempt-1)
                raise
            except (OSError,ValueError,RuntimeError,subprocess.SubprocessError) as exc:
                failed = attempt>self.guard['maxRepairs'] or isinstance(exc,InvalidPlan)
                self.update(wf,task,status='failed' if failed else 'retrying',
                            evidence=(task['evidence']+[public_text(str(exc)) if isinstance(exc,(InvalidPlan,RuntimeError)) else type(exc).__name__])[-12:])
                if failed: return
        self.update(wf,task,status='failed',evidence=task['evidence']+['attempt budget exhausted'])

    def run(self,wf):
        with lock(self.store.dir/(wf['id']+'.lock')):
            current = self.store.get()['workflows'][wf['id']]
            if current['status'] not in ('blocked','completed','budget-paused','awaiting-dsh'):
                self._run(current)
                wf.update(self.store.get()['workflows'][wf['id']])

    def _run(self,wf):
        try:
            ws = self.repositories.get(wf['targetRepo'])
            if not ws: raise InvalidPlan('repository not configured')
            if not wf.get('base'):
                self.update(wf,status='planning',base=sha(git(ws.repo,'rev-parse','HEAD').stdout.strip()))
            if not wf['subTasks']:
                rules = {p:ws.blob(wf['base'],p) for p in RULES}
                if not all(rules.values()): raise InvalidPlan('project rules missing')
                names = git(ws.repo,'ls-tree','-rz','--name-only',wf['base']).stdout.split('\0')
                names = [p for p in names if file_allowed(p,ws.scope)]
                result = self.call('orchestration','workflow_plan',workflowId=wf['id'],projectFiles=names[:3000],
                                   moreFiles=len(names)>3000,request={k:wf[k] for k in ('title','goal','constraints','kind','targetRepo')},
                                   rules=rules,scope=ws.scope)
                nodes = TaskPlan.validate(result.get('subTasks'),wf['kind'],ws.scope)
                self.update(wf,subTasks=nodes)
            self.update(wf,status='running')
            active = {}
            with ThreadPoolExecutor(max_workers=4) as pool:
                while True:
                    done = {t['id'] for t in wf['subTasks'] if t['status']=='done'}
                    for t in wf['subTasks']:
                        if (len(active)<4 and t['id'] not in active.values() and t['status'] not in ('done','failed','blocked','awaiting-dsh','budget-paused')
                                and set(t['dependsOn'])<=done):
                            active[pool.submit(self.execute,wf,t,ws)] = t['id']
                    if not active: break
                    for future in wait(active,return_when=FIRST_COMPLETED).done:
                        future.result()
                        del active[future]
            if any(t['status']=='awaiting-dsh' for t in wf['subTasks']):
                self.update(wf,status='awaiting-dsh')
                return
            if any(t['status']!='done' for t in wf['subTasks']):
                for t in wf['subTasks']:
                    if t['status']=='pending': self.update(wf,t,status='blocked')
                raise InvalidPlan('subtask failed or blocked')
            self.update(wf,status='verifying')
            with ws.checkout(wf['base']) as path:
                revision = ws.prepare(path,wf['base'],wf['subTasks'])
                diff = ws.inspect(path,wf['base'],ws.scope)
                proof = ws.verify(path,wf['base'],self.suite,[wf['goal'],*wf['constraints']])
                result = self.call('orchestration','workflow_accept',workflowId=wf['id'],goal=wf['goal'],constraints=wf['constraints'],
                                   tasks=wf['subTasks'],diff=diff,evidence=proof,revision=revision)
                git(ws.repo,'update-ref','refs/omni/results/'+wf['id'],revision)
            self.update(wf,status='completed',revision=revision,summary=public_text(result['summary']),completedAt=utc().isoformat())
        except BudgetPaused:
            self.update(wf,status='budget-paused')
        except RouteWaiting:
            self.update(wf,status='degraded-waiting')
        except Exception as exc:
            self.update(wf,status='blocked',summary=str(exc) if isinstance(exc,InvalidPlan) else type(exc).__name__)

    def tick(self):
        self.bridge.poll()
        for wf in self.store.get()['workflows'].values():
            if wf['status'] not in ('completed','blocked','budget-paused','awaiting-dsh'):
                self.run(wf)
