"""Run after pnpm nx run ark:build-mac. Uses temporary homes and loopback downloads."""
import base64
import os
import plistlib
import subprocess
import sys
import tempfile
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

ARK = Path(__file__).resolve().parents[3] / 'dist/ark/Build/Products/Debug/Ark.app/Contents/MacOS/Ark'


class Files(BaseHTTPRequestHandler):
    def log_message(self, *_):
        pass

    def do_GET(self):
        case, _, name = self.path.strip('/').partition('/')
        released = self.server.gates.setdefault(case, threading.Event())
        if name == 'release':
            released.set()
            self.send_response(204)
            self.end_headers()
            return
        if not name:
            self.send_response(200)
            self.send_header('Content-Type', 'text/html')
            self.end_headers()
            self.wfile.write(b'<title>Downloads QA</title>')
            return
        first = self.path not in self.server.seen
        self.server.seen.add(self.path)
        filename = 'report.bin' if name in ('one', 'two') else name + '.bin'
        resumable = name in ('one', 'cut', 'discard', 'stay')
        offset = 0
        if not first and resumable:
            # Reject a restart masquerading as a resume, or an unvalidated append.
            if self.headers.get('Range') != 'bytes=131072-' or self.headers.get('If-Range') != '"ark-v1"':
                print('Bad resume', self.path, self.headers.get('Range'), self.headers.get('If-Range'), flush=True)
                self.send_error(409)
                return
            offset = 131072
        self.send_response(503 if name == 'error' else 206 if offset else 200)
        if resumable:
            self.send_header('ETag', '"ark-v1"')
            self.send_header('Accept-Ranges', 'bytes')
        if offset:
            self.send_header('Content-Range', f'bytes {offset}-524287/524288')
        self.send_header('Content-Type', 'application/octet-stream')
        self.send_header('Content-Disposition', 'attachment; filename="' + filename + '"')
        self.send_header('Cache-Control', 'no-store')
        if name != 'unknown':
            self.send_header('Content-Length', str(524288 - offset))
        self.end_headers()
        try:
            for i in range(offset // 65536, 8):
                self.wfile.write(name[:1].encode() * 65536)
                self.wfile.flush()
                if i == offset // 65536 + 1:
                    if name == 'cut' and first:
                        return
                    if name in ('one', 'two', 'unknown'):
                        released.wait(35)
                    if first and name in ('plain', 'discard', 'stay'):
                        time.sleep(8)
                time.sleep(0.05)
        except (ConnectionResetError, BrokenPipeError):
            pass


def run():
    # Keep the update sheet out of the way without marking the release seen in the user's profile.
    version = plistlib.loads((ARK.parents[1] / 'Info.plist').read_bytes())['CFBundleShortVersionString']
    root = Path(tempfile.mkdtemp(prefix='Ark-Storage-', dir='/private/tmp'))
    print(root, flush=True)
    with ThreadingHTTPServer(('127.0.0.1', 0), Files) as server:
        server.gates, server.seen = {}, set()
        threading.Thread(target=server.serve_forever, daemon=True).start()
        failed = []
        for layout in sys.argv[1:] or ('top', 'bottom', 'left', 'right'):
            assert layout in ('top', 'bottom', 'left', 'right')
            folder = root / layout
            home = folder / 'home'
            home.mkdir(parents=True)
            env = dict(os.environ, HOME=str(home), CFFIXED_USER_HOME=str(home),
                       ARK_COLUMNS_CHECK=str(folder), ARK_CHECK_STORAGE=str(server.server_port))
            env["ARK_QA_DOWNLOAD_KEY"] = base64.b64encode(os.urandom(32)).decode()
            args = [ARK, '-hasSeenWelcome', 'YES', '-ark.sidebar.position', layout,
                    '-ark.releaseNotes.lastSeenVersion', version,
                    '-ApplePersistenceIgnoreState', 'YES', '-SUEnableAutomaticChecks', 'NO',
                    '-ark.startFresh', 'NO', '-ark.downloads.previewOnHover', 'YES',
                    '-disabledTools', '(notes,agents,radar)', '-ark.downloads.presentation', 'sidePanel',
                    '-AppleInterfaceStyle', os.getenv('ARK_QA_STYLE', 'Light')]
            for stage in ('run', 'relaunch'):
                env["ARK_CHECK_RELAUNCH"] = '1' if stage == 'relaunch' else '0'
                log_path = folder / (stage + '.log')
                with log_path.open('w') as log:
                    result = subprocess.run(args, env=env, stdout=log, stderr=subprocess.STDOUT, timeout=90)
                for line in log_path.read_text(errors='replace').splitlines():
                    if '[columns]' in line or 'Fatal error' in line:
                        print(layout, line[:300], flush=True)
                if result.returncode:
                    failed.append(layout)
                    break
        server.shutdown()
        if failed:
            raise SystemExit('Failed: ' + ', '.join(failed))


if __name__ == '__main__':
    run()
