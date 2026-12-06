"""Our walking maps as data addons: one string a tile, and the map's components.

    python tools/nav/pack.py <map id> [--sub N]
        writes addon/WowCompanion_Walk<map>/ (the map's part: reach, drops, which part holds each tile) and
        addon/WowCompanion_Walk<map>_<n>/ (the tiles, about 2 MB a part), all load on demand, read by
        addon/WowCompanion_Travel/Walk.lua (a part when a tile in it is first asked), and prints what they weigh.
        Every surface is kept, reached from a fixed place or not: the player's own walked points seed the
        reach in game (the Compendium's Sources.lua, S.Reach), and the ground only they reach must be there.
        Kalimdor is 20.7 MB in 11 addons, the Eastern Kingdoms 16.2 MB in 9 (build 71309), the cell steps a
        third; each needs WowCompanion_Travel and is in the WowCompanion group.

    tile_bytes(cell, z, kind, comp, walks, falls) -> a tile's bytes before compression; read back whole by
    unpack_tile here, and up to the steps by the Compendium's Sources.lua (tools/test_walkmaps.py holds each to what was packed)

A tile's bytes (little endian), its surfaces in order of cell (I * 128 + J) then height:
    n         uint32   surfaces
    counts    16384 x uint8    surfaces of each cell
    z         n x int16 as two planes (low bytes, high bytes): quarter yards, each the difference from the surface
              before it (zlib does well on that)
    kind      n x uint8: 1 ground, 2 water swum
    comp      n x uint16 as two planes: the surface's component, an index into
    comps     the tile's components: uint16 count, then count x uint32 as four planes: the map's component numbers
    steps     the cell steps (surfaces.py, reach.steps), a surface's in the order of the surfaces: n x uint8, how many
              it steps to in the cell further along u (I + 1; past I = 127, I = 0 of the tile north, ty - 1); n x uint8,
              along v (J + 1; past 127, the tile west, tx - 1); n x uint8, how many it drops to; then each step
              along u, then along v, the surface stepped to as its ordinal among its cell's (uint8); then each
              drop's way (uint8: 16 x way + the cells along it; ways u+, v+, u-, v-); then each drop's ordinal
              of the surface it lands on in that cell (uint8). A step goes both ways and is kept once, by the cell it leaves along +u
              or +v; a drop goes one way, kept by the cell it leaves.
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


def tile_bytes(cell, z, kind, comp, walks, falls):
    """cell, z, kind, comp (the map's component numbers) sorted by cell then z; walks and falls as reach.steps
    gives them (rows of surface, way, ordinal; surface, way, cells, ordinal)."""
    n = len(cell)
    counts = np.bincount(cell, minlength=16384)
    if counts.max() > 255:
        raise ValueError("more than 255 surfaces in a cell")
    q = np.round(z.astype(np.float64) * 4).astype(np.int64)
    dz = np.diff(q, prepend=0) & 0xFFFF
    comps, local = np.unique(comp, return_inverse=True)
    if len(comps) > 65535:
        raise ValueError("more than 65535 components in a tile")
    walks = walks[np.lexsort((walks[:, 2], walks[:, 0], walks[:, 1]))]
    falls = falls[np.lexsort((falls[:, 3], falls[:, 2], falls[:, 1], falls[:, 0]))]
    each = [np.bincount(walks[walks[:, 1] == w, 0], minlength=n) for w in (0, 1)] + [np.bincount(falls[:, 0], minlength=n)]
    if max([0] + [int(c.max()) for c in each if len(c)]) > 255 or (falls[:, 2] > 15).any():
        raise ValueError("more than 255 steps a way, or a drop over more than 15 cells")
    return b"".join([
        np.uint32(n).tobytes(), counts.astype(np.uint8).tobytes(), planes(dz, 2), kind.astype(np.uint8).tobytes(),
        planes(local, 2), np.uint16(len(comps)).tobytes(), planes(comps, 4)]
        + [c.astype(np.uint8).tobytes() for c in each]
        + [walks[:, 2].astype(np.uint8).tobytes(), (falls[:, 1] * 16 + falls[:, 2]).astype(np.uint8).tobytes(), falls[:, 3].astype(np.uint8).tobytes()])


def unpack_tile(b):
    """A tile's bytes read back: cell, z, kind, comp, walks, falls as tile_bytes takes them."""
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
    at += 4 * m
    each = [np.frombuffer(b, np.uint8, n, at + k * n).astype(np.int64) for k in range(3)]
    at += 3 * n
    W, F = int(each[0].sum() + each[1].sum()), int(each[2].sum())
    ordinal = np.frombuffer(b, np.uint8, W, at).astype(np.int64)
    way = np.frombuffer(b, np.uint8, F, at + W).astype(np.int64)
    fell = np.frombuffer(b, np.uint8, F, at + W + F).astype(np.int64)
    if at + W + 2 * F != len(b):
        raise ValueError("a tile's bytes do not end where its steps do")
    walks = np.stack([np.concatenate([np.repeat(np.arange(n), each[w]) for w in (0, 1)]),
                      np.repeat([0, 1], [int(each[0].sum()), int(each[1].sum())]), ordinal], 1)
    falls = np.stack([np.repeat(np.arange(n), each[2]), way // 16, way % 16, fell], 1)
    return np.repeat(np.arange(16384), counts), q / 4.0, kind, comps[local], walks, falls


def text(b):
    return base64.b64encode(zlib.compress(b, 9)).decode("ascii")


def pack(lv, whole):
    """reach.joined's answer as strings: ({(tx, ty): a tile's}, the map's part)."""
    used = np.zeros(len(whole["reach"]), bool)
    tiles = {}
    for key, t in lv.items():
        if len(t["cell"]):
            tiles[key] = tuple(t[k] for k in ("cell", "z", "kind", "comp", "walks", "falls"))
            used[tiles[key][3]] = True
    # the map's components numbered again over those kept
    number = np.cumsum(used) - 1
    drops = whole["drops"]
    drops = drops[used[drops[:, 0]] & used[drops[:, 1]]]
    out = {key: text(tile_bytes(cell.astype(np.int64), z, kind, number[comp], walks, falls)) for key, (cell, z, kind, comp, walks, falls) in tiles.items()}
    head = {"reach": text(whole["reach"][used].astype(np.uint8).tobytes()), "drops": text(planes(number[drops[:, 0]], 4) + planes(number[drops[:, 1]], 4)),
            "components": int(used.sum()), "surfaces": int(sum(len(v[0]) for v in tiles.values()))}
    return out, head


NAMES = {0: "the Eastern Kingdoms", 1: "Kalimdor"}


def addon(map_id, part=None):
    return "WowCompanion_Walk%d" % map_id + ("" if part is None else "_%d" % part)


def toc(title, notes, needs, files):
    return "\n".join(["## Interface: 16001", "## Title: " + title, "## Notes: " + notes, "## Group: WowCompanion",
                      "## LoadOnDemand: 1", "## Dependencies: " + needs, "## Author: WoW Companion", ""] + files) + "\n"


def sources(map_id, tiles, head):
    """The addons: {addon name: [(file name, text)]}: the map's (its reach, drops and which part holds each tile)
    and its parts (the tiles, about FILE bytes each), each loaded on demand by Travel's Walk.lua: the map's when the
    map is first asked about, a part (into the map's table) when a tile in it is."""
    parts, part, size = [], [], 0
    which = np.zeros(4096, np.uint8)
    for (tx, ty), s in sorted(tiles.items()):
        part.append('T[%d]="%s"\n' % (ty * 64 + tx, s))
        which[ty * 64 + tx] = len(parts) + 1
        size += len(s)
        if size >= FILE:
            parts.append(part)
            part, size = [], 0
    if part:
        parts.append(part)
    if len(parts) > 255:
        raise ValueError("more than 255 parts")
    name = NAMES.get(map_id, "map %d" % map_id)
    main = addon(map_id)
    out = {main: [(main + ".toc", toc("WoW Companion: walking maps, " + name,
                                      "Where one can walk, from the game client's own terrain, buildings and models (tools/nav), for finding the way and the Compendium. Loaded when this map is first asked about.",
                                      "WowCompanion, WowCompanion_Travel", ["Map.lua"])),
                  ("Map.lua", 'WC.Travel.Maps[%d]={reach="%s",drops="%s",parts="%s",tiles={}}\n' % (
                      map_id, head["reach"], head["drops"], text(which.tobytes())))]}
    for i, part in enumerate(parts, 1):
        out[addon(map_id, i)] = [(addon(map_id, i) + ".toc", toc("WoW Companion: walking maps, %s, part %d" % (name, i),
                                                                "A stretch of the walking maps of %s, loaded when a tile in it is first asked about." % name,
                                                                "WowCompanion, WowCompanion_Travel", ["Tiles.lua"])),
                                 ("Tiles.lua", "local T=WC.Travel.Maps[%d].tiles\n" % map_id + "".join(part))]
    return out


def write(map_id, root, sub=surfaces.SUB):
    tiles, head = pack(*reach.joined(map_id, sub))
    for name in os.listdir(root):
        if name == addon(map_id) or name.startswith(addon(map_id) + "_"):
            for f in os.listdir(os.path.join(root, name)):
                os.remove(os.path.join(root, name, f))
            os.rmdir(os.path.join(root, name))
    out = sources(map_id, tiles, head)
    total = 0
    for name, files in out.items():
        os.makedirs(os.path.join(root, name))
        for f, body in files:
            with open(os.path.join(root, name, f), "w", encoding="ascii", newline="\n") as fh:
                fh.write(body)
            total += len(body)
    return sorted(out), total, head, len(tiles)


if __name__ == "__main__":
    argv = sys.argv[1:]
    sub = surfaces.SUB
    if "--sub" in argv:
        sub = int(argv.pop(argv.index("--sub") + 1))
        argv.remove("--sub")
    root = os.path.join(os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__)))), "addon")
    names, total, head, n = write(int(argv[0]), root, sub)
    print("%s: %d addons, %d tiles, %d surfaces, %d components, %.1f MB (%.1f KB a tile)" % (
        names[0], len(names), n, head["surfaces"], head["components"], total / 2 ** 20, total / 1024.0 / max(n, 1)))
