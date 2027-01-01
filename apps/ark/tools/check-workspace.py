"""Run the Mac workspace checks sequentially. Uses the real pointer and disposable homes."""
import argparse
import os
import plistlib
import subprocess
import tempfile
import threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path


DEFAULT_APP = Path(__file__).resolve().parents[3] / 'dist/ark/Build/Products/Debug/Ark.app'
EDGES = ('left', 'right', 'top', 'bottom')


class Page(BaseHTTPRequestHandler):
    def log_message(self, *_):
        pass

    def do_GET(self):
        self.send_response(200)
        self.send_header('Content-Type', 'text/html')
        self.end_headers()
        self.wfile.write(b'<title>Workspace</title><body style="background:#eee">QA</body>')


def check(app, version, root, port, test, edge, mode):
    folder = root / f'{test}-{edge}-{mode}'
    home = folder / 'home'
    home.mkdir(parents=True)
    env = {k: v for k, v in os.environ.items() if not k.startswith('ARK_')}
    env.update(HOME=str(home), CFFIXED_USER_HOME=str(home), ARK_COLUMNS_CHECK=str(folder),
               ARK_CHECK_AUDIO_PORT=str(port), ARK_CHECK_PAGE_URL=f'http://127.0.0.1:{port}/')
    env[f'ARK_CHECK_{test}'] = mode
    args = [app / 'Contents/MacOS/Ark', '-ark.sidebar.position', edge,
            '-hasSeenWelcome', 'YES', '-ark.releaseNotes.lastSeenVersion', version,
            '-ApplePersistenceIgnoreState', 'YES', '-SUEnableAutomaticChecks', 'NO', '-ark.startFresh', 'NO']
    log = folder / 'qa.log'
    with log.open('w') as output:
        try:
            result = subprocess.run(args, env=env, stdout=output, stderr=subprocess.STDOUT, timeout=120)
        except subprocess.TimeoutExpired:
            print(f'TIMEOUT {folder.name}', flush=True)
            return False
    lines = [line for line in log.read_text(errors='replace').splitlines() if line.startswith('[columns]')]
    passes = sum('PASS' in line for line in lines)
    ok = result.returncode == 0 and passes > 0 and not any('FAIL' in line for line in lines)
    if test == 'SPLIT_FOLDERS':
        # Require the real drop in each direction, including the hover-revealed variant.
        ok = ok and any(f'split drag to parent and back, {edge} {mode}' in line for line in lines)
    print(f'{"PASS" if ok else "FAIL"} {folder.name} ({passes} checks)', flush=True)
    if not ok:
        print('\n'.join(lines[-4:]), flush=True)
    return ok


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--app', type=Path, default=DEFAULT_APP, help='Debug Ark.app, optionally from an older tag')
    parser.add_argument('--extended', action='store_true', help='Also check tab moves, Space commands and Settings')
    args = parser.parse_args()
    app = args.app.resolve()
    info = plistlib.loads((app / 'Contents/Info.plist').read_bytes())
    if info['CFBundleIdentifier'] != 'app.vezham.ark.dev':
        parser.error('Use an Ark Debug build')
    version = info['CFBundleShortVersionString']
    root = Path(tempfile.mkdtemp(prefix='ArkWorkspace-', dir='/private/tmp'))
    print(f'Ark {version} — {root}', flush=True)
    cases = [('SPLIT_FOLDERS', EDGES)]
    if args.extended:
        cases.extend([('HORIZONTAL_TABS', ('top', 'bottom')), ('HORIZONTAL_SIDEBAR', ('top', 'bottom')),
                      ('SPACE_DISMISS', EDGES)])
    with ThreadingHTTPServer(('127.0.0.1', 0), Page) as server:
        threading.Thread(target=server.serve_forever, daemon=True).start()
        try:
            results = [check(app, version, root, server.server_port, test, edge, mode)
                       for test, edges in cases for mode in ('docked', 'floating') for edge in edges]
        finally:
            server.shutdown()
    print(f'{sum(results)}/{len(results)} passed')
    return int(not all(results))


if __name__ == '__main__':
    raise SystemExit(main())
