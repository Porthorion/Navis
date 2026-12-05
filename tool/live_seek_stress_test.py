#!/usr/bin/env python3
"""Proves live_seek_stress refuses an empty or whitespace app-id suffix before
any adb call. Uses a fake adb that records invocation, never a device.

Usage: python3 tool/live_seek_stress_test.py
"""

import json
import os
import subprocess
import sys
import tempfile
import time
import unittest
from pathlib import Path
from unittest import mock
from urllib.error import HTTPError, URLError

sys.path.insert(0, str(Path(__file__).resolve().parent))
import live_seek_stress as engine  # noqa: E402

SCRIPT = Path(__file__).resolve().with_name('live_seek_stress.py')


class SuffixValidation(unittest.TestCase):
    def test_rejects_blank_suffixes(self):
        for suffix in ('', ' ', '\t\n', '.dev'):
            with self.assertRaisesRegex(engine.Failure, 'NAVIS_LIVE_SEEK_SUFFIX'):
                engine.validate_android_identity(suffix)

    def test_accepts_a_distinct_suffix(self):
        engine.validate_android_identity('.liveseek')


class CommandLineGuard(unittest.TestCase):
    def setUp(self):
        self.directory = tempfile.TemporaryDirectory()
        self.addCleanup(self.directory.cleanup)
        self.root = Path(self.directory.name)
        self.base = self.root / 'base'
        self.marker = self.root / 'adb-called'
        self.sdk = self.root / 'sdk'
        adb = self.sdk / 'platform-tools' / 'adb'
        adb.parent.mkdir(parents=True)
        adb.write_text(
            '#!/bin/sh\n'
            f'echo "$@" >> "{self.marker}"\n'
            'exit 0\n'
        )
        adb.chmod(0o755)
        self.credentials = self.root / 'credentials.json'
        self.credentials.write_text(json.dumps(
            {'url': 'http://127.0.0.1', 'username': 'guard',
             'password': 'guard'}))
        self.credentials.chmod(0o600)

    def run_script(self, suffix):
        env = {
            **os.environ,
            'NAVIS_LIVE_SEEK_SUFFIX': suffix,
            'NAVIS_LIVE_SEEK_BASE': str(self.base),
            'NAVIS_LIVE_SEEK_APK': str(self.root / 'android.apk'),
            'NAVIS_LIVE_SEEK_CREDENTIALS': str(self.credentials),
            'ANDROID_HOME': str(self.sdk),
        }
        return subprocess.run(
            [sys.executable, str(SCRIPT), '--android', 'emulator-guard-test',
             '--skip-build'],
            capture_output=True, text=True, timeout=60, env=env)

    def test_blank_suffix_exits_before_adb(self):
        for suffix in ('', ' '):
            with self.subTest(suffix=suffix):
                result = self.run_script(suffix)
                self.assertNotEqual(result.returncode, 0)
                self.assertIn('NAVIS_LIVE_SEEK_SUFFIX', result.stderr)
                self.assertFalse(
                    self.marker.exists(),
                    f'adb was called with suffix {suffix!r}: '
                    f'{self.marker.read_text() if self.marker.exists() else ""}')


