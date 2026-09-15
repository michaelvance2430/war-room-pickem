#!/usr/bin/env python3
"""Fail-closed archive gate. Evidence contains no credentials or member data."""
import argparse
import datetime as dt
import hashlib
import json
import os
from pathlib import Path
import plistlib
import re
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[1]


def git(*args):
    return subprocess.check_output(['git', '-C', str(ROOT), *args], text=True).strip()


def digest(data):
    return hashlib.sha256(data).hexdigest()


def source_digest():
    paths = git('ls-files', 'native-ios', 'supabase/functions', 'scripts').splitlines()
    # Hash names and content, including the release gate itself; ignore local evidence.
    return digest(b''.join(p.encode() + b'\0' + (ROOT / p).read_bytes() + b'\0'
                           for p in sorted(paths) if (ROOT / p).is_file()))


def validate(contract, evidence, fingerprint, now):
    def require(condition, message):
        if not condition:
            raise ValueError(message)
    require(evidence.get('project_id') == contract['project_id'], 'Wrong live project')
    observed = dt.datetime.fromisoformat(evidence['verified_at'].replace('Z', '+00:00'))
    age = (now - observed).total_seconds()
    require(0 <= age <= 86400, 'Live evidence is stale or future-dated; refresh before archiving/uploading')
    require(evidence.get('source_sha256') == fingerprint, 'Evidence does not match this source tree; rerun checks')
    require(set(contract['migrations']) <= set(evidence.get('migrations', [])), 'Required migration missing from production')
    for name, dependency in contract['functions'].items():
        actual = evidence.get('functions', {}).get(name, {})
        require(actual.get('status') == 'ACTIVE', name + ' is not active')
        require(actual.get('verify_jwt') is True, name + ' JWT verification not confirmed')
        require(actual.get('version', 0) >= dependency['minimum_version'], name + ' is an old deployed version')
        expected_hash = digest((ROOT / dependency['source']).read_bytes())
        require(actual.get('source_sha256') == expected_hash, name + ' deployed code differs from release source')
    for name in contract['checks']:
        require(evidence.get('checks', {}).get(name) == 'passed', name + ' has no passing evidence')


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('--fingerprint', action='store_true')
    parser.add_argument('--archive-phase', action='store_true')
    parser.add_argument('--verify-archive', type=Path)
    parser.add_argument('--verify-review', action='store_true')
    args = parser.parse_args()
    if args.archive_phase and os.environ.get('ACTION') != 'install':
        return
    fingerprint = source_digest()
    if args.fingerprint:
        print(fingerprint)
        return
    contract = json.loads((ROOT / 'native-ios/release-contract.json').read_text())
    evidence = json.loads((ROOT / '.release-evidence.json').read_text())
    if git('status', '--porcelain', '--untracked-files=normal'):
        raise ValueError('Working tree is not clean; commit or remove pending changes before archiving')
    for feature, commit in contract['required_commits'].items():
        if subprocess.run(['git', '-C', str(ROOT), 'merge-base', '--is-ancestor', commit, 'HEAD']).returncode:
            raise ValueError('Missing approved change: ' + feature)
    for feature, commit in contract.get('excluded_commits', {}).items():
        if subprocess.run(['git', '-C', str(ROOT), 'merge-base', '--is-ancestor', commit, 'HEAD']).returncode == 0:
            raise ValueError('Held feature included in this repair release: ' + feature)
    project = (ROOT / 'native-ios/WarRoom.xcodeproj/project.pbxproj').read_text()
    for key, expected in [('CURRENT_PROJECT_VERSION', contract['build']), ('MARKETING_VERSION', contract['version'])]:
        values = re.findall(key + r' = ([^;]+);', project)
        if len(values) != 6 or set(values) != {expected}:
            raise ValueError('Release identity mismatch: ' + key)
    now = dt.datetime.now(dt.timezone.utc)
    validate(contract, evidence, fingerprint, now)
    receipt = dict(build=contract['build'], version=contract['version'], commit=git('rev-parse', 'HEAD'),
                   source_sha256=fingerprint, evidence=evidence)
    if args.verify_review:
        if not args.verify_archive:
            raise ValueError('Review verification requires the exact signed archive')
        review = json.loads((ROOT / '.review-evidence.json').read_text())
        validate_review(contract, review, receipt)
    if args.verify_archive:
        app = args.verify_archive / 'Products/Applications/WarRoom.app'
        info = plistlib.loads((app / 'Info.plist').read_bytes())
        if (info['CFBundleVersion'], info['CFBundleShortVersionString'], info['CFBundleIdentifier']) != (
                contract['build'], contract['version'], contract['bundle_id']):
            raise ValueError('Archive identity differs from release contract')
        archived = json.loads((app / 'ReleaseProvenance.json').read_text())
        validate_archive_receipt(archived, receipt)
    elif args.archive_phase:
        app = Path(os.environ['TARGET_BUILD_DIR']) / os.environ['CONTENTS_FOLDER_PATH']
        app.mkdir(parents=True, exist_ok=True)
        (app / 'ReleaseProvenance.json').write_text(json.dumps(receipt, indent=2) + '\n')
    print('PASS: release source, identity, live dependencies, checks and archive provenance')


def validate_archive_receipt(archived, current):
    # The signed receipt is historical. Refreshing live verification must not
    # require rebuilding an unchanged binary merely to replace its timestamp.
    for field in ('build', 'version', 'commit', 'source_sha256'):
        if archived.get(field) != current.get(field):
            raise ValueError('Archive does not match the currently verified release: ' + field)
    if archived.get('evidence', {}).get('source_sha256') != current['source_sha256']:
        raise ValueError('Archived evidence does not match the release source')


def validate_review(contract, review, receipt):
    if review.get('source_sha256') != receipt['source_sha256'] or review.get('build') != receipt['build']:
        raise ValueError('Review evidence belongs to another build/source')
    for name in contract.get('review_checks', []):
        if review.get('checks', {}).get(name) != 'passed':
            raise ValueError('Review blocked: ' + name)
    recording = Path(review['recording_path'])
    if recording.suffix.lower() not in ('.mov', '.mp4') or not recording.is_file():
        raise ValueError('Physical-device recording file missing')
    if digest(recording.read_bytes()) != review.get('recording_sha256'):
        raise ValueError('Physical-device recording differs from verified evidence')


if __name__ == '__main__':
    try:
        main()
    except (ValueError, KeyError, OSError, subprocess.CalledProcessError) as error:
        print('error: iOS release blocked: ' + str(error), file=sys.stderr)
        sys.exit(1)
