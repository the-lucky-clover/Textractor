import contextlib
import io
from pathlib import Path
import plistlib
import subprocess
import tempfile
import unittest
from unittest.mock import patch

import appstore_release as release
import validate_macos_archive as check


class ArchiveValidationTests(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory(prefix="Mac export ")
        self.addCleanup(directory.cleanup)
        self.root = Path(directory.name).resolve()
        self.archive = self.root / "Candidate.xcarchive"
        self.app = self.archive / "Products/Applications/Textractor Pro.app"
        self.info = {"CFBundleVersion": "2003", "CFBundleShortVersionString": "2.0.0"}
        self.populate(self.app)
        self.package = self.root / "Textractor Pro.pkg"
        self.package.touch()

    def populate(self, app):
        resources = app / "Contents/Resources"
        resources.mkdir(parents=True)
        (resources.parent / "Info.plist").write_bytes(plistlib.dumps(self.info))
        (resources / "Assets.car").write_bytes(b"BOMStorefixture")

    def test_archive_and_app_use_same_strict_checks_and_build(self):
        with patch.object(check, "bundle_errors", return_value=[]) as inspect, \
             contextlib.redirect_stdout(io.StringIO()) as output:
            for path in (self.archive, self.app):
                self.assertEqual(check.main([str(path), "--build", "2003", "--version", "2.0.0"]), 0)
                inspect.assert_called_with(self.app, require_universal=True, inspect_catalog=True)
            self.assertIn("Assets.car SHA-256", output.getvalue())
            for version, build in (("2.1", "2003"), ("2.0.0", "2002")):
                with self.assertRaisesRegex(ValueError, "Unexpected version/build"):
                    check.validate(self.archive, version, build)

    def test_nested_catalog_does_not_pass_or_call_apple_tools(self):
        resources = self.app / "Contents/Resources"
        nested = resources / "Textractor.bundle"
        nested.mkdir()
        (resources / "Assets.car").rename(nested / "Assets.car")
        with patch.object(subprocess, "run") as command, contextlib.redirect_stderr(io.StringIO()) as error:
            self.assertEqual(check.main([str(self.archive)]), 1)
            self.assertIn("ITMS-90546", error.getvalue())
            command.assert_not_called()

    def test_archive_cannot_substitute_an_external_app(self):
        other = self.root / self.app.name
        self.app.rename(other)
        self.app.symlink_to(other)
        with self.assertRaisesRegex(ValueError, "redirected"):
            check.validate(self.archive)

    @patch.object(check.sys, "platform", "darwin")
    def test_expands_installer_without_installing_and_cleans_up_on_failure(self):
        def expand(args, **kwargs):
            self.assertEqual(args[:3], ["/usr/sbin/pkgutil", "--expand-full", str(self.package)])
            self.assertTrue(kwargs["check"])
            self.populate(Path(args[3]) / "Component.pkg/Payload/Textractor Pro.app")

        with patch.object(subprocess, "run", side_effect=expand) as command, \
             patch.object(check, "bundle_errors", return_value=["ITMS-90546"]) as inspect:
            with self.assertRaisesRegex(ValueError, "ITMS-90546"):
                check.validate_export(self.root, "2.0.0", "2003")
            command.assert_called_once()
            self.assertIn("Payload", inspect.call_args.args[0].parts)
            self.assertFalse(Path(command.call_args.args[0][-1]).exists())

    @patch.object(check.sys, "platform", "darwin")
    def test_ignores_decoy_apps_and_rejects_ambiguous_payloads(self):
        for count in (0, 2):
            def expand(args, **kwargs):
                root = Path(args[3])
                self.populate(root / "Resources/Textractor Pro.app")
                for i in range(count):
                    self.populate(root / f"{i}.pkg/Payload/Textractor Pro.app")
            with patch.object(subprocess, "run", side_effect=expand), \
                 self.assertRaisesRegex(ValueError, "installer payload"):
                check.validate(self.package)

    def test_no_guessing_when_packages_missing_or_ambiguous(self):
        self.package.unlink()
        with self.assertRaisesRegex(ValueError, "found 0"):
            check.validate_export(self.root, "2.0.0", "2003")
        self.package.touch()
        (self.root / "Older.pkg").touch()
        with self.assertRaisesRegex(ValueError, "found 2"):
            check.validate_export(self.root, "2.0.0", "2003")

    @patch.object(check.sys, "platform", "linux")
    def test_non_mac_cannot_report_package_success(self):
        with self.assertRaisesRegex(ValueError, "macOS pkgutil"):
            check.validate(self.package)

    def test_local_export_failure_propagates_before_success_message(self):
        (self.archive / release.PROVENANCE_NAME).write_text('{"commit":"fixture"}')
        with contextlib.ExitStack() as stack:
            for name in ("require_clean_source", "source_digest", "validate_provenance",
                         "verify_signature", "check_gate", "run"):
                stack.enter_context(patch.object(release, name))
            stack.enter_context(patch.dict(release.os.environ, {"TEAM_ID": "A123456789"}, clear=True))
            stack.enter_context(patch.object(release.sys, "platform", "darwin"))
            stack.enter_context(patch.object(release.shutil, "which", return_value="/fixture"))
            stack.enter_context(patch.object(release, "verified_archive_app", return_value=(self.app, self.info)))
            verify = stack.enter_context(patch.object(release, "validate_export", side_effect=ValueError("ITMS-90546")))
            out = stack.enter_context(contextlib.redirect_stdout(io.StringIO()))
            err = stack.enter_context(contextlib.redirect_stderr(io.StringIO()))
            result = release.main(["--action", "export", "--archive-path", str(self.archive)])
            verify.assert_called_once_with(self.root / "Export", "2.0.0", "2003")
            self.assertEqual(result, 1)
            self.assertIn("ITMS-90546", err.getvalue())
            self.assertNotIn("Exported App Store package", out.getvalue())
