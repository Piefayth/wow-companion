"""Checksum the exact release addon tree for install preflight."""
import json
from pathlib import Path
import sys
import zipfile
import zlib

root = Path(sys.argv[1])
suite = root / "addon"
files = {path.relative_to(suite).as_posix(): zlib.crc32(path.read_bytes())
         for path in sorted(suite.rglob("*")) if path.is_file()}
(root / "addons.json").write_text(json.dumps(files, indent=2), encoding="utf-8")

archive = root.with_suffix(".zip")
with zipfile.ZipFile(archive, "w", zipfile.ZIP_DEFLATED) as out:
    for path in sorted(root.rglob("*")):
        out.write(path, path.relative_to(root).as_posix())
with zipfile.ZipFile(archive) as check:
    for required in ["addons.json", *sys.argv[3:]]:
        if not check.getinfo(required).file_size:
            raise ValueError(f"Empty {required}")
    bad = check.testzip()
    if bad:
        raise ValueError(f"Corrupt {bad}")
archive.replace(sys.argv[2])
