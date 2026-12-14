"""Node loader and version checks on isolated executable/ldd fixtures, no RPM changes."""
import os
import subprocess
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


class NodeRuntimeTests(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        self.bin = self.root / 'node' / 'bin'
        self.bin.mkdir(parents=True)
        self.fake = self.root / 'commands'
        self.fake.mkdir()
        self.write(self.bin / 'node', 'echo v26.15.0')
        self.write(self.bin / 'npm', 'test "$(node --version)" = v26.15.0 && echo 11.21.3')
        self.write(self.fake / 'ldd', 'echo "libatomic.so.1 => /lib64/libatomic.so.1"')

    def write(self, path, script):
        path.write_text('#!/bin/bash\n' + script + '\n')
        path.chmod(0o755)

    def run_check(self):
        env = dict(os.environ, PATH=f'{self.fake}:{os.environ["PATH"]}')
        return subprocess.run(['bash', '-c', 'set -euo pipefail; fail(){ echo "ERROR: $*" >&2; exit 1; }; source "$1"; verify_node_runtime "$2" 26.15.0 11.21.3', 'fixture', str(ROOT/'tools/node-runtime.sh'), str(self.bin.parent)], env=env, text=True, capture_output=True)

    def test_success_checks_npm_with_new_node_on_path(self):
        result = self.run_check()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn('Node.js v26.15.0 and npm 11.21.3 runtime verified', result.stdout)

    def test_missing_libatomic_stops_before_node(self):
        self.write(self.fake / 'ldd', 'echo "libatomic.so.1 => not found"')
        self.write(self.bin / 'node', 'echo SHOULD_NOT_RUN >&2; exit 1')
        result = self.run_check()
        self.assertNotEqual(result.returncode, 0)
        self.assertIn('libatomic.so.1 => not found', result.stderr)
        self.assertIn('runtime dependencies missing', result.stderr)
        self.assertNotIn('SHOULD_NOT_RUN', result.stderr)

    def test_loader_inspection_failure(self):
        self.write(self.fake / 'ldd', 'echo "fixture ldd failure" >&2; exit 1')
        result = self.run_check()
        self.assertNotEqual(result.returncode, 0)
        self.assertIn('Unable to inspect', result.stderr)
        self.assertIn('fixture ldd failure', result.stderr)

    def test_node_start_failure_is_not_version_mismatch(self):
        self.write(self.bin / 'node', 'echo "fixture loader error" >&2; exit 127')
        result = self.run_check()
        self.assertNotEqual(result.returncode, 0)
        self.assertIn('executable failed to start', result.stderr)
        self.assertIn('fixture loader error', result.stderr)
        self.assertNotIn('Wrong Node.js release', result.stderr)

    def test_wrong_node_version(self):
        self.write(self.bin / 'node', 'echo v26.14.0')
        result = self.run_check()
        self.assertNotEqual(result.returncode, 0)
        self.assertIn('Wrong Node.js release: expected v26.15.0; got v26.14.0', result.stderr)

    def test_npm_start_failure(self):
        self.write(self.bin / 'npm', 'echo "fixture npm error" >&2; exit 1')
        result = self.run_check()
        self.assertNotEqual(result.returncode, 0)
        self.assertIn('Bundled npm failed to start', result.stderr)
        self.assertIn('fixture npm error', result.stderr)

    def test_wrong_npm_version(self):
        self.write(self.bin / 'npm', 'echo 11.20.0')
        result = self.run_check()
        self.assertNotEqual(result.returncode, 0)
        self.assertIn('Wrong bundled npm release', result.stderr)

    def test_provisioning_order_and_shared_libraries_retained(self):
        script = (ROOT/'install.sh').read_text()
        self.assertLess(script.index('dnf -y install libatomic libgcc libstdc++'), script.index('fetch "https://nodejs.org/dist/'))
        self.assertLess(script.index('sha256sum --check --strict', script.index('fetch "https://nodejs.org/dist/')), script.index('verify_node_runtime /opt/laravel-node'))
        self.assertLess(script.index('verify_node_runtime /opt/laravel-node'), script.index('for tool in node npm npx; do ln -s'))
        uninstall = (ROOT/'uninstall.sh').read_text()
        self.assertNotIn('libatomic', uninstall)
        self.assertNotIn('libgcc', uninstall)
        self.assertNotIn('libstdc++', uninstall)


if __name__ == '__main__':
    unittest.main()
