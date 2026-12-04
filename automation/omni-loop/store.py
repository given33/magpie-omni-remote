"""Append-only journal and replayable atomic projection. One lock across all writers."""
from contextlib import contextmanager
from datetime import datetime, timedelta, timezone
from copy import deepcopy
from threading import RLock
import json
import os
from pathlib import Path
import time

from magpie_router import empty_groups
from review import DEFAULT_TOKEN_BUDGET, token_usage
from contracts import v2_payload, member_identity, FALLBACKS, PROJECTS, TIERS, public_text, atomic, dump, read

ROOT = Path(__file__).resolve().parents[2]
NODES = ('aliyun-primary', 'hk-mirror')


def utc():
    return datetime.now(timezone.utc)


def next_ipa(now):
    slot = now.replace(hour=2, minute=15, second=0, microsecond=0) + timedelta(days=(6-now.weekday()) % 7)
    return (slot if slot > now else slot + timedelta(days=7)).isoformat()


@contextmanager
def lock(path):
    with path.open('a+b') as f:
        if os.name == 'nt':
            import msvcrt
            f.seek(0)
            msvcrt.locking(f.fileno(), msvcrt.LK_LOCK, 1)
        else:
            import fcntl
            fcntl.flock(f, fcntl.LOCK_EX)
        yield  # Closing the descriptor releases the advisory lock on both platforms.


def routing_state():
    return {tier: dict(contract, calls=0, completed=0, totalMs=0, averageMs=None,
                       lastRouteGroup=None, status='idle') for tier,contract in TIERS.items()}


def pr_defaults():
    return dict(tokenUsage=token_usage({}),tokenBudget=DEFAULT_TOKEN_BUDGET,difficultyTier=None, harmCheck={'status':'unknown'}, evidenceSummary=None,
                worktreeStatus='unknown', orchestrationSteps=[])


def promotion(key, days):
    return dict(rootCause=key, firstQualifiedOn=days[2], dates=days,
                target='docs/code-standards.md', rule='Require a regression check for '+key+' before rollout.')


def initial_state():
    return dict(schemaVersion=2, routing=routing_state(), decisions=[], promotionCandidates={}, eventId=0, eventOffset=0, updatedAt=None, nextIpaAt=next_ipa(utc()),
                upstreams={p: json.loads(read(ROOT/'upstream/memory'/(p+'.json'))) for p in PROJECTS},
                workflows={}, magpieAutoRouting=dict(groups=empty_groups(), switches=[]), prs={}, reviews=[], deployments={n:{} for n in NODES}, lessons={}, digests={})


def apply(s, e, offset):
    if e['id'] != s['eventId'] + 1:
        raise ValueError('event sequence mismatch')
    kind, key, data = e['type'], e['key'], e['data']
    if kind == 'pr':
        pr = s['prs'].setdefault(key, pr_defaults())
        pr.update(data)
        if 'status' in data:
            step = {k:v for k,v in data.items() if k in ('status','reason','diagnostic','head','replacement')}
            pr['steps'] = (pr.get('steps',[]) + [dict(step,at=e['at'],id=e['id'])])[-100:]
    elif kind == 'workflow':
        s['workflows'][key] = data
    elif kind == 'token_usage':
        row = s[data['domain']].setdefault(key,{})
        row.update(tokenUsage=data['tokenUsage'],tokenBudget=data['tokenBudget'])
        if 'subTaskUsage' in data:
            for node in row.get('subTasks',[]):
                if node['id'] == data['subTaskId']:
                    node.update(tokenUsage=data['subTaskUsage'],tokenBudget=data['tokenBudget'])
        if data.get('status') == 'budget-paused':
            row.update(status='budget-paused',reason='token-budget')
    elif kind in ('route_switch','route_health'):
        auto = s['magpieAutoRouting']
        auto['groups'][key] = data['group']
        if kind == 'route_switch':
            row = {k:data[k] for k in ('oldMember','newMember','reason')}
            auto['switches'] = (auto['switches'] + [dict(row, groupId=key, id=e['id'], at=e['at'])])[-100:]
    elif kind == 'decision':
        row = dict(data, at=e['at'], pr=data.get('pr'), id=e['id'])
        s['decisions'] = (s['decisions'] + [row])[-200:]
        role = data.get('difficultyRole',data['tier'])
        for tier in dict.fromkeys((role,data['tier'])):
            stats = s['routing'][tier]
            stats['status'] = data['status']
            if data['status'] == 'started':
                stats['calls'] += 1
                if data['host'] == 'magpie':
                    stats['lastRouteGroup'] = data['magpieRouteGroup']
            else:
                stats['completed'] += 1
                stats['totalMs'] += data['durationMs']
                stats['averageMs'] = round(stats['totalMs'] / stats['completed'], 2)
        if row['pr'] is not None:
            pr = s['prs'].setdefault(key, pr_defaults())
            pr['orchestrationSteps'] = (pr['orchestrationSteps'] + [row])[-100:]
    elif kind == 'review':
        s['reviews'] = (s['reviews'] + [e])[-200:]
    elif kind == 'deploy':
        s['deployments'][data['node']][data['service']] = dict(data, pr=key, at=e['at'])
    elif kind in ('upstream', 'lesson', 'digest'):
        s[{'upstream':'upstreams','lesson':'lessons','digest':'digests'}[kind]][key] = data
        if kind == 'lesson' and data.get('promote'):
            candidate = data.get('promotionCandidate') or promotion(key,data['days'])
            s['lessons'][key] = dict(data,promotionCandidate=candidate)
            s['promotionCandidates'][key] = candidate
    else:
        raise ValueError('unknown event')
    s.update(eventId=e['id'], eventOffset=offset, updatedAt=e['at'], nextIpaAt=next_ipa(datetime.fromisoformat(e['at'])))


