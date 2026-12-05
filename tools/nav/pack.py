"""Our walking maps as files an addon loads: one string a tile, and the map's components.

    python tools/nav/pack.py <map id> <out folder> [--sub N] [--all]
        writes Nav<map>_<n>.lua (the tiles, about 2 MB a file) and Nav<map>.lua (the map's part) and
        prints what they weigh; --all keeps the surfaces no walk from a fixed place reaches too
        (without it only what is reached, walked to or by a drop)

    tile_bytes(cell, z, kind, comp) -> a tile's bytes before compression; read back by reader.lua (Tile)
    and by unpack_tile here (tools/test_walkmaps.py holds the two to each other)

A tile's bytes (little endian), its surfaces in order of cell (I * 128 + J) then height:
    n         uint32   surfaces
    counts    16384 x uint8    surfaces of each cell
    z         n x int16 as two planes (low bytes, high bytes): quarter yards, each the difference from the surface
              before it (zlib does well on that)
    kind      n x uint8: 1 ground, 2 water swum
    comp      n x uint16 as two planes: the surface's component, an index into
    comps     the tile's components: uint16 count, then count x uint32 as four planes: the map's component numbers
The map's part: reach (a byte a component: 2 walked to from a fixed place, 1 by a drop only, 0 not) and drops
(pairs of uint32 as planes: a component a fall leaves, the one it lands in), each zlib then base64.
Strings are zlib (C_EncodingUtil.DecompressString's) in base64 (DecodeBase64's).
"""
import base64
import os
import sys
import zlib

import numpy as np

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import reach  # noqa: E402
import surfaces  # noqa: E402

FILE = 2 << 20  # bytes of strings a Lua file


def planes(a, width):
    b = np.ascontiguousarray(a.astype("<u%d" % width)).view(np.uint8).reshape(-1, width)
    return b"".join(b[:, k].tobytes() for k in range(width))


def tile_bytes(cell, z, kind, comp):
    """cell, z, kind, comp (the map's component numbers) sorted by cell then z."""
    n = len(cell)
    counts = np.bincount(cell, minlength=16384)
    if counts.max() > 255:
        raise ValueError("more than 255 surfaces in a cell")
    q = np.round(z.astype(np.float64) * 4).astype(np.int64)
    dz = np.diff(q, prepend=0) & 0xFFFF
    comps, local = np.unique(comp, return_inverse=True)
    if len(comps) > 65535:
        raise ValueError("more than 65535 components in a tile")
    return b"".join([
        np.uint32(n).tobytes(), counts.astype(np.uint8).tobytes(), planes(dz, 2), kind.astype(np.uint8).tobytes(),
        planes(local, 2), np.uint16(len(comps)).tobytes(), planes(comps, 4)])


def unpack_tile(b):
    n = int(np.frombuffer(b, "<u4", 1)[0])
    at = 4
    counts = np.frombuffer(b, np.uint8, 16384, at)
    at += 16384
    dz = np.frombuffer(b, np.uint8, n, at).astype(np.int64) | (np.frombuffer(b, np.uint8, n, at + n).astype(np.int64) << 8)
    at += 2 * n
    q = np.cumsum(dz) & 0xFFFF
    q = np.where(q >= 32768, q - 65536, q)
    kind = np.frombuffer(b, np.uint8, n, at)
    at += n
    local = np.frombuffer(b, np.uint8, n, at).astype(np.int64) | (np.frombuffer(b, np.uint8, n, at + n).astype(np.int64) << 8)
    at += 2 * n
    m = int(np.frombuffer(b, "<u2", 1, at)[0])
    at += 2
    comps = sum(np.frombuffer(b, np.uint8, m, at + k * m).astype(np.int64) << (8 * k) for k in range(4))
    return np.repeat(np.arange(16384), counts), q / 4.0, kind, comps[local]


def text(b):
    return base64.b64encode(zlib.compress(b, 9)).decode("ascii")


def pack(lv, whole, everything=False):
    """reach.levels' answer as strings: ({(tx, ty): a tile's}, the map's part)."""
    used = np.zeros(len(whole["reach"]), bool)
    tiles = {}
    for key, t in lv.items():
        keep = np.ones(len(t["cell"]), bool) if everything else t["reach"] > 0
        if keep.any():
            tiles[key] = tuple(t[k][keep] for k in ("cell", "z", "kind", "comp"))
            used[tiles[key][3]] = True
    # the map's components numbered again over those kept
    number = np.cumsum(used) - 1
    drops = whole["drops"]
    drops = drops[used[drops[:, 0]] & used[drops[:, 1]]]
    out = {key: text(tile_bytes(cell.astype(np.int64), z, kind, number[comp])) for key, (cell, z, kind, comp) in tiles.items()}
    head = {"reach": text(whole["reach"][used].astype(np.uint8).tobytes()), "drops": text(planes(number[drops[:, 0]], 4) + planes(number[drops[:, 1]], 4)),
            "components": int(used.sum()), "surfaces": int(sum(len(v[0]) for v in tiles.values()))}
    return out, head


def sources(map_id, tiles, head):
    """The Lua files: [(name, text)], the map's part first."""
    files, part, size = [], [], 0
    for (tx, ty), s in sorted(tiles.items()):
        part.append('T[%d]="%s"\n' % (ty * 64 + tx, s))
        size += len(s)
        if size >= FILE:
            files.append(part)
            part, size = [], 0
    if part:
        files.append(part)
    out = [("Nav%d.lua" % map_id, 'HarvestNavData=HarvestNavData or {}\nHarvestNavData[%d]={cells=128,components=%d,reach="%s",drops="%s",tiles={}}\n' % (
        map_id, head["components"], head["reach"], head["drops"]))]
    for i, part in enumerate(files, 1):
        out.append(("Nav%d_%d.lua" % (map_id, i), "local T=HarvestNavData[%d].tiles\n" % map_id + "".join(part)))
    return out


def write(map_id, folder, sub=surfaces.SUB, everything=False):
    tiles, head = pack(*reach.levels(map_id, sub), everything=everything)
    os.makedirs(folder, exist_ok=True)
    files = sources(map_id, tiles, head)
    for name, body in files:
        with open(os.path.join(folder, name), "w", encoding="ascii", newline="\n") as f:
            f.write(body)
    return [n for n, _ in files], sum(len(b) for _, b in files), head, len(tiles)


if __name__ == "__main__":
    argv = sys.argv[1:]
    sub = surfaces.SUB
    if "--sub" in argv:
        sub = int(argv.pop(argv.index("--sub") + 1))
        argv.remove("--sub")
    everything = "--all" in argv
    if everything:
        argv.remove("--all")
    names, total, head, n = write(int(argv[0]), argv[1], sub, everything)
    print("map %s: %d tiles, %d surfaces, %d components in %d files, %.1f MB (%.1f KB a tile; the map's part %.0f KB)" % (
        argv[0], n, head["surfaces"], head["components"], len(names), total / 2 ** 20, total / 1024.0 / max(n, 1), os.path.getsize(os.path.join(argv[1], names[0])) / 1024.0))
