#!/usr/bin/env python3
"""Build an iOS preview IPA with ad-hoc signatures for TrollStore."""
from base64 import b64encode
from contextlib import contextmanager
from datetime import datetime
import fcntl
import hashlib
import json
from pathlib import Path
import plistlib
import re
import shutil
import subprocess
import sys
from tempfile import NamedTemporaryFile, TemporaryDirectory

if __package__:
    from . import update_build_config
else:
    import update_build_config

ROOT = Path(__file__).resolve().parent.parent
PACKAGE = 'com.chhreader.chhApp.preview'
LABEL = 'chhers-preview'


def version_code(version):
    match = re.fullmatch(r'90\.(0|[1-9][0-9]?)\.(0|[1-9][0-9]?)', version)
    if not match or version == '90.0.0':
        raise ValueError('测试版本从 90.0.1 开始，仅使用 90.x.y；数字不含前导零')
    minor, patch = map(int, match.groups())
    return 90 * 10000 + minor * 100 + patch


@contextmanager
def preview_plist(path):
    original = path.read_bytes()
    try:
        for key, value in (
            ('CFBundleDisplayName', LABEL),
            ('CFBundleIdentifier', PACKAGE),
        ):
            subprocess.run(
                ['plutil', '-replace', key, '-string', value, str(path)],
                check=True,
            )
        yield
    finally:
        path.write_bytes(original)


def read_plist(path):
    with path.open('rb') as source:
        return plistlib.load(source)


def sign_app(app, executable, ldid):
    libraries = list(app.rglob('*.dylib'))
    for framework in app.rglob('*.framework'):
        info = framework / 'Info.plist'
        if not info.is_file():
            info = framework / 'Resources/Info.plist'
        libraries.append(framework / read_plist(info)['CFBundleExecutable'])

    # Skip duplicate aliases for versioned frameworks. Sign the main binary last.
    for binary in dict.fromkeys(path.resolve() for path in [*libraries, executable]):
        if not binary.is_relative_to(app) or not binary.is_file():
            raise SystemExit(f'应用内二进制无效：{binary}')
        subprocess.run([ldid, '-S', str(binary)], check=True)


def run_flutter_build(command, update_endpoints):
    if not update_endpoints:
        subprocess.run(command, cwd=ROOT, check=True)
        return

    define = f'CHH_UPDATE_ENDPOINTS={update_endpoints}'
    encoded = b64encode(define.encode('utf-8')).decode('ascii')
    private_values = (
        encoded, update_endpoints,
        *(endpoint.strip() for endpoint in update_endpoints.split(',')),
    )
    with NamedTemporaryFile(
        mode='w', encoding='utf-8', prefix='chhers-ios-update-', suffix='.json',
    ) as config:
        json.dump({'CHH_UPDATE_ENDPOINTS': update_endpoints}, config)
        config.flush()
        command = [*command, f'--dart-define-from-file={config.name}']
        with subprocess.Popen(
            command, cwd=ROOT, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
            encoding='utf-8', errors='replace',
        ) as build:
            for line in build.stdout:
                for value in private_values:
                    line = line.replace(value, '[redacted]')
                print(line, end='')
            returncode = build.wait()
        if returncode:
            raise subprocess.CalledProcessError(returncode, command)


def read_update_endpoints():
    config = ROOT / 'config/update.local.json'
    try:
        return update_build_config.validate(config) if config.exists() else ''
    except (OSError, ValueError):
        raise SystemExit(update_build_config.INVALID_CONFIG) from None


def built_app_info(expected):
    """Check the identity of the app Flutter just built; return it with its Info.plist."""
    built = ROOT / 'build/ios/iphoneos/Runner.app'
    info = read_plist(built / 'Info.plist')
    for key, value in expected.items():
        if info.get(key) != value:
            raise SystemExit(f'应用的 {key} 为 {info.get(key)!r}，预期为 {value!r}')
    return built, info


def package_ipa(built, info, ipa, ldid):
    """Sign every binary with ldid, zip Payload/ into ipa and return its SHA-256."""
    with TemporaryDirectory(dir=ipa.parent) as tmp:
        staging = Path(tmp).resolve()
        app = staging / 'Payload' / built.name
        shutil.copytree(built, app, symlinks=True)
        sign_app(app, app / info['CFBundleExecutable'], ldid)
        archive = staging / ipa.name
        subprocess.run(
            ['zip', '-qry', str(archive), 'Payload'], cwd=staging, check=True,
        )
        archive.replace(ipa)

    digest = hashlib.sha256()
    with ipa.open('rb') as source:
        for chunk in iter(lambda: source.read(1024 * 1024), b''):
            digest.update(chunk)
    return digest.hexdigest()


@contextmanager
def build_lock():
    # Run separately from Android builds in this checkout. iOS preview and
    # release builds share build/ios, and the preview edits the source plist.
    (ROOT / 'build').mkdir(exist_ok=True)
    with (ROOT / 'build' / '.ios-build.lock').open('a') as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        yield


def build_preview(version, code, ldid, out):
    ipa = out / f'{LABEL}-ios-{version}.ipa'
    if ipa.exists():
        raise SystemExit(f'{ipa} 已存在，请递增测试版本')

    update_endpoints = read_update_endpoints()
    stamp = datetime.now().strftime('preview-%Y%m%d%H%M')
    with preview_plist(ROOT / 'ios/Runner/Info.plist'):
        run_flutter_build(
            [
                'flutter', 'build', 'ios', '--release', '--no-codesign',
                '--build-name', version, '--build-number', str(code),
                f'--dart-define=app_version={version}',
                f'--dart-define=build_stamp={stamp}',
            ],
            update_endpoints,
        )

    built, info = built_app_info({
        'CFBundleIdentifier': PACKAGE,
        'CFBundleDisplayName': LABEL,
        'CFBundleShortVersionString': version,
        'CFBundleVersion': str(code),
    })
    digest = package_ipa(built, info, ipa, ldid)
    print(f'包名：{PACKAGE}\n显示名：{LABEL}\n版本：{version}\nversionCode：{code}')
    print(f'IPA：{ipa}\n大小：{ipa.stat().st_size} 字节\nSHA256：{digest}')


def main():
    if len(sys.argv) != 2:
        raise SystemExit('用法：python3 tool/build_ios_preview.py 90.0.1')
    version = sys.argv[1]
    try:
        code = version_code(version)
    except ValueError as error:
        raise SystemExit(str(error)) from None

    ldid = shutil.which('ldid')
    if ldid is None:
        raise SystemExit('找不到 ldid，请先运行 brew install ldid')

    formal = re.search(
        r'^version:[ \t]+([0-9]+\.[0-9]+\.[0-9]+)\+[0-9]+[ \t]*$',
        (ROOT / 'pubspec.yaml').read_text(),
        re.M,
    )
    if formal is None or formal[1].startswith('90.'):
        raise SystemExit('pubspec.yaml 必须使用正式版本，测试版本通过构建参数传入')

    out = ROOT / 'build' / 'preview' / version
    out.mkdir(parents=True, exist_ok=True)
    with build_lock():
        build_preview(version, code, ldid, out)


if __name__ == '__main__':
    main()
