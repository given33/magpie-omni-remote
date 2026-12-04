import contextlib
import copy
import io
import json
import os
from pathlib import Path
import runpy
import shutil
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[2]
CLOUD = ROOT / 'deploy/cloud'
SYNC = CLOUD / 'magpie/magpie-config-sync.py'
VERIFY = CLOUD / 'verify-omni-stack.py'


class DeploymentTests(unittest.TestCase):
    def setUp(self):
        base = ROOT / '.build'
        base.mkdir(exist_ok=True)
        temp = tempfile.TemporaryDirectory(dir=base)
        self.addCleanup(temp.cleanup)
        self.work = Path(temp.name)
        self.source = self.work / 'source.json'
        self.dest = self.work / 'policy.json'
        self.data = json.loads((CLOUD/'magpie/policy.example.json').read_bytes())
        self.save()

    def save(self):
        self.source.write_text(json.dumps(self.data), encoding='utf8')

    def sync(self, *flags, expect='absent'):
        return subprocess.run([sys.executable, str(SYNC), 'sync', '--source', str(self.source), '--policy',
                               str(self.dest), '--expect', expect, *flags], capture_output=True, text=True)

    def test_sync_roundtrip(self):
        result = self.sync()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(json.loads(self.dest.read_bytes()), self.data)
        rev = result.stdout.split()[1]
        self.assertRegex(rev, r'^[0-9a-f]{64}$')
        self.data['maskingRules'][0]['enabled'] = False
        self.save()
        self.assertEqual(self.sync(expect=rev).returncode, 0)
        self.assertEqual(json.loads(self.dest.read_bytes()), self.data)

    def test_loop_policy_member_effort_roundtrip(self):
        self.data=json.loads((CLOUD/'magpie/loop-routing-groups.example.json').read_bytes())
        self.save()
        result=self.sync()
        self.assertEqual(result.returncode,0,result.stderr)
        self.assertEqual(json.loads(self.dest.read_bytes()),self.data)
        self.assertTrue(any(':xhigh' in m for row in self.data['routingGroups'] for m in row['members']))
        api=runpy.run_path(str(SYNC))
        for value in ('provider/model:bogus','provider/model:xhigh:high'):
            with self.assertRaises(ValueError): api['identifier'](value)

    def test_recursive_secret_stripping(self):
        clean = copy.deepcopy(self.data)
        marker = 'test-private-placeholder'
        sensitive = dict.fromkeys(('api_key','apiKey','secret','token','password','cookie','authorization',
                                   'private_key','client_secret','otherHeaders'), marker)
        self.data['vault'] = sensitive
        for rows in clean:
            self.data[rows][0].update(sensitive, nested={'keys':[sensitive]})
        self.save()
        result = self.sync()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(json.loads(self.dest.read_bytes()), clean)
        self.assertNotIn(marker, result.stdout + result.stderr + self.dest.read_text())

    def test_unsafe_url_or_wrong_field_type_refused(self):
        for u in ('https://' + 'test-user:test-private-placeholder@provider.example.invalid/v1',
                  'https://provider.example.invalid/v1?token=test-private-placeholder',
                  'https://provider.example.invalid/v1#auth','https://provider.example.invalid/%2fprivate',
                  'https://provider.example.invalid/path/opaque', {'secret':'placeholder'}):
            with self.subTest(u=type(u).__name__):
                self.data['providers'][0]['baseURL'] = u
                self.save()
                result = self.sync()
                self.assertNotEqual(result.returncode, 0)
                self.assertFalse(self.dest.exists())
                self.assertNotIn('test-private-placeholder', result.stderr)

    def test_conflict_preserves_both_inputs(self):
        initial = self.sync(); self.assertEqual(initial.returncode, 0)
        baseline = initial.stdout.split()[1]
        self.data['routingGroups'][0]['routing'] = 'balanced'
        self.dest.write_text(json.dumps(self.data), encoding='utf8')
        before = self.dest.read_bytes()
        result = self.sync(expect=baseline)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn('conflict', result.stderr)
        self.assertEqual(self.dest.read_bytes(), before)

    def test_full_configuration_never_overwritten(self):
        local = dict(self.data, vault={'cookie':'placeholder'})
        self.dest.write_text(json.dumps(local), encoding='utf8')
        self.assertNotEqual(self.sync().returncode, 0)
        self.assertEqual(json.loads(self.dest.read_bytes()), local)

    def test_dry_run_no_disk_writes(self):
        before = {p.name:p.read_bytes() for p in self.work.iterdir()}
        result = self.sync('--dry-run')
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual({p.name:p.read_bytes() for p in self.work.iterdir()}, before)
        self.assertEqual(result.stdout.split()[1], self.sync().stdout.split()[1])

    def test_writers_exclude_each_other(self):
        lock = self.dest.with_suffix('.json.lock')
        lock.touch()
        self.assertNotEqual(self.sync().returncode, 0)
        self.assertTrue(lock.is_file())
        self.assertFalse(self.dest.exists())

    def test_ssh_push_pull_via_fixed_receiver(self):
        # Replace only the SSH process. Real CLI projection, wire JSON, server, CAS and pull apply run.
        api = runpy.run_path(str(SYNC))
        self.data['vault'] = {'secret':'placeholder'}
        self.save()
        peer_policy = self.work/'peer.json'
        runner = subprocess.run
        def transport(cmd, input, stdout, **kwargs):
            self.assertEqual(cmd[-1], 'magpie-policy-v1')
            for flag in ('StrictHostKeyChecking=yes','BatchMode=yes','ClearAllForwardings=yes','ForwardAgent=no'):
                self.assertIn(flag, cmd)
            self.assertNotIn(b'vault', input)
            return runner([sys.executable, str(SYNC), 'serve', '--policy', str(peer_policy)], input=input,
                          env={**os.environ,'SSH_ORIGINAL_COMMAND':cmd[-1]}, stdout=stdout, **kwargs)
        auth = ['--peer','sync.example.invalid','--known-hosts',str(self.source),'--identity',str(self.source)]
        for cmd in (['push','--source',str(self.source)], ['pull','--policy',str(self.dest)]):
            with patch.object(sys,'argv',[str(SYNC),*cmd,*auth,'--expect','absent']), patch.object(subprocess,'run',transport), contextlib.redirect_stdout(io.StringIO()):
                api['main']()
        self.assertEqual(self.dest.read_bytes(), peer_policy.read_bytes())
        self.assertNotIn(b'vault', self.dest.read_bytes())

    def test_self_test(self):
        result = subprocess.run([sys.executable, str(VERIFY), '--self-test'], capture_output=True, text=True)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn('omni deployment contracts OK', result.stdout)

    def test_detects_deployment_drift(self):
        verify = runpy.run_path(str(VERIFY))['check']
        for file,old,new in [('gateway/ports.json','13082','13081'),('t3/t3-cloud.service.example','User=t3-cloud','User=root'),
                             ('gateway/nginx-omni-sni.conf.example','ssl_preread on','ssl_preread off'),
                             ('dsh/plugin-config.example.json','127.0.0.1','203.0.113.10')]:
            with self.subTest(file=file):
                cloud = self.work/'cloud'
                shutil.copytree(CLOUD, cloud, dirs_exist_ok=True)
                path = cloud/file
                path.write_text(path.read_text(encoding='utf8').replace(old,new), encoding='utf8')
                with self.assertRaises(ValueError):
                    verify(cloud)


if __name__ == '__main__':
    unittest.main()
