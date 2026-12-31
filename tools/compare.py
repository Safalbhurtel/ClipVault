"""Print real byte counts from paired local artifacts. No sample or estimated sizes."""
from pathlib import Path
from zipfile import ZipFile

root = Path(__file__).resolve().parents[1]
build = root / 'apps/clipvault/build'
before = build / 'before'
dist = root / 'dist'


def compare(label, previous, current):
    print(f'{label:<28} {previous:>12,} -> {current:>12,}  {100*(current/previous-1):+.2f}%')


def files(label, previous, current):
    compare(label, previous.stat().st_size, current.stat().st_size)


def unpacked(file):
    with ZipFile(file) as bundle:
        if bundle.testzip():
            raise ValueError('Damaged archive')
        return sum(member.file_size for member in bundle.infolist())


files('Universal APK', before / 'universal.apk', build / 'universal.apk')
for abi in ('arm64-v8a','armeabi-v7a','x86_64'):
    name = f'app-{abi}-release.apk'
    files(abi, before / name, build / 'app/outputs/flutter-apk' / name)
files('AAB with metadata', before / 'universal.aab', build / 'app/outputs/bundle/release/app-release.aab')
files('AAB, symbols separate', before / 'universal.aab', build / 'compact.aab')
files('Windows runner only', before / 'windows/clipvault.exe', build / 'windows/x64/runner/Release/clipvault.exe')
for suffix in ('.zip','-setup.exe'):
    name = 'ClipVault-windows-x64' + suffix
    files(name, before / 'packages' / name, dist / name)
    if suffix == '.zip':
        compare('Windows extracted payload',unpacked(before / 'packages' / name),unpacked(dist / name))
files('Web ZIP',before / 'web.zip',dist / 'ClipVault-web.zip')
compare('Web extracted',unpacked(before / 'web.zip'),unpacked(dist / 'ClipVault-web.zip'))
