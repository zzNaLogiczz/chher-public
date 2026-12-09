#!/usr/bin/env python3
"""Build the official iOS IPA for TrollStore on the formal version line."""
from datetime import datetime
import re
import shutil
import sys

if __package__:
    from . import build_ios_preview as ios
else:
    import build_ios_preview as ios

BUNDLE_ID = 'com.chhreader.chhApp'
LABEL = 'Chhers'


def version_code(version):
    match = re.fullmatch(
        r'(0|[1-9][0-9]{0,3})\.(0|[1-9][0-9]?)\.(0|[1-9][0-9]?)', version,
    )
    if not match:
        raise ValueError('版本号格式应为 主.次.修订，例如 1.0.22；次版本和修订号为 0–99，不含前导零')
    major, minor, patch = map(int, match.groups())
    if major == 90:
        raise ValueError('90.x.y 是测试版本线，请用 tool/build_ios_preview.py')
    return major * 10000 + minor * 100 + patch


def formal_version():
    match = re.search(
        r'^version:[ \t]+([0-9]+\.[0-9]+\.[0-9]+)\+([0-9]+)[ \t]*$',
        (ios.ROOT / 'pubspec.yaml').read_text(),
        re.M,
    )
    if match is None:
        raise SystemExit('pubspec.yaml 里没有 version: 主.次.修订+构建号')
    return match[1], int(match[2])


def build_release(version, code, ldid, out):
    ipa = out / f'chhers-ios-{version}.ipa'
    if ipa.exists():
        raise SystemExit(f'{ipa} 已存在')

    update_endpoints = ios.read_update_endpoints()
    print('更新地址：' + ('已注入' if update_endpoints else '未配置，应用内更新不可用'))
    stamp = datetime.now().strftime('%Y%m%d%H%M')
    ios.run_flutter_build(
        [
            'flutter', 'build', 'ios', '--release', '--no-codesign',
            '--build-name', version, '--build-number', str(code),
            f'--dart-define=app_version={version}',
            f'--dart-define=build_stamp={stamp}',
        ],
        update_endpoints,
    )

    built, info = ios.built_app_info({
        'CFBundleIdentifier': BUNDLE_ID,
        'CFBundleDisplayName': LABEL,
        'CFBundleShortVersionString': version,
        'CFBundleVersion': str(code),
    })
    digest = ios.package_ipa(built, info, ipa, ldid)
    print(f'包名：{BUNDLE_ID}\n显示名：{LABEL}\n版本：{version}\nversionCode：{code}')
    print(f'IPA：{ipa}\n大小：{ipa.stat().st_size} 字节\nSHA256：{digest}')


def main():
    if len(sys.argv) != 2:
        raise SystemExit('用法：python3 tool/build_ios_release.py 1.0.22')
    version = sys.argv[1]
    try:
        code = version_code(version)
    except ValueError as error:
        raise SystemExit(str(error)) from None

    name, build = formal_version()
    if (name, build) != (version, code):
        raise SystemExit(
            f'pubspec.yaml 的正式版本是 {name}+{build}，和 {version}+{code} 不一致',
        )

    ldid = shutil.which('ldid')
    if ldid is None:
        raise SystemExit('找不到 ldid，请先运行 brew install ldid')

    out = ios.ROOT / 'build' / 'release' / version
    out.mkdir(parents=True, exist_ok=True)
    with ios.build_lock():
        build_release(version, code, ldid, out)


if __name__ == '__main__':
    main()
