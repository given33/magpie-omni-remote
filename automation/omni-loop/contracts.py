"""Public upstream contracts and safe text for ledgers, review events and Bark."""
import json
import os
import re
import tempfile
from pathlib import Path

PROJECTS = {
    't3code': ('given33/t3code', 'main', ['T3MobileCore', 't3-mobile-link'], ['t3']),
    'magpie': ('yetone/magpie', 'main', ['Magpie gateway', 'policy'], ['magpie']),
    'dsh': ('deepseek-ai/deepseek-harness', 'master', ['DSHCore', 'dsh-mobile-link'], ['dsh']),
    'magpie-remote': ('zxfccmm4/magpie-remote', 'main', ['SwiftUI', 'XCTest'], []),
}
ROLES = {
    'codexReviewer': dict(responsibilities=[
        'code_correctness', 'conflict_resolution', 'protocol_and_security', 'final_merge_decision', 'deploy_failure_self_heal']),
    'dshReviewer': dict(responsibilities=[
        'changelog_memory', 'cloud_deploy_impact', 'smoke_test_plan', 'daily_bark_digest', 'lessons_retrospective']),
}
# Stable wire identities. Model transport is selected at the service boundary.
TIERS = {
    'orchestration': ('antigravity', 't3code', 'gemini-4-neon', 'high', 'loop-orchestration'),
    'hard': ('codex', 'codex', 'gpt-6.2-astra', 'xhigh', 'loop-hard-backend'),
    'medium': ('codex', 'codex', 'gpt-6.1-sol', 'xhigh', 'loop-medium-review'),
    'fast': ('dsh', 'dsh', 'deepseek-4.1-flash', 'default', 'loop-fast-triage'),
}
TIERS = {tier: dict(provider=v[0], host=v[1], model=v[2], reasoningEffort=v[3],
                    magpieRouteGroup=v[4], failoverGroup=v[4]) for tier,v in TIERS.items()}

PRIVATE = re.compile(r'(?:\w+://|[\w.+-]+@[\w.-]+|\b(?:\d{1,3}\.){3}\d{1,3}\b|\b[\w-]+\.(?:lan|local|internal|com|net|org|xyz|io|cn)\b|(?:^|\s)(?:/home/|/Users/|[A-Za-z]:[\\/])|(?:bearer\s+|password|secret|api[_ -]?key|token\s*[:=]|gh[pousr]_|github_pat_|sk-|private key)|[A-Za-z0-9_+/-]{32,})', re.I)


def sensitive(text):
    return bool(PRIVATE.search(text) or any(v in text for k, v in os.environ.items()
                if len(v) >= 5 and any(s in k.upper() for s in ('SECRET', 'PASSWORD', 'TOKEN', 'BARK', 'API_KEY', 'OMNI_MAGPIE_ADMIN_KEY', 'OMNI_MAGPIE_KEY'))))


def public_text(value, limit=150):
    value = str(value).splitlines()[0] if value else ''
    if sensitive(value):
        return '[redacted]'
    return ''.join(c for c in value if c.isprintable() and c not in '`<>@|')[:limit]


def sha(value):
    if not isinstance(value, str) or not re.fullmatch('[a-f0-9]{40}', value):
        raise ValueError('invalid revision')
    return value


def atomic(path, text):
    path = Path(path)
    path.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.NamedTemporaryFile(dir=path.parent, delete=False) as f:
        tmp = Path(f.name)
        try:
            f.write(text.encode('utf-8'))
            f.flush()
            os.fsync(f.fileno())
        except BaseException:
            f.close()
            tmp.unlink()
            raise
    try:
        os.replace(tmp, path)
    finally:
        tmp.unlink(missing_ok=True)


def dump(path, data):
    atomic(path, json.dumps(data, ensure_ascii=False, indent=2) + '\n')


def read(path):
    return Path(path).read_text(encoding='utf-8')


def initial(project, revision):
    repo, branch, modules, _ = PROJECTS[project]
    return dict(project=project, repository=repo, trackingBranch=branch, branch='upstream/'+project,
                label='upstream/'+project, titlePrefix='[upstream:'+project+']', oldSha=sha(revision),
                newSha=revision, release=None, commits=[], modules=modules, conflictPreflight='baseline',
                requiresCloudDeploy=False, services=[], forkHealth=None)


def validate_memory(project, memory):
    repo, _, _, services = PROJECTS[project]
    if (memory['project'] != project or memory['repository'] != repo
            or memory['services'] not in ([], services)
            or memory['requiresCloudDeploy'] is not bool(memory['services'])):
        raise ValueError('mismatched deployment ledger')
    sha(memory['oldSha'])
    sha(memory['newSha'])
    return memory