class DeadStartCase(unittest.TestCase):
    """dead_start tolerates the documented queue-POST drop and still asserts the ~12 s recovery."""

    # A realistic trace: phase 1 starts at 0.06 s (the anchor), an early
    # songCurrent for the start song and a playerState without errorCode must
    # not count, the first recovery lands at 12.245 s.
    TRACE = [
        {'kind': 'queueFill', 'phase': 'phase1Start', 'rel': 0.06},
        {'kind': 'songCurrent', 'songId': 'song0', 'rel': 0.5},
        {'kind': 'playerState', 'rel': 1.0},
        {'kind': 'recovery', 'rel': 12.245, 'decision': 'playerOperationTimedOut', 'operation': 'active queue apply'},
        {'kind': 'recovery', 'rel': 24.628, 'decision': 'playerOperationTimedOut'},
    ]

    def setUp(self):
        self.clock = self.FakeClock()
        for name, replacement in (('monotonic', self.clock.monotonic),
                                  ('sleep', self.clock.sleep)):
            patcher = mock.patch.object(time, name, replacement)
            patcher.start()
            self.addCleanup(patcher.stop)

    class FakeClock:
        def __init__(self):
            self.value = 100.0

        def monotonic(self):
            return self.value

        def sleep(self, seconds):
            self.value += seconds

    class FakeApp:
        def __init__(self, clock, error):
            self.clock, self.error = clock, error

        def api(self, path, body=None, timeout=None):
            if self.error is not None:
                self.clock.sleep(24.7)  # two documented 12 s load timeouts
                raise self.error
            return {'startedSongId': (body or {}).get('songIds', [None])[0]}

    class FakeRun:
        def __init__(self, clock, trace, app):
            self.clock, self.start = clock, clock.value
            self.trace, self.app = trace, app
            self.songs, self.queue_ids, self.shuffled = [], [], False
            self.actions, self.violations, self.checks = [], [], []
            self.metrics = {}
            self.w0 = 0.0

        def now(self):
            return round(self.clock.value - self.start, 3)

        def act(self, kind, **fields):
            record = {'t': self.now(), 'w': 0.0, 'kind': kind, **fields}
            self.actions.append(record)
            return record

        def last(self):
            return None

        def observe(self, seconds):
            self.clock.sleep(seconds)

    def run_case(self, trace, error=None, start_at=0.0):
        if error is None:
            error = HTTPError('http://127.0.0.1:1/v1/playback/queue', 500,
                              'Internal Server Error', None, None)
        run = self.FakeRun(self.clock, trace, self.FakeApp(self.clock, error))
        self.clock.sleep(start_at)  # a nonzero t0: harness time already spent when the case begins
        env = mock.Mock()
        env.backend.fresh_album.return_value = [f'song{i}' for i in range(5)]
        engine.case_dead_start(run, env)
        return run, env

    def test_tolerates_the_documented_queue_drop_and_keeps_the_12s_event(self):
        run, env = self.run_case(self.TRACE)
        info = run.metrics['deadStart']
        self.assertEqual(info['startError']['status'], 500)
        self.assertGreater(info['startError']['afterS'], 0)
        self.assertEqual(info['timeBase'], 'phase1Start')
        self.assertEqual(info['firstEventKind'], 'recovery')
        self.assertAlmostEqual(info['afterS'], 12.2, places=1)
        checks = [check() for check in run.checks]
        self.assertTrue(checks)
        self.assertEqual([v for out in checks for v in out], [])
        env.proxy.stall.assert_called_once_with(55.0)

    def test_phase1_start_anchor_ignores_the_device_clock_skew(self):
        # The device clock is 20 s ahead and harness time has already moved on:
        # trace rel and t0 are different bases, so only phase1Start can anchor.
        skewed = [{**event, 'rel': event['rel'] + 20.0} for event in self.TRACE]
        run, _ = self.run_case(skewed, start_at=5.0)
        info = run.metrics['deadStart']
        self.assertEqual(info['timeBase'], 'phase1Start')
        self.assertEqual(info['firstEventKind'], 'recovery')
        self.assertAlmostEqual(info['afterS'], 12.2, places=1)
        self.assertEqual([v for check in run.checks for v in check()], [])

    def test_flags_a_late_first_event(self):
        trace = [{'kind': 'queueFill', 'phase': 'phase1Start', 'rel': 0.06},
                 {'kind': 'recovery', 'rel': 30.0, 'decision': 'playerOperationTimedOut'}]
        run, _ = self.run_case(trace)
        violations = [v for check in run.checks for v in check()]
        self.assertEqual([v['oracle'] for v in violations], ['deadStartLate'])
        self.assertIn('outside 9-16 s', violations[0]['detail'])

    def test_flags_a_missing_first_event(self):
        run, _ = self.run_case([{'kind': 'queueFill', 'phase': 'phase1Start', 'rel': 0.06}])
        violations = [v for check in run.checks for v in check()]
        self.assertEqual([v['oracle'] for v in violations], ['deadStartLate'])
        self.assertIn('within 50 s', violations[0]['detail'])

    def test_start_queue_url_error_propagates(self):
        with self.assertRaises(URLError):
            self.run_case([], error=URLError('connection refused'))

    def test_start_queue_non_500_status_propagates(self):
        error = HTTPError('http://127.0.0.1:1/v1/playback/queue', 404,
                          'Not Found', None, None)
        with self.assertRaises(HTTPError) as caught:
            self.run_case([], error=error)
        self.assertEqual(caught.exception.code, 404)


if __name__ == '__main__':
    unittest.main()
