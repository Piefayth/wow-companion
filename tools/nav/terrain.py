"""Terrain release gate: python -I tools/guard.py tools/nav/terrain.py [--refresh]

Read both continents from this client's geometry, never a cached terrain manifest.
Refresh changes only suffixes and the two dataset identities; inspect the Git
diff before publication. It neither bakes nor certifies collision meshes.
"""
import argparse
import base64
import json
from pathlib import Path
import re
import sys
import zlib

sys.path.insert(0, str(Path(__file__).resolve().parent))
import pack


def check(root, continent):
    name = pack.addon(continent)
    header = root / name / "Map.lua"
    source = header.read_bytes()
    parts = zlib.decompress(base64.b64decode(re.search(rb'parts="([^"]+)"', source)[1]))
    fingerprint = re.search(rb'dataset="([0-9a-f]{64})"', source)[1]
    marks = int(re.search(rb'marks=(\d+)', source)[1])
    folders = {pack.addon(continent, n) for n in range(1, max(parts)+1)}
    if len(parts) != 4096 or folders != {p.name for p in root.glob(name + "_*")}:
        raise ValueError(f"{name}: part directory mismatch")
    tiles = {}
    for n in range(1, max(parts)+1):
        path = root / pack.addon(continent, n) / "Tiles.lua"
        lead, *rows = path.read_bytes().splitlines()
        if lead != f"local T=WC.Travel.Maps[{continent}].tiles".encode():
            raise ValueError(f"{path}: wrong map")
        for row in rows:
            k, blob = re.fullmatch(rb'T\[(\d+)\]=(.+)', row).groups()
            k = int(k)
            xy = k % 64, k // 64
            if parts[k] != n or xy in tiles:
                raise ValueError(f"{path}: misplaced or duplicate tile {k}")
            tiles[xy] = pack.read_blob(json.loads(blob.replace(b"{", b"[").replace(b"}", b"]")))
    keys = sorted(tiles)
    if len(keys) != sum(bool(v) for v in parts) or pack.dataset((k, tiles[k]) for k in keys).encode() != fingerprint:
        raise ValueError(f"{name}: missing tiles or inconsistent dataset")
    expected = pack.terrain_for(continent, keys)
    changes = {}
    for key in keys:
        raw = tiles[key]
        n = 2 if len(pack.unpack_tile(raw, marks)["terrain"]) == 0 else pack.TERRAIN_BYTES + 2
        if raw[-n:] != expected[key]:
            x, y = key
            k = x + y*64
            tiles[key] = raw[:-n] + expected[key]
            blob = pack.chunked(tiles[key])
            if pack.read_blob(blob) != tiles[key]:
                raise ValueError(f"{name}: tile {k} did not round-trip")
            changes[k] = pack._lua_blob(blob).encode()
    print(f"{name}: {len(changes)} stale of {len(keys)} tiles", flush=True)
    if not changes:
        return {}
    new = pack.dataset((k, tiles[k]) for k in keys).encode()
    outputs = {header: source.replace(fingerprint, new, 1)}
    for n in {parts[k] for k in changes}:
        path = root / pack.addon(continent, n) / "Tiles.lua"
        outputs[path] = re.sub(rb'(?m)^T\[(\d+)\]=([^\r\n]+)',
                               lambda m: b'T[' + m[1] + b']=' + changes.get(int(m[1]), m[2]), path.read_bytes())
    return outputs


if __name__ == "__main__":
    args = argparse.ArgumentParser(description=__doc__)
    args.add_argument("--refresh", action="store_true")
    options = args.parse_args()
    files = {}
    continents = sorted(
        int(m.group(1))
        for p in Path("addon").glob("WowCompanion_Walk*")
        if (m := re.fullmatch(r"WowCompanion_Walk(\d+)", p.name)) and (p / "Map.lua").is_file()
    )
    for c in continents:
        files.update(check(Path("addon"), c))
    if files and not options.refresh:
        sys.exit("Stale terrain; regenerate both continents with --refresh")
    for file, data in files.items():
        file.write_bytes(data)
