"""Scheduled runner boundaries and public summary regression tests."""
import contextlib
import io
import json
import os
from pathlib import Path
import sys
import tempfile
import unittest
from unittest.mock import MagicMock, patch

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT/'automation/omni-loop'))
import loop_runner as runner
from store import Store


class ScheduledRunnerTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.store = Store(Path(self.temp.name)/'state')

    def invoke(self, flags, tick=None, failure=None):
        out, err = io.StringIO(), io.StringIO()
        engine = MagicMock(tick_errors=[])
        engine.tick.side_effect = failure or tick
        engine.tick.return_value = 0
        with patch.object(sys, 'argv', ['runner', '--state', str(self.store.dir), *flags]), \
             patch.object(runner, 'Store', return_value=self.store), \
             patch.object(runner, 'Loop', return_value=engine) as loop, \
             patch.object(runner, 'GitHub') as github, patch.object(runner, 'ModelExecutor'), \
             patch.object(runner, 'Deployment'), patch.dict(os.environ, OMNI_REPOSITORY='repo/example'), \
             contextlib.redirect_stdout(out), contextlib.redirect_stderr(err):
            code = runner.main()
        return code, out.getvalue(), err.getvalue(), loop, github

    def test_mirror_bypasses_clients_config_lock_and_tick(self):
        with patch.object(runner, 'replicate') as mirror, patch.object(runner, 'read', side_effect=AssertionError), \
             patch.object(runner, 'lock', side_effect=AssertionError):
            code, out, _, loop, github = self.invoke(['--mirror-only', '--config', 'missing.invalid'])
        mirror.assert_called_once_with(self.store)
        loop.assert_not_called()
        github.assert_not_called()
        self.assertIsNone(code)
        self.assertEqual(out, '')

    def test_mirror_retries_after_failure_every_two_seconds(self):
        with patch.object(runner, 'mirror_sync', side_effect=[RuntimeError('https://secret.example.invalid'), None]) as sync, \
             patch.object(runner.time, 'sleep', side_effect=[None, KeyboardInterrupt]) as sleep, \
             contextlib.redirect_stderr(io.StringIO()) as err:
            with self.assertRaises(KeyboardInterrupt): runner.replicate(self.store)
        self.assertEqual(sync.call_count, 2)
        self.assertEqual(sleep.call_args_list[0].args, (2,))
        self.assertNotIn('secret.example', err.getvalue())

    def test_summary_stdout_one_json_and_maintenance_is_no_change(self):
        def tick():
            print('dependency output')
            self.store.append('decision', 'probe', dict(status='finished',tier='fast',durationMs=0))
            return 0
        code, out, err, _, _ = self.invoke(['--once', '--summary'], tick)
        self.assertEqual(code, 0)
        self.assertEqual(len(out.splitlines()), 1)
        self.assertEqual(json.loads(out)['result'], 'no-change')
        self.assertIn('dependency output', err)

    def test_summary_counts_only_current_tick_and_deduplicates(self):
        self.store.append('pr', 'old', dict(status='circuit-open', ci='green'))
        before = self.store.cursor()
        for _ in range(2):
            self.store.append('pr', 'new', dict(ci='green', mergeSha='a'*40))
            self.store.append('deploy', 'new', dict(status='healthy', node='aliyun-primary', service='t3', revision='a'*40))
        result = runner.tick_summary(self.store, before, 2)
        self.assertEqual((result['candidates'],result['ci'],result['merged'],result['deployed']), (2,1,1,1))
        self.assertTrue(result['circuitOpen'])
        self.assertEqual(result['circuitOpenCount'], 1)
        self.assertEqual(result['result'], 'success')

    def test_summary_batches_and_private_diagnostics_are_categories(self):
        before = self.store.cursor()
        for i in range(130):
            self.store.append('pr', str(i), dict(diagnostic='https://private.example.invalid/token/path'))
        result = runner.tick_summary(self.store, before)
        self.assertEqual(result['result'], 'failed')
        self.assertEqual(result['errorCategories'], ['runtime'])
        self.assertNotIn('example.invalid', json.dumps(result))

    def test_summary_failures_do_not_expose_exception_messages_or_names(self):
        private = type('SensitivePrivateName', (Exception,), {})
        for exc, category in [(PermissionError('C:/private/path'), 'permission'),
                              (ValueError('token=private'), 'configuration'),
                              (ConnectionError('https://private.example.invalid'), 'network'),
                              (private('private'), 'runtime')]:
            code, out, err, _, _ = self.invoke(['--once', '--summary'], failure=exc)
            self.assertEqual(code, 1)
            self.assertEqual(json.loads(out)['errorCategories'], [category])
            self.assertNotIn('private', out+err)
            self.assertNotIn('SensitivePrivateName', out+err)

    def test_summary_including_failures_is_captured_while_tick_lock_is_held(self):
        original = runner.lock
        held = []
        @contextlib.contextmanager
        def tick_lock(path):
            with original(path):
                held.append(True)
                try: yield
                finally: held.pop()
        original_summary = runner.tick_summary
        def summary(*args, **kwargs):
            self.assertEqual(held, [True])
            return original_summary(*args, **kwargs)
        with patch.object(runner,'lock',side_effect=tick_lock), patch.object(runner,'tick_summary',side_effect=summary):
            code,out,_,_,_ = self.invoke(['--once','--summary'],failure=ConnectionError('private'))
        self.assertEqual(code,1)
        self.assertEqual(json.loads(out)['errorCategories'],['network'])

    def test_summary_reports_config_failure(self):
        code, out, _, _, _ = self.invoke(['--once','--summary','--config','missing.invalid'])
        self.assertEqual(code, 1)
        self.assertEqual(json.loads(out)['errorCategories'], ['configuration'])

    def test_cli_rejects_incompatible_modes(self):
        for flags in (['--summary'], ['--mirror-only','--once'], ['--mirror-only','--accept-dsh-receipt','cloud']):
            with patch.object(sys,'argv',['runner',*flags]), contextlib.redirect_stderr(io.StringIO()):
                with self.assertRaises(SystemExit) as exc: runner.main()
            self.assertEqual(exc.exception.code, 2)

    def test_discovery_partial_failure_is_not_hidden(self):
        engine = object.__new__(runner.Loop)
        engine.s, engine.git, engine.auto_router = self.store, MagicMock(), None
        engine.workflows = MagicMock()
        engine.guard = dict(maxRepairs=3, cooldownSeconds=10)
        row = dict(key='test',repo='owner/repo',number=1,project='t3code',branch='main',fork='owner/repo',head='a'*40,base='b'*40,mergeSha='a'*40)
        self.store.append('pr','test',row)
        engine.git.discover.side_effect = ConnectionError('private')
        engine.process = MagicMock()
        with contextlib.redirect_stderr(io.StringIO()): self.assertEqual(engine.tick(), 1)
        result = runner.tick_summary(self.store,self.store.cursor(),categories=engine.tick_errors)
        self.assertEqual(result['errorCategories'], ['network'])
        self.assertEqual(result['result'], 'failed')
