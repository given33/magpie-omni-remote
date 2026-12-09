"""Lint repository Actions workflows and exercise offline CI helpers."""
from pathlib import Path
import re
import runpy
import subprocess
import sys
from tempfile import TemporaryDirectory

import yaml

ROOT = Path(__file__).resolve().parents[1]
POLICY = {
    'ci.yml': ({'push', 'pull_request', 'workflow_dispatch'}, {}),
    'ios-build.yml': ({'push', 'schedule', 'workflow_dispatch'}, {'release': {'contents': 'write'}}),
    'upstream-sync.yml': ({'schedule', 'workflow_dispatch'}, {
        'candidate': {'contents':'write','pull-requests':'write','issues':'write','actions':'write'},
    }),
}


class Loader(yaml.BaseLoader):
    """Keep Actions' `on` as a string and reject duplicate keys."""
    def construct_mapping(self, node, deep=False):
        result = super().construct_mapping(node, deep=deep)
        if len(result) != len(node.value):
            raise ValueError(f'duplicate YAML key on or after line {node.start_mark.line + 1}')
        return result


def require(condition, message):
    if not condition:
        raise ValueError(message)


def lint(path):
    flow = yaml.load(path.read_text('utf-8'), Loader=Loader)
    events, overrides = POLICY[path.name]
    require(isinstance(flow, dict) and isinstance(flow.get('on'), dict) and set(flow['on']) == events,
            f'{path.name}: unexpected triggers')
    require(flow.get('permissions') == {'contents': 'read'}, f'{path.name}: unexpected workflow permissions')
    jobs = flow.get('jobs')
    require(isinstance(jobs, dict) and jobs and overrides.keys() <= jobs.keys(), f'{path.name}: missing jobs')
    for name, job in jobs.items():
        label = f'{path.name}/{name}'
        require(job.get('permissions') == overrides.get(name), f'{label}: unexpected job permissions')
        require(job.get('runs-on') and isinstance(job.get('steps'), list) and job['steps'], f'{label}: invalid job')
        for step in job['steps']:
            if 'run' in step:
                require('${{' not in step['run'], f'{label}: use env for expressions in shell steps')
            if 'uses' in step:
                require(re.fullmatch(r'(?:actions/[\w-]+|ruby/setup-ruby|pnpm/action-setup)@[a-f0-9]{40}', step['uses']), f'{label}: unpinned action')
                if step['uses'].startswith('actions/checkout@'):
                    require(step.get('with', {}).get('persist-credentials') == 'false', f'{label}: checkout credentials')
    if path.name == 'ci.yml':
        require(any(s.get('run')=='python3 -m unittest discover -s automation/tests -v' for s in jobs['gates']['steps']), 'missing automation tests')
        require(flow['on']['push'].get('branches') == ['main'], f'{path.name}: push branch filter')
    if path.name == 'ios-build.yml':
        require(flow['on']['schedule']==[{'cron':'15 2 * * 0'}] and set(flow['on']['push'])=={'tags'}, 'weekly IPA without branch builds')
        require(flow['on']['push'].get('tags') == ['v*'] and jobs['build']['runs-on'] == 'macos-26', 'iOS triggers/runner')
        commands = '\n'.join(step.get('run', '') for step in jobs['build']['steps'])
        require('-workspace MagpieOmni.xcworkspace' in commands and '-project MagpieOmni.xcodeproj' not in commands, 'RN CocoaPods workspace required')
        require('IPHONEOS_DEPLOYMENT_TARGET=18.0' in commands and 'IPHONEOS_DEPLOYMENT_TARGET=17.0' not in commands, 'iOS 18 required')
        require('bundle exec pod install' in commands and 'scripts/prepare-t3-rn.mjs' in commands, 'RN preparation and Pods required')
        lock = __import__('json').loads((ROOT / 'scripts/t3-rn-lock.json').read_text('utf-8'))
        require(re.fullmatch(r'[a-f0-9]{40}', lock['commit']) is not None, 'RN source must use a fixed SHA')
        switch = flow['on']['workflow_dispatch']['inputs']['publish_release']
        require(switch.get('type') == 'boolean' and switch.get('default') == 'false', 'release opt-in')
        condition = ("(github.event_name == 'push' && startsWith(github.ref, 'refs/tags/v')) || "
                     "(github.event_name == 'workflow_dispatch' && inputs.publish_release == true)")
        require(jobs['release'].get('if') == condition and jobs['release'].get('needs') == 'build', 'release guard')
    if path.name == 'upstream-sync.yml':
        job = jobs['candidate']
        require(job['strategy']['matrix']['project']==['t3code','magpie','dsh','magpie-remote'], 'four independent projects')
        shell = job['steps'][-1]['run']
        for required in ('branch="upstream/$PROJECT"','--project "$PROJECT"','--head "$branch"','--label "$branch"','[upstream:$PROJECT]'):
            require(required in shell, 'isolated candidate contract')
    print(f'{path.name}: triggers, {len(jobs)} jobs, permissions, pinned actions and shell inputs OK')


def check_apple_selectors():
    apple = runpy.run_path(str(ROOT / 'scripts/select-apple-ci.py'))
    with TemporaryDirectory() as tmp:
        apps = Path(tmp)
        for name in ('26.9', '26.10', '26.12_beta', '27.0'):
            tool = apps / f'Xcode_{name}.app/Contents/Developer/usr/bin/xcodebuild'
            tool.parent.mkdir(parents=True)
            tool.touch()
        assert Path(apple['xcode'](apps)).name == 'Xcode_26.10.app'
    def device(kind, available, udid):
        return {'deviceTypeIdentifier': 'com.apple.CoreSimulator.SimDeviceType.' + kind,
                'isAvailable': available, 'udid': udid}
    prefix = 'com.apple.CoreSimulator.SimRuntime.'
    devices = {prefix + 'iOS-17-5': [device('iPhone-A', True, 'old')],
               prefix + 'iOS-26-2': [device('iPad-A', True, 'tablet'), device('iPhone-B', True, 'selected')],
               prefix + 'iOS-26-3': [device('iPhone-C', False, 'offline')],
               prefix + 'tvOS-26-4': [device('Apple-TV', True, 'tv')]}
    assert apple['simulator'](devices) == 'selected'
    try:
        apple['simulator']({})
    except ValueError:
        pass
    else:
        raise AssertionError('missing simulator should fail the build')
    print('Apple selectors: numeric Xcode ordering, iPhone runtime, availability and missing device OK')


if __name__ == '__main__':
    directory = ROOT / '.github/workflows'
    workflows = sorted([*directory.glob('*.yml'), *directory.glob('*.yaml')])
    require({p.name for p in workflows} == POLICY.keys(), 'expected three reviewed workflows')
    for workflow in workflows:
        lint(workflow)
    check_apple_selectors()
    subprocess.run([sys.executable, str(ROOT / 'scripts/check-upstream-sync.py'), '--offline-self-test'], check=True)
