"""Projection cache regressions: warm path, independent writers and interrupted publish."""
from datetime import datetime, timedelta, timezone
import json
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / 'omni-loop'))
from store import Store


class ProjectionCacheTests(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.store = Store(directory.name)

    def test_hot_path_and_scheduled_slot(self):
        now = datetime(2026, 1, 4, 2, 14, tzinfo=timezone.utc)
        with patch('store.utc', return_value=now):
            raw = self.store.snapshot_bytes()
            with patch('store.read', side_effect=AssertionError), patch('store.json.dumps', side_effect=AssertionError):
                self.assertIs(self.store.snapshot_bytes(), raw)
        with patch('store.utc', return_value=now + timedelta(minutes=1)):
            self.assertNotEqual(json.loads(raw)['nextIpaAt'], self.store.get()['nextIpaAt'])

    def test_independent_writer_and_interrupted_snapshot(self):
        self.store.snapshot_bytes()
        other = Store(self.store.dir)
        with patch('store.dump', side_effect=OSError):
            with self.assertRaises(OSError):
                other.append('pr', 'one', {'status': 'complete'})
        self.assertEqual(self.store.get()['prs']['one']['status'], 'complete')
        self.assertEqual(other.cursor(), self.store.cursor())
        bad = dict(id=4, type='pr', key='bad', at='2026-01-01T00:00:00+00:00', data={})
        with self.assertRaises(ValueError):
            other.replicate(1, [dict(bad, id=2), bad])
        self.assertEqual(other.cursor(), self.store.cursor())
        self.assertEqual(other.cursor()['eventId'], 1)

    def test_hot_reader_sees_separate_writer_and_matches_incremental_mirror(self):
        self.store.snapshot_bytes()
        subprocess.run([sys.executable, '-c',
                        'import sys; from store import Store; Store(sys.argv[1]).append("pr", "external", {"status":"complete"})',
                        str(self.store.dir)], cwd=Path(__file__).resolve().parents[1] / 'omni-loop', check=True)
        with tempfile.TemporaryDirectory() as directory:
            mirror = Store(directory)
            mirror.replicate(0, self.store.batch(0))
            self.assertEqual(self.store.cursor(), mirror.cursor())
            self.assertEqual(self.store.get()['prs'], mirror.get()['prs'])
            self.assertEqual(mirror.get()['prs']['external']['status'], 'complete')

    def test_resume_seeks_exact_record_boundaries(self):
        events = [dict(id=i, at='2026-01-01T00:00:00+00:00', type='pr', key='one',
                       data=dict(status='complete', diagnostic='界' * (200 if i % 3 else i))) for i in range(1, 48)]
        self.store.replicate(0, events)
        for i in range(48):
            at = self.store.offset_after(i)
            rows = self.store.batch(at, limit=1)
            self.assertEqual([e['id'] for e in rows], [i + 1] if i < 47 else [])
        with self.assertRaises(ValueError):
            self.store.offset_after(48)
