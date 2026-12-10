"""Our walking maps as data addons: one string a tile, and the map's components.

    python tools/guard.py tools/nav/pack.py <map id>
        writes addon/WowCompanion_Walk<map>/ (the map's part: reach, drops, which part holds each tile) and
        addon/WowCompanion_Walk<map>_<n>/ (the tiles, about 2 MB a part), all load on demand, read by
        addon/WowCompanion_Travel/Walk.lua (a part when a tile in it is first asked), and prints what they weigh.
        Every surface is kept, reached from a fixed place or not: the player's own walked points seed the
        reach in game (Travel's T.Reach, for the Compendium), and the ground only they reach must be there.
        Kalimdor is 34.0 MB in 18 addons, the Eastern Kingdoms 26.8 MB in 14 (build 71309). Of that the
        samples' data is 12.8 and 10.2 MB (measured by packing without each: held 5.9 and 4.7, parted 0.3 and
        0.3, the edge steps' bits 2.6 and 2.0, the steps inside cells 0.2 and 0.2, the drops' samples and
        lengths, a row a sample that drops, 3.9 and 3.1); a tile's bytes inflated are 270 KB on average. Each
        addon needs WowCompanion_Travel and is in the WowCompanion group.

    tile_bytes(cell, z, kind, comp, held, along_u, along_v, walks, falls) -> a tile's bytes before compression; read
    back whole by unpack_tile here, and in game by Walk.lua alone: the walk, and the ground the Compendium asks of it
    (tools/test_walkmaps.py holds each to what was packed)

A tile's bytes (little endian), its surfaces in order of cell (I * 128 + J) then height. A cell is 4 by 4
samples; sample k of a cell is (k // 4, k % 4) along u and v, and a surface holds a sample at most once: its node
there (surfaces.py). What walks straight is read from the samples: a body walks from a node to the node next
along u or v exactly when a step here says so.
    n         uint32   surfaces
    counts    16384 x uint8    surfaces of each cell
    z         n x int16 as two planes (low bytes, high bytes): quarter yards, each the difference from the surface
              before it (zlib does well on that)
    kind      n x uint8: 1 ground, 2 water swum
    comp      n x uint16 as two planes: the surface's component, an index into
    comps     the tile's components: uint16 count, then count x uint32 as four planes: the map's component numbers
    held      n x uint16 as two planes: bit k, the surface has a node at sample k
    parted    n x uint16 as two planes along u, then the same along v: bit k, the surface has a node at sample k and
              at the sample next along (k + 4 along u, k + 1 along v) and no step joins the two (a wall between
              them, or a rise). Its nodes at two samples side by side step to each other but for these.
    steps     to other surfaces, a surface's in the order of the surfaces. Four counts, each n x uint8: how many
              surfaces it steps to in the cell further along u (I + 1; past I = 127, I = 0 of the tile north,
              ty - 1); along v (J + 1; past 127, the tile west, tx - 1); how many others of its own cell; how
              many drops. Then each step along u: the surface stepped to as its ordinal among its cell's (uint8),
              then (the same order) uint8: bit j, the node at sample (3, j) steps to the other's at (0, j) of
              that cell; each along v the same: bit i, the node at (i, 3) to the other's at (i, 0). Then each
              step inside the cell: the other's ordinal (uint8), then uint16 as two planes along u and the same
              along v: bit k, the node at sample k steps to the other's at the sample next along. Then each
              drop: uint8 16 x way + the samples along less one (ways u+, v+, u-, v-); uint8 the sample left;
              uint8 the ordinal of the surface landed on, in the cell of the sample landed on. A step goes both
              ways and is kept once, by the surface of its lower sample; a drop goes one way, kept by the surface
              it leaves.
    directory  first surface (one-based, 3 planes) and preceding height (2 planes) per cell; then the
              zero-based prefix offsets for u, v, drops and inside lists (4 planes each) per surface;
              four little-endian uint32 totals (u, v, inside, drops).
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

FILE = 2 << 20  # bytes of strings a Lua file


def planes(a, width):
    b = np.ascontiguousarray(a.astype("<u%d" % width)).view(np.uint8).reshape(-1, width)
    return b"".join(b[:, k].tobytes() for k in range(width))


def _edge(held, way):
    """The four bits of a step into the next cell: the samples on the cell's far edge along the way."""
    if way == 0:
        return (held >> 12) & 15
    return ((held >> 3) & 1) | ((held >> 6) & 2) | ((held >> 9) & 4) | ((held >> 12) & 8)


