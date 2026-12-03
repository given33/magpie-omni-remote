"""GitHub transport, with a detached worktree per candidate and expected-head writes."""
from contextlib import contextmanager
import json
import os
from pathlib import Path
import re
import subprocess
import tempfile
import time
from email.utils import parsedate_to_datetime

from harm_guard import inspect_diff

from contracts import PROJECTS, public_text, sha

IDENTITY = ['-c','user.name=Magpie Omni Maintainer','-c','user.email=noreply@magpie-omni.invalid']


def command(args, cwd=None, data=None, ok=True, env=None, raw=False):
    p = subprocess.run(args, cwd=cwd, env=env, input=data, capture_output=True,timeout=300,
                       **({} if raw else dict(encoding='utf-8',errors='strict')))
    if ok and p.returncode:
        raise RuntimeError(args[0]+' operation failed')
    return p


def retry_delay(status, headers, body, attempt, now):
    after = headers.get('retry-after')
    if status != 429 and not (status == 403 and (after is not None or headers.get('x-ratelimit-remaining') == '0'
                                                 or 'rate limit' in body.lower())):
        return None
    if after is not None:
        delay = int(after) if after.isdigit() else parsedate_to_datetime(after).timestamp() - now
    elif 'x-ratelimit-reset' in headers:
        delay = int(headers['x-ratelimit-reset']) - now + 1
    else:
        delay = 2 ** attempt
    return max(1, delay)


def api(repo, route, method='GET', **payload):
    args = ['gh','api','--include','--method',method,'repos/'+repo+'/'+route]
    spent = 0
    for attempt in range(4):
        response = command(args+(['--input','-'] if payload else []), data=json.dumps(payload) if payload else None, ok=False)
        header, separator, body = response.stdout.replace('\r\n','\n').partition('\n\n')
        first, *lines = header.splitlines() or ['']
        match = re.match(r'^HTTP/[\d.]+ (\d{3})\b', first)
        if not match or not separator:
            raise RuntimeError('unknown GitHub response')
        status = int(match[1])
        if 200 <= status < 300 and not response.returncode:
            return json.loads(body) if body.strip() else None
        headers = {k.strip().lower(): v.strip() for line in lines for k,_,v in [line.partition(':')]}
        delay = retry_delay(status, headers, body, attempt, time.time())
        if delay is None or attempt == 3 or spent + delay > 3900:
            raise RuntimeError('GitHub HTTP '+str(status))
        time.sleep(delay)
        spent += delay


def git(cwd, *args, **kwargs):
    return command(['git','-c','core.hooksPath=/dev/null','-c','core.quotePath=false','-c','credential.helper=',
                    '-c','credential.helper=!gh auth git-credential',*IDENTITY,*args],cwd,env={**os.environ,'GIT_CONFIG_NOSYSTEM':'1',
                    'GIT_CONFIG_GLOBAL':os.devnull,'GIT_TERMINAL_PROMPT':'0'},**kwargs)


