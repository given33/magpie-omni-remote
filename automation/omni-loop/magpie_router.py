"""Route only to operator-listed members. The management session never leaves its origin."""
from copy import deepcopy
from http.cookiejar import CookieJar
import json
import os
import re
from pathlib import Path
import threading
import time
from urllib.error import HTTPError, URLError
from urllib.parse import urlencode, urlsplit
from urllib.request import build_opener, HTTPCookieProcessor, HTTPRedirectHandler

from contracts import TIERS, FALLBACKS, canonical_tier, wire_tier, member_identity

POLICY = Path(__file__).resolve().parents[2]/'deploy/cloud/magpie/loop-routing-groups.example.json'


class RouteWaiting(RuntimeError):
    pass


class ManagementHTTPError(RouteWaiting):
    def __init__(self, code):
        self.code = code
        super().__init__('management HTTP '+str(code))


class NoRedirect(HTTPRedirectHandler):
    def redirect_request(self, *args):
        return None


class AdminSession:
    def __init__(self, origin):
        parts = urlsplit(origin)
        if (not parts.hostname or parts.username is not None or parts.password is not None or parts.query
                or parts.fragment or parts.path not in ('', '/') or '\\' in origin or not (
                    parts.scheme == 'https' or parts.scheme == 'http' and parts.hostname in ('127.0.0.1','localhost','::1'))):
            raise ValueError('unsafe Magpie admin origin')
        self.origin = origin.rstrip('/')
        self.cookies = CookieJar()
        self.http = build_opener(NoRedirect(), HTTPCookieProcessor(self.cookies))

    def __call__(self, path):
        if not list(self.cookies):
            key = os.environ.get('OMNI_MAGPIE_ADMIN_KEY')
            if not key:
                raise RouteWaiting('management login unavailable')
            try:
                with self.http.open(self.origin+'/?'+urlencode({'k':key}), timeout=8):
                    pass
            except HTTPError as error:
                error.close()
                if error.code not in (301, 302, 303) or not list(self.cookies):
                    raise ManagementHTTPError(error.code) from None
        try:
            with self.http.open(self.origin+path, timeout=8) as response:
                body = response.read(4*1024*1024+1)
                if len(body) > 4*1024*1024:
                    raise ValueError('management response too large')
                return json.loads(body)
        except HTTPError as error:
            error.close()
            if error.code == 401:
                self.cookies.clear()
            # Some native builds expose routing through /api/groups only.
            if error.code == 404 and path in ('/api/routing','/api/usage/quotas'):
                return [] if path.endswith('quotas') else {}
            raise ManagementHTTPError(error.code) from None


def empty_groups(policy=None):
    policy = json.loads(POLICY.read_bytes()) if policy is None else policy
    orders = {row['id']: row['order'] for row in policy['fallbackPolicies']}
    declared = {row['id']:row['members'] for row in policy['routingGroups']}
    groups = {}
    if set(orders) != set(declared) or set(declared) != {TIERS[t]['magpieRouteGroup'] for t in FALLBACKS}:
        raise ValueError('five Magpie groups required; Gemini must use T3 Code ACP')
    for tier, models in FALLBACKS.items():
        gid = TIERS[tier]['magpieRouteGroup']
        order = orders[gid]
        if (len(order) != 3 or len(set(order)) != 3 or order != declared[gid] or any(
                member_identity(member)[0] != model or member_identity(member)[1] not in (None, effort)
                for member,(model,effort) in zip(order,models))):
            raise ValueError('invalid fallback membership or priority')
        groups[gid] = dict(tier=wire_tier(tier), difficultyRole=tier, activeMember=None, status='unknown', members={
            m:dict(status='unknown',cooldownUntil=0,failures=0,slowSamples=0,latencyMs=None,
                   rateLimited=False,quotaExhausted=False) for m in order})
    return groups


def quota_ratio(sample):
    value = sample.get('utilizationRatio')
    if type(value) in (int, float) and 0 <= value <= 1:
        return value
    limit, remaining = sample.get('limit'), sample.get('remaining')
    if type(limit) in (int,float) and type(remaining) in (int,float) and limit > 0 and 0 <= remaining <= limit:
        return 1 - remaining / limit
    used = sample.get('used')
    if type(used) in (int,float) and 0 <= used <= 100:
        return used if used <= 1 else used / 100
    return None


