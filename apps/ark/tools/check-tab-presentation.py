"""Run after pnpm nx run ark:build-mac. Uses temporary homes, moves the cursor and enters fullscreen."""
import argparse
import json
import os
import ssl
import plistlib
import subprocess
import sys
import tempfile
import threading
from datetime import datetime
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path


class Page(BaseHTTPRequestHandler):
    def log_message(self, *_):
        pass

    def do_GET(self):
        colors = {'/red': '#e63742', '/blue': '#2264e5'}
        if self.path not in colors:
            self.send_error(404)
            return
        title = self.path[1:].title()
        self.send_response(200)
        self.send_header('Content-Type', 'text/html')
        self.end_headers()
        self.wfile.write(f'<title>{title}</title><body style="background:{colors[self.path]};'
                         f'color:white;font:48px system-ui;padding:40px">{title}</body>'.encode())


def resource_check(ark, root, server, version, baseline):
    folder = root / 'resources'
    home = folder / 'home'
    home.mkdir(parents=True)
    # A loopback-only server with a fresh, deliberately untrusted test certificate.
    # Never install its certificate or change the user's trust settings.
    with tempfile.TemporaryDirectory(dir=folder) as temp, ThreadingHTTPServer(('127.0.0.1', 0), Page) as tls:
        key, cert = Path(temp) / 'key', Path(temp) / 'cert'
        subprocess.run(['/usr/bin/openssl', 'req', '-x509', '-newkey', 'rsa:2048', '-nodes', '-days', '1',
                        '-subj', '/CN=localhost', '-keyout', key, '-out', cert], check=True, capture_output=True)
        context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
        context.load_cert_chain(cert, key)
        tls.socket = context.wrap_socket(tls.socket, server_side=True)
        threading.Thread(target=tls.serve_forever, daemon=True).start()
        env = {k: v for k, v in os.environ.items() if not k.startswith('ARK_')}
        env.update(HOME=str(home), CFFIXED_USER_HOME=str(home), ARK_COLUMNS_CHECK=str(folder),
                   ARK_CHECK_RESOURCES=str(server.server_port), ARK_CHECK_TLS_PORT=str(tls.server_port))
        args = [ark, '-hasSeenWelcome', 'YES', '-ark.releaseNotes.lastSeenVersion', version,
                '-ApplePersistenceIgnoreState', 'YES', '-SUEnableAutomaticChecks', 'NO', '-ark.startFresh', 'NO']
        for phase in ['initial', 'relaunch']:
            if phase == 'relaunch':
                env['ARK_CHECK_RELAUNCH'] = '1'
            start = datetime.now().strftime('%Y-%m-%d %H:%M:%S')
            log = folder / (phase + '.log')
            with log.open('w') as output:
                app = subprocess.Popen(args, env=env, stdout=output, stderr=subprocess.STDOUT)
                try:
                    app.wait(timeout=100)
                except subprocess.TimeoutExpired:
                    app.kill()
                    app.wait()
            report = log.read_text(errors='replace')
            for line in report.splitlines():
                if '[columns]' in line:
                    print(line, flush=True)
            if app.returncode:
                print('FAIL', phase, app.returncode, log)
                return False
            markers = {'trust': 'should not be called on the main thread', 'layout': 'Conflicting constraints',
                       'stall': 'main thread dispatch stuck', 'pointer': '[NSEvent trackingArea]',
                       'reentrant': 'laid out reentrantly'}
            events = subprocess.check_output(['/usr/bin/log', 'show', '--start', start, '--style', 'ndjson',
                                              '--predicate', f'processID == {app.pid} AND (messageType == error OR messageType == fault)'],
                                             text=True)
            messages = [json.loads(row).get('eventMessage', '') for row in events.splitlines() if row.strip()]
            counts = {key: sum(fragment in msg for msg in messages) for key, fragment in markers.items()}
            print(phase, counts, flush=True)
            if not baseline and (any(counts.values()) or (phase == 'initial' and not all(
                    check in report for check in ['redundant=0 changed=1', 'idleReleased=true visible=true draft=true media=true',
                                                 'CRITICAL media=true', 'PASS untrusted TLS', 'PASS restored idle']))):
                return False
            if phase == 'relaunch' and 'PASS restored 5000 pins' not in report:
                return False
    return True


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--app', type=Path, help='isolated Debug Ark.app')
    parser.add_argument('--resources', action='store_true', help='check autosaves, TLS, pressure and relaunch')
    parser.add_argument('--baseline', action='store_true', help='report pre-fix diagnostics for comparison')
    parser.add_argument('layouts', nargs='*')
    options = parser.parse_args()
    bundle = options.app or Path(__file__).resolve().parents[3] / 'dist/ark/Build/Products/Debug/Ark.app'
    ark = bundle.resolve() / 'Contents/MacOS/Ark'
    if not (ark.parent / 'Ark.debug.dylib').exists():
        parser.error('Use a Debug test app, never an installed release.')
    version = plistlib.loads((ark.parents[1] / 'Info.plist').read_bytes())['CFBundleShortVersionString']
    layouts = ('left', 'right', 'top', 'bottom')
    root = Path(tempfile.mkdtemp(prefix='ArkTabPresentation-', dir='/private/tmp'))
    print(root, flush=True)
    failed = []
    with ThreadingHTTPServer(('127.0.0.1', 0), Page) as server:
        threading.Thread(target=server.serve_forever, daemon=True).start()
        if options.resources:
            return int(not resource_check(ark, root, server, version, options.baseline))
        for layout in options.layouts or layouts:
            if layout not in layouts:
                raise ValueError(layout)
            folder = root / layout
            home = folder / 'home'
            home.mkdir(parents=True)
            env = {k: v for k, v in os.environ.items() if not k.startswith('ARK_')}
            env.update(HOME=str(home), CFFIXED_USER_HOME=str(home), ARK_COLUMNS_CHECK=str(folder),
                       ARK_CHECK_TAB_PRESENTATION=str(server.server_port))
            args = [ark, '-hasSeenWelcome', 'YES', '-ark.sidebar.position', layout,
                    '-ark.releaseNotes.lastSeenVersion', version, '-ApplePersistenceIgnoreState', 'YES',
                    '-SUEnableAutomaticChecks', 'NO', '-ark.startFresh', 'NO']
            start = datetime.now().strftime('%Y-%m-%d %H:%M:%S')
            with (folder / 'app.log').open('w') as log:
                app = subprocess.Popen(args, env=env, stdout=log, stderr=subprocess.STDOUT)
                try:
                    app.wait(timeout=120)
                except subprocess.TimeoutExpired:
                    app.kill()
                    app.wait()
            output = (folder / 'app.log').read_text(errors='replace')
            for line in output.splitlines():
                if '[columns]' in line:
                    print(line, flush=True)
            predicate = (f'processID == {app.pid} AND (eventMessage CONTAINS "laid out reentrantly" '
                         'OR eventMessage CONTAINS "NSInternalInconsistencyException" '
                         'OR eventMessage CONTAINS "Conflicting constraints" '
                         'OR eventMessage CONTAINS "[NSEvent trackingArea]")')
            diagnostics = subprocess.check_output(['/usr/bin/log', 'show', '--start', start, '--style', 'compact',
                                                   '--predicate', predicate], text=True)
            (folder / 'diagnostics.log').write_text(diagnostics)
            if app.returncode or output.count('[columns] PASS ') != 6 or (not options.baseline and any(
                    marker in diagnostics + output for marker in
                    ('laid out reentrantly', 'NSInternalInconsistencyException', 'Conflicting constraints',
                     '[NSEvent trackingArea]'))):
                failed.append(layout)
                print(f'FAILED {layout} (exit {app.returncode}), see {folder}', flush=True)
    return int(bool(failed))


if __name__ == '__main__':
    sys.exit(main())
