#!/usr/bin/env python3
"""Check Timon's signed stable offer and deploy a matching GitHub release."""

import datetime
import json
import pathlib
import re
import subprocess
import sys
import urllib.request

PROJECT = 'compose-override-1080p-driver-nmaqvj'
CONTAINER = PROJECT + '-pumba-1'
HERE = pathlib.Path(__file__).resolve().parent
API = 'https://api.github.com/repos/'
UPSTREAM = 'ai-timon/timon'
FORK = 'Moonatique/pumba'
FAILED_RELEASE = pathlib.Path('/var/lib/pumba-updates/failed-release')
VERSION = re.compile(r'[0-9]{1,6}\.[0-9]{1,6}\.[0-9]{1,6}')
SHA = re.compile(r'[a-f0-9]{64}')
CAUTION = re.compile(
    r'\bbreaking\b|\bincompatib\w*|\b(?:data loss|destructive|irreversible|'
    r'manual (?:step|intervention|migration)|roll back|rollback|downgrade|regression|'
    r'back up before|backup before|before upgrading|before updating)\b', re.I,
)

LOCAL_API = """
const fs = require('node:fs');
const [method, path] = process.argv.slice(1);
const home = process.env.TIMON_HOME;
const token = fs.readFileSync(home + '/daemon-token', 'utf8').trim();
fetch('http://127.0.0.1:3010' + path, { method,
  headers: { authorization: 'Bearer ' + token }, signal: AbortSignal.timeout(60000),
}).then(async res => {
  if (!res.ok) throw new Error('Timon rejected the update request');
  console.log(JSON.stringify(await res.json()));
}).catch(() => { process.exitCode = 1; });
"""

WRITE_STATUS = """
const fs = require('node:fs');
const path = require('node:path');
const dir = path.join(process.env.TIMON_HOME, 'plugins-data', 'pumba-updates');
fs.mkdirSync(dir, { recursive: true, mode: 0o700 });
const target = path.join(dir, 'status.json');
const temp = target + '.' + process.pid;
fs.writeFileSync(temp, fs.readFileSync(0), { mode: 0o600, flag: 'wx' });
fs.renameSync(temp, target);
"""


def local_api(method, path):
    return json.loads(subprocess.check_output(
        ['docker', 'exec', CONTAINER, 'node', '-e', LOCAL_API, method, path], timeout=70,
    ))


def get_json(url):
    request = urllib.request.Request(url, headers={
        'Accept': 'application/vnd.github+json',
        'User-Agent': 'Pumba-Updater',
    })
    with urllib.request.urlopen(request, timeout=20) as response:
        return json.loads(response.read(5_000_000))


def version_tuple(version):
    if not isinstance(version, str) or not VERSION.fullmatch(version):
        raise ValueError('Expected a stable version number')
    return tuple(map(int, version.split('.')))


def review(releases, installed, candidate):
    old, new = version_tuple(installed), version_tuple(candidate)
    warnings = []
    observed = set()
    for release in releases:
        tag = release.get('tag_name', '')
        if release.get('draft') or release.get('prerelease') or not VERSION.fullmatch(tag.removeprefix('v')):
            continue
        version = version_tuple(tag.removeprefix('v'))
        observed.add(version)
        if old < version <= new:
            notes = release.get('body') or ''
            if not notes.strip():
                warnings.append(tag + ': release notes are missing')
            for line in notes.splitlines():
                if CAUTION.search(line):
                    warnings.append(tag + ': ' + line.strip()[:360])
    if old not in observed or new not in observed:
        warnings.append('GitHub did not return the full release history for this upgrade.')
    return warnings[:12]


def artifact_for(status):
    installed = status.get('installed')
    version_tuple(installed)
    offer = status.get('available')
    if status.get('channel') != 'stable' or status.get('releasesOverride'):
        return None
    if status.get('state') != 'available' or not offer:
        return None
    candidate = offer['version']
    if version_tuple(candidate) <= version_tuple(installed):
        raise ValueError('The candidate must be newer than the running release')
    name = f'timon-desktop_{candidate}_amd64.deb'
    url = f'https://github.com/{UPSTREAM}/releases/download/v{candidate}/{name}'
    for artifact in offer['artifacts']:
        if artifact.get('name') == name and artifact.get('url') == url:
            digest, size = artifact['sha256'], artifact['size']
            if SHA.fullmatch(digest) and type(size) is int and 0 < size < 2_000_000_000:
                return candidate, digest, size, url
    raise ValueError('The stable offer has no verified amd64 package at the expected GitHub URL')


def main(check_only):
    state = {}

    def publish(phase, **fields):
        state.update(fields, phase=phase, checked=datetime.datetime.now(datetime.timezone.utc).isoformat())
        subprocess.run(
            ['docker', 'exec', '-i', CONTAINER, 'node', '-e', WRITE_STATUS],
            input=json.dumps(state), text=True, check=True, timeout=15,
        )
        print(phase, flush=True)

    try:
        status = local_api('POST', '/api/updates/check')
        state['installed'] = status['installed']
        selected = artifact_for(status)
        if not selected:
            if status['state'] == 'failed':
                return publish('failed')
            valid_channel = status.get('channel') == 'stable' and not status.get('releasesOverride')
            return publish('up_to_date' if status['state'] == 'up_to_date' and valid_channel else 'waiting_for_stable')
        version, digest, size, url = selected
        state.update(candidate=version, digest=digest)
        releases = get_json(API + UPSTREAM + '/releases?per_page=100')
        warnings = review(releases, status['installed'], version)
        if warnings:
            approval = get_json(
                'https://raw.githubusercontent.com/' + FORK + '/hakuna-matata/deploy/pumba/approved-release.json'
            )
            if approval != {'version': version, 'sha256': digest}:
                return publish('review', warnings=warnings)
        if local_api('GET', '/api/updates/missions')['working'] != 0:
            return publish('waiting')
        if check_only:
            return publish('available')
        if FAILED_RELEASE.is_file():
            last_attempt = json.loads(FAILED_RELEASE.read_text())
            if last_attempt['digest'] == digest:
                return publish(last_attempt['phase'])
        publish('deploying')
        # Keep a failed or interrupted deployment from restarting production again.
        FAILED_RELEASE.write_text(json.dumps({'digest': digest, 'phase': 'failed'}))
        apply_result = subprocess.run(
            [str(HERE / 'apply-release.sh'), status['installed'], version, digest, str(size), url],
        )
        if apply_result.returncode == 42:
            FAILED_RELEASE.write_text(json.dumps({'digest': digest, 'phase': 'manual_migration'}))
            return publish('manual_migration')
        apply_result.check_returncode()
        FAILED_RELEASE.unlink()
        state.clear()
        publish('up_to_date', installed=version)
    except Exception as error:
        print(type(error).__name__, file=sys.stderr)
        publish('failed')
        raise SystemExit(1)


if __name__ == '__main__':
    main('--check' in sys.argv[1:])
