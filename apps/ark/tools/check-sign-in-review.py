"""Run after pnpm nx run ark:build-mac. Only synthetic data, in a network-disabled QA copy."""
import json
import os
import plistlib
import shutil
import subprocess
import tempfile
import time
import uuid
from pathlib import Path


def identifier():
    return str(uuid.uuid4()).upper()


def fixture():
    profiles = [dict(id=identifier(), name=f'Profile {i}') for i in range(1, 18)]
    keys = [None] + [p['id'] for p in profiles]
    spaces, favorites = [], {}
    for i in range(30):
        profile = keys[i % len(keys)]
        pin = dict(id=identifier(), url='https://other.invalid/', title='', isPinned=True,
                   lastActive=0, pinnedHomeURL='https://common.invalid:443/pin?test#section')
        tab = dict(id=identifier(), url='https://common.invalid:8443/tab', title='', isPinned=False, lastActive=0)
        spaces.append(dict(id=identifier(), name=f'Space {i}', colorIndex=0, symbol='circle',
                           websiteProfileID=profile, pinned=[pin], today=[tab]))
        split = dict(focusedIndex=0, layout=dict(divided=dict(stacked=False, fraction=0.5,
                     first=dict(page={'_0': 'https://common.invalid/'}), second=dict(page={'_0': 'https://split.invalid/'}))))
        favorites[profile or 'default'] = [dict(id=identifier(), title='', url='https://common.invalid/', order=0, split=split)]
    return dict(settings=dict(websiteProfiles=profiles), spaces=spaces, favorites=[], profileFavorites=favorites, archive=[])


def run(ark, snapshot, expected):
    # Give the isolated browser current Today tabs so the normal archive sweep leaves them in place.
    now = time.time() - 978307200  # Foundation reference date, 1 January 2001
    for space in snapshot['spaces']:
        for tab in space['today'] + space['pinned']:
            tab['lastActive'] = now
    bundle = 'app.vezham.ark.qa.migration.review' + uuid.uuid4().hex
    container = Path.home().resolve() / 'Library/Containers' / bundle
    if os.path.lexists(container):
        raise SystemExit('Refusing to reuse an existing container')
    with tempfile.TemporaryDirectory(prefix='ArkReview-') as folder:
        app = Path(folder) / 'Ark.app'
        shutil.copytree(ark, app, symlinks=True)
        info = app / 'Contents/Info.plist'
        meta = plistlib.loads(info.read_bytes())
        meta.update(CFBundleIdentifier=bundle, CFBundleName='Ark Review QA', CFBundleDisplayName='Ark Review QA')
        info.write_bytes(plistlib.dumps(meta))
        entitlements = Path(folder) / 'QA.entitlements'
        entitlements.write_bytes(plistlib.dumps({'com.apple.security.app-sandbox': True}))
        subprocess.run(['codesign', '--force', '--sign', '-', '--entitlements', entitlements, app], check=True)
        subprocess.run(['codesign', '--verify', '--strict', app], check=True)
        try:
            for mode in ('review-seed', 'review-verify'):
                result = subprocess.run([app / 'Contents/MacOS/Ark', '-hasSeenWelcome', 'YES',
                                         '-ApplePersistenceIgnoreState', 'YES', '-SUEnableAutomaticChecks', 'NO',
                                         '-ark.releaseNotes.showAfterUpdates', 'NO'],
                                        input=json.dumps(snapshot), text=True, capture_output=True, timeout=120,
                                        env=dict(PATH='/usr/bin:/bin', CFFIXED_USER_HOME=str(container / 'Data'),
                                                 ARK_MIGRATION_BASE='http://127.0.0.1', ARK_MIGRATION_CHECK=mode))
                lines = [s for s in result.stderr.splitlines() if s.startswith('[migration-check]')]
                for line in lines:
                    print(line, flush=True)
                if result.returncode or not any(f'PASS {mode} {expected}' in s for s in lines):
                    raise SystemExit(f'Ark failed {mode} (exit {result.returncode})')
        finally:
            library = container / 'Data/Library'
            if library.resolve() == library:
                for name in ('Application Support', 'WebKit', 'HTTPStorages', 'Cookies', 'Caches',
                             'Preferences', 'Saved Application State', 'Logs'):
                    path = library / name
                    if path.is_dir() and not path.is_symlink():
                        shutil.rmtree(path)


if __name__ == '__main__':
    ark = Path(__file__).resolve().parents[3] / 'dist/ark/Build/Products/Debug/Ark.app'
    run(ark, fixture(), 'profiles=18 spaces=30 sites=54 opened=18 empty=0 drafts=0')
    # A profile can lose its last Space and still have Favourites, or be completely empty.
    partial = fixture()
    partial['spaces'] = partial['spaces'][:16]
    del partial['profileFavorites'][partial['settings']['websiteProfiles'][-1]['id']]
    run(ark, partial, 'profiles=18 spaces=16 sites=50 opened=18 empty=1 drafts=1')
