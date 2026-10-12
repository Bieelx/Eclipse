#!/usr/bin/env python3
"""Run the isolated fixture and check the actual WKWebView process, not a browser mock."""
import argparse
import functools
import http.server
from pathlib import Path
import subprocess
import threading

ROOT = Path(__file__).resolve().parent.parent
parser = argparse.ArgumentParser()
parser.add_argument('--app', type=Path, default=ROOT / 'build/DerivedData/Build/Products/Debug/PasswordProbe.app')
parser.add_argument('--extension', type=Path)
parser.add_argument('--credential-requests', action='store_true')
parser.add_argument('--webauthn-request', action='store_true')
args = parser.parse_args()

class QuietHandler(http.server.SimpleHTTPRequestHandler):
    def log_message(self, *_):
        pass

handler = functools.partial(QuietHandler, directory=str(ROOT / 'PasswordProbe/Fixtures'))
with http.server.ThreadingHTTPServer(('127.0.0.1', 8765), handler) as server:
    threading.Thread(target=server.serve_forever, daemon=True).start()
    command = [str(args.app.resolve() / 'Contents/MacOS/PasswordProbe'), '--smoke']
    if args.webauthn_request:
        command += ['--webauthn-request']
    if args.credential_requests:
        command += ['--credential-requests']
    if args.extension:
        command += ['--extension', str(args.extension.resolve())]
    try:
        result = subprocess.run(command, cwd=ROOT, capture_output=True, text=True, timeout=30)
    except subprocess.TimeoutExpired as error:
        stdout = error.stdout or b''
        if isinstance(stdout, bytes):
            stdout = stdout.decode('utf-8', errors='replace')
        result = subprocess.CompletedProcess(command, 124, stdout, '')
    finally:
        server.shutdown()
    # Framework stderr can include machine details; the evidence only retains our metadata log.
    lines = [line for line in result.stdout.splitlines() if line.startswith('PROBE ')]
    report = '\n'.join(lines) + f'\nProcess exit: {result.returncode}\n'
    print(report)
    filename = 'extension-smoke.txt' if args.extension else ('credential-requests.txt' if args.credential_requests else ('webauthn-request.txt' if args.webauthn_request else 'baseline-smoke.txt'))
    (ROOT / 'docs/evidence' / filename).write_text(report)
    assert result.returncode == 0, 'Probe process failed; inspect its diagnostic log.'
    assert any('SMOKE pageLoaded=true availabilityChecked=true' in line for line in lines), 'WKWebView did not complete the fixture/availability check.'
    if args.webauthn_request:
        assert any('WebAuthn request:' in line for line in lines), 'WebAuthn request did not complete within the probe window.'
    if args.extension:
        assert any('extensionLoaded=true' in line for line in lines), 'Extension context did not load.'
        assert any('Native connection requested: com.apple.passwordmanager' in line for line in lines), 'Apple extension did not reach the native-messaging delegate.'
