"""[INPUT] A checked-in minimum lock and the public Reminders Connector stable release.
[OUTPUT] A verified archive and effective release lock in the build's staging directory.
[POS] Shared release contract for Palboo and Volair. See scripts/AGENTS.md.
"""
import argparse
import hashlib
import json
from pathlib import Path
import plistlib
import re
import shutil
import stat
import subprocess
import sys
import tempfile
import zipfile

REPOSITORY = '0xTotoroX/reminders-connector'
LATEST = f'https://api.github.com/repos/{REPOSITORY}/releases/latest'
APP_NAME = 'Reminders Connector.app'
APP_ID = 'local.reminders-connector.app'
TEAM_ID = 'DH633SSZGP'
LOCK = 'reminders-connector.json'
ARCHIVE = 'RemindersConnector.zip'
VERSION = r'(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)'


def version_key(value):
    match = re.fullmatch(VERSION, value) if isinstance(value, str) else None
    if not match:
        raise ValueError(f'Invalid stable connector version: {value!r}')
    return tuple(map(int, match.groups()))


def read_lock(path):
    data = json.loads(path.read_bytes())
    version_key(data['version'])
    build, sha = data['build'], data['sha256']
    if type(build) is not int or build < 13 or not re.fullmatch(r'[a-f0-9]{64}', sha):
        raise ValueError('Invalid connector build or SHA-256')
    return {'version': data['version'], 'build': build, 'sha256': sha}


def sha256(path):
    with path.open('rb') as handle:
        digest = hashlib.sha256()
        for chunk in iter(lambda: handle.read(1024 * 1024), b''):
            digest.update(chunk)
        return digest.hexdigest()


def download(url, destination, size_limit):
    subprocess.run(
        ['/usr/bin/curl', '-q', '--fail', '--silent', '--show-error', '--location',
         '--proto', '=https', '--proto-redir', '=https', '--http1.1',
         '--retry', '2', '--retry-all-errors',
         '--connect-timeout', '15', '--max-time', '180', '--max-filesize', str(size_limit),
         '--header', 'Cache-Control: no-cache', '--user-agent', 'RemindersConnectorRelease/1',
         '--output', destination, url],
        check=True,
    )


def release_asset(release, name, limit):
    base = f'https://github.com/{REPOSITORY}/releases/download/{release["tag_name"]}'
    assets = [asset for asset in release['assets'] if asset.get('name') == name]
    if len(assets) != 1:
        raise ValueError(f'Expected one stable release asset named {name}')
    asset = assets[0]
    checksum = asset.get('digest', '')
    if (asset.get('state') != 'uploaded' or asset.get('browser_download_url') != f'{base}/{name}'
            or not isinstance(checksum, str) or not re.fullmatch(r'sha256:[a-f0-9]{64}', checksum)
            or type(asset.get('size')) is not int or not 0 < asset['size'] <= limit):
        raise ValueError(f'Invalid release metadata for {name}')
    return asset


def fetch_asset(asset, destination, local=None):
    if local and local.is_file() and 'sha256:' + sha256(local) == asset['digest']:
        shutil.copyfile(local, destination)
    else:
        download(asset['browser_download_url'], destination, asset['size'])
    if (destination.stat().st_size != asset['size']
            or 'sha256:' + sha256(destination) != asset['digest']):
        raise ValueError(f'SHA-256 or size mismatch for {asset["name"]}')