def _both(held, way):
    """The pairs of samples side by side along the way that a surface holds both of: a bit the lower sample."""
    held = held.astype(np.int64)
    return held & (held >> 4) & 0x0FFF if way == 0 else held & (held >> 1) & 0x7777


def tile_bytes(cell, z, kind, comp, held, along_u, along_v, walks, falls):
    """cell, z, kind, comp (the map's component numbers), held, along_u, along_v sorted by cell then z; walks and
    falls as reach.steps gives them (rows of surface, way, ordinal, samples; surface, way, sample, samples along,
    ordinal)."""
    n = len(cell)
    counts = np.bincount(cell, minlength=16384)
    if counts.max() > 255:
        raise ValueError("more than 255 surfaces in a cell")
    q = np.round(z.astype(np.float64) * 4).astype(np.int64)
    if len(q) and (q.min() < -32768 or q.max() > 32767):
        raise ValueError("a surface's height is past what 16 bits of quarter yards hold")
    dz = np.diff(q, prepend=0) & 0xFFFF
    comps, local = np.unique(comp, return_inverse=True)
    if len(comps) > 65535:
        raise ValueError("more than 65535 components in a tile")
    walks = walks.astype(np.int64)
    falls = falls.astype(np.int64)
    over = [walks[walks[:, 1] == w] for w in (0, 1)]
    over = [w[np.lexsort((w[:, 2], w[:, 0]))] for w in over]
    inner = walks[walks[:, 1] >= 2]
    pair, at = np.unique(inner[:, [0, 2]], axis=0, return_inverse=True)
    both = np.zeros((len(pair), 2), np.int64)
    both[at.ravel(), inner[:, 1] - 2] = inner[:, 3]
    falls = falls[np.lexsort((falls[:, 4], falls[:, 3], falls[:, 2], falls[:, 1], falls[:, 0]))]
    each = [np.bincount(w[:, 0], minlength=n) for w in over] + [np.bincount(pair[:, 0], minlength=n), np.bincount(falls[:, 0], minlength=n)]
    if max(int(c.max()) for c in each if len(c)) > 255 if n else False:
        raise ValueError("more than 255 steps of a kind from one surface")
    if len(falls) and (falls[:, 3].min() < 1 or falls[:, 3].max() > 16):
        raise ValueError("a drop over more than 16 samples")
    return with_directory(b"".join([
        np.uint32(n).tobytes(), counts.astype(np.uint8).tobytes(), planes(dz, 2), kind.astype(np.uint8).tobytes(),
        planes(local, 2), np.uint16(len(comps)).tobytes(), planes(comps, 4), planes(held, 2), planes(_both(held, 0) ^ along_u, 2), planes(_both(held, 1) ^ along_v, 2)]
        + [c.astype(np.uint8).tobytes() for c in each]
        + [part for way, w in enumerate(over) for part in (w[:, 2].astype(np.uint8).tobytes(), _edge(w[:, 3], way).astype(np.uint8).tobytes())]
        + [pair[:, 1].astype(np.uint8).tobytes(), planes(both[:, 0], 2), planes(both[:, 1], 2),
           (falls[:, 1] * 16 + falls[:, 3] - 1).astype(np.uint8).tobytes(), falls[:, 2].astype(np.uint8).tobytes(), falls[:, 4].astype(np.uint8).tobytes()]))


