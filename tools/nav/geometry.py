"""A map tile's collision geometry from the client's own files: terrain, liquids (the terrain's and the
buildings'), buildings, doodads.

Read as wowdev.wiki documents the formats (WDT, ADT v18 split files, WMO v17, M2), all by
FileDataID: the WDT's MAID names every tile's files, a tile's placements name their models,
a building's GFID its groups and MODI its doodads. No listfile, no other project's code.

World frame throughout: UnitPosition's (x north, y west, z up), yards.

    tiles(storage, wdt)          {(tx, ty): (root, obj0)} FileDataIDs; a tile's file is <map>_<tx>_<ty>
    Tile(storage, ids, kinds)    .heights (16,16,145), .base (16,16,3), .holes (128,128) bool,
                                 .liquids (n,4): a row a quad of each liquid layer (MH2O: a chunk may
                                 hold several, over each other): the quad's row from the north and
                                 column from the west, its height (its corners' mean) and kind (WATER,
                                 DEEP: water the game tires the swimmer in, MAGMA, SLIME);
                                 .placements: its buildings and doodads
    triangles(models, placements, lo, hi)   their collision triangles (n,3,3) in world yards
    pools(models, placements, lo, hi)       the buildings' liquids (a group's MLIQ: a canal, a forge's
                                 lava, a sewer's slime): (triangles (n,3,3) in world yards, two a
                                 liquid quad at its corners' mean, their kinds (n,), their floors (n,):
                                 the least height of the group's own box, under which the liquid
                                 is not the group's)
"""
import math
import struct

import numpy as np

from casc import chunks

WATER, DEEP, MAGMA, SLIME = 1, 2, 3, 4
TILE = 1600.0 / 3
CHUNK = TILE / 16
UNIT = CHUNK / 8
HALF = 32 * TILE


def tiles(storage, wdt):
    maid = np.frombuffer(dict(chunks(storage.read(wdt)))["MAID"], dtype="<u4").reshape(64, 64, 8)
    return {(tx, ty): (int(maid[ty, tx, 0]), int(maid[ty, tx, 1])) for ty in range(64) for tx in range(64) if maid[ty, tx, 0]}


def corner(tx, ty):
    """A tile's greatest x and y (its north-west corner): rows run south from it, columns east."""
    return (32 - ty) * TILE, (32 - tx) * TILE


# -- models

