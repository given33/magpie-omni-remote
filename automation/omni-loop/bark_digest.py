"""Only two outbound notifications: a daily digest or a verified IPA artifact."""
import argparse
import json
import os
import re
from urllib.parse import urlsplit, quote
from urllib.request import Request, build_opener, HTTPRedirectHandler

from contracts import PROJECTS, public_text, sensitive
from store import ROOT, Store, lock, utc, promote_standards
from contracts import atomic, read
from review import ModelExecutor, invoke_routed


class NoRedirect(HTTPRedirectHandler):
    def redirect_request(self, *args):
        return None


def send(kind, body, url=None, opener=None):
    titles = {'digest':'四上游更新日报', 'ipa':'7 天周期 IPA 已构建'}
    if kind not in titles or sensitive(body):
        raise ValueError('notification rejected')
    base, key = (os.environ.get(n, '') for n in ('OMNI_BARK_URL', 'OMNI_BARK_KEY'))
    if not base or not key:
        return 'unconfigured'
    parts = urlsplit(base)
    if parts.scheme != 'https' or not parts.hostname or parts.username or parts.password or parts.query or parts.fragment:
        raise ValueError('invalid Bark transport')
    payload = dict(title=titles[kind], body=body, device_key=key)
    if url:
        if not re.fullmatch(r'https:' r'//github\.com/[\w.-]+/[\w.-]+/(?:actions/runs/\d+|releases/tag/[\w.%-]+)', url):
            raise ValueError('invalid artifact link')
        payload['url'] = url
    req = Request(base.rstrip('/')+'/push', data=json.dumps(payload).encode(), headers={'Content-Type':'application/json'})
    with (opener or build_opener(NoRedirect())).open(req, timeout=15) as response:
        if json.load(response)['code'] != 200:
            raise ValueError('Bark did not accept notification')
    return 'sent'


def daily(store, publish=send, now=None, executor=None):
    day = (now or utc()).date().isoformat()
    with lock(store.dir/'digest.lock'):
        s = store.get()
        if s['digests'].get(day, {}).get('status') == 'sent':
            return 'already-sent'
        merged = [p for p in s['prs'].values() if p.get('mergedAt','').startswith(day)]
        lines = [day+' UTC']
        for project in PROJECTS:
            m = s['upstreams'][project]
            changes = [p for p in merged if p['project']==project]
            note = ''
            if changes and m.get('commits'):
                note = ' · '+public_text(m['commits'][-1],55)
            lines.append(project+' '+m['newSha'][:8]+' · '+str(len(changes))+' 项合并'+note)
        successes = {n+'/'+svc for p in s['prs'].values() if p.get('deployedAt','').startswith(day)
                     for n in s['deployments'] for svc in p['memory']['services']}
        lines.append('已验证部署：'+('、'.join(sorted(successes)) or '无'))
        completed = [w for w in s['workflows'].values() if w.get('completedAt','').startswith(day)]
        if completed:
            lines.append('Workflows: '+str(len(completed))+' / '+' | '.join(public_text(w['summary'],50) for w in completed[-3:]))
        body = '\n'.join(lines)
        with lock(store.dir/'lessons.lock'):
            book = store.dir/'LESSONS.md'
            if not book.exists():
                atomic(book,read(ROOT/'LESSONS.md'))
            store.project_lessons(book)
            rules = store.dir/'docs/code-standards.md'
            if not rules.exists():
                atomic(rules, read(ROOT/'docs/code-standards.md'))
            promote_standards(rules,store.get()['promotionCandidates'])
        draft = None
        if executor is not None:
            try:
                result = invoke_routed(
                    store,executor,{},'dshReviewer','fast','digest',dict(day=day, facts=body, lessons=len(s['lessons'])))
                if result['approved']:
                    draft = public_text(result['summary'])
                    if draft and draft != '[redacted]':
                        body += '\n复盘：'+draft
            except (ValueError, KeyError, OSError):
                pass  # The decision event records the failure. Preserve the scheduled factual digest.
        status = publish('digest', body)
        store.append('digest', day, dict(status=status, retrospectiveDraft=draft, summary=body if status=='sent' else '推送配置缺失'))
        return status


def ipa():
    if not all(os.environ.get(n) for n in ('OMNI_BARK_URL','OMNI_BARK_KEY')):
        return 'unconfigured'
    run = os.environ['GITHUB_RUN_ID']
    route = 'actions/runs/'+run
    if os.environ.get('RELEASE_RESULT') == 'success':
        tag = os.environ['GITHUB_REF_NAME'] if os.environ['GITHUB_REF_TYPE']=='tag' else 'manual-'+run
        route = 'releases/tag/'+quote(tag,safe='')
    return send('ipa', '无签名 IPA 与 SHA-256 已就绪', 'https://github.com/'+os.environ['GITHUB_REPOSITORY']+'/'+route)


if __name__ == '__main__':
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument('--ipa', action='store_true')
    cli.add_argument('--state', default='state')
    args = cli.parse_args()
    try:
        print(ipa() if args.ipa else daily(Store(args.state),executor=ModelExecutor()))
    except Exception as exc:
        raise SystemExit('digest transport: '+type(exc).__name__) from None