def with_directory(body):
    """Direct addresses for random access. Planes compress without building any indexes in Lua."""
    n = int.from_bytes(body[:4], "little")
    lengths = np.frombuffer(body, np.uint8, 16384, 4)
    first = np.r_[0, np.cumsum(lengths, dtype=np.int64)]
    if first[-1] != n:
        raise ValueError("surface count mismatch")
    dz = np.frombuffer(body, np.uint8, 2*n, 16388).reshape(2, n).astype(np.int64)
    height = np.r_[0, np.cumsum(dz[0] + 256*dz[1])][first[:-1]]
    at = 16388 + 5*n
    at += 2 + 4*int.from_bytes(body[at:at+2], "little") + 6*n
    counts = np.frombuffer(body, np.uint8, 4*n, at).reshape(4, n)
    offsets = np.zeros((4, n+1), dtype=np.uint32)
    np.cumsum(counts, axis=1, out=offsets[:, 1:])
    u, v, inside, falls = map(int, offsets[:, -1])
    if at + 4*n + 2*u + 2*v + 5*inside + 3*falls != len(body):
        raise ValueError("edge count mismatch")
    return b"".join([body, planes(first[:-1]+1, 4)[:3*16384], planes(height, 2),
                     *(planes(offsets[i, :-1], 4) for i in (0, 1, 3, 2)),
                     offsets[:, -1].astype("<u4").tobytes()])


