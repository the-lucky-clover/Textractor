#!/usr/bin/env python3
"""Read-only preflight of an exported, distribution-signed Mac .app.

Use the app extracted from the exported installer, not a development-signed archive.
This does not sign, upload, install, or replace Apple's App Store validation.
"""
import argparse
import json
from pathlib import Path
import plistlib
import re
import subprocess
import sys

from appstore_release import validate_signature_identity, directory_digest
from verify_macos_bundle import bundle_errors


def validate_distribution(details, entitlements, team):
    if not re.fullmatch(r'[A-Z0-9]{10}', team):
        raise ValueError('Expected a 10-character Apple team ID')
    validate_signature_identity(details, 'macos', team)
    authorities = [line.removeprefix('Authority=') for line in details.splitlines()
                   if line.startswith('Authority=')]
    if not authorities[0].startswith(('Apple Distribution:', '3rd Party Mac Developer Application:')):
        raise ValueError('Export must use Mac App Store distribution signing, not development or Developer ID')
    if not isinstance(entitlements, dict) or entitlements.get('com.apple.security.app-sandbox') is not True:
        raise ValueError('Exported app must have the signed App Sandbox entitlement')
    for key in ('get-task-allow', 'com.apple.security.get-task-allow',
                'com.apple.security.cs.allow-jit', 'com.apple.security.cs.allow-unsigned-executable-memory',
                'com.apple.security.cs.allow-dyld-environment-variables',
                'com.apple.security.cs.disable-library-validation'):
        if entitlements.get(key) not in (None, False):
            raise ValueError(f'Unexpected Textractor distribution entitlement: {key}')
    signed_team = entitlements.get('com.apple.developer.team-identifier')
    if signed_team is not None and signed_team != team:
        raise ValueError('Signed entitlement team does not match the signature team')


def inspect(app, team, version, build):
    if sys.platform != 'darwin':
        raise ValueError('Distribution signature verification requires macOS')
    errors = bundle_errors(app, require_universal=True, inspect_catalog=True)
    if errors:
        raise ValueError('; '.join(errors))
    info = plistlib.loads((app / 'Contents/Info.plist').read_bytes())
    if (info.get('CFBundleShortVersionString'), info.get('CFBundleVersion')) != (version, build):
        raise ValueError('Exported version/build does not match the selected candidate')
    def command(*args):
        return subprocess.run(args, check=True, capture_output=True, timeout=120)
    command('codesign', '--verify', '--deep', '--strict', str(app))
    detail = command('codesign', '--display', '--verbose=4', str(app))
    details = (detail.stdout + detail.stderr).decode()
    signed = command('codesign', '--display', '--entitlements', ':-', str(app))
    entitlements = plistlib.loads(signed.stdout)
    validate_distribution(details, entitlements, team)
    return {'status': 'local-preflight-passed', 'platform': 'macos', 'team_id': team,
            'version': version, 'build': build, 'app_sha256': directory_digest(app),
            'signed_entitlements': entitlements,
            'remaining': ['Provisioning/capability validation by Apple', 'Installer signature validation',
                          'Signed-build runtime acceptance', 'App Store Connect validation and processing']}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('app', type=Path)
    parser.add_argument('--team-id', required=True)
    parser.add_argument('--version', required=True)
    parser.add_argument('--build', required=True)
    parser.add_argument('--output', type=Path)
    args = parser.parse_args()
    try:
        result = inspect(args.app.resolve(), args.team_id, args.version, args.build)
        content = json.dumps(result, indent=2) + '\n'
        if args.output:
            args.output.write_text(content)
        print(content, end='')
        return 0
    except (ValueError, OSError, subprocess.SubprocessError, plistlib.InvalidFileException) as error:
        parser.exit(1, f'Export preflight blocked: {error}\n')


if __name__ == '__main__':
    raise SystemExit(main())
