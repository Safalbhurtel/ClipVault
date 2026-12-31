"""Run the built ClipVault web client on loopback without a backend."""
from functools import partial
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
import sys
import webbrowser


class LocalApp(SimpleHTTPRequestHandler):
    extensions_map = {**SimpleHTTPRequestHandler.extensions_map, '.js': 'application/javascript', '.wasm': 'application/wasm'}

    def list_directory(self, path):
        self.send_error(404)

    def log_message(self, *args):
        pass

    def end_headers(self):
        self.send_header('Referrer-Policy', 'no-referrer')
        self.send_header('X-Content-Type-Options', 'nosniff')
        self.send_header('X-Frame-Options', 'DENY')
        self.send_header('Cache-Control', 'no-store')
        super().end_headers()


if __name__ == '__main__':
    location = Path(__file__).resolve().parents[1] / 'apps/clipvault/build/web'
    if not (location / 'index.html').is_file():
        sys.exit('Build first: cd apps/clipvault && flutter build web --release --no-web-resources-cdn')
    with ThreadingHTTPServer(('127.0.0.1', 0), partial(LocalApp, directory=str(location))) as server:
        url = f'http://127.0.0.1:{server.server_port}/'
        print(f'ClipVault: {url}  (Ctrl+C to stop)', flush=True)
        if '--open' in sys.argv:
            webbrowser.open_new_tab(url)
        try:
            server.serve_forever()
        except KeyboardInterrupt:
            pass