def latest_lock(baseline, scratch):
    metadata = scratch / 'github-release.json'
    size_limit = 1024 * 1024
    try:
        download(LATEST, metadata, size_limit)
        payload = metadata.read_bytes()
    except subprocess.CalledProcessError as download_error:
        if not shutil.which('gh'):
            raise
        try:
            payload = subprocess.check_output(
                ['gh', 'api', '--hostname', 'github.com', f'repos/{REPOSITORY}/releases/latest'],
                stderr=subprocess.DEVNULL, timeout=30,
            )
        except (OSError, subprocess.SubprocessError):
            raise download_error from None
        if len(payload) > size_limit:
            raise ValueError('GitHub release metadata exceeds the download limit')
    release = json.loads(payload)
    tag = release['tag_name']
    if (not isinstance(tag, str) or not tag.startswith('v')
            or release.get('draft') is not False or release.get('prerelease') is not False):
        raise ValueError('GitHub did not report a published stable connector release')
    version = tag[1:]
    if version_key(version) < version_key(baseline['version']):
        raise ValueError('The upstream stable release is older than the source lock')
    receipt = scratch / 'github-receipt.json'
    receipt_asset = release_asset(release, f'RemindersConnector-{version}.json', 64 * 1024)
    fetch_asset(receipt_asset, receipt)
    resolved = read_lock(receipt)
    if resolved['version'] != version:
        raise ValueError('The release tag and connector manifest version do not match')
    if version == baseline['version']:
        if resolved != baseline:
            raise ValueError('The stable release changed the existing locked version')
    elif resolved['build'] <= baseline['build']:
        raise ValueError('The new stable version must increase the connector build number')
    package = release_asset(
        release, f'RemindersConnector-{version}-macos-universal.zip',
        256 * 1024 * 1024,
    )
    if package['digest'] != 'sha256:' + resolved['sha256']:
        raise ValueError('The connector manifest and GitHub archive digests do not match')
    return resolved, package


def verify_app(archive, lock, scratch):
    with zipfile.ZipFile(archive) as zipped:
        for entry in zipped.infolist():
            parts = entry.filename.rstrip('/').split('/')
            kind = stat.S_IFMT(entry.external_attr >> 16)
            if (parts[0] != APP_NAME or any(part in ('', '.', '..') for part in parts)
                    or '\\' in entry.filename or kind not in (0, stat.S_IFDIR, stat.S_IFREG)):
                raise ValueError('Unexpected member in the connector archive')
    extracted = scratch / 'unpacked'
    extracted.mkdir()
    subprocess.run(['/usr/bin/ditto', '-x', '-k', archive, extracted], check=True)
    app = extracted / APP_NAME
    requirement = (f'anchor apple generic and identifier "{APP_ID}" '
                   f'and certificate leaf[subject.OU] = "{TEAM_ID}"')
    subprocess.run(
        ['/usr/bin/codesign', '--verify', '--deep', '--strict', '--all-architectures',
         '-R', '=' + requirement, app],
        check=True,
    )
    info = plistlib.loads((app / 'Contents/Info.plist').read_bytes())
    if (info.get('CFBundleIdentifier') != APP_ID
            or info.get('CFBundleShortVersionString') != lock['version']
            or str(info.get('CFBundleVersion')) != str(lock['build'])
            or info.get('CFBundleExecutable') != 'RemindersConnector'):
        raise ValueError('Signed connector identity, version or build does not match the release lock')
    architectures = subprocess.check_output(
        ['/usr/bin/lipo', '-archs', app / 'Contents/MacOS/RemindersConnector'], text=True,
    ).split()
    if not {'arm64', 'x86_64'}.issubset(architectures):
        raise ValueError('The stable connector must support both Mac architectures')


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('lock', type=Path)
    output = parser.add_mutually_exclusive_group(required=True)
    output.add_argument('--stage', type=Path, help='New staging directory for the archive and lock')
    output.add_argument('--check', action='store_true', help='Require an already packaged lock to be current')
    parser.add_argument('--archive', type=Path, help='Reuse a local archive if its digest matches')
    args = parser.parse_args()
    try:
        baseline = read_lock(args.lock)
        parent = args.stage.parent if args.stage else None
        with tempfile.TemporaryDirectory(prefix='.connector-release-', dir=parent) as temporary:
            scratch = Path(temporary)
            lock, archive = latest_lock(baseline, scratch)
            if args.stage:
                fetch_asset(archive, scratch / ARCHIVE, args.archive)
                verify_app(scratch / ARCHIVE, lock, scratch)
                result = scratch / 'verified'
                result.mkdir()
                (scratch / ARCHIVE).replace(result / ARCHIVE)
                (result / LOCK).write_text(json.dumps(lock, indent=2) + '\n')
                result.rename(args.stage)
            elif lock != baseline:
                raise ValueError(f'The stable connector is now {lock["version"]}. Rebuild this release candidate.')
        print(f'Reminders Connector {lock["version"]} (build {lock["build"]}), SHA-256 {lock["sha256"]}')
    except (KeyError, TypeError, ValueError, OSError, subprocess.CalledProcessError, zipfile.BadZipFile) as error:
        print(f'Reminders Connector: {error}', file=sys.stderr)
        return 1
    return 0


if __name__ == '__main__':
    sys.exit(main())
