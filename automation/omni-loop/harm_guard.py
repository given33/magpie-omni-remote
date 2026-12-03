"""Inspect git object diffs as data, before executing a gate or publishing a candidate."""
import re
from fnmatch import fnmatchcase
from urllib.parse import urlsplit

from contracts import public_text

URL = re.compile(r'\b(?:https?|wss?|ssh|git|ftp)://[^\s\'"<>`)]+', re.I)
CREDENTIAL = re.compile(r'(?:gh[pousr]_\w{16,}|github_pat_\w{18,}|sk-[\w-]{16,}|AKIA[A-Z0-9]{16}|BEGIN (?:\w+ )?PRIVATE KEY|(?:api[_-]?key|access[_-]?token|password|secret|token)["\']?\s*[:=]\s*["\'][^\s"\']{5,})', re.I)
INSTALL = re.compile(r'\b(?:curl|wget)\b.*\|\s*(?:ba)?sh\b|\b(?:npm|pnpm|yarn|pip3?|brew|apt-get)\s+(?:add|install)\b|["\'](?:preinstall|install|postinstall)["\']\s*:')
MANIFEST = re.compile(r'(?:^|/)(?:package\.json|[^/]*lock(?:\.json|\.yaml)?|Package\.(?:swift|resolved)|requirements[^/]*\.txt|go\.mod|Cargo\.toml|pyproject\.toml)$')
PERMISSIONS = re.compile(r'\b(?:permissions|pull_request_target|write-all|secrets\s*:\s*inherit)\b|:\s*write\b')


def inspect_diff(patch, files, *, allowed=None, allowed_hosts=('github.com',), head=None):
    findings = []
    def flag(rule, path='', line=0):
        item = dict(rule=rule, path=public_text(path, 200), diffLine=line)
        if item not in findings and len(findings) < 32:
            findings.append(item)
    if not isinstance(patch, str) or not isinstance(files, (tuple, list)) or (files and not patch.strip()):
        return dict(status='unknown', reviewedHeadSha=head, findings=[dict(rule='missing-diff')])
    for path in files:
        if (not path or path.startswith(('/', '-')) or '\\' in path or any(c in path for c in '\r\n\t')
                or any(s in ('.', '..', '.git') for s in path.split('/'))
                or allowed is not None and not any(fnmatchcase(path, pat) for pat in allowed)):
            flag('outside-scope', path)
    if files and not patch.startswith('diff --git '):
        return dict(status='unknown', reviewedHeadSha=head, findings=[dict(rule='unrecognized-diff')])
    seen = set()
    path = ''
    hunk = False
    for n, line in enumerate(patch.splitlines(), 1):
        if line.startswith('diff --git '):
            hunk = False
            paths = line[len('diff --git a/'):].split(' b/')
            path = paths[1] if len(paths)==2 and paths[0]==paths[1] else ''
            seen.add(path)
        elif not hunk and line.startswith('+++ b/'):
            path = line[6:].rstrip('\t')
        elif line.startswith('@@ '):
            hunk = True
        elif not hunk and (line.startswith(('Binary files ', 'GIT binary patch', 'Submodule ')) or
                re.search(r'^(?:new file mode|new mode|index .*\.\..*) (?:120000|160000)$', line)):
            flag('opaque-content', path, n)
        elif hunk and line.startswith(('+', '-')):
            text = line[1:]
            if path.startswith('.github/workflows/') and PERMISSIONS.search(text):
                flag('workflow-authority', path, n)
            if line[0] == '-':
                continue
            if CREDENTIAL.search(text):
                flag('credential-pattern', path, n)
            if path.startswith('.github/workflows/') and re.search(r'\buses\s*:\s*[\w.-]+/',text):
                flag('remote-action',path,n)
            if INSTALL.search(text) or (MANIFEST.search(path) and text.strip() not in ('', '{', '}', '},', '[', ']')):
                flag('dependency-or-install', path, n)
            if re.search(r'[A-Za-z0-9+/=]{256,}', text):
                flag('encoded-block', path, n)
            for match in URL.finditer(text):
                try:
                    host = urlsplit(match.group()).hostname
                except ValueError:
                    host = None
                if not host or host not in allowed_hosts and not host.endswith('.invalid'):
                    flag('unrecognized-host', path, n)
    if seen != set(files):
        flag('diff-path-mismatch')
    return dict(status='blocked' if findings else 'pass', reviewedHeadSha=head, findings=findings)
