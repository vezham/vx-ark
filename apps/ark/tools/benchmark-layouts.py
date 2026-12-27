"""Run Ark's Mac layout benchmark. Opens isolated QA windows and moves the pointer."""
import argparse
import os
import plistlib
import statistics
import subprocess
import tempfile
import threading
from collections import defaultdict
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

ARK = Path(__file__).resolve().parents[3] / 'dist/ark/Build/Products/Debug/Ark.app/Contents/MacOS/Ark'
CASES = [f'{edge}-{mode}' for mode in ('docked', 'hover') for edge in ('left', 'right', 'top', 'bottom')]


class Page(BaseHTTPRequestHandler):
    def log_message(self, *_):
        pass

    def do_GET(self):
        self.send_response(200)
        self.send_header('Content-Type', 'text/html')
        self.end_headers()
        self.wfile.write(b'<title>Local performance page</title>Local performance page')


def run(case, args, port, executable):
    edge, mode = case.split('-')
    with tempfile.TemporaryDirectory(prefix='ArkLayout-') as home:
        env = {k: v for k, v in os.environ.items() if not k.startswith('ARK_')}
        env.update(HOME=home, CFFIXED_USER_HOME=home, ARK_COLUMNS_CHECK=home, ARK_LAYOUT_BENCHMARK=mode,
                   ARK_BENCH_FOLDERS=str(args.folders), ARK_BENCH_TABS=str(args.tabs), ARK_BENCH_PORT=str(port),
                   ARK_BENCH_VISIT_ALL=str(int(args.visit_all)), ARK_BENCH_SWITCHES_ONLY=str(int(args.switches_only)))
        print(f'== {case} ==', flush=True)
        command = [executable, '-ark.sidebar.position', edge, '-ApplePersistenceIgnoreState', 'YES',
                   '-hasSeenWelcome', 'YES', '-ark.startFresh', 'NO', '-SUEnableAutomaticChecks', 'NO']
        try:
            result = subprocess.run(command, env=env, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                                    timeout=240, text=True, errors='replace')
        except subprocess.TimeoutExpired:
            print(f'{case} timed out')
            return False
    timings = defaultdict(list)
    for line in result.stdout.splitlines():
        if line.startswith('[layout] '):
            print(line)
            fields = line.split()
            if fields[1] == 'time':
                timings[fields[2]].append(int(fields[3]))
    if result.returncode or '[layout] PASS' not in result.stdout:
        print(result.stdout[-1000:])
        return False
    timings['switch'] = timings['same'] + timings['cross']
    if len(timings['same']) != 6 or len(timings['cross']) != 6:
        print('Missing Space switch samples')
        return False
    for name, times in timings.items():
        print(f'{name} median {statistics.median(times):g} ms, max {max(times)} ms, n={len(times)}')
    return True


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--release-app', type=Path, help='Signed Ark.app built with ARK_LAYOUT_BENCHMARK')
    parser.add_argument('--case', action='append', choices=CASES, help='Repeat to limit the default eight cases')
    parser.add_argument('--folders', type=int, default=500, help='Folders per Space, each adds eight nested and two root pins')
    parser.add_argument('--tabs', type=int, default=50, help='Open tabs per Space')
    tier = parser.add_mutually_exclusive_group()
    tier.add_argument('--switches-only', action='store_true', help='Stop after 12 Space switches')
    tier.add_argument('--visit-all', action='store_true', help='Visit each tab of one Space then tour all 20 Spaces')
    args = parser.parse_args()
    if not (4 <= args.folders <= 1000 and args.folders % 4 == 0 and 10 <= args.tabs <= 100):
        parser.error('Use 4–1000 folders in multiples of 4 and 10–100 tabs')
    executable = ARK
    if args.release_app:
        bundle = args.release_app.resolve()
        try:
            with (bundle / 'Contents/Info.plist').open('rb') as info:
                if plistlib.load(info).get('CFBundleIdentifier') != 'app.vezham.ark.layoutbench':
                    parser.error('Use the dedicated benchmark app, never an installed copy of Ark')
            subprocess.run(['codesign', '--verify', '--strict', '--deep', bundle], check=True)
        except (OSError, plistlib.InvalidFileException, subprocess.CalledProcessError) as error:
            parser.error(f'Invalid benchmark build: {error}')
        executable = bundle / 'Contents/MacOS/Ark'
    elif not ARK.is_file():
        parser.error('Build Ark for Mac in Debug first')
    with ThreadingHTTPServer(('127.0.0.1', 0), Page) as server:
        threading.Thread(target=server.serve_forever, daemon=True).start()
        try:
            failed = [case for case in args.case or CASES if not run(case, args, server.server_port, executable)]
        finally:
            server.shutdown()
    if failed:
        raise SystemExit('Failed ' + ', '.join(failed))


if __name__ == '__main__':
    main()
