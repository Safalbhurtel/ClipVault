"""Offer the same verified ZIP payload as a solid XZ archive, with no custom decoder."""
import argparse
from io import BytesIO
from pathlib import Path, PurePosixPath
import tarfile
from zipfile import ZipFile


def repack(source, dest):
    with ZipFile(source) as original:
        files = [entry.filename for entry in original.infolist() if not entry.is_dir()]
        if not files or len(files) != len(set(files)):
            raise ValueError('Empty or duplicate inputs')
        # Related formats (notably both browser engines) share the LZMA2 dictionary.
        files.sort(key=lambda name: (PurePosixPath(name).suffix, name))
        with tarfile.open(dest, 'w:xz', preset=8) as packed:
            for name in files:
                path = PurePosixPath(name)
                if path.is_absolute() or '..' in path.parts or '\\' in name or ':' in name:
                    raise ValueError(f'Unsafe archive path: {name}')
                info = tarfile.TarInfo(name)
                info.size = original.getinfo(name).file_size
                info.mode = 0o755 if path.suffix == '.exe' else 0o644
                packed.addfile(info, BytesIO(original.read(name)))
        with tarfile.open(dest, 'r:xz') as check:
            if check.getnames() != files:
                raise ValueError('Unexpected file set')
            for member in check:
                if not member.isfile() or check.extractfile(member).read() != original.read(member.name):
                    raise ValueError(f'Payload mismatch: {member.name}')
    print(f'{source.name}: {source.stat().st_size:,} bytes; {dest.name}: {dest.stat().st_size:,} bytes; {len(files)} verified identical files')


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('source', type=Path)
    source = parser.parse_args().source
    if source.suffix != '.zip':
        parser.error('expected a ZIP')
    repack(source,source.with_suffix('.tar.xz'))
