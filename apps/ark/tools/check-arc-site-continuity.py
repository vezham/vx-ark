"""After pnpm nx run ark:build-mac, test Ark's own site state across an Arc re-import.

Uses synthetic profile numbers, a loopback-only origin, and a disposable Ark app.
No source browser, passwords or real website sessions are involved.
Checks AutoFill handoff on an empty form and switching providers in a live tab.
System authorization and biometric sign-in require separate manual checks.
The first launch checks the importer. The second checks relaunch before another
import. Pass --reimport-only to run just the first check.
"""
import argparse
import os
import plistlib
import re
import shutil
import subprocess
import tempfile
import threading
import uuid
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

ARK = Path(__file__).resolve().parents[3] / 'dist/ark/Build/Products/Debug/Ark.app'

# The site writes its own preferences on the first launch only. A second
# Space with the same profile must find the values set by the first one.
PAGE = b"""<!doctype html><title>Checking</title>
<form onsubmit="return false">
  <label>Sample account <input autocomplete="username webauthn"></label>
  <label>Sample password <input type="password" autocomplete="current-password"></label>
</form>
<script>
const marker = 'PROFILE_NO', init = INIT;
const pref = localStorage.getItem('pref');
if (init && pref === null) localStorage.setItem('pref', marker);
if (localStorage.getItem('pref') === marker) {
  const request = indexedDB.open('ark-demo', 1);
  request.onupgradeneeded = () => request.result.createObjectStore('settings');
  request.onsuccess = () => {
    const db = request.result;
    const tx = db.transaction('settings', init ? 'readwrite' : 'readonly');
    const store = tx.objectStore('settings');
    const previous = store.get('theme');
    let ok = false;
    previous.onsuccess = () => {
      if (init && previous.result === undefined) store.add(marker, 'theme');
      ok = previous.result === marker || (init && previous.result === undefined);
    };
    tx.oncomplete = () => {
      db.close();
      if (ok) document.title = 'Ark QA STAGE SPACE_NO';
    };
  };
}
</script>"""


class Site(BaseHTTPRequestHandler):
    def log_message(self, *_):
        pass

    def do_GET(self):
        markers = self.headers.get('Cookie', '').split('; ')
        flags = [v for v in markers if v.startswith('ark_demo_profile=')]
        if self.path == '/private-probe':
            if flags:
                self.server.errors.add((self.server.stage, self.path, 'regular marker in private window'))
            self.server.private_checks.add(self.server.stage)
            self.send_response(200)
            self.send_header('Set-Cookie', 'ark_demo_private=1; HttpOnly; Path=/; SameSite=Lax')
            self.send_header('Cache-Control', 'no-store')
            self.send_header('Content-Type', 'text/html; charset=utf-8')
            self.end_headers()
            self.wfile.write(b"""<!doctype html><title>Checking</title><script>
                if (localStorage.getItem('pref') === null) document.title = 'Private QA';
                </script>""")
            return
        if self.path == '/repeat' and self.server.stage == 'seed':
            self.server.stage = 'repeat'
            self.send_response(204)
            self.end_headers()
            return
        if self.path in ('/ark-site/30', '/ark-site/31', '/declined-archive'):
            self.server.errors.add((self.server.stage, self.path, 'unselected site opened'))
            self.send_error(403)
            return
        match = re.fullmatch(r'/ark-site/([0-9]{1,2})', self.path)
        if not match or int(match[1]) >= 30:
            self.send_error(404)
            return
        space = int(match[1])
        stage = self.server.stage
        initialize = stage == 'seed' and space < 18
        marker = str(space % 18)
        flag = 'ark_demo_profile=' + marker
        # Only compare the fixture's numeric marker. Never log request headers.
        if 'ark_demo_private=1' in markers:
            self.server.errors.add((stage, space, 'private marker in regular window'))
        if 'ark_demo_expired=1' in markers:
            self.server.errors.add((stage, space, 'expired marker returned'))
        if flags and flags != [flag]:
            self.server.errors.add((stage, space, 'wrong profile'))
            self.send_error(409)
            return
        if not initialize and not flags:
            print(f'Missing fixture marker in Space {space} ({stage})', flush=True)
            self.server.errors.add((stage, space, 'missing cookie'))
        self.server.checked[stage].add(space)
        self.send_response(200)
        if initialize:
            self.send_header('Set-Cookie', flag + '; HttpOnly; Path=/; Max-Age=600; SameSite=Lax')
            self.send_header('Set-Cookie', 'ark_demo_expired=1; HttpOnly; Path=/; Max-Age=0; SameSite=Lax')
        self.send_header('Cache-Control', 'no-store')
        self.send_header('Content-Type', 'text/html; charset=utf-8')
        self.end_headers()
        self.wfile.write(PAGE.replace(b'PROFILE_NO', marker.encode()).replace(b'INIT', b'true' if initialize else b'false')
                         .replace(b'STAGE', stage.encode()).replace(b'SPACE_NO', str(space).encode()))


