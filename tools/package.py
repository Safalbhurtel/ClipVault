"""Package verified compiler outputs. Never edit signed packages or remove license notices."""
import argparse
import json
from pathlib import Path
from zipfile import ZIP_DEFLATED, ZipFile, ZipInfo

ROOT = Path(__file__).resolve().parents[1]
BUILD = ROOT / 'apps/clipvault/build'
DIST = ROOT / 'dist'


def put(out, name, content):
    entry = ZipInfo(name, (2026, 1, 1, 0, 0, 0))
    entry.external_attr = 0o100644 << 16
    out.writestr(entry, content, compress_type=ZIP_DEFLATED, compresslevel=9)


def web(source, dest, compact=True):
    if compact:
        loader = (source / 'flutter_bootstrap.js').read_text(encoding='utf8')
        if 'preferWebParagraph: false' not in loader or 'serviceWorkerSettings:' in loader.split('_flutter.buildConfig =')[-1]:
            raise ValueError('Check bootstrap settings before pruning renderer files')
        config, _ = json.JSONDecoder().raw_decode(loader.split('_flutter.buildConfig =', 1)[1].strip())
        builds = [b for b in config['builds'] if b]
        if not builds or any(b.get('renderer') != 'canvaskit' or b.get('compileTarget') != 'dart2js' for b in builds):
            raise ValueError('Only the JavaScript CanvasKit build is supported')
    total = 0
    with ZipFile(dest, 'w') as out:
        for path in sorted(source.rglob('*')):
            if not path.is_file():
                continue
            name = path.relative_to(source).as_posix()
            if compact:
                if name.endswith(('.map', '.symbols')) or name in {'.last_build_id', 'flutter.js'}:
                    continue
                if name.startswith(('canvaskit/webparagraph/', 'canvaskit/skwasm', 'canvaskit/wimp')):
                    continue
            total += path.stat().st_size
            put(out, name, path.read_bytes())
    with ZipFile(dest) as archive:
        required = {'index.html', 'main.dart.js', 'assets/NOTICES', 'flutter_bootstrap.js', 'manifest.json'}
        required.update('canvaskit/' + variant + 'canvaskit.' + ext
                        for variant in ('', 'chromium/') for ext in ('js','wasm'))
        if not required.issubset(archive.namelist()) or archive.testzip():
            raise ValueError('Incomplete web archive')
    print(f'{dest.name}: {total} raw bytes, {dest.stat().st_size} bytes ZIP')


def android():
    source = BUILD / 'app/outputs/bundle/release/app-release.aab'
    symbols = BUILD / 'symbols/android/native-symbols.zip'
    symbols.parent.mkdir(exist_ok=True, parents=True)
    dest = BUILD / 'compact.aab'
    prefix = 'BUNDLE-METADATA/com.android.tools.build.debugsymbols/'
    with ZipFile(source) as original, ZipFile(dest,'w') as out, ZipFile(symbols,'w') as sidecar:
        for name in original.namelist():
            if name.startswith('META-INF/') and name.upper().endswith(('.RSA','.DSA','.EC','.SF')):
                raise ValueError('Sign the AAB after packaging, not before')
            if name.startswith(prefix):
                put(sidecar, name[len(prefix):], original.read(name))
            else:
                put(out, name, original.read(name))
    with ZipFile(source) as original, ZipFile(dest) as packed, ZipFile(symbols) as debug:
        if not debug.namelist() or debug.testzip() or packed.testzip():
            raise ValueError('Invalid AAB or missing native symbols')
        for name in original.namelist():
            payload = debug.read(name[len(prefix):]) if name.startswith(prefix) else packed.read(name)
            if payload != original.read(name):
                raise ValueError('AAB entry changed: '+name)
    print(f'Full AAB {source.stat().st_size}; compact AAB {dest.stat().st_size}; separate native symbols {symbols.stat().st_size} bytes')


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('target', choices=['web','baseline','android'])
    target = parser.parse_args().target
    DIST.mkdir(exist_ok=True)
    if target == 'android':
        android()
    elif target == 'web':
        web(BUILD / 'web', DIST / 'ClipVault-web.zip')
    else:
        web(BUILD / 'before/web', BUILD / 'before/web.zip', False)