def _m2(b):
    """An M2's collision triangles (n,3,3) in its own frame."""
    md = None
    for tag, data in chunks(b):
        if tag == "12DM":  # an M2's tags are written forward
            md = data
            break
    if md is None:
        md = b
    if md[:4] != b"MD20":
        return np.zeros((0, 3, 3), np.float32)
    nt, ot, nv, ov = struct.unpack_from("<4I", md, 0xD8)
    if nt < 3 or nv < 3:
        return np.zeros((0, 3, 3), np.float32)
    idx = np.frombuffer(md, dtype="<u2", count=nt // 3 * 3, offset=ot).reshape(-1, 3)
    v = np.frombuffer(md, dtype="<f4", count=nv * 3, offset=ov).reshape(-1, 3)
    return v[idx]


def _quat(x, y, z, w):
    return np.array([
        [1 - 2 * (y * y + z * z), 2 * (x * y - z * w), 2 * (x * z + y * w)],
        [2 * (x * y + z * w), 1 - 2 * (x * x + z * z), 2 * (y * z - x * w)],
        [2 * (x * z - y * w), 2 * (y * z + x * w), 1 - 2 * (x * x + y * y)]], np.float64)


class Models:
    """Each model read once: its collision triangles in its own frame, a building's liquids too."""

    def __init__(self, storage, kinds):
        self.storage = storage
        self.kinds = kinds
        self.m2s, self.wmos = {}, {}
        self.missing = 0

    def m2(self, fdid):
        t = self.m2s.get(fdid)
        if t is None:
            b = self.storage.read(fdid)
            if b is None:
                self.missing += 1
            t = self.m2s[fdid] = _m2(b) if b else np.zeros((0, 3, 3), np.float32)
        return t

    def wmo(self, fdid, doodad_set):
        """A building's triangles with its doodads of the always-on set 0 and of doodad_set."""
        w = self.wmos.get(fdid)
        if w is None:
            w = self.wmos[fdid] = self._wmo(fdid)
        groups, sets, defs, ids = w[:4]
        key = ("set", fdid, doodad_set)
        t = self.wmos.get(key)
        if t is None:
            parts = [groups]
            wanted = [0] if doodad_set == 0 else [0, doodad_set]
            for s in wanted:
                if s < len(sets):
                    start, count = sets[s]
                    for d in defs[start:start + count]:
                        name, pos, rot, scale = d
                        if name >= len(ids):
                            continue
                        tris = self.m2(ids[name])
                        if len(tris):
                            parts.append((tris.astype(np.float64) * scale) @ rot.T + pos)
            t = self.wmos[key] = np.concatenate(parts).astype(np.float32) if parts else groups
        return t

    def liquid(self, fdid):
        """A building's liquids in its own frame: (triangles (n,3,3), kinds (n,), each one's group's box (n,2,3))."""
        w = self.wmos.get(fdid)
        if w is None:
            w = self.wmos[fdid] = self._wmo(fdid)
        return w[4:]

    def _wmo(self, fdid):
        b = self.storage.read(fdid)
        empty = (np.zeros((0, 3, 3), np.float32), [], [], [], np.zeros((0, 3, 3), np.float32), np.zeros(0, np.uint8), np.zeros((0, 2, 3), np.float32))
        if b is None:
            self.missing += 1
            return empty
        c = {}
        for tag, data in chunks(b):
            c.setdefault(tag, data)
        if "MOHD" not in c:
            return empty
        n_groups = struct.unpack_from("<I", c["MOHD"], 4)[0]
        named = struct.unpack_from("<H", c["MOHD"], 60)[0] & 0x4  # the groups' liquids are LiquidType rows as written
        gfid = np.frombuffer(c.get("GFID", b""), dtype="<u4")
        parts, wet, wet_kinds, boxes = [], [], [], []
        for g in gfid[:n_groups]:  # the first n are the full-detail groups
            gb = self.storage.read(int(g)) if g else None
            if gb is None:
                if g:
                    self.missing += 1
                continue
            t, pool, liquid, box = _group(gb, named)
            if len(t):
                parts.append(t)
            if len(pool):
                wet.append(pool)
                wet_kinds.append(np.full(len(pool), self.kinds.kind(liquid), np.uint8))
                boxes.append(np.broadcast_to(box, (len(pool), 2, 3)))
        sets = [struct.unpack_from("<II", c["MODS"], i * 32 + 20) for i in range(len(c.get("MODS", b"")) // 32)]
        ids = np.frombuffer(c.get("MODI", b""), dtype="<u4").tolist()
        defs = []
        modd = c.get("MODD", b"")
        for i in range(len(modd) // 40):
            name, px, py, pz, qx, qy, qz, qw, scale = struct.unpack_from("<I3f4ff", modd, i * 40)
            defs.append((name & 0xFFFFFF, np.array([px, py, pz], np.float64), _quat(qx, qy, qz, qw), scale))
        return (np.concatenate(parts) if parts else empty[0], sets, defs, ids,
                np.concatenate(wet) if wet else empty[4], np.concatenate(wet_kinds) if wet else empty[5],
                np.concatenate(boxes) if wet else empty[6])


def _pool(d, flags, liquid, named):
    """A group's liquid (MLIQ) as triangles in the building's frame, two a quad that holds liquid, flat at its
    corners' mean (as the terrain's quads are), and its LiquidType. The header: the counts of vertices and of
    quads along x and y, the corner the grid starts at; then 8 bytes a vertex (its height the last 4), then a
    byte a quad, whose low four bits all set say it holds none. The group names its liquid in its header: a
    LiquidType row where the building says so (named), else one of the first buildings' four (water, ocean,
    magma, slime: the building's rows 13, 14, 19, 20; its water is ocean where the group's flags say so)."""
    xv, yv, xt, yt = struct.unpack_from("<4I", d, 0)
    cx, cy, cz = struct.unpack_from("<3f", d, 16)
    if xv != xt + 1 or yv != yt + 1 or len(d) < 30 + xv * yv * 8 + xt * yt:
        raise ValueError("a building's liquid is not laid out as read: %d x %d vertices, %d x %d quads, %d bytes" % (xv, yv, xt, yt, len(d)))
    z = np.frombuffer(d, dtype="<f4", count=xv * yv * 2, offset=30).reshape(yv, xv, 2)[:, :, 1]
    there = (np.frombuffer(d, dtype=np.uint8, count=xt * yt, offset=30 + xv * yv * 8).reshape(yt, xt) & 0x0F) != 0x0F
    mean = (z[:-1, :-1] + z[1:, :-1] + z[:-1, 1:] + z[1:, 1:]) / 4
    r, c = np.nonzero(there)
    x0, y0, zs = cx + c * UNIT, cy + r * UNIT, mean[r, c]
    corner = lambda dx, dy: np.stack([x0 + dx * UNIT, y0 + dy * UNIT, zs], 1)
    tris = np.concatenate([np.stack([corner(0, 0), corner(1, 0), corner(1, 1)], 1), np.stack([corner(0, 0), corner(1, 1), corner(0, 1)], 1)])
    old = {0: 14 if flags & 0x80000 else 13, 1: 14, 2: 19, 3: 20}
    if named:
        liquid = old[(liquid - 1) & 3] if liquid < 21 else liquid
    else:
        liquid = 15 if liquid == 15 else old[liquid & 3] if liquid < 20 else liquid + 1
    return tris.astype(np.float32), liquid


def _group(b, named):
    """A building group's collision triangles (the faces marked collision, and the drawn ones not marked
    detail), its liquid's triangles and the liquid's LiquidType (_pool), and the group's box (2,3: least, most)."""
    none = np.zeros((0, 3, 3), np.float32)
    for tag, data in chunks(b):
        if tag == "MOGP":
            flags, liquid = struct.unpack_from("<I", data, 8)[0], struct.unpack_from("<I", data, 52)[0]
            box = np.frombuffer(data, dtype="<f4", count=6, offset=12).reshape(2, 3)
            c = {}
            for t, d in chunks(data[68:]):
                c.setdefault(t, d)
            if "MPY2" in c:  # the newer buildings': 16-bit flags and material
                faces = np.frombuffer(c["MPY2"], dtype="<u2").reshape(-1, 2)[:, 0]
            elif "MOPY" in c:
                faces = np.frombuffer(c["MOPY"], dtype=np.uint8).reshape(-1, 2)[:, 0]
            else:
                break
            if "MOVI" not in c or "MOVT" not in c:
                break
            idx = np.frombuffer(c["MOVI"], dtype="<u2").reshape(-1, 3)
            v = np.frombuffer(c["MOVT"], dtype="<f4").reshape(-1, 3)
            keep = ((faces & 0x08) != 0) | (((faces & 0x20) != 0) & ((faces & 0x04) == 0))
            pool, liquid = _pool(c["MLIQ"], flags, liquid, named) if "MLIQ" in c else (none, 0)
            return v[idx[keep[:len(idx)]]], pool, liquid, box
    return none, none, 0, np.zeros((2, 3), np.float32)


def _rot(axis, deg):
    a = math.radians(deg)
    c, s = math.cos(a), math.sin(a)
    if axis == "x":
        return np.array([[1, 0, 0], [0, c, -s], [0, s, c]])
    if axis == "y":
        return np.array([[c, 0, s], [0, 1, 0], [-s, 0, c]])
    return np.array([[c, -s, 0], [s, c, 0], [0, 0, 1]])


# a placement's frame (y up: x, height, z from the map's corner) to the world's
_WORLD = np.array([[0.0, 0, 1], [1, 0, 0], [0, 1, 0]])


def placement(pos, rot, scale):
    """The matrix and offset taking a model's own frame to the world, for an ADT placement."""
    m = _WORLD @ _rot("y", rot[1] - 270) @ _rot("z", -rot[0]) @ _rot("x", rot[2] - 90) * scale
    return m, np.array([HALF - pos[2], HALF - pos[0], pos[1]])


# -- a tile

class Tile:
    def __init__(self, storage, ids, kinds):
        root, obj = ids
        self.heights = np.zeros((16, 16, 145), np.float32)
        self.base = np.zeros((16, 16, 3), np.float32)
        self.holes = np.zeros((128, 128), bool)
        self.has = np.zeros((16, 16), bool)
        self.liquids = np.zeros((0, 4), np.float32)
        b = storage.read(root)
        mh2o = None
        for tag, data in chunks(b) if b else ():
            if tag == "MH2O":
                mh2o = data
            elif tag == "MCNK":
                flags, ix, iy = struct.unpack_from("<3I", data, 0)
                self.base[iy, ix] = struct.unpack_from("<3f", data, 0x68)
                if flags & 0x10000:
                    rows = np.frombuffer(data, dtype=np.uint8, count=8, offset=0x14)
                    h = (rows[:, None] >> np.arange(8)[None, :]) & 1
                else:
                    low = struct.unpack_from("<H", data, 0x3C)[0]
                    h = np.array([[(low >> (r // 2 * 4 + c // 2)) & 1 for c in range(8)] for r in range(8)])
                self.holes[iy * 8:iy * 8 + 8, ix * 8:ix * 8 + 8] = h.astype(bool)
                for t, d in chunks(data[128:]):
                    if t == "MCVT":
                        self.heights[iy, ix] = np.frombuffer(d, dtype="<f4", count=145)
                        self.has[iy, ix] = True
                        break
        if mh2o:
            self._liquid(mh2o, kinds)
        self.placements = {}  # (kind, the placement's unique ID): (file, position, rotation, scale, doodad set)
        b = storage.read(obj) if obj else None
        for tag, data in chunks(b) if b else ():
            if tag == "MDDF":
                for i in range(len(data) // 36):
                    name, uid, px, py, pz, rx, ry, rz, scale, flags = struct.unpack_from("<II6fHH", data, i * 36)
                    if flags & 0x40:
                        self.placements["m2", uid] = (name, (px, py, pz), (rx, ry, rz), scale / 1024.0, 0)
            elif tag == "MODF":
                for i in range(len(data) // 64):
                    name, uid, px, py, pz, rx, ry, rz = struct.unpack_from("<II6f", data, i * 64)
                    flags, doodads, _, scale = struct.unpack_from("<4H", data, i * 64 + 56)
                    if flags & 0x8:
                        self.placements["wmo", uid] = (name, (px, py, pz), (rx, ry, rz), scale / 1024.0 if flags & 0x4 else 1.0, doodads)

    def _liquid(self, d, kinds):
        rows = []
        for i in range(256):
            oi, layers, oa = struct.unpack_from("<3I", d, i * 12)
            if not layers:
                continue
            cy, cx = divmod(i, 16)
            # the sea tires a swimmer where its "deep" bit is set; a chunk with no attributes is deep all over
            # (of the two continents' 282,000 chunks with liquid the 174,000 without attributes are all open
            # ocean but 4, and no chunk with attributes sets every bit: the far sea is the one written so)
            deep = struct.unpack_from("<Q", d, oa + 8)[0] if oa else (1 << 64) - 1
            for layer in range(layers):
                kind, lvf, lo, hi, xo, yo, w, h, oe, ov = struct.unpack_from("<HH2f4B2I", d, oi + layer * 24)
                if oe:
                    bits = np.unpackbits(np.frombuffer(d, dtype=np.uint8, count=(w * h + 7) // 8, offset=oe), bitorder="little")[:w * h].reshape(h, w).astype(bool)
                else:
                    bits = np.ones((h, w), bool)
                z = np.full((h + 1, w + 1), lo, np.float32)
                fmt = kinds.format(kind, lvf)
                if ov and fmt in (0, 1, 3):
                    z = np.frombuffer(d, dtype="<f4", count=(w + 1) * (h + 1), offset=ov).reshape(h + 1, w + 1)
                k = kinds.kind(kind)
                for r in range(h):
                    for c in range(w):
                        if bits[r, c]:
                            rows.append((cy * 8 + yo + r, cx * 8 + xo + c, float(z[r:r + 2, c:c + 2].mean()),
                                         DEEP if k == WATER and (deep >> ((yo + r) * 8 + xo + c)) & 1 else k))
        if rows:
            self.liquids = np.array(rows, np.float32)


class Liquids:
    """LiquidType's rows: a liquid's kind (water, magma, slime) and how its heights are stored."""

    def __init__(self, types, materials, objects):
        self.types = {int(r["ID"]): r for r in types}
        self.materials = {int(r["ID"]): int(r["LVF"]) for r in materials}
        self.objects = {int(r["ID"]): int(r["LiquidTypeID"]) for r in objects}

    def kind(self, type_id):
        r = self.types.get(type_id)
        sound = int(r["SoundBank"]) if r else 0
        return {0: WATER, 1: WATER, 2: MAGMA, 3: SLIME}.get(sound, WATER)

    def format(self, type_id, obj):
        if obj < 42:
            return obj
        t = self.types.get(self.objects.get(obj, type_id))
        return self.materials.get(int(t["MaterialID"]), 0) if t else 0


def _placed(placements, lo, hi, of):
    """Each placement's triangles of(kind, file, doodad set) in world yards that reach into the world box lo..hi
    (x, y): [(the placement's key, its triangles kept, which of the model's they are)]."""
    parts = []
    for key, (name, pos, rot, scale, doodads) in placements.items():
        t = of(key[0], name, doodads)
        if not len(t):
            continue
        m, o = placement(pos, rot, scale)
        w = t.astype(np.float64) @ m.T + o
        a, b = w[:, :, :2].min(1), w[:, :, :2].max(1)
        keep = (b[:, 0] >= lo[0]) & (b[:, 1] >= lo[1]) & (a[:, 0] <= hi[0]) & (a[:, 1] <= hi[1])
        if keep.any():
            parts.append((key, w[keep].astype(np.float32), keep))
    return parts


def triangles(models, placements, lo, hi):
    """The collision triangles (n,3,3; world yards) of placements ({key: a Tile's placement}) that reach into the
    world box lo..hi (x, y)."""
    parts = _placed(placements, lo, hi, lambda kind, name, doodads: models.m2(name) if kind == "m2" else models.wmo(name, doodads))
    return np.concatenate([t for _, t, _ in parts]) if parts else np.zeros((0, 3, 3), np.float32)


def pools(models, placements, lo, hi):
    """The liquids of the placements' buildings that reach into the world box: (triangles (n,3,3; world yards),
    their kinds (n,), their floors (n,): the least height in the world of each one's group's box)."""
    parts = _placed({key: p for key, p in placements.items() if key[0] == "wmo"}, lo, hi, lambda kind, name, doodads: models.liquid(name)[0])
    if not parts:
        return np.zeros((0, 3, 3), np.float32), np.zeros(0, np.uint8), np.zeros(0, np.float32)
    floors = []
    for key, _, keep in parts:
        name, pos, rot, scale, _ = placements[key]
        m, o = placement(pos, rot, scale)
        box = models.liquid(name)[2][keep].astype(np.float64)
        corners = np.stack([np.stack([box[:, a, 0], box[:, b, 1], box[:, c, 2]], 1) for a in (0, 1) for b in (0, 1) for c in (0, 1)], 1)
        floors.append((corners @ m.T + o)[:, :, 2].min(1))
    return (np.concatenate([t for _, t, _ in parts]), np.concatenate([models.liquid(placements[key][0])[1][keep] for key, _, keep in parts]),
            np.concatenate(floors).astype(np.float32))
