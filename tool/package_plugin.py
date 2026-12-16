#!/usr/bin/env python3
"""Reproducibly package an ECHO mobile plugin; no external dependencies."""
import argparse
import json
from pathlib import Path
import re
import zipfile

parser = argparse.ArgumentParser()
parser.add_argument('source', type=Path)
parser.add_argument('output', type=Path)
args = parser.parse_args()
source = args.source.resolve()
manifest = json.loads((source / 'echo-plugin.json').read_text())
assert manifest['format'] == manifest['api'] == 1
assert re.fullmatch(r'[a-z0-9_.-]+', manifest['id'])
entry = Path(manifest['entry'])
assert not entry.is_absolute() and '..' not in entry.parts and (source / entry).is_file()
files = sorted(p for p in source.rglob('*') if p.is_file())
assert 1 <= len(files) <= 64
assert sum(p.stat().st_size for p in files) <= 1024 * 1024
args.output.parent.mkdir(parents=True, exist_ok=True)
with zipfile.ZipFile(args.output, 'w', compression=zipfile.ZIP_DEFLATED) as archive:
    for path in files:
        assert not path.is_symlink() and path.stat().st_size <= 256 * 1024
        relative = path.relative_to(source).as_posix()
        assert ':' not in relative and not relative.startswith('.')
        info = zipfile.ZipInfo(relative, date_time=(2020, 1, 1, 0, 0, 0))
        info.compress_type = zipfile.ZIP_DEFLATED
        archive.writestr(info, path.read_bytes())
assert args.output.stat().st_size <= 1024 * 1024
print(args.output)