class Store:
    def __init__(self, directory):
        self.dir = Path(directory)
        self.dir.mkdir(parents=True, exist_ok=True)
        self.log = self.dir/'events.ndjson'
        self.snapshot = self.dir/'snapshot.json'
        self.mutex = self.dir/'state.lock'
        self._guard = RLock()
        self._state = self._stamp = self._encoded = self._slot = None
        with lock(self.mutex):
            if not self.log.exists():
                self.log.touch()
            self._current()

    def _signature(self):
        def stamp(path):
            try:
                st = path.stat()
                return st.st_ino, st.st_mtime_ns, st.st_size
            except FileNotFoundError:
                return None
        return stamp(self.log), stamp(self.snapshot)

    def _publish(self, state):
        self._state = state
        self._stamp = self._signature()
        self._encoded = None

    def _current(self):
        # Caller holds the interprocess lock throughout recovery/publication.
        if self._state is None or self._signature() != self._stamp:
            self._publish(self.recover())
        return self._state

    def recover(self):
        s = json.loads(read(self.snapshot)) if self.snapshot.exists() else initial_state()
        dirty = not self.snapshot.exists() or s['schemaVersion'] == 1 or 'workflows' not in s or 'magpieAutoRouting' not in s
        if s['schemaVersion'] == 1:
            # Replay the journal rather than inventing decisions for earlier reviews.
            s = initial_state()
        if s['schemaVersion'] != 2:
            raise ValueError('unknown snapshot schema')
        s.setdefault('workflows', {})
        for tier, route in routing_state().items():
            if tier not in s['routing']:
                s['routing'][tier] = route
                dirty = True
            else:
                if any(s['routing'][tier].get(k) != v for k,v in TIERS[tier].items()):
                    s['routing'][tier].update(TIERS[tier])
                    dirty = True
        groups = s.setdefault('magpieAutoRouting', dict(groups={}, switches=[]))['groups']
        expected = empty_groups()
        for gid, group in expected.items():
            saved = groups.get(gid)
            try:
                models = tuple(member_identity(m)[0] for m in saved['members']) if saved else ()
            except ValueError:
                models = ()
            if models != tuple(model for model,_ in FALLBACKS[group['difficultyRole']]):
                groups[gid] = group
                dirty = True
            elif any(saved.get(k) != group[k] for k in ('tier','difficultyRole')):
                saved.update(tier=group['tier'],difficultyRole=group['difficultyRole'])
                dirty = True
        for gid in set(groups)-set(expected):
            del groups[gid]
            dirty = True
        with self.log.open('r+b') as f:
            if s['eventOffset'] > f.seek(0, 2):
                raise ValueError('truncated journal')
            f.seek(s['eventOffset'])
            for line in iter(f.readline, b''):
                if not line.endswith(b'\n'):
                    f.truncate(s['eventOffset'])
                    break
                apply(s, json.loads(line), f.tell())
                dirty = True
        if dirty:
            dump(self.snapshot, s)
        return s

    def snapshot_bytes(self):
        with self._guard, lock(self.mutex):
            state = self._current()
            slot = next_ipa(utc())
            if self._encoded is None or self._slot != slot:
                public = dict(state, routing=deepcopy(state['routing']), nextIpaAt=slot)
                self._enrich(public)
                self._encoded = json.dumps(public, ensure_ascii=False, separators=(',', ':')).encode()
                self._slot = slot
            return self._encoded

    def get(self):
        # Callers own and sometimes mutate the projection they receive.
        return json.loads(self.snapshot_bytes())

    @staticmethod
    def _enrich(state):
        auto = state['magpieAutoRouting']
        for tier, row in state['routing'].items():
            gid = row['magpieRouteGroup']
            row['autoGroup'] = auto['groups'].get(gid)
            row['switches'] = [e for e in auto['switches'] if e['groupId']==gid]

    def append(self, kind, key, data, at=None):
        data = v2_payload(data)
        with self._guard, lock(self.mutex):
            s = self._current()
            if kind == 'workflow':
                previous = s['workflows'].get(key,{})
                data = deepcopy(data)
                for name in ('tokenUsage','tokenBudget'):
                    if name in previous: data[name] = previous[name]
                if previous.get('status')=='budget-paused': data['status']='budget-paused'
                old_tasks = {t['id']:t for t in previous.get('subTasks',[])}
                for t in data['subTasks']:
                    for name in ('tokenUsage','tokenBudget'):
                        if name in old_tasks.get(t['id'],{}): t[name] = old_tasks[t['id']][name]
            elif kind == 'token_usage':
                row = s[data['domain']].get(key,{})
                def added(target):
                    return {k:target.get('tokenUsage',{}).get(k,0)+v for k,v in data['usage'].items()}
                data = dict(data,tokenUsage=added(row))
                for t in row.get('subTasks',[]):
                    if t['id']==data.get('subTaskId'): data['subTaskUsage']=added(t)
                if data['tokenUsage']['totalTokens'] >= data['tokenBudget']: data['status']='budget-paused'
            e = dict(id=s['eventId']+1, at=(at or utc()).isoformat(), type=kind, key=key, data=data)
            self._install(s, [e])
            return deepcopy(e)

    def _install(self, s, events):
        # A failed apply/fsync/dump must trigger disk recovery on next access.
        self._stamp = self._encoded = None
        offset = s['eventOffset']
        lines = []
        for e in events:
            line = (json.dumps(e, ensure_ascii=False, separators=(',', ':'))+'\n').encode()
            offset += len(line)
            apply(s, deepcopy(e), offset)
            lines.append(line)
        with self.log.open('ab') as f:
            f.writelines(lines)
            f.flush()
            os.fsync(f.fileno())
        dump(self.snapshot, s)
        self._publish(s)

    def cursor(self):
        with self._guard, lock(self.mutex):
            state = self._current()
            return {key: state[key] for key in ('eventId', 'eventOffset')}

    def offset_after(self, event_id):
        with self._guard, lock(self.mutex):
            state = self._current()
            if not 0 <= event_id <= state['eventId']:
                raise ValueError('event cursor out of range')
            if event_id == 0:
                return 0
            if event_id == state['eventId']:
                return state['eventOffset']
            # Both bounds are committed line boundaries. Skip an incomplete middle
            # record, falling back to the first if only one long record remains.
            low, high = 0, state['eventOffset']
            with self.log.open('rb') as stream:
                while low < high:
                    stream.seek((low + high) // 2)
                    stream.readline()
                    start = stream.tell()
                    if start >= high:
                        start = low
                        stream.seek(start)
                    row_id = json.loads(stream.readline())['id']
                    if row_id == event_id:
                        return stream.tell()
                    if row_id < event_id:
                        low = stream.tell()
                    else:
                        high = start
            raise ValueError('event cursor missing')

    def batch(self, offset, limit=128):
        with self._guard, lock(self.mutex), self.log.open('rb') as f:
            end = self._current()['eventOffset']
            f.seek(offset)
            events = []
            while f.tell() < end and len(events) < limit:
                events.append(json.loads(f.readline()))
            return events

    def replicate(self, cursor, events):
        with self._guard, lock(self.mutex):
            s = self._current()
            if cursor != s['eventId']:
                raise ValueError('stale mirror cursor')
            self._install(s, events)

    def lesson(self, key, detail, book, now=None):
        now = (now or utc()).astimezone(timezone.utc)
        with lock(self.dir/'lessons.lock'):
            previous = self.get()['lessons'].get(key, {})
            days = sorted(set(previous.get('days', []) + [now.date().isoformat()]))
            detail = public_text(detail)
            candidate = promotion(key, days) if len(days) >= 3 else None
            self.append('lesson', key, dict(days=days, detail=detail, promote=bool(candidate), promotionCandidate=candidate), now)
            self.project_lessons(book)

    def project_lessons(self,book):
        marker = '<!-- omni-loop generated -->'
        prefix = read(book).split(marker)[0].rstrip()
        lessons = self.get()['lessons']
        rows = [f"- {k} | {', '.join(v['days'])} | {v['detail']} | " +
                ('promotionCandidate → docs/code-standards.md' if v['promote'] else '观察') for k,v in sorted(lessons.items())]
        atomic(book, prefix+'\n\n'+marker+'\n'+'\n'.join(rows)+'\n')


def promote_standards(path, candidates):
    text = read(path)
    for key, c in sorted(candidates.items()):
        marker = '<!-- omni-rule '+key+' -->'
        if marker not in text:
            text = text.rstrip()+'\n\n'+marker+'\n- '+c['rule']+' ('+', '.join(c['dates'])+')\n'
    atomic(path,text)
