#!/usr/bin/env python3
"""Offline deployment contract checks. Does not start services or contact a host."""
import argparse
import configparser
import json
from pathlib import Path
import re
import shlex
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[2]
CLOUD = ROOT / 'deploy/cloud'


def require(condition, message):
    if not condition:
        raise ValueError(message)


def text(path):
    return path.read_text(encoding='utf-8')


def lines(path):
    return ' '.join(' '.join(line.partition('#')[0].split()) for line in text(path).splitlines()).split()


def pairs(items):
    value = dict(items)
    require(len(items) == len(value), 'Duplicate JSON field')
    return value


def check(cloud):
    configs = {p.relative_to(cloud).as_posix(): json.loads(text(p), object_pairs_hook=pairs)
               for p in cloud.rglob('*.json')}
    contract = configs['gateway/ports.json']
    bind, ports = contract['listen'], contract['ports']
    require(bind == '127.0.0.1' and ports['edge'] == 443 and ports['magpieWeb'] == 3426, 'Gateway boundary')
    require(set(ports) == {'edge','magpieTLS','magpieWeb','magpieLocalWeb','magpieInference','dshWeb','dshLink','t3Web','t3Link','taskPush','loopStatusPort','loopTLS'} and
            all(type(p) == int and 0 < p < 65536 for p in ports.values()) and
            len(set(ports.values())) == len(ports), 'Invalid or conflicting port')
    # Parse the whole small stream configuration. Extra listeners, default fallthrough,
    # SSL termination and HTTP directives cannot hide next to the expected map.
    expected = f'''stream {{ map $ssl_preread_server_name $omni_backend {{ default unix:/run/nginx-omni-reject.sock;
        magpie.example.invalid {bind}:{ports['magpieTLS']}; dsh.example.invalid {bind}:{ports['dshLink']};
        loop.example.invalid {bind}:{ports['loopTLS']}; t3.example.invalid {bind}:{ports['t3Link']}; }} server {{ listen unix:/run/nginx-omni-reject.sock; return ""; }}
        server {{ listen 443; ssl_preread on; proxy_connect_timeout 5s; proxy_timeout 1h; proxy_pass $omni_backend; }} }}'''
    require(lines(cloud/'gateway/nginx-omni-sni.conf.example') == expected.split(), 'SNI passthrough contract')
    caddy = f'''{{ admin off auto_https off }} https://magpie.example.invalid:{ports['magpieTLS']} {{ bind {bind}
        tls /etc/omni/tls/server.crt /etc/omni/tls/server.key {{ client_auth {{ mode require_and_verify
        trust_pool file /etc/omni/tls/device-ca.crt }} }} handle_path /omni-magpie/* {{
        reverse_proxy {bind}:{ports['magpieWeb']} }} handle_path /local-magpie/* {{
        reverse_proxy {bind}:{ports['magpieLocalWeb']} }} @web path / /api/* /assets/* handle @web {{
        reverse_proxy {bind}:{ports['magpieWeb']} }} handle {{ respond 404 }} }}'''
    caddy += f""" https://loop.example.invalid:{ports['loopTLS']} {{ bind {bind}
        tls /etc/omni/tls/server.crt /etc/omni/tls/server.key handle /api/v1/loop/* {{
        reverse_proxy {bind}:{ports['loopStatusPort']} {{ flush_interval -1 }} }} handle {{ respond 404 }} }}"""
    require(json.loads(text(ROOT/'automation/omni-loop/config.example.json'))['loopStatusPort']==ports['loopStatusPort'], 'Loop status port')
    require(lines(cloud/'gateway/Caddyfile.omni.example') == caddy.split(), 'Magpie mTLS proxy contract')
    for name in ('dsh','t3'):
        config = configs[f'{name}/plugin-config.example.json']
        require(config['host'] == bind and config['port'] == ports[name+'Link'] and
                config['tunnels'] == [f'https://{name}.example.invalid'] and config['terminal'] is False and
                config['taskSync']['role'] == 'cloud', 'Mobile Link listener or role')
    family = configs['t3/family-route.example.json']
    require(family['role'] == 'local' and family['peer']['role'] == 'cloud' and
            family['peer']['hosts'] == ['t3.example.invalid:443'] and
            re.fullmatch(r'[\w-]{43}', family['peer']['fingerprint']), 'T3 peer advertisement')
    import runpy
    policy = configs['magpie/policy.example.json']
    require(runpy.run_path(str(cloud/'magpie/magpie-config-sync.py'))['project'](policy) == policy, 'Policy example')
    sys.path.insert(0,str(ROOT/'automation/omni-loop'))
    from magpie_brain import validate_bindings
    validate_bindings(configs["magpie/brain-bindings.example.json"])
    from magpie_router import empty_groups
    from contracts import TIERS, TIER_ORDER, FALLBACKS, validate_routing, member_identity
    routes = json.loads(text(ROOT/'automation/omni-loop/config.example.json'))['routing']
    validate_routing(routes)
    require(set(routes) == set(TIER_ORDER), 'Six model roles')
    template = configs['magpie/loop-routing-groups.example.json']
    project = runpy.run_path(str(cloud/'magpie/magpie-config-sync.py'))['project']
    require(template == project(template), 'Routing group privacy projection')
    groups = {r['id']:r for r in template['routingGroups']}
    orders = {r['id']:r['order'] for r in template['fallbackPolicies']}
    require({gid:list(g['members']) for gid,g in empty_groups(template).items()} == orders, 'Auto-router failover order')
    repo_config = json.loads(text(ROOT/'automation/omni-loop/config.example.json'))['workflowRepositories']['default']
    require(bool(repo_config['scope']) and (ROOT/'automation/omni-loop/workflow_checks.py').is_file(), 'Trusted workflow verification adapter')
    prefs = {r['agent']:r['models'] for r in template['agentModelPreferences']}
    providers = {r['id'] for r in template['providers']}
    require(set(groups)==set(orders)=={TIERS[t]['magpieRouteGroup'] for t in FALLBACKS}, 'Routing groups')
    require(prefs['orchestration']==['t3code-gemini-acp/gemini-4-neon'], 'Gemini ACP preference')
    require(all('gemini' not in m.lower() for row in groups.values() for m in row['members']), 'No Gemini relay')
    for tier,models in FALLBACKS.items():
        route = routes[tier]
        gid = route['magpieRouteGroup']
        members = groups[gid]['members']
        require(groups[gid]['routing']=='ordered' and members==orders[route['failoverGroup']]
                and len(set(members))==len(members)==3 and prefs[tier]==['group/'+gid]
                and all(m.partition('/')[0] in providers for m in members)
                and tuple(member_identity(m)[0] for m in members)==tuple(m[0] for m in models),
                'Tier failover mapping')
    services = {'magpie-cloud': ('magpie-cloud','magpieWeb'), 'dsh-cloud':('dsh-cloud','dshWeb'),
                't3-cloud':('t3-cloud','t3Web'), 'dsh-portable-steps':('dsh-cloud',None),
                't3-worker-ssh-mux':('t3-cloud',None), 'dsh-task-push':('dsh-push',None)}
    for name in ('omni-loop-runner','omni-loop-once','omni-loop-mirror','omni-loop-state','omni-bark-digest'):
        services[name] = ('omni-loop',None)
    units = sorted(p for p in cloud.rglob('*') if p.name.endswith(('.service.example','.service')))
    require(len(units) == len(services) and {p.name.split('.')[0] for p in units} == services.keys(), 'Service inventory')
    for unit in units:
        ini = configparser.ConfigParser(interpolation=None, strict=False)
        ini.optionxform = str
        ini.read_string(text(unit))
        svc = ini['Service']; name = unit.name.split('.')[0]; user, port = services[name]
        require(svc['User'] == svc['Group'] == user and svc['UMask'] == '0077' and svc['NoNewPrivileges'] == 'yes'
                and svc['ProtectSystem'] == 'strict' and svc['CapabilityBoundingSet'] == '', 'Service privilege: ' + name)
        args = shlex.split(svc['ExecStart'])
        if name in ('omni-loop-once','omni-loop-mirror'):
            flags = ['--once','--summary'] if name == 'omni-loop-once' else ['--mirror-only']
            require(args == ['/usr/bin/python3','/opt/omni/automation/omni-loop/loop_runner.py',*flags], 'Loop execution mode: ' + name)
            require(svc['WorkingDirectory']=='/var/lib/omni-loop' and svc['ProtectHome']=='yes'
                    and svc['PrivateTmp']=='yes', 'Loop sandbox: ' + name)
            if name == 'omni-loop-once':
                require(svc['Type']=='oneshot' and svc['RuntimeDirectory']=='omni-loop-once'
                        and svc['RuntimeDirectoryMode']=='0700' and svc['RuntimeDirectoryPreserve']=='yes'
                        and svc['StandardOutput']=='file:/run/omni-loop-once/summary.json'
                        and svc['TimeoutStartSec']=='infinity' and 'Restart' not in svc,
                        'Loop summary lifecycle')
            else:
                require(svc['EnvironmentFile']=='-/etc/omni-loop/omni-loop-mirror.env'
                        and svc['Restart']=='on-failure', 'Mirror credential isolation')
        elif name == 'magpie-cloud':
            require(args == ['/usr/bin/env', f"MAGPIE_ADDR={bind}:{ports['magpieInference']}",
                             '/opt/magpie-cloud/bin/magpie','web','--gateway','--no-open','--addr',
                             f"{bind}:{ports['magpieWeb']}"], 'Magpie inference and web listeners')
            require(svc['EnvironmentFile'] == '/etc/magpie-cloud/magpie.env' and svc['StandardOutput'] == 'null', 'Magpie startup credentials')
        elif port:
            for opt, val in [('--host', bind), ('--port', str(ports[port]))]:
                require(args.count(opt) == 1 and args[args.index(opt)+1] == val, 'Service listener: ' + name)
        elif name == 'dsh-portable-steps':
            require(svc['PrivateNetwork'] == 'yes' and '--worker' in args, 'Portable worker boundary')
        elif name == 't3-worker-ssh-mux':
            require(args[0] == '/usr/bin/ssh' and '-fNT' in args and not any(a.startswith(('-L','-R','-D','-g')) for a in args), 'SSH mux forwarding')
        elif name == 'dsh-task-push':
            relay = text(cloud/'dsh/task-push/relay.mjs')
            require(args[-1] == '/opt/dsh-push/relay.mjs' and re.findall(r"\.listen\(\s*(\d+),\s*'([^']+)',?\s*\)", relay) == [(str(ports['taskPush']), bind)], 'Task push listener')
    print(f'{len(ports)} distinct ports, {len(units)} sandboxed units, {len(configs)} JSON contracts, 4 SNI routes')


def main():
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument('--self-test', action='store_true', required=True)
    cli.parse_args()
    check(CLOUD)
    subprocess.run(['node', str(ROOT/'scripts/check-privacy.mjs')], cwd=ROOT, check=True)
    print('omni deployment contracts OK')


if __name__ == '__main__':
    try:
        main()
    except (ValueError, OSError, KeyError, IndexError, configparser.Error, subprocess.SubprocessError) as err:
        sys.exit('Deployment check failed: ' + (str(err) if type(err) is ValueError else type(err).__name__))
