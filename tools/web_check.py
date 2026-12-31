"""Render the empty release UI in Edge at CSS viewport widths, including below Edge's minimum window width."""
from functools import partial
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer
import os
from pathlib import Path
import subprocess
import tempfile
import threading
from PIL import Image

root = Path(__file__).resolve().parents[1] / 'apps/clipvault/build'
edge = Path(os.environ['ProgramFiles(x86)']) / 'Microsoft/Edge/Application/msedge.exe'


class Preview(SimpleHTTPRequestHandler):
    def do_GET(self):
        if self.path != '/check-phone':
            return super().do_GET()
        self.send_response(200)
        self.send_header('Content-Type', 'text/html')
        self.end_headers()
        self.wfile.write(b'<!DOCTYPE html><body style="margin:0"><iframe src="/" width="375" height="760" style="border:0"></iframe>')


handler = partial(Preview, directory=str(root / 'web'))
with ThreadingHTTPServer(('127.0.0.1', 0), handler) as server:
    threading.Thread(target=server.serve_forever, daemon=True).start()
    for width, height in [(1300, 820), (375, 760)]:
        with tempfile.TemporaryDirectory(ignore_cleanup_errors=True) as profile:
            file = root / f'check{width}.png'
            route = 'check-phone' if width == 375 else ''
            subprocess.run([str(edge), '--headless=new', '--disable-background-networking', '--no-first-run',
                            '--no-default-browser-check', '--disable-extensions', '--disable-sync', '--hide-scrollbars',
                            f'--user-data-dir={profile}', f'--window-size={max(700,width)},{height}',
                            '--virtual-time-budget=12000', f'--screenshot={file}',
                            f'http://127.0.0.1:{server.server_port}/{route}'], check=True, timeout=60)
            with Image.open(file) as image:
                result = image.crop((0, 0, width, height))
            result.save(file)
    server.shutdown()