class GitHub:
    def __init__(self, repo, directory):
        if not re.fullmatch(r'[\w.-]+/[\w.-]+', repo) or repo in [v[0] for v in PROJECTS.values()]:
            raise ValueError('invalid downstream repository')
        self.repo = repo
        self.root = Path(directory)
        self.root.mkdir(parents=True, exist_ok=True)

    def candidate(self, repo, pr, project, fork=False):
        branch = pr['head']['ref']
        expected = 'update/stable-candidate' if fork else 'upstream/'+project
        if (pr['base']['ref']!='main' or pr['head']['repo']['full_name']!=repo or branch!=expected or pr['draft']
              or not fork and (not pr['title'].startswith('[upstream:'+project+']') or
                               expected not in [l['name'] for l in pr['labels']])):
            return None
        return dict(key=repo+'#'+str(int(pr['number'])),number=pr['number'],repo=repo,project=project,
                    head=sha(pr['head']['sha']),base=sha(pr['base']['sha']),branch=branch,fork=fork)

    def discover(self, memories):
        for project in PROJECTS:
            branch = 'upstream/'+project
            prs = api(self.repo,'pulls?state=open&base=main&head='+self.repo.split('/')[0]+':'+branch)
            if not prs:
                # Preserve the Actions fallback when its token cannot open a PR.
                issues = api(self.repo,'issues?state=open&labels=upstream%2F'+project)
                queued = next((i for i in issues if 'pull_request' not in i and i['user']['login']=='github-actions[bot]'
                               and i['title']=='[upstream:'+project+'] candidate awaiting PR'),None)
                if queued:
                    delta = api(self.repo,'compare/main...'+branch)
                    if delta['ahead_by']>0:
                        pr = api(self.repo,'pulls','POST',base='main',head=branch,
                                 title='[upstream:'+project+'] refresh tracking memory',body=queued['body'])
                        number = str(int(pr['number']))
                        api(self.repo,'issues/'+number+'/labels','POST',labels=[branch])
                        prs = [api(self.repo,'pulls/'+number)]
                    api(self.repo,'issues/'+str(int(queued['number'])),'PATCH',state='closed')
            for pr in prs:
                if p := self.candidate(self.repo,pr,project):
                    yield p
        health = memories['t3code'].get('forkHealth') or {}
        if health.get('candidateStatus') not in ('clean','needs-preflight','conflict'):
            return
        repo = PROJECTS['t3code'][0]
        prs = api(repo,'pulls?state=open&base=main&head=given33:update/stable-candidate')
        if not prs:
            branch = api(repo,'branches/update%2Fstable-candidate')
            if branch['commit']['sha'] != health['candidateSha']:
                return
            if api(repo,'compare/main...'+health['candidateSha'])['status'] in ('behind','identical'):
                return
            prs = [api(repo,'pulls','POST',head='update/stable-candidate',base='main',
                       title='Review stable candidate',body='Automated fork sync review.')]
        if (p := self.candidate(repo,prs[0],'t3code',True)) and p['head']==health['candidateSha']:
            yield p

    @contextmanager
    def worktree(self,p):
        cache = self.root/(p['repo'].replace('/','--')+'.git')
        if not cache.exists():
            git(self.root,'init','--bare',str(cache))
            git(cache,'remote','add','origin','https://github.com/'+p['repo']+'.git')
        git(cache,'fetch','--no-tags','origin','+refs/heads/main:refs/remotes/origin/main',sha(p['head']))
        if git(cache,'rev-parse','refs/remotes/origin/main').stdout.strip() != p['base'] and not p.get('mergedWorktree'):
            raise RuntimeError('base moved before checkout')
        with tempfile.TemporaryDirectory(dir=self.root) as tmp:
            path = Path(tmp)/'review'
            git(cache,'worktree','add','--detach',str(path),p['head'])
            try:
                yield path
            finally:
                git(cache,'worktree','remove','--force',str(path))

    def preflight(self, p, path):
        ancestor = git(path,'merge-base','--is-ancestor',p['base'],p['head'],ok=False).returncode
        if ancestor not in (0, 1):
            raise RuntimeError('ancestry unknown')
        if ancestor:
            result = git(path,'merge','--no-commit','--no-ff',p['base'],ok=False)
            if result.returncode and not git(path,'diff','--name-only','--diff-filter=U').stdout.strip():
                raise RuntimeError('git merge preflight failed')
            return 'conflict' if result.returncode else 'needs-base'
        return 'clean'

    def conflicts(self,path):
        return git(path,'diff','--cc','--no-ext-diff','--no-textconv').stdout

    def workflow(self,p):
        return os.environ['OMNI_FORK_CI_WORKFLOW'] if p['fork'] else 'ci.yml'

    def ci(self,p):
        flow = self.workflow(p)
        if not re.fullmatch(r'[\w.-]+\.ya?ml',flow):
            raise ValueError('invalid CI workflow')
        runs = api(p['repo'],'actions/workflows/'+flow+'/runs?per_page=20&head_sha='+p['head'])['workflow_runs']
        runs = [r for r in runs if r['head_sha']==p['head'] and r['head_branch']==p['branch']]
        if not runs:
            return 'missing', ''
        run = max(runs,key=lambda r:r['id'])
        if run['status']!='completed':
            return 'pending',''
        if run['conclusion']=='success':
            return 'green',''
        log = command(['gh','run','view',str(run['id']),'--repo',p['repo'],'--log-failed'],ok=False).stdout
        return 'failed','\n'.join(public_text(line,240) for line in log.splitlines()[-40:])

    def dispatch(self,p):
        api(p['repo'],'actions/workflows/'+self.workflow(p)+'/dispatches','POST',ref=p['branch'])

    def evidence(self,p,path):
        compare = [p['base']+'...'+p['head']]
        def diff(repo, revisions):
            options = ['--no-renames','--no-ext-diff','--no-textconv']
            files = git(repo,'diff',*options,'--name-only','-z',*revisions).stdout.split('\0')[:-1]
            patch = git(repo,'diff',*options,*revisions).stdout
            return files, patch
        files, patch = diff(path, compare)
        check = inspect_diff(patch, files, allowed=self.scope(p), head=p['head'])
        all_files = files.copy()
        if check['status'] == 'pass' and not p['fork']:
            name = 'upstream/memory/'+p['project']+'.json'
            ledger = json.loads(git(path,'show',p['head']+':'+name).stdout)
            baseline = json.loads(git(path,'show',p['base']+':'+name).stdout)
            before, after = sha(ledger['oldSha']), sha(ledger['newSha'])
            if ledger != baseline and before != sha(baseline['newSha']):
                raise ValueError('upstream comparison does not start at tracked revision')
            if before != after:
                origin = 'https://github.com/'+PROJECTS[p['project']][0]+'.git'
                cache = self.root/('source-'+p['project']+'.git')
                if not cache.exists():
                    git(self.root,'init','--bare',str(cache))
                git(cache,'fetch','--no-tags',origin,before,after)
                upstream_files, upstream_patch = diff(cache,[before,after])
                check = inspect_diff(upstream_patch,upstream_files,head=p['head'])
                check['source'] = 'upstream'
                patch += '\nUpstream source diff:\n'+upstream_patch
                all_files += upstream_files
        return dict(diff=patch,changedFiles=all_files,harmCheck=check,head=p['head'],base=p['base'])

    @staticmethod
    def scope(p):
        if p['fork']:
            # The stable-candidate PR is a whole upstream source integration.
            return None
        project = p['project']
        scope = ['upstream/memory/'+project+'.json']
        if p.get('repairScope'):
            scope += ['LESSONS.md','docs/code-standards.md']
            for svc in PROJECTS[project][3]:
                scope += ['deploy/cloud/'+svc+'/*']
        return scope

    def gates(self, p, path):
        if (git(path,'symbolic-ref','-q','HEAD',ok=False).returncode != 1
                or git(path,'rev-parse','HEAD').stdout.strip() != p['head'] or git(path,'status','--porcelain').stdout):
            raise RuntimeError('review checkout changed')
        if not p['fork'] and not git(path,'log','-1','--format=%b',p['head']).stdout.strip():
            raise ValueError('fresh downstream commit requires a body')
        git(path,'diff','--check',p['base'],p['head'])
        # Exercise the very same patch parser and changed tree on both paths.
        delta = git(path,'diff','--no-ext-diff','--no-textconv','--binary',p['base'],p['head'],raw=True).stdout
        if not delta:
            raise ValueError('empty reviewed change')
        git(path,'apply','--reverse','--check','--binary','-',data=delta,raw=True)
        broken = 'invalid patch without a diff header\n'
        if git(path,'apply','--reverse','--check','-',data=broken,ok=False).returncode == 0:
            raise RuntimeError('broken patch unexpectedly accepted')
        proof = dict(ran=['git diff --check base head', 'git apply --reverse --check reviewed diff',
                         'configured CI succeeded for reviewed SHA'],
                    counterexamples=['invalid patch rejected by git apply --reverse --check'],
                    notRun=['application behavior mutation locally', 'device and live deployment tests locally'])

        if p['fork']:
            git(path,'merge-base','--is-ancestor',p['base'],p['head'])
            inverted = git(path,'merge-base','--is-ancestor',p['head'],p['base'],ok=False)
            if inverted.returncode != 1:
                raise RuntimeError('fork ancestry counterexample failed')
            proof['ran'].append('git merge-base --is-ancestor base head (fork fast-forward)')
            proof['counterexamples'].append('reversed fork ancestry refused (exit 1)')
        else:
            # Only trusted runner code interprets these files. Candidate code cannot read
            # user settings, open sockets or leave processes behind in this data-only gate.
            from contracts import validate_memory
            for project in PROJECTS:
                memory = json.loads(git(path,'show',p['head']+':upstream/memory/'+project+'.json').stdout)
                validate_memory(project,memory)
                broken = dict(memory,requiresCloudDeploy=not memory['requiresCloudDeploy'])
                try:
                    validate_memory(project,broken)
                except ValueError:
                    continue
                raise ValueError('inconsistent deployment intent accepted')
            proof['ran'].append('validated deployment intent for all four reviewed ledgers')
            proof['counterexamples'].append('inverted requiresCloudDeploy rejected for each sibling ledger')
        return proof

    def comment(self,p,body):
        result = api(p['repo'],'issues/'+str(p['number'])+'/comments','POST',body=body)
        return int(result['id'])

    def publish(self,p,path,patch,merge_base=False):
        if patch:
            git(path,'apply','--whitespace=nowarn','-',data=patch)
        git(path,'add','-A')
        if git(path,'diff','--cached','--check',ok=False).returncode:
            raise ValueError('invalid repair diff or conflict markers')
        # A merge can introduce legitimate main changes. Compare the resultant index to main.
        delta = git(path,'diff','--cached','--no-renames','--no-ext-diff','--no-textconv',p['base']).stdout
        files = git(path,'diff','--cached','--no-renames','--name-only','-z',p['base']).stdout.split('\0')[:-1]
        if inspect_diff(delta,files,allowed=self.scope(p))['status'] != 'pass':
            raise ValueError('repair outside reviewed safety boundary')
        git(path,'commit','-m','Review and repair upstream candidate','-m','Reconcile the candidate with its reviewed base and rerun the required checks.')
        if git(path,'ls-remote','origin','refs/heads/main').stdout.split()[0] != p['base']:
            raise RuntimeError('base moved before publication')
        ref = 'refs/heads/'+p['branch']
        git(path,'push','--force-with-lease='+ref+':'+p['head'],'origin','HEAD:'+ref)
        return sha(git(path,'rev-parse','HEAD').stdout.strip())

    def merge(self,p):
        current = api(p['repo'],'pulls/'+str(p['number']))
        if current['merged'] and current['head']['sha']==p['head']:
            return sha(current['merge_commit_sha'])
        if current.get('draft') is not False or current.get('state','open') != 'open':
            raise RuntimeError('draft or closed candidate')
        if (current['base'].get('ref') != 'main' or current['head'].get('ref') != p['branch']):
            raise RuntimeError('candidate target changed')
        if (current['base']['sha'],current['head']['sha'],current['mergeable'])!=(p['base'],p['head'],True):
            raise RuntimeError('merge state changed')
        if self.ci(p)[0]!='green':
            raise RuntimeError('CI state changed')
        result = api(p['repo'],'pulls/'+str(p['number'])+'/merge','PUT',sha=p['head'],merge_method='merge')
        if result['merged'] is not True:
            raise RuntimeError('merge refused')
        return sha(result['sha'])

    def followup(self,p,path,patch,lessons):
        # Reuse this project's reserved branch only after the old PR has merged.
        # A competing open candidate must finish first. Never overwrite its head.
        remote = git(path,'ls-remote','origin','refs/heads/'+p['branch']).stdout.split()
        prs = api(p['repo'],'pulls?state=open&base=main&head='+p['repo'].split('/')[0]+':'+p['branch'])
        marker = 'deployment repair for #'+str(p['number'])
        if prs:
            if prs[0]['title'].endswith(marker):
                return self.candidate(p['repo'],prs[0],p['project'])
            raise RuntimeError('candidate occupied')
        base = sha(git(path,'ls-remote','origin','refs/heads/main').stdout.split()[0])
        git(path,'fetch','origin',base)
        git(path,'checkout','--detach',base)
        from contracts import atomic, read
        marker_text = '<!-- omni-loop generated -->'
        current = read(path/'LESSONS.md').split(marker_text)[0].rstrip()
        atomic(path/'LESSONS.md',current+'\n\n'+marker_text+lessons.split(marker_text,1)[1])
        if p.get('promotions'):
            from store import promote_standards
            promote_standards(path/'docs/code-standards.md',p['promotions'])
        ctx = dict(p,base=base,head=remote[0] if remote else '',repairScope=True)
        head = self.publish(ctx,path,patch)
        pr = api(p['repo'],'pulls','POST',head=p['branch'],base='main',title='[upstream:'+p['project']+'] '+marker,
                 body='Recover the rolled-back deployment after reviewing this patch and running CI.')
        api(p['repo'],'issues/'+str(pr['number'])+'/labels','POST',labels=[p['branch']])
        return dict(p,key=p['repo']+'#'+str(pr['number']),number=pr['number'],head=head,base=base)
