"""Classify the whole change before selecting the parallel review lanes."""
import re
from pathlib import PurePosixPath

CORE = re.compile(r'(?:^|/)(?:Connection|security|protocols?)/|^(?:deploy|automation)/|^hosts/[^/]+/lib/(?:sync|task-sync)/|^Packages/[^/]*Core/', re.I)


def domain(path):
    for key, prefixes in {'cloud': ('deploy/',), 'loop': ('automation/',),
                          'dsh': ('hosts/dsh-', 'Packages/DSH'), 't3': ('hosts/t3-', 'Packages/T3'),
                          'fleet': ('Packages/Unified', 'Unified'), 'magpie': ('Magpie',)}.items():
        if path.startswith(prefixes):
            return key
    return None


def classify_task(pr, changed_files, diff_bytes, conflict, deploy_services, action):
    files = tuple(changed_files)
    domains = {d for f in files if (d := domain(f))}
    clashes = conflict not in (None, False, 'clean', 'baseline', 'needs-base')
    if (pr.get('disagreement') is True or pr.get('architectureDecision') is True
            or (any(f.startswith('docs/subsystems/') for f in files) and bool(domains))
            or action in ('architecture', 'arbitrate', 'disagreement', 'orchestrate', 'subsystem-design')
            or (clashes and len(set(deploy_services)) > 1)
            or (len(domains) >= 2 and any(CORE.search(f) for f in files))):
        return 'orchestration'
    if action in ('triage', 'digest', 'labels', 'memory', 'retrospective'):
        return 'fast'
    if clashes or action in ('repair', 'deploy_failure_self_heal') or any(CORE.search(f) for f in files):
        return 'hard'
    if files and all(f.startswith(('docs/', 'upstream/memory/')) or PurePosixPath(f).suffix.lower() in ('.md', '.rst')
                     or f in ('upstream/LOCK.json', '.editorconfig', '.gitignore') for f in files):
        return 'fast'
    return 'hard' if diff_bytes >= 128_000 else 'medium'


def main_reviewer(tier):
    if tier == 'orchestration':
        return 'hard'
    return 'medium' if tier == 'fast' else tier