class MagpieAutoRouter:
    def __init__(self, store, fetch, cooldown=900, latency=15000, clock=time.time, policy=None, watermark=0.85):
        if not 0.75 <= watermark <= 1:
            raise ValueError("invalid quota watermark")
        self.watermark = watermark
        self.store, self.fetch, self.clock = store, fetch, clock
        self.cooldown, self.latency = cooldown, latency
        self.groups = empty_groups(policy)
        saved = store.get().get('magpieAutoRouting', {}).get('groups', {})
        for gid, group in self.groups.items():
            if set(saved.get(gid, {}).get('members', {})) == set(group['members']):
                for member in group['members']:
                    group['members'][member].update(saved[gid]['members'][member])
                group['activeMember'] = saved[gid]['activeMember']
        self.mutex = threading.RLock()
        self.refresh_at = 0

    @classmethod
    def configured(cls, store, cooldown):
        url = os.getenv('OMNI_MAGPIE_ADMIN_URL') or os.getenv('OMNI_MAGPIE_URL')
        if url:
            parts = urlsplit(url)
            origin = os.getenv('OMNI_MAGPIE_ADMIN_URL') or f'{parts.scheme}://{parts.netloc}'
            policy_path = os.environ.get('OMNI_MAGPIE_ROUTE_POLICY')
            policy = json.loads(Path(policy_path).read_bytes()) if policy_path else None
            return cls(store, AdminSession(origin), cooldown, policy=policy, watermark=float(os.getenv("OMNI_QUOTA_WATERMARK", "0.85")))
        return None

    def publish(self, gid, before, reason):
        group = self.groups[gid]
        active = next((m for m,h in group['members'].items() if h['status']=='healthy'), None)
        previous = before['activeMember']
        members = group['members']
        # Preserve priority recovery after cooldown; avoid bouncing back to a hot primary.
        hot = lambda m: m in members and (members[m].get('utilizationRatio') or 0) >= self.watermark
        if hot(active) or (hot(previous) and members[previous]['status'] == 'healthy'):
            low = [m for m,h in members.items() if h['status']=='healthy' and h.get('utilizationRatio') is not None
                   and h['utilizationRatio'] < 0.75]
            if low:
                active = previous if previous in low else low[0]
                reason = 'proactive_quota_watermark'
            elif previous in members and members[previous]['status']=='healthy':
                active = previous
        status = 'ready' if active else 'degraded-waiting'
        # Only weak lanes may borrow upwards. Strong lanes always wait on exhaustion.
        role = group['difficultyRole']
        if not active and role in ('fast_triage', 'medium_daily'):
            upper = self.groups[TIERS['medium_review']['magpieRouteGroup']]
            active = upper['activeMember']
            if active:
                status = 'fallback-medium'
        group.update(activeMember=active, status=status)
        if group != before:
            changed = before['activeMember'] != active
            self.store.append('route_switch' if changed else 'route_health', gid,
                              dict(group=group,oldMember=before['activeMember'],newMember=active,reason=reason))
            if changed and role == 'medium_review':
                for weak in ('fast_triage', 'medium_daily'):
                    weak_gid = TIERS[weak]['magpieRouteGroup']
                    if self.groups[weak_gid]['status'] != 'unknown':
                        self.publish(weak_gid,deepcopy(self.groups[weak_gid]),reason)

    def refresh(self, force=False):
        with self.mutex:
            now = self.clock()
            if not force and now < self.refresh_at:
                return
            try:
                state = self.fetch('/api/state')
                native = self.fetch('/api/groups')['groups']
                routing = self.fetch('/api/routing')
                usage = self.fetch('/api/usage')
                quotas = self.fetch('/api/usage/quotas')
                ratios = {}
                for quota in quotas:
                    values = [quota_ratio(w) for w in [quota, *(quota.get('windows') or [])]]
                    values = [v for v in values if v is not None]
                    if values:
                        key = quota.get('member') or quota['provider']
                        ratios[key] = max(ratios.get(key, 0), *values)
                exhausted = {q['provider'] for q in quotas if any(
                    isinstance(w.get('remaining'),(int,float)) and w['remaining'] <= 0
                    for w in q.get('windows') or [])}
                if not all(isinstance(v,dict) for v in (state,routing,usage)) or not isinstance(native,list):
                    raise ValueError('invalid management response')
                records = {r.get('ref',r['id']).removeprefix('group/'):r for r in native}
                records.update({r['id']:r for r in native})
            except (RouteWaiting, OSError, ValueError, KeyError, TypeError):
                for gid,group in self.groups.items():
                    before = deepcopy(group)
                    for h in group['members'].values():
                        if h['status'] != 'cooldown':
                            h['status'] = 'unknown'
                    self.publish(gid,before,'management-unavailable')
                raise RouteWaiting('management unavailable') from None
            deadline = now + 15
            for gid,group in self.groups.items():
                before = deepcopy(group)
                row = records.get(gid,{})
                info = {v['id']:v for v in row.get('memberInfo',[])}
                reason = 'health-probe'
                for member,h in group['members'].items():
                    item = info.get(member,{})
                    stats = {**usage.get('members',{}).get(member,{}), **routing.get('members',{}).get(member,{})}
                    values = [quota_ratio(stats), ratios.get(member), ratios.get(member.split('/')[0])]
                    h['utilizationRatio'] = max((v for v in values if v is not None), default=None)
                    if h['cooldownUntil'] > now:
                        deadline = min(deadline,h['cooldownUntil'])
                        continue
                    available = (member in row.get('members',[]) and not row.get('disabled') and
                                 member not in row.get('off',[]) and item.get('ready') is True and not item.get('providerOff'))
                    h.update(status='healthy' if available else 'unknown',cooldownUntil=0,
                             quotaExhausted=stats.get('quotaExhausted') is True or member.split('/')[0] in exhausted, rateLimited=stats.get('statusCode')==429)
                    if isinstance(stats.get('consecutiveFailures'),int):
                        h['failures'] = max(0,stats['consecutiveFailures'])
                    if isinstance(stats.get('latencyMs'),int):
                        h['latencyMs'] = stats['latencyMs']
                        h['slowSamples'] = h['slowSamples']+1 if h['latencyMs']>self.latency else 0
                    trigger = self.trigger(h)
                    if trigger:
                        if member == before['activeMember']:
                            reason = trigger
                        self.cool(h,now)
                        deadline = min(deadline,h['cooldownUntil'])
                self.publish(gid,before,reason)
            self.refresh_at = deadline

    @staticmethod
    def trigger(h):
        if h['rateLimited']: return '429'
        if h['quotaExhausted']: return 'quota-exhausted'
        if h['failures'] >= 2: return 'service-error'
        if h['slowSamples'] >= 2: return 'high-latency'
        return None

    def cool(self, health, now):
        health.update(status='cooldown',cooldownUntil=now+self.cooldown,failures=0,slowSamples=0)

    def select(self,tier):
        tier = canonical_tier(tier)
        if tier == 'orchestration':
            raise ValueError('Gemini requires T3 Code ACP')
        with self.mutex:
            self.refresh()
            gid = TIERS[tier]['magpieRouteGroup']
            member = self.groups[gid]['activeMember']
            if not member:
                raise RouteWaiting('degraded-waiting')
            return member

    def observe(self,tier,member,code,ms):
        with self.mutex:
            tier = canonical_tier(tier)
            if tier == 'orchestration':
                raise ValueError('Gemini requires T3 Code ACP')
            gid = TIERS[tier]['magpieRouteGroup']
            group = self.groups[gid]
            before = deepcopy(group)
            h = group['members'][member]
            if h['status'] != 'healthy': return
            h.update(rateLimited=code==429,quotaExhausted=code==402,latencyMs=ms,
                     failures=h['failures']+1 if code==0 or code>=500 else 0,
                     slowSamples=h['slowSamples']+1 if ms>self.latency else 0)
            reason = self.trigger(h)
            if reason:
                self.cool(h,self.clock())
                self.refresh_at = min(self.refresh_at,h['cooldownUntil'])
            self.publish(gid,before,reason or 'request')

    def served_tier(self,requested,member):
        role = canonical_tier(requested)
        if role == 'orchestration':
            raise ValueError('Gemini requires T3 Code ACP')
        if member in self.groups[TIERS[role]['magpieRouteGroup']]['members']:
            return requested if requested in TIERS else role
        if role in ('fast_triage', 'medium_daily') and member in self.groups[TIERS['medium_review']['magpieRouteGroup']]['members']:
            return 'medium' if requested == 'fast' else 'medium_review'
        raise RouteWaiting('member outside approved route; downgrade forbidden')

    def invoke(self,tier,send):
        tried = set()
        while True:
            member = self.select(tier)
            if member in tried:
                raise RouteWaiting('route exhausted')
            tried.add(member)
            actual_tier = self.served_tier(tier,member)
            start = time.monotonic()
            try:
                result = send(member)
            except (HTTPError,URLError,TimeoutError,ConnectionError) as error:
                code = getattr(error,'code',0)
                if isinstance(error,HTTPError):
                    error.close()
                self.observe(actual_tier,member,code,round(1000*(time.monotonic()-start)))
                if self.select(tier) == member:
                    raise
            else:
                self.observe(actual_tier,member,200,round(1000*(time.monotonic()-start)))
                return result
