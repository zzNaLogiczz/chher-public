from base64 import b64encode
from contextlib import nullcontext, redirect_stdout
from io import StringIO
import json
from pathlib import Path
import plistlib
import stat
import subprocess
from tempfile import TemporaryDirectory
import unittest
from unittest.mock import MagicMock, call, patch

if __package__:
    from . import build_ios_preview as preview
else:
    import build_ios_preview as preview


class PreviewVersionTest(unittest.TestCase):
    def test_version_code(self):
        self.assertEqual(preview.version_code('90.0.1'), 900001)
        self.assertEqual(preview.version_code('90.3.12'), 900312)
        self.assertEqual(preview.version_code('90.99.99'), 909999)

    def test_rejects_invalid_versions(self):
        for version in (
            '', '1.0.17', '90.0', '90.0.0', '90.00.1', '90.1.01',
            '90.100.1', '90.0.100', '90.0.1+900001', '90.0.1 ',
        ):
            with self.subTest(version=version), self.assertRaises(ValueError):
                preview.version_code(version)


class PreviewPlistTest(unittest.TestCase):
    def setUp(self):
        directory = TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.path = Path(directory.name) / 'Info.plist'
        self.original = plistlib.dumps({
            'CFBundleDisplayName': 'Chhers',
            'CFBundleIdentifier': '$(PRODUCT_BUNDLE_IDENTIFIER)',
            'CFBundleVersion': '$(FLUTTER_BUILD_NUMBER)',
        }, fmt=plistlib.FMT_BINARY)
        self.path.write_bytes(self.original)
        replace = patch.object(
            preview.subprocess, 'run', side_effect=self.fake_plutil,
        )
        self.replace = replace.start()
        self.addCleanup(replace.stop)

    def fake_plutil(self, command, *, check):
        _, _, key, _, value, path = command
        file = Path(path)
        info = plistlib.loads(file.read_bytes())
        info[key] = value
        file.write_bytes(plistlib.dumps(info))

    def test_patches_both_keys_then_restores_exact_bytes(self):
        with preview.preview_plist(self.path):
            self.assertEqual(plistlib.loads(self.path.read_bytes()), {
                'CFBundleDisplayName': preview.LABEL,
                'CFBundleIdentifier': preview.PACKAGE,
                'CFBundleVersion': '$(FLUTTER_BUILD_NUMBER)',
            })
        self.assertEqual(self.replace.call_args_list, [
            call(
                ['plutil', '-replace', 'CFBundleDisplayName', '-string',
                 preview.LABEL, str(self.path)],
                check=True,
            ),
            call(
                ['plutil', '-replace', 'CFBundleIdentifier', '-string',
                 preview.PACKAGE, str(self.path)],
                check=True,
            ),
        ])
        self.assertEqual(self.path.read_bytes(), self.original)

    def test_restores_on_build_failure(self):
        with self.assertRaises(subprocess.CalledProcessError):
            with preview.preview_plist(self.path):
                raise subprocess.CalledProcessError(1, 'flutter')
        self.assertEqual(self.path.read_bytes(), self.original)

    def test_restores_on_partial_patch_failure(self):
        def fail_second_replace(command, *, check):
            if command[2] == 'CFBundleIdentifier':
                raise subprocess.CalledProcessError(1, command)
            self.fake_plutil(command, check=check)

        self.replace.side_effect = fail_second_replace
        with self.assertRaises(subprocess.CalledProcessError):
            with preview.preview_plist(self.path):
                self.fail('构建不应在 plist 修改失败后继续')
        self.assertEqual(self.path.read_bytes(), self.original)


class PreviewUpdateConfigTest(unittest.TestCase):
    ENDPOINTS = 'https://first.example.invalid,https://second.example.invalid'

    def setUp(self):
        directory = TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.root = Path(directory.name)
        self.config = self.root / 'config/update.local.json'
        self.config.parent.mkdir()
        root = patch.object(preview, 'ROOT', self.root)
        root.start()
        self.addCleanup(root.stop)

    def test_preview_routes_missing_empty_and_configured_values_to_flutter(self):
        for endpoints in [None, '', self.ENDPOINTS]:
            with self.subTest(endpoints=endpoints):
                if endpoints is not None:
                    self.config.write_text(json.dumps({'CHH_UPDATE_ENDPOINTS': endpoints}))
                with (
                    patch.object(preview, 'preview_plist', return_value=nullcontext()),
                    patch.object(preview, 'run_flutter_build', side_effect=SystemExit) as build,
                    self.assertRaises(SystemExit),
                ):
                    preview.build_preview('90.0.2', 900002, 'ldid', self.root)
                self.assertEqual(build.call_args.args[1], endpoints or '')

    def test_invalid_config_stops_before_modifying_plist(self):
        self.config.write_text(json.dumps({
            'CHH_UPDATE_ENDPOINTS': 'https://user:fixture-password@example.invalid',
        }))
        with (
            patch.object(preview, 'preview_plist') as plist,
            self.assertRaises(SystemExit) as error,
        ):
            preview.build_preview('90.0.2', 900002, 'ldid', self.root)
        plist.assert_not_called()
        self.assertEqual(str(error.exception), preview.update_build_config.INVALID_CONFIG)

    def test_flutter_receives_private_file_and_failure_output_is_redacted(self):
        paths = []
        encoded = b64encode(f'CHH_UPDATE_ENDPOINTS={self.ENDPOINTS}'.encode()).decode()

        def fake_build(command, **kwargs):
            self.assertNotIn(self.ENDPOINTS, ' '.join(command))
            path = Path(command[-1].removeprefix('--dart-define-from-file='))
            paths.append(path)
            self.assertEqual(stat.S_IMODE(path.stat().st_mode), 0o600)
            self.assertEqual(json.loads(path.read_text()), {
                'CHH_UPDATE_ENDPOINTS': self.ENDPOINTS,
            })
            build = MagicMock()
            build.stdout = iter([
                f'DART_DEFINES={encoded}\n',
                f'Endpoints: {self.ENDPOINTS}\n',
                f'First: {self.ENDPOINTS.split(",")[0]}\n',
            ])
            build.wait.return_value = 1
            return nullcontext(build)

        output = StringIO()
        with (
            patch.object(preview.subprocess, 'Popen', side_effect=fake_build),
            redirect_stdout(output),
            self.assertRaises(subprocess.CalledProcessError),
        ):
            preview.run_flutter_build(['flutter', 'build', 'ios'], self.ENDPOINTS)
        self.assertEqual(output.getvalue(), 'DART_DEFINES=[redacted]\nEndpoints: [redacted]\nFirst: [redacted]\n')
        self.assertFalse(paths[0].exists())


if __name__ == '__main__':
    unittest.main()
