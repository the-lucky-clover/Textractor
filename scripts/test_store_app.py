import unittest
from unittest.mock import patch
from pathlib import Path
from verify_store_app import validate_distribution, inspect


class StoreAppTests(unittest.TestCase):
    def setUp(self):
        self.details = ('Identifier=com.stevenpounds.textractor\nAuthority=Apple Distribution: Fixture\n'
                        'Authority=Apple Root CA\nTeamIdentifier=A123456789\n')
        self.entitlements = {'com.apple.security.app-sandbox': True}

    def test_distribution_identity_and_sandbox(self):
        validate_distribution(self.details, self.entitlements, 'A123456789')
        validate_distribution(self.details.replace('Apple Distribution:', '3rd Party Mac Developer Application:'),
                              self.entitlements, 'A123456789')

    def test_development_developer_id_adhoc_and_wrong_team_rejected(self):
        for value in ('Apple Development:', 'Developer ID Application:', 'Unrecognized:'):
            with self.subTest(value=value), self.assertRaises(ValueError):
                validate_distribution(self.details.replace('Apple Distribution:', value), self.entitlements, 'A123456789')
        for details in ('Signature=adhoc\n', self.details.replace('A123456789', 'B123456789')):
            with self.assertRaises(ValueError): validate_distribution(details, self.entitlements, 'A123456789')

    def test_signed_entitlements_must_match_distribution(self):
        for key in ('get-task-allow', 'com.apple.security.get-task-allow', 'com.apple.security.cs.allow-jit',
                    'com.apple.security.cs.allow-unsigned-executable-memory',
                    'com.apple.security.cs.allow-dyld-environment-variables',
                    'com.apple.security.cs.disable-library-validation'):
            with self.subTest(key=key), self.assertRaises(ValueError):
                validate_distribution(self.details, {**self.entitlements, key: True}, 'A123456789')
        for entitlements in ({}, {'com.apple.security.app-sandbox': False},
                             {**self.entitlements, 'com.apple.developer.team-identifier': 'B123456789'}):
            with self.assertRaises(ValueError): validate_distribution(self.details, entitlements, 'A123456789')

    def test_non_mac_cannot_report_signature_pass(self):
        with patch('verify_store_app.sys.platform', 'linux'), patch('verify_store_app.subprocess.run') as run:
            with self.assertRaisesRegex(ValueError, 'requires macOS'):
                inspect(Path('/missing.app'), 'A123456789', '2.0.0', '2000')
            run.assert_not_called()


if __name__ == '__main__': unittest.main()