def clean_test_data(container):
    # macOS owns the container metadata. Only remove our generated data, never
    # the container itself or any of the home-directory links macOS creates.
    if (container.parent != Path.home().resolve() / 'Library/Containers'
            or not re.fullmatch(r'app\.vezham\.ark\.qa\.migration\.sites[0-9a-f]{32}', container.name)):
        raise RuntimeError('Unexpected QA container')
    library = container / 'Data/Library'
    if not library.exists():
        return
    if library.resolve() != library:
        raise RuntimeError('Unexpected link in QA container path')
    for name in ('Application Support', 'WebKit', 'HTTPStorages', 'Cookies', 'Caches',
                 'Preferences', 'Saved Application State', 'Logs'):
        folder = library / name
        if not folder.is_symlink() and folder.is_dir():
            shutil.rmtree(folder)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--reimport-only', action='store_true')
    parser.add_argument('--screenshots', type=Path, help='New directory for the two synthetic onboarding previews')
    args = parser.parse_args()
    if args.screenshots:
        args.screenshots.mkdir(mode=0o700)
    identifier = 'app.vezham.ark.qa.migration.sites' + uuid.uuid4().hex
    container = Path.home().resolve() / 'Library/Containers' / identifier
    if os.path.lexists(container):
        raise SystemExit('Refusing to reuse an existing test container')
    with tempfile.TemporaryDirectory(prefix='ArkSites-') as folder, ThreadingHTTPServer(('127.0.0.1', 0), Site) as server:
        root = Path(folder)
        app = root / 'Ark.app'
        shutil.copytree(ARK, app, symlinks=True)
        info = app / 'Contents/Info.plist'
        metadata = plistlib.loads(info.read_bytes())
        metadata['CFBundleIdentifier'] = identifier
        info.write_bytes(plistlib.dumps(metadata))
        # Redirecting HOME to /tmp leaves WebKit's networking process without
        # write access to Default's cookie file. Give just this QA copy a real
        # macOS container, and use the same signed copy for both launches.
        entitlements = root / 'QA.entitlements'
        entitlements.write_bytes(plistlib.dumps({
            'com.apple.security.app-sandbox': True,
            'com.apple.security.network.client': True,
        }))
        subprocess.run(['codesign', '--force', '--sign', '-', '--entitlements', entitlements, app], check=True)
        subprocess.run(['codesign', '--verify', '--strict', app], check=True)
        kwargs = dict(PATH='/usr/bin:/bin', CFFIXED_USER_HOME=str(container / 'Data'),
                      ARK_MIGRATION_BASE=f'http://127.0.0.1:{server.server_port}')
        server.checked = {stage: set() for stage in ('seed', 'repeat', 'verify')}
        server.private_checks = set()
        server.errors = set()
        threading.Thread(target=server.serve_forever, daemon=True).start()
        try:
            for stage in (['seed'] if args.reimport_only else ['seed', 'verify']):
                server.stage = stage
                mode = 'arc-site-' + stage
                result = subprocess.run([app / 'Contents/MacOS/Ark', '-hasSeenWelcome', 'YES', '-ark.startFresh', 'NO',
                                         '-ApplePersistenceIgnoreState', 'YES', '-SUEnableAutomaticChecks', 'NO',
                                         '-ark.releaseNotes.showAfterUpdates', 'NO'],
                                        env=dict(**kwargs, ARK_MIGRATION_CHECK=mode,
                                                 ARK_SITE_PREVIEW='1' if args.screenshots else '0'),
                                        capture_output=True, text=True, timeout=120)
                lines = [s for s in result.stderr.splitlines() if s.startswith('[migration-check]')]
                if result.returncode or not any(f'PASS {mode} ' in s for s in lines):
                    print('\n'.join(lines), flush=True)
                    raise SystemExit(f'Ark failed {stage} check (exit {result.returncode})')
                for line in lines:
                    if any(key in line for key in ('native sign-in fields', 'Browser entitlement:', 'live provider changes')):
                        print(line, flush=True)
                if stage == 'seed' and args.screenshots:
                    for name in ('options.png', 'receipt.png'):
                        shutil.copyfile(container / 'Data/Library/Application Support/Synthetic Arc' / name,
                                        args.screenshots / name)
                if stage not in server.private_checks:
                    raise SystemExit(f'Private window did not reach the fixture during {stage}')
                for phase in (['seed', 'repeat'] if stage == 'seed' else ['verify']):
                    if len(server.checked[phase]) != 30:
                        raise SystemExit(f'Incomplete site requests during {phase}')
                label = 'Re-import' if stage == 'seed' else 'Relaunch before import'
                if server.errors:
                    raise SystemExit(f'{label} marker failures: {sorted(server.errors, key=str)}')
                print(f'{label}: verified storage in 30 Spaces and private-window isolation.', flush=True)
                print(f'PASS {label}: all 18 profiles retained the test cookie.', flush=True)
        finally:
            server.shutdown()
            clean_test_data(container)


if __name__ == '__main__':
    main()
