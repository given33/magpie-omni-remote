"""Fixed SSH helper and service contract counterexamples."""
import contextlib
import copy
import io
import json
from pathlib import Path
import runpy
import shutil
import sys
import tempfile
import types
import unittest
from unittest.mock import MagicMock, mock_open, patch

ROOT = Path(__file__).resolve().parents[2]
CLOUD = ROOT/'deploy/cloud'


class TriggerTests(unittest.TestCase):
    def setUp(self):
        fcntl = types.ModuleType('fcntl')
        fcntl.flock, fcntl.LOCK_EX = MagicMock(), 2
        with patch.dict(sys.modules, fcntl=fcntl):
            self.api = runpy.run_path(str(CLOUD/'loop/trigger_once.py'))
        self.main = self.api['main']
        self.valid = dict(result='no-change',candidates=0,ci=0,merged=0,deployed=0,
                          circuitOpen=False,circuitOpenCount=0,errorCategories=[])

    def run_helper(self, value=None, rc=0, command='omni-loop-tick-v1', argv=None, raw=None, failure=None):
        raw = raw if raw is not None else json.dumps(value or self.valid).encode()
        out = io.StringIO()
        with patch.object(sys,'argv',argv or ['helper']), \
             patch.dict('os.environ',SSH_ORIGINAL_COMMAND=command), \
             patch('builtins.open',mock_open()), patch.object(Path,'unlink') as unlink, \
             patch.object(Path,'open',return_value=io.BytesIO(raw)), \
             patch('subprocess.run',side_effect=failure,return_value=types.SimpleNamespace(returncode=rc)) as run, \
             contextlib.redirect_stdout(out):
            result = self.main()
        return result, out.getvalue(), run, unlink

    def test_success_and_exact_command_and_sanitized_environment(self):
        code, out, run, unlink = self.run_helper()
        self.assertEqual(code,0)
        self.assertEqual(json.loads(out),self.valid)
        self.assertEqual(len(out.splitlines()),1)
        self.assertEqual(run.call_args.args[0],['/usr/bin/systemctl','start','omni-loop-once.service'])
        self.assertEqual(run.call_args.kwargs['env'],{'PATH':'/usr/bin:/bin','LANG':'C.UTF-8'})
        unlink.assert_called_once_with(missing_ok=True)

    def test_arguments_and_other_ssh_verbs_denied_without_starting(self):
        for kwargs in (dict(command='id'),dict(command=''),dict(argv=['helper','anything'])):
            code,out,run,unlink=self.run_helper(**kwargs)
            self.assertEqual(code,64)
            self.assertEqual(out,'')
            run.assert_not_called()
            unlink.assert_not_called()

    def test_service_failure_or_invalid_summary_fail_closed(self):
        invalid = []
        for fields in ({'extra':'https://private.example.invalid'}, {'candidates':True}, {'ci':-1},
                       {'result':'anything'}, {'circuitOpen':True}, {'errorCategories':['private']},
                       {'result':'failed'}, {'errorCategories':['runtime']}, {'circuitOpen':1}):
            invalid.append(dict(self.valid,**fields))
        for value in invalid:
            code,out,_,_=self.run_helper(value)
            self.assertEqual(code,1)
            self.assertEqual(json.loads(out)['errorCategories'],['trigger'])
            self.assertNotIn('private',out)
        code,out,_,_=self.run_helper(rc=1)
        self.assertEqual(code,1)
        self.assertEqual(json.loads(out)['result'],'failed')
        value=dict(self.valid,result='failed',errorCategories=['network'])
        code,out,_,_=self.run_helper(value,rc=1)
        self.assertEqual(code,1)
        self.assertEqual(json.loads(out),value)

    def test_missing_oversize_or_corrupt_output_never_replays_success(self):
        for kwargs in (dict(raw=b'['),dict(raw=b'x'*8193),dict(failure=OSError('private /path'))):
            code,out,_,unlink=self.run_helper(**kwargs)
            self.assertEqual(code,1)
            self.assertEqual(json.loads(out)['errorCategories'],['trigger'])
            self.assertNotIn('private',out)
            unlink.assert_called_once()


class ScheduledUnitTests(unittest.TestCase):
    def test_units_and_negative_contracts(self):
        api = runpy.run_path(str(CLOUD/'verify-omni-stack.py'))
        with tempfile.TemporaryDirectory() as tmp:
            cloud=Path(tmp)/'cloud'
            shutil.copytree(CLOUD,cloud)
            with contextlib.redirect_stdout(io.StringIO()): api['check'](cloud)
            for name,old,new in [('omni-loop-once','--once --summary','--once'),
                                 ('omni-loop-mirror','--mirror-only','--once'),
                                 ('omni-loop-once','RuntimeDirectoryMode=0700','RuntimeDirectoryMode=0755'),
                                 ('omni-loop-mirror','omni-loop-mirror.env','omni-loop-runner.env')]:
                path=cloud/'loop'/(name+'.service.example')
                original=path.read_text()
                path.write_text(original.replace(old,new))
                with self.assertRaises(ValueError): api['check'](cloud)
                path.write_text(original)

    def test_forced_command_and_no_argument_sudo_contract(self):
        authorized=(CLOUD/'loop/omni-loop-trigger.authorized_keys.example').read_text()
        sudo=(CLOUD/'loop/omni-loop-trigger.sudoers.example').read_text()
        self.assertTrue(authorized.startswith('restrict,command="/usr/bin/sudo -n /usr/local/sbin/omni-loop-trigger" '))
        self.assertIn('env_keep += "SSH_ORIGINAL_COMMAND"',sudo)
        self.assertIn('/usr/local/sbin/omni-loop-trigger ""',sudo)
        self.assertNotIn('ALL=(ALL)',sudo)
