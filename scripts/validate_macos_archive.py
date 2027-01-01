#!/usr/bin/env python3
"""Read-only Mac packaging check for an existing .xcarchive, .app or exported .pkg.

Run on macOS. No signing identity, provisioning, installation or upload is used.
"""
from __future__ import annotations

import argparse
from contextlib import contextmanager
import hashlib
from pathlib import Path
import plistlib
import subprocess
import sys
import tempfile

from verify_macos_bundle import bundle_errors


@contextmanager
def application(artifact: Path):
    artifact = artifact.expanduser().resolve(strict=True)
    if artifact.suffix == ".app" and artifact.is_dir():
        yield artifact
    elif artifact.suffix == ".xcarchive" and artifact.is_dir():
        app = artifact / "Products/Applications/Textractor Pro.app"
        if not app.is_dir() or app.resolve() != app:
            raise ValueError(f"Missing or redirected archive application: {app}")
        yield app
    elif artifact.suffix == ".pkg" and artifact.is_file():
        if sys.platform != "darwin":
            raise ValueError("Inspecting an installer requires macOS pkgutil")
        with tempfile.TemporaryDirectory(prefix="textractor-verify-") as temp:
            root = Path(temp).resolve() / "expanded"
            subprocess.run(["/usr/sbin/pkgutil", "--expand-full", str(artifact), str(root)],
                           check=True, timeout=180)
            # A product archive contains component packages. Ignore artwork,
            # scripts and unrelated app copies outside their actual payloads.
            apps = list(root.glob("**/Payload/Textractor Pro.app"))
            if len(apps) != 1 or not apps[0].is_dir() or apps[0].resolve() != apps[0]:
                raise ValueError("Expected one Textractor Pro.app in the installer payload")
            yield apps[0]
    else:
        raise ValueError("Expected a .xcarchive, .app or .pkg file")


def validate(artifact: Path, version=None, build=None):
    with application(artifact) as app:
        errors = bundle_errors(app, require_universal=True, inspect_catalog=True)
        if errors:
            raise ValueError("Mac packaging failed:\n- " + "\n- ".join(errors))
        info = plistlib.loads((app / "Contents/Info.plist").read_bytes())
        actual = (str(info["CFBundleShortVersionString"]), str(info["CFBundleVersion"]))
        if (version is not None and actual[0] != version) or (build is not None and actual[1] != build):
            raise ValueError(f"Unexpected version/build {actual[0]} ({actual[1]}), "
                             f"expected {version or 'any'} ({build or 'any'})")
        car = app / "Contents/Resources/Assets.car"
        digest = hashlib.sha256(car.read_bytes()).hexdigest()
        print(f"Catalog passed for Textractor Pro {actual[0]} ({actual[1]}) in {artifact}")
        print(f"Assets.car SHA-256: {digest}")


def validate_export(output: Path, version: str, build: str):
    packages = list(output.glob("*.pkg"))
    if len(packages) != 1:
        raise ValueError(f"Expected one exported Mac installer in {output}, found {len(packages)}")
    validate(packages[0], version, build)


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("artifact", type=Path)
    parser.add_argument("--version", help="Expected marketing version")
    parser.add_argument("--build", help="Expected build number")
    args = parser.parse_args(argv)
    try:
        validate(args.artifact, args.version, args.build)
    except (OSError, ValueError, plistlib.InvalidFileException, subprocess.SubprocessError) as error:
        print(f"Validation failed: {error}", file=sys.stderr)
        return 1
    print("Packaging only. Signing, provisioning and Apple processing are separate checks.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
