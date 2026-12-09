from contextlib import redirect_stdout
from io import StringIO
import json
from pathlib import Path
import plistlib
import sys
from tempfile import TemporaryDirectory
import unittest
from unittest.mock import patch

if __package__:
    from . import build_ios_preview as ios
    from . import build_ios_release as release
else:
    import build_ios_preview as ios
    import build_ios_release as release


class ReleaseVersionTest(unittest.TestCase):
    def test_version_code(self):
        self.assertEqual(release.version_code('1.0.22'), 10022)
        self.assertEqual(release.version_code('0.15.4'), 1504)
        self.assertEqual(release.version_code('2.99.99'), 29999)

    def test_rejects_invalid_and_preview_versions(self):
        for version in (
            '', '1.0', '1.0.022', '01.0.1', '1.100.0', '1.0.100',
            '1.0.22+10022', ' 1.0.22', '90.0.1', '90.1.0',
        ):
            with self.subTest(version=version), self.assertRaises(ValueError):
                release.version_code(version)


class ReleaseBuildTest(unittest.TestCase):
    ENDPOINTS = 'https://first.example.invalid,https://second.example.invalid'

    def setUp(self):
        directory = TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.root = Path(directory.name)
        (self.root / 'config').mkdir()
        self.out = self.root / 'build/release/1.0.22'
        self.out.mkdir(parents=True)
        root = patch.object(ios, 'ROOT', self.root)
        root.start()
        self.addCleanup(root.stop)

    def built(self, **overrides):
        app = self.root / 'build/ios/iphoneos/Runner.app'
        app.mkdir(parents=True, exist_ok=True)
        info = {
            'CFBundleIdentifier': release.BUNDLE_ID,
            'CFBundleDisplayName': release.LABEL,
            'CFBundleShortVersionString': '1.0.22',
            'CFBundleVersion': '10022',
            'CFBundleExecutable': 'Runner',
            **overrides,
        }
        (app / 'Info.plist').write_bytes(
            plistlib.dumps(info, fmt=plistlib.FMT_BINARY),
        )
        return app, info

    def run_build(self):
        def fake_package(built, info, ipa, ldid):
            ipa.write_bytes(b'ipa')
            return 'ab' * 32

        output = StringIO()
        with (
            patch.object(ios, 'run_flutter_build') as build,
            patch.object(ios, 'preview_plist') as plist,
            patch.object(ios, 'package_ipa', side_effect=fake_package) as package,
            redirect_stdout(output),
        ):
            release.build_release('1.0.22', 10022, 'ldid', self.out)
        return build, plist, package, output.getvalue()

    def test_builds_formal_identity_with_injected_endpoints(self):
        (self.root / 'config/update.local.json').write_text(
            json.dumps({'CHH_UPDATE_ENDPOINTS': self.ENDPOINTS}),
        )
        app, info = self.built()
        build, plist, package, output = self.run_build()
        plist.assert_not_called()
        command, endpoints = build.call_args.args
        self.assertEqual(endpoints, self.ENDPOINTS)
        for part in (
            '--release', '--no-codesign', '--build-name', '1.0.22',
            '--build-number', '10022', '--dart-define=app_version=1.0.22',
        ):
            self.assertIn(part, command)
        self.assertEqual(
            package.call_args.args,
            (app, info, self.out / 'chhers-ios-1.0.22.ipa', 'ldid'),
        )
        self.assertIn('更新地址：已注入', output)
        self.assertIn(f'包名：{release.BUNDLE_ID}', output)
        self.assertNotIn(self.ENDPOINTS, output)

    def test_without_update_config_builds_and_says_updates_are_off(self):
        self.built()
        build, _, _, output = self.run_build()
        self.assertEqual(build.call_args.args[1], '')
        self.assertIn('更新地址：未配置', output)

    def test_invalid_update_config_stops_before_building(self):
        (self.root / 'config/update.local.json').write_text(json.dumps({
            'CHH_UPDATE_ENDPOINTS': 'https://user:fixture-password@example.invalid',
        }))
        with (
            patch.object(ios, 'run_flutter_build') as build,
            self.assertRaises(SystemExit) as error,
        ):
            release.build_release('1.0.22', 10022, 'ldid', self.out)
        build.assert_not_called()
        self.assertEqual(str(error.exception), ios.update_build_config.INVALID_CONFIG)

    def test_wrong_identity_is_never_packaged(self):
        for key, value in (
            ('CFBundleIdentifier', 'com.chhreader.chhApp.preview'),
            ('CFBundleDisplayName', 'chhers-preview'),
            ('CFBundleVersion', '10021'),
        ):
            with self.subTest(key=key):
                self.built(**{key: value})
                with (
                    patch.object(ios, 'run_flutter_build'),
                    patch.object(ios, 'package_ipa') as package,
                    redirect_stdout(StringIO()),
                    self.assertRaises(SystemExit) as error,
                ):
                    release.build_release('1.0.22', 10022, 'ldid', self.out)
                package.assert_not_called()
                self.assertIn(key, str(error.exception))

    def test_existing_ipa_is_not_overwritten(self):
        (self.out / 'chhers-ios-1.0.22.ipa').write_bytes(b'old')
        with (
            patch.object(ios, 'run_flutter_build') as build,
            self.assertRaises(SystemExit),
        ):
            release.build_release('1.0.22', 10022, 'ldid', self.out)
        build.assert_not_called()


class ReleaseMainTest(unittest.TestCase):
    def setUp(self):
        directory = TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.root = Path(directory.name)
        root = patch.object(ios, 'ROOT', self.root)
        root.start()
        self.addCleanup(root.stop)

    def run_main(self, version, pubspec):
        (self.root / 'pubspec.yaml').write_text(f'name: chh_app\nversion: {pubspec}\n')
        with (
            patch.object(sys, 'argv', ['build_ios_release.py', version]),
            patch.object(release.shutil, 'which', return_value='/opt/ldid'),
            patch.object(release, 'build_release') as build,
        ):
            release.main()
        return build

    def test_version_must_match_pubspec(self):
        with self.assertRaises(SystemExit) as error:
            self.run_main('1.0.22', '1.0.21+10021')
        self.assertIn('1.0.21+10021', str(error.exception))
        with self.assertRaises(SystemExit):
            self.run_main('1.0.22', '1.0.22+10021')

    def test_builds_into_release_directory(self):
        build = self.run_main('1.0.22', '1.0.22+10022')
        self.assertEqual(
            build.call_args.args,
            ('1.0.22', 10022, '/opt/ldid', self.root / 'build/release/1.0.22'),
        )


if __name__ == '__main__':
    unittest.main()
