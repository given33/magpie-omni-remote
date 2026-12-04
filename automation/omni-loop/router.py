"""Deterministic difficulty floors from intent, scope and change risk."""
import re
from pathlib import PurePosixPath
from contracts import canonical_tier

CORE = re.compile(r'(?:^|/)(?:Connection|security|protocols?)/|^(?:deploy|automation)/|^hosts/[^/]+/lib/(?:sync|task-sync)/|^Packages/[^/]*Core/', re.I)
DEEP = re.compile(r'\b(?:race|deadlock|concurrency|concurrent|conflicts?|self.heal|security|vulnerability|root.cause|memory.corruption)\b|\u7ade\u6001|\u5e76\u53d1|\u6b7b\u9501|\u51b2\u7a81|\u81ea\u6108|\u5b89\u5168\u6839\u56e0', re.I)
ARCH = re.compile(r'\b(?:architecture|arbitrat\w*|orchestrat\w*|dag|disagreement)\b|\u67b6\u6784|\u603b\u88c1\u51b3|\u53cc\u5ba1\u5206\u6b67', re.I)
DAILY = re.compile(r'\b(?:docs?|documentation|copywriting|localization|unit.tests?|routine|batch)\b|\u6587\u6863|\u6587\u6848|\u5355\u5143\u6d4b\u8bd5|\u5e38\u89c4|\u672c\u5730\u5316', re.I)
TRIAGE = re.compile(r'\b(?:triage|digest|labels|memory|retrospective|summary|archive)\b|\u521d\u7b5b|\u6458\u8981|\u5f52\u6863|\u590d\u76d8\u8349\u7a3f', re.I)


def domain(path):
    for key, prefixes in {'cloud': ('deploy/',), 'loop': ('automation/',),
                          'dsh': ('hosts/dsh-', 'Packages/DSH'), 't3': ('hosts/t3-', 'Packages/T3'),
                          'fleet': ('Packages/Unified', 'Unified'), 'magpie': ('Magpie',)}.items():
        if path.startswith(prefixes):
            return key
    return None


def classify_task(pr, changed_files, diff_bytes, conflict, deploy_services, action):
    files = tuple(str(f).replace('\\', '/') for f in changed_files)
    domains = {d for f in files if (d := domain(f))}
    clashes = conflict not in (None, False, 'clean', 'baseline', 'needs-base')
    intent = ' '.join(str(pr.get(k, '')) for k in ('title', 'description', 'taskType')) + ' ' + str(action)
    if (pr.get('disagreement') is True or pr.get('architectureDecision') is True or ARCH.search(intent)
            or action == 'subsystem-design'
            or (any(f.startswith('docs/subsystems/') for f in files) and bool(domains))
            or (clashes and len(set(deploy_services)) > 1)
            or (len(domains) >= 2 and any(CORE.search(f) for f in files))):
        return 'orchestration'
    if clashes or DEEP.search(intent) or action in ('repair', 'deploy_failure_self_heal') or any(
            re.search(r'(?:^|/)(?:security|auth|crypto|concurrency)(?:/|[_.])', f, re.I) for f in files):
        return 'hard_deep'
    # Explicit read-only bookkeeping remains cheap even for a high risk source range.
    if (action in ('triage','digest','labels','memory','retrospective','summary','archive')
            or TRIAGE.search(intent) and not any(CORE.search(f) for f in files)):
        return 'fast_triage'
    daily_files = files and all(f.startswith(('docs/', 'upstream/memory/')) or
        PurePosixPath(f).suffix.lower() in ('.md', '.rst', '.strings', '.xcstrings') or
        re.search(r'(?:^|/)(?:tests?|__tests__)/|(?:^|/)test_[^/]+$', f) for f in files)
    if diff_bytes >= 128_000 or len(files) >= 20:
        return 'hard_coding'
    if daily_files:
        return 'medium_daily'
    if any(CORE.search(f) for f in files):
        return 'hard_coding'
    if DAILY.search(intent):
        return 'medium_daily'
    return 'medium_review'


def main_reviewer(tier):
    tier = canonical_tier(tier)
    if tier == 'orchestration':
        return 'hard_deep'
    return 'medium_review' if tier in ('fast_triage', 'medium_daily') else tier
