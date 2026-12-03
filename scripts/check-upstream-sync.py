"""Plan one isolated candidate, using its merged ledger as the tracking cursor."""
import argparse
import json
import os
from pathlib import Path
import runpy
import sys
from urllib.error import HTTPError
from urllib.parse import quote
from urllib.request import build_opener, HTTPRedirectHandler, Request

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / 'automation/omni-loop'))
from contracts import PROJECTS, dump, initial, public_text, read, sha


class NoRedirect(HTTPRedirectHandler):
    def redirect_request(self, *args):
        return None


def github(path):
    headers = {'Accept': 'application/vnd.github+json', 'User-Agent': 'omni-sync'}
    if token := os.environ.get('GH_TOKEN'):
        headers['Authorization'] = 'Bearer ' + token
    with build_opener(NoRedirect()).open(Request('https://api.github.com/repos/'+path, headers=headers), timeout=30) as r:
        return json.load(r)


def optional(get, path):
    try:
        return get(path)
    except HTTPError as error:
        if error.code != 404:
            raise
        error.close()
        return None


def release(get, repo):
    data = optional(get, repo+'/releases/latest')
    return data['tag_name'] if data else None


def fork_health(get, head):
    repo = PROJECTS['t3code'][0]
    upstream = 'pingdotgg/t3code'
    tag = release(get, upstream)
    official = sha(get(upstream+'/commits/'+quote(tag, safe=''))['sha']) if tag else None
    compare = optional(get, repo+'/compare/'+official+'...'+head) if official else None
    state = (compare or {}).get('status', 'unknown')
    candidate = optional(get, repo+'/branches/update%2Fstable-candidate')
    result = dict(officialRelease=public_text(tag) if tag else None, officialSha=official,
                  forkVsRelease=state, candidateSha=None, candidateStatus='absent', pr=None)
    if candidate:
        revision = sha(candidate['commit']['sha'])
        delta = get(repo+'/compare/'+head+'...'+revision)['status']
        prs = get(repo+'/pulls?state=open&base=main&head=given33:update/stable-candidate')
        mergeable = None
        if prs:
            number = int(prs[0]['number'])
            pr = get(repo+'/pulls/'+str(number))
            if pr['head']['sha'] == revision and pr['base']['sha'] == head:
                result['pr'] = number
                mergeable = pr['mergeable']
        result.update(candidateSha=revision, candidateStatus=(
            'integrated' if delta in ('identical', 'behind') else 'conflict' if mergeable is False else
            'clean' if delta == 'ahead' or mergeable is True else 'needs-preflight'))
    return result


def sync(directory, project, get=github, *, check_only=False):
    repo, branch, _, services = PROJECTS[project]
    path = directory/'memory'/(project+'.json')
    previous = json.loads(read(path))
    before = sha(previous['newSha'])
    after = sha(get(repo+'/commits/'+branch)['sha'])
    tag = release(get, repo)
    tag = public_text(tag) if tag else None
    health = fork_health(get, after) if project == 't3code' else None
    if (before, previous['release'], previous['forkHealth']) == (after, tag, health):
        return None
    delta = get(repo+'/compare/'+before+'...'+after) if before != after else {}
    status = delta.get('status', 'identical')
    files = delta.get('files', [])
    docs_only = 0 < len(files) < 300 and all(f['filename'].lower().startswith('docs/') or
        f['filename'].lower().endswith(('.md', '.rst')) for f in files)
    targets = services if before != after and not docs_only else []
    record = initial(project, before)
    record.update(newSha=after, release=tag, forkHealth=health, services=targets,
                  requiresCloudDeploy=bool(targets), conflictPreflight={'ahead':'fast-forward',
                  'identical':'unchanged', 'behind':'rewind', 'diverged':'diverged'}[status],
                  commits=[public_text(c['commit']['message']) for c in delta.get('commits', [])[-12:]])
    if not check_only:
        dump(path, record)
    return record


if __name__ == '__main__':
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument('--project', choices=PROJECTS)
    cli.add_argument('--check-only', action='store_true')
    cli.add_argument('--offline-self-test', action='store_true')
    args = cli.parse_args()
    if args.offline_self_test:
        runpy.run_path(str(ROOT/'scripts/test-upstream-sync.py'))['self_test']()
    elif not args.project and not args.check_only:
        cli.error('select a single project for a writable scan')
    else:
        try:
            for project in ([args.project] if args.project else PROJECTS):
                result = sync(ROOT/'upstream', project, check_only=args.check_only)
                print(project, 'updated' if result else 'unchanged')
        except (OSError, KeyError, ValueError, TypeError) as exc:
            sys.exit('upstream lookup failed: '+type(exc).__name__)
