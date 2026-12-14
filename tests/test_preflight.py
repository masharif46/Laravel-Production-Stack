#!/usr/bin/env python3
"""Test the preflight interface without ever invoking real host provisioning."""
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


class PreflightTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.path = Path(self.temp.name)
        shutil.copyfile(ROOT / 'preflight.sh', self.path / 'preflight.sh')
        # The only possible install target is a harmless fixture.
        (self.path / 'install.sh').write_text('printf "MOCK INSTALL\\n"; printf "ARG=%s\\n" "$@"\n')

    def run_cli(self, *args):
        return subprocess.run(['bash', str(self.path / 'preflight.sh'), *args],
                              capture_output=True, text=True, stdin=subprocess.DEVNULL)

    def test_prepare_dispatch(self):
        result = self.run_cli('--prepare')
        self.assertEqual(result.returncode, 0)
        self.assertEqual(result.stdout, 'MOCK INSTALL\nARG=--prepare-only\n')

    def test_resume_dispatch(self):
        result = self.run_cli('--resume')
        self.assertEqual(result.returncode, 0)
        self.assertEqual(result.stdout, 'MOCK INSTALL\nARG=--prepare-only\nARG=--resume\n')

    def test_help_and_version_never_dispatch(self):
        for args in [('--help',), ('--version',)]:
            with self.subTest(args=args):
                result = self.run_cli(*args)
                self.assertEqual(result.returncode, 0)
                self.assertNotIn('MOCK INSTALL', result.stdout)
                self.assertIn('v1.2.6', result.stdout)

    def test_invalid_args_never_dispatch(self):
        for args in [('--prepare', '--check'), ('--resume', 'extra'), ('--bogus',)]:
            with self.subTest(args=args):
                result = self.run_cli(*args)
                self.assertEqual(result.returncode, 2)
                self.assertNotIn('MOCK INSTALL', result.stdout)

    def test_default_check_never_dispatches_install(self):
        # Incomplete fixture deliberately cannot pass release validation; on CI
        # the OS/systemd requirements also fail. This is a read-only invocation.
        for args in [(), ('--check',)]:
            result = self.run_cli(*args)
            self.assertNotIn('MOCK INSTALL', result.stdout)
            self.assertIn('read-only preflight', result.stdout)
            self.assertIn('Summary:', result.stdout)
            self.assertEqual(result.returncode, 1)


if __name__ == '__main__':
    unittest.main()
