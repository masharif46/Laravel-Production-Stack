import sys
import unittest
from pathlib import Path
from unittest.mock import patch
from urllib.error import HTTPError, URLError

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / 'tools'))
import check_updates as u


class UpdateTests(unittest.TestCase):
    def test_numeric_order(self):
        self.assertGreater(u.numeric('9.2.10'), u.numeric('9.2.9'))
        self.assertGreater(u.numeric('8.4.13.1'), u.numeric('8.4.13'))
        self.assertEqual(u.compare('1.1.0', '1.1.1'), 'update-available')
        self.assertEqual(u.compare('1.1.0', '1.0.0'), 'local-newer-than-upstream')
        self.assertEqual(u.compare(None, '13.9.0'), 'branch-candidate')

    def test_prerelease_and_branch_filtering(self):
        versions = ['release-1.30.9', 'release-1.30.10', 'release-1.31.99', 'release-1.30.11-rc1', 'release-1.300.100']
        with patch.object(u, 'get_json', return_value=[{'ref': 'refs/tags/' + v} for v in versions]):
            self.assertEqual(u.latest_tag('nginx/nginx', 'release-', '1.30'), '1.30.10')

    def test_missing_tags(self):
        with patch.object(u, 'get_json', return_value=[]):
            with self.assertRaises(ValueError):
                u.latest_tag('example/example', '', '9.2')

    def test_pin_extraction(self):
        self.assertEqual(u.pin('  PROM_VERSION=3.13.7\n', 'PROM_VERSION'), '3.13.7')
        with self.assertRaises(ValueError):
            u.pin('NGINX_VERSION=1.30.9\nNGINX_VERSION=1.30.10\n', 'NGINX_VERSION')

    def test_all_network_failures_are_not_success(self):
        with patch.object(u, 'get_json', side_effect=URLError('offline')):
            rows = u.collect()
            self.assertEqual(len(rows), 9)
            self.assertTrue(all(r['status'] == 'unavailable' for r in rows))

    def test_no_project_release(self):
        with patch.object(u, 'get_json', side_effect=HTTPError('https://api.github.com/', 404, 'not found', {}, None)):
            self.assertIn('404', u.collect()[0]['detail'])

    def test_successful_project_release(self):
        def response(path):
            if path.endswith('/releases/latest'):
                current = (u.ROOT / 'VERSION').read_text().strip().split('.')
                current[2] = str(int(current[2]) + 1)
                return {'tag_name': 'v' + '.'.join(current), 'draft': False, 'prerelease': False}
            prefix = path.split('/tags/')[-1]
            # Fixture uses the exact requested numeric prefix.
            version = prefix + ('1.0' if prefix in ('v13.', 'v26.', '2.') else '99')
            return [{'ref': 'refs/tags/' + version}]
        with patch.object(u, 'get_json', side_effect=response):
            rows = u.collect()
            self.assertEqual(rows[0]['status'], 'update-available')
            self.assertTrue(all(r['status'] != 'unavailable' for r in rows))


if __name__ == '__main__':
    unittest.main()