def unpack_tile(b):
    """A tile's bytes read back: cell, z, kind, comp, held, along_u, along_v, walks, falls as tile_bytes takes them."""
    n = int(np.frombuffer(b, "<u4", 1)[0])
    at = 4
    counts = np.frombuffer(b, np.uint8, 16384, at)
    at += 16384

    def take(count, width=1):
        nonlocal at
        v = sum(np.frombuffer(b, np.uint8, count, at + k * count).astype(np.int64) << (8 * k) for k in range(width))
        at += width * count
        return v

    q = np.cumsum(take(n, 2)) & 0xFFFF
    q = np.where(q >= 32768, q - 65536, q)
    kind = take(n).astype(np.uint8)
    local = take(n, 2)
    comps = take(int(take(1, 2)[0]), 4)
    held = take(n, 2)
    along_u, along_v = _both(held, 0) ^ take(n, 2), _both(held, 1) ^ take(n, 2)
    each = [take(n) for _ in range(4)]
    walks = []
    for way in (0, 1):
        count = int(each[way].sum())
        ordinal, bits = take(count), take(count)
        spots = bits << 12 if way == 0 else ((bits & 1) << 3) | ((bits & 2) << 6) | ((bits & 4) << 9) | ((bits & 8) << 12)
        walks.append(np.stack([np.repeat(np.arange(n), each[way]), np.full(count, way), ordinal, spots], 1))
    count = int(each[2].sum())
    ordinal, u, v = take(count), take(count, 2), take(count, 2)
    for way, spots in ((2, u), (3, v)):
        rows = np.stack([np.repeat(np.arange(n), each[2]), np.full(count, way), ordinal, spots], 1)
        walks.append(rows[spots > 0])
    count = int(each[3].sum())
    way, spot, ordinal = take(count), take(count), take(count)
    if with_directory(b[:at]) != b:
        raise ValueError("tile directory disagrees with its surface or step counts")
    falls = np.stack([np.repeat(np.arange(n), each[3]), way // 16, spot, way % 16 + 1, ordinal], 1)
    return np.repeat(np.arange(16384), counts), q / 4.0, kind, comps[local], held, along_u, along_v, np.concatenate(walks), falls


def text(b):
    return base64.b64encode(zlib.compress(b, 9)).decode("ascii")


FIELDS = ("cell", "z", "kind", "comp", "held", "along_u", "along_v", "walks", "falls")


def pack(lv, whole):
    """reach.joined's answer as strings: ({(tx, ty): a tile's}, the map's part)."""
    used = np.zeros(len(whole["reach"]), bool)
    tiles = {}
    for key, t in lv.items():
        if len(t["cell"]):
            tiles[key] = dict(t)
            used[t["comp"]] = True
    # the map's components numbered again over those kept
    number = np.cumsum(used) - 1
    drops = whole["drops"]
    drops = drops[used[drops[:, 0]] & used[drops[:, 1]]]
    out = {key: text(tile_bytes(*[number[t[k]] if k == "comp" else t[k].astype(np.int64) if k == "cell" else t[k] for k in FIELDS])) for key, t in tiles.items()}
    head = {"reach": text(whole["reach"][used].astype(np.uint8).tobytes()), "drops": text(planes(number[drops[:, 0]], 4) + planes(number[drops[:, 1]], 4)),
            "components": int(used.sum()), "surfaces": int(sum(len(t["cell"]) for t in tiles.values()))}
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


def site_index(map_id, tiles, root):
    """Sample -> (surface heights, components) on the footing of fixed travel places.
    Made from the same packed tiles as this map, after component renumbering. A moved
    dock outside these samples simply goes through the ordinary terrain query."""
    import math
    from pathlib import Path
    from lupa import lua51

    lua = lua51.LuaRuntime(encoding="utf8")
    lua.execute("WC={}")
    folder = Path(root) / "WowCompanion_Travel"
    for name in ("TravelData.lua", "Travel.lua"):
        lua.execute((folder / name).read_bytes())
    data = lua.globals().WC.Travel.Data
    sites = list(data.nodes.values())
    for tr in data.transports.values():
        if tr.docks:
            sites.extend(tr.docks.values())
    groups = {}
    for p in sites:
        if p.c == map_id:
            x, y = (math.floor(v / ((1600 / 3) / 512)) for v in (p.x, p.y))
            groups.setdefault((31-y//512, 31-x//512), set()).add((x,y))
    rows = []
    for tile, samples in sorted(groups.items()):
        src = tiles.get(tile)
        if src:
            cell, z, _, comp, held, *_ = unpack_tile(zlib.decompress(base64.b64decode(src)))
        for x,y in sorted(samples):
            c = (x//4 % 128)*128 + y//4 % 128
            k = (x%4)*4 + y%4
            floors = np.flatnonzero((cell == c) & ((held >> k) & 1)) if src else ()
            values = ",".join("%g,%d" % (z[i],comp[i]) for i in floors)
            rows.append("[%d]={%s}," % ((x+16384)*32768+y+16384,values))
    return "WC.Travel.Maps[%d].sites={\n%s\n}\n" % (map_id, "\n".join(rows))


def write(map_id, root):
    tiles, head = pack(*reach.joined(map_id))
    out = sources(map_id, tiles, head)
    name, body = out[addon(map_id)][1]
    out[addon(map_id)][1] = name, body + site_index(map_id, tiles, root)
    for name in os.listdir(root):
        if name == addon(map_id) or name.startswith(addon(map_id) + "_"):
            for f in os.listdir(os.path.join(root, name)):
                os.remove(os.path.join(root, name, f))
            os.rmdir(os.path.join(root, name))
    total = 0
    for name, files in out.items():
        os.makedirs(os.path.join(root, name))
        for f, body in files:
            with open(os.path.join(root, name, f), "w", encoding="ascii", newline="\n") as fh:
                fh.write(body)
            total += len(body)
    return sorted(out), total, head, len(tiles)


if __name__ == "__main__":
    root = os.path.join(os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__)))), "addon")
    names, total, head, n = write(int(sys.argv[1]), root)
    print("%s: %d addons, %d tiles, %d surfaces, %d components, %.1f MB (%.1f KB a tile)" % (
        names[0], len(names), n, head["surfaces"], head["components"], total / 2 ** 20, total / 1024.0 / max(n, 1)))
