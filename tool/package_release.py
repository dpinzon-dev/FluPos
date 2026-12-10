"""Package the Android app and its committed source; the Odoo addon is separate."""
import argparse
import hashlib
import json
from pathlib import Path
import re
import subprocess
import zipfile


ROOT = Path(__file__).resolve().parents[1]


def git(*args):
    return subprocess.check_output(
        ['git', '-c', f'safe.directory={ROOT.as_posix()}', '-C', str(ROOT), *args],
        text=True,
    ).strip()


def validate_source(archive, prefix):
    for name in archive.namelist():
        path = Path(name)
        if path.is_absolute() or '..' in path.parts:
            raise ValueError(f'Unsafe archive path: {name}')
        forbidden = {'.git', '.tooling', '.dart_tool', 'build', 'dist',
                     'flu_pos_session_guard'}
        if forbidden.intersection(path.parts):
            raise ValueError(f'Unexpected source archive entry: {name}')
        if path.suffix in {'.jks', '.keystore'} or path.name in {
            'key.properties', 'private-settings.json', 'private-ssh.json', '.env',
        }:
            raise ValueError(f'Private file in source archive: {name}')
    for required in ['LICENSE', 'NOTICE', 'README.md', 'README.es.md', 'pubspec.yaml']:
        if prefix + required not in archive.namelist():
            raise ValueError(f'Missing release source file: {required}')


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--edition', choices=['normal', 'plus'], default='normal')
    parser.add_argument('--check-only', action='store_true',
                        help='Check source edition and inputs without creating archives.')
    args = parser.parse_args()
    match = re.search(r'^version:\s*(\d+\.\d+\.\d+)\+(\d+)\s*$',
                      (ROOT/'pubspec.yaml').read_text(encoding='utf-8'), re.MULTILINE)
    if not match:
        raise ValueError('pubspec.yaml must declare version: x.y.z+build')
    version, build = match.groups()
    brand = 'FluPos-Plus' if args.edition == 'plus' else 'FluPos'
    package = 'com.flupos.flu_pos' + ('.plus' if args.edition == 'plus' else '')
    gradle = (ROOT/'android/app/build.gradle.kts').read_text(encoding='utf-8')
    app_id = re.search(r'applicationId\s*=\s*"([^"]+)"', gradle)
    if app_id is None or app_id.group(1) != package:
        raise ValueError('Selected edition does not match the checked-out Android source')
    dist = ROOT/'dist'
    apk = dist/f'{brand}-{version}.apk'
    if not apk.is_file():
        raise FileNotFoundError(f'Build and verify the signed APK first: {apk}')
    if (ROOT/'flu_pos_session_guard').exists():
        raise ValueError('Move the Odoo addon to its sibling repository before packaging')
    revision = git('rev-parse', 'HEAD')
    if args.check_only:
        print(json.dumps({'edition': args.edition, 'version': version, 'build': build,
                          'package': package, 'revision': revision, 'apk': apk.name}))
        return
    if git('status', '--porcelain'):
        raise ValueError('Commit all intended source changes before packaging')
    source = dist/f'{brand}-{version}-source.zip'
    prefix = f'{brand}-{version}/'
    subprocess.check_call(['git', '-c', f'safe.directory={ROOT.as_posix()}',
                           '-C', str(ROOT), 'archive', '--format=zip',
                           f'--prefix={prefix}', '--output', str(source), 'HEAD'])
    with zipfile.ZipFile(source) as archive:
        validate_source(archive, prefix)
    info = dist/f'RELEASE-{brand}-{version}.txt'
    info.write_text(
        f'{brand} {version} ({build})\nSource revision: {revision}\n'
        f'Android package: {package}\nLicense: AGPL-3.0-only for original app code.\n\n'
        'Session Guard is maintained and distributed separately. Its source is not\n'
        'included in this app repository or release archive. See its own README.\n'
        'Build instructions: README.md / README.es.md in the source archive.\n'
        'Private credentials and signing keys are excluded. Updating an installed\n'
        'app requires its original package ID and signing key.\n', encoding='utf-8')
    bundle = dist/f'{brand}-{version}-release.zip'
    with zipfile.ZipFile(bundle, 'w', zipfile.ZIP_DEFLATED) as archive:
        for file in [apk, source, ROOT/'LICENSE', ROOT/'NOTICE', info]:
            archive.write(file, file.name)
    checksum = dist/f'SHA256SUMS-{brand}-{version}.txt'
    checksum.write_text(''.join(
        hashlib.sha256(file.read_bytes()).hexdigest()+'  '+file.name+'\n'
        for file in [apk, source, bundle]), encoding='utf-8')
    print(f'Source revision: {revision}')
    print(checksum.read_text(encoding='utf-8'))


if __name__ == '__main__':
    main()
