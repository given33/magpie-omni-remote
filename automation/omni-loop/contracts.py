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
# Canonical roles are distinct from the four closed enum values in iOS v2.
TIER_ORDER = ('fast_triage', 'medium_daily', 'medium_review', 'hard_coding', 'hard_deep', 'orchestration')
TIER_ALIASES = {'hard': 'hard_coding', 'medium': 'medium_review', 'fast': 'fast_triage',
                'loop-hard-backend': 'hard_coding', 'loop-medium-review': 'medium_review',
                'loop-fast-triage': 'fast_triage', 'loop-hard-deep': 'hard_deep',
                'loop-medium-daily': 'medium_daily'}
FALLBACKS = {
    'hard_deep': (('gpt-6.2-astra', 'xhigh'), ('gpt-6.2-sol', 'xhigh'), ('gpt-6-astra', 'high')),
    'hard_coding': (('gpt-6.2-sol', 'xhigh'), ('gpt-6.1-sol', 'xhigh'), ('gpt-6-astra', 'high')),
    'medium_review': (('gpt-6.1-sol', 'high'), ('glm-5.4', 'high'), ('gpt-6-astra', 'medium')),
    'medium_daily': (('glm-5.4', 'medium'), ('glm-5.3', 'medium'), ('deepseek-v4.1-flash', 'default')),
    'fast_triage': (('deepseek-v4.1-flash', 'default'), ('deepseek-v4.1-flash-1017', 'default'), ('glm-5.3', 'low')),
}
GROUPS = dict(zip(TIER_ORDER[:-1], ('loop-fast-triage', 'loop-medium-daily', 'loop-medium-review',
                                  'loop-hard-backend', 'loop-hard-deep')))
TIERS = {'orchestration': dict(provider='t3code-antigravity', host='t3code-gemini-acp',
          model='gemini-4-neon', reasoningEffort='high', magpieRouteGroup='t3code-gemini-acp',
          failoverGroup='t3code-gemini-acp')}
for _tier, _models in FALLBACKS.items():
    _provider = 'codex' if _tier in ('hard_deep', 'hard_coding', 'medium_review') else 'dsh'
    TIERS[_tier] = dict(provider=_provider, host=_provider, model=_models[0][0],
                       reasoningEffort=_models[0][1], magpieRouteGroup=GROUPS[_tier], failoverGroup=GROUPS[_tier])
for _alias in ('hard', 'medium', 'fast'):
    TIERS[_alias] = TIERS[TIER_ALIASES[_alias]]


def canonical_tier(tier):
    value = TIER_ALIASES.get(tier, tier)
    if value not in TIER_ORDER:
        raise ValueError('unknown difficulty tier')
    return value


def wire_tier(tier):
    tier = canonical_tier(tier)
    return {'hard_deep': 'hard', 'hard_coding': 'hard', 'medium_review': 'medium',
            'medium_daily': 'medium', 'fast_triage': 'fast'}.get(tier, tier)


def v2_payload(value):
    """Keep every closed Swift enum decodable in snapshots and SSE envelopes."""
    if isinstance(value, list):
        return [v2_payload(v) for v in value]
    if not isinstance(value, dict):
        return value
    result = {k: v2_payload(v) for k, v in value.items()}
    for field in ('tier', 'difficultyTier'):
        if isinstance(result.get(field),str) and (result[field] in TIERS or result[field] in TIER_ALIASES):
            result.setdefault('difficultyRole', canonical_tier(result[field]))
            result[field] = wire_tier(result[field])
    return result


def member_identity(member):
    match = re.fullmatch(r'[A-Za-z0-9_-]{1,64}/([A-Za-z0-9.-]+)(?::(default|low|medium|high|xhigh))?', member)
    if not match:
        raise ValueError('invalid route member identity')
    return match.group(1), match.group(2)


def validate_route(tier, route):
    tier = canonical_tier(tier)
    gemini = str(route.get('model', '')).lower().startswith('gemini')
    if gemini or tier == 'orchestration':
        if tier != 'orchestration' or route != TIERS['orchestration']:
            raise ValueError('Gemini requires T3 Code Gemini ACP; relay routing is forbidden')
    elif route != TIERS[tier]:
        raise ValueError('unexpected tier route contract')
    return route


def validate_routing(routes):
    if not isinstance(routes, dict):
        raise ValueError('invalid routing contract')
    for tier, route in routes.items():
        validate_route(tier, route)
    roles = {canonical_tier(tier) for tier in routes}
    if roles not in (set(TIER_ORDER), {'orchestration', 'hard_coding', 'medium_review', 'fast_triage'}):
        raise ValueError('incomplete routing contract')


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
