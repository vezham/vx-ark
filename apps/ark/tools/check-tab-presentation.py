"""Run after pnpm nx run ark:build-mac. Uses temporary homes, moves the cursor and enters fullscreen."""
import os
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


def main():
    ark = Path(__file__).resolve().parents[3] / 'dist/ark/Build/Products/Debug/Ark.app/Contents/MacOS/Ark'
    version = plistlib.loads((ark.parents[1] / 'Info.plist').read_bytes())['CFBundleShortVersionString']
    layouts = ('left', 'right', 'top', 'bottom')
    root = Path(tempfile.mkdtemp(prefix='ArkTabPresentation-', dir='/private/tmp'))
    print(root, flush=True)
    failed = []
    with ThreadingHTTPServer(('127.0.0.1', 0), Page) as server:
        threading.Thread(target=server.serve_forever, daemon=True).start()
        for layout in sys.argv[1:] or layouts:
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
                         'OR eventMessage CONTAINS "[NSEvent trackingArea]")')
            diagnostics = subprocess.check_output(['/usr/bin/log', 'show', '--start', start, '--style', 'compact',
                                                   '--predicate', predicate], text=True)
            (folder / 'diagnostics.log').write_text(diagnostics)
            if app.returncode or output.count('[columns] PASS ') != 6 or any(
                    marker in diagnostics + output for marker in
                    ('laid out reentrantly', 'NSInternalInconsistencyException', '[NSEvent trackingArea]')):
                failed.append(layout)
                print(f'FAILED {layout} (exit {app.returncode}), see {folder}', flush=True)
    return int(bool(failed))


if __name__ == '__main__':
    sys.exit(main())
