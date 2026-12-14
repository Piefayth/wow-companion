"""Our walking mesh, baked from the client's terrain with Recast: one cached result per map tile (ADT).

    python -I tools/nav/bake.py <map id> [tx ty ...] [--force] [--jobs=N]

Reads the game's files (casc.py, geometry.py), feeds them to rcbake (rcbake.cpp: upstream Recast, vendored in
tools/nav/recast at a pinned commit, and our three additions: sunk ground, step-over, drops) and keeps each
ADT's Recast tiles in <checkout>/target/nav/<client build>/<map>-<settings>/<tx>_<ty>.npz (on the checkout's
drive, never the system drive: a continent's bake is about 300 MB). A tile already baked is skipped. rcbake.exe
is built here with MSVC (vswhere finds it) into <checkout>/target/nav, whenever it is older than its sources.

A map's whole build: bake.py <map>, then pack.py <map> (mesh.py joins the tiles), about 20 minutes a continent
at below-normal priority, from the client's own files only. tools/test_walkmaps.py tests the chain.

Recast is vendored, not fetched: the bake then needs no network and no other checkout, and the exact source
is in our history. Only its Recast/ library is kept (Include, Source, License.txt; Detour and the rest are
not used), unmodified, at recastnavigation commit 9f4ce64458dfae86e1239c525ddc219c4e9e06f1 (2026-02-27),
under its zlib licence (tools/nav/recast/License.txt, which stays with it).

What is fed, per ADT (inputs): the ADT's terrain and PAD quads of each neighbour's, as their own triangles (4
a quad, each to the quad's middle height; holes left out); every model's collision triangles reaching that far;
each triangle walkable by the game's SLOPE and the way it faces (one facing down is the underside of something);
the liquids' surfaces (for sunk ground); and water the game does not tire the swimmer in, also as a walkable
surface SWIM under its top, where a swimmer's feet are, so a step from water to shore is a step of the feet.
"""
import hashlib
import math
import os
import struct
import subprocess
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
import guard  # noqa: E402
import gamedata  # noqa: E402
import numpy as np  # noqa: E402

import casc  # noqa: E402
import geometry  # noqa: E402

HERE = os.path.dirname(os.path.abspath(__file__))
CHECKOUT = os.path.dirname(os.path.dirname(HERE))
TARGET = os.path.join(CHECKOUT, "target", "nav")
EXE = os.path.join(TARGET, "rcbake.exe")
SOURCES = [os.path.join(HERE, "rcbake.cpp")] + [os.path.join(HERE, "recast", d, f) for d in ("Include", "Source")
                                                for f in sorted(os.listdir(os.path.join(HERE, "recast", d)))]

UNIT = geometry.UNIT
# the body: starting values, to be measured in play
SLOPE = 50.0   # degrees: the steepest ground walked (cos 50 and tan 50 are float constants in Wow.exe, each once)
HEIGHT = 1.9   # yards of room a body needs over its feet
STEP = 1.6     # yards up a jump gets
SWIM = 1.3     # yards of water that swim
DROP = 14.57   # yards a fall may be before it hurts
RADIUS = 0.3056  # yards: CollisionWidth / 2 of the player models (the client's CreatureModelData: 0.611 for all but gnomes)
# Recast's settings, approved by the player (docs/proposals/navmesh.md)
CS = UNIT / 8         # cell size, 0.52 yd
CH = 0.25             # cell height
MAX_ERR = 1.3         # contour simplification, voxels
MAX_EDGE = 28.0       # yards, wall and area edges
NVP = 6               # vertices a polygon
MERGE = 400           # cells: regions smaller merge into a neighbour (minRegionArea 0: none is dropped)
# Recast tiles an ADT a side (TILES * TILE_CELLS = 1024 cells, the ADT)
TILES = int(os.environ.get("WC_BAKE_TILES", "1"))
TILE_CELLS = 1024 // TILES
# Drop takeoffs: an open edge cut into pieces of at most half this (rcbake.cpp). Proposed, for the player's approval.
SPACING = 5.0
# rcbake.cpp walks a takeoff out up to WALK_OUT cells and starts it ceil(MAX_ERR) behind its edge
WALK_OUT = 8
# The border round a Recast tile: a fall from one of its edges seen DROP / tan(SLOPE) out (a slide down ground steeper
# than SLOPE, DROP down), after its walk out. A rasterized slide can go further (a cell of it may descend nothing): the
# border is what such a fall from the tile's own edge sees.
BORDER = math.ceil(DROP / math.tan(math.radians(SLOPE)) / CS) + WALK_OUT + math.ceil(MAX_ERR)
PAD = math.ceil(BORDER / 8) + 1  # neighbours' quads fed: the border's, and the quad its edge falls in
A_WATER, A_GROUND = 1, 2
# workers a bake runs (--jobs=N): each an rcbake at a time, below normal priority as all of ours (guard.py)
JOBS = 4

_state = {}


def settings(storage):
    """Bind cached meshes to the installed content, reader, geometry and compiler inputs."""
    h = hashlib.sha256(repr((SLOPE, HEIGHT, STEP, SWIM, DROP, RADIUS, CS, CH, MAX_ERR, MAX_EDGE, NVP, MERGE, TILES,
                             SPACING, BORDER, PAD)).encode())
    h.update(storage.input_key)
    for f in [__file__, geometry.__file__, casc.__file__, *SOURCES]:
        with open(f, "rb") as fh:
            h.update(fh.read())
    return h.hexdigest()


def folder(map_id):
    storage, _ = setup(map_id)
    if "settings" not in _state:
        _state["settings"] = settings(storage)
    return os.path.join(TARGET, storage.version, "%d-%s" % (map_id, _state["settings"]))


def compiler():
    """rcbake.exe, built when older than any of its sources (MSVC's x64 tools, found by vswhere)."""
    import tempfile
    with guard.locked(EXE):
        if os.path.exists(EXE) and os.path.getmtime(EXE) >= max(os.path.getmtime(f) for f in SOURCES):
            return EXE
        with tempfile.TemporaryDirectory(dir=TARGET) as tmp:
            vswhere = os.path.join(os.environ.get("ProgramFiles(x86)", r"C:\Program Files (x86)"), "Microsoft Visual Studio", "Installer", "vswhere.exe")
            root = subprocess.run([vswhere, "-latest", "-products", "*", "-requires", "Microsoft.VisualStudio.Component.VC.Tools.x86.x64",
                                   "-property", "installationPath"], capture_output=True, text=True, check=True).stdout.strip()
            vcvars = os.path.join(root, "VC", "Auxiliary", "Build", "vcvars64.bat")
            obj = os.path.join(tmp, "obj")
            os.makedirs(obj, exist_ok=True)
            env = dict(os.environ, TEMP=tmp, TMP=tmp)
            cpp = [f for f in SOURCES if f.endswith(".cpp")]
            script = os.path.join(tmp, "rcbake.cmd")
            with open(script, "w") as fh:
                fh.write('@call "%s" >nul\r\n@cl /nologo /O2 /EHsc /MD /std:c++17 /I"%s" /Fo"%s\\\\" %s /Fe"%s"\r\n' % (
                    vcvars, os.path.join(HERE, "recast", "Include"), obj, " ".join('"%s"' % f for f in cpp), os.path.join(tmp, "rcbake.exe")))
            subprocess.run(["cmd", "/d", "/c", script], env=env, check=True, cwd=TARGET, stdout=subprocess.DEVNULL)
            os.replace(os.path.join(tmp, "rcbake.exe"), EXE)
    return EXE


def setup(map_id):
    if "storage" not in _state:
        s = _state["storage"] = casc.Storage()
        gamedata.BUILD = s.version
        _state["kinds"] = geometry.Liquids(gamedata.table("LiquidType"), gamedata.table("LiquidMaterial"), gamedata.table("LiquidObject"))
        _state["models"] = geometry.Models(s, _state["kinds"])
        _state["wdt"] = {}
    if map_id not in _state["wdt"]:
        row = next(r for r in gamedata.table("Map") if int(r["ID"]) == map_id)
        _state["wdt"][map_id] = geometry.tiles(_state["storage"], int(row["WdtFileDataID"]))
    return _state["storage"], _state["wdt"][map_id]


def quads(tile):
    """A tile's terrain as grids in the tile frame (u = x - the tile's least x, v = y - its least y, rising): the quads'
    corner heights (129,129; nan where no chunk of the tile has the corner) and middle heights (128,128), whether
    each quad is there (128,128), and its liquid quads (n,4: I, J, height, kind; a quad once a layer). A corner
    two chunks share is the later one's that is there."""
    H = np.where(tile.has[:, :, None], tile.heights + tile.base[:, :, 2:3], np.nan)
    outer = np.full((129, 129), np.nan, np.float32)
    inner = np.zeros((128, 128), np.float32)
    for r in range(9):
        for c in range(9):
            at = (slice(r, r + 128, 8), slice(c, c + 128, 8))
            outer[at] = np.where(np.isnan(H[:, :, r * 17 + c]), outer[at], H[:, :, r * 17 + c])
    for r in range(8):
        for c in range(8):
            inner[r::8, c::8] = H[:, :, r * 17 + 9 + c]
    there = np.repeat(np.repeat(tile.has, 8, 0), 8, 1) & ~tile.holes
    # the file's rows run south from the north, its columns east from the west: both fall in the tile frame
    wet = tile.liquids * np.array([-1, -1, 1, 1], np.float32) + np.array([127, 127, 0, 0], np.float32)
    return tuple(np.ascontiguousarray(m[::-1, ::-1]) for m in (outer, inner, there)) + (wet,)


def tile(map_id, tx, ty):
    """A tile read (geometry.Tile) with its quads (.quads), None where the map has no such tile; the last few
    hundred kept."""
    storage, tiles = setup(map_id)
    cache = _state.setdefault("tiles", {})
    key = (map_id, tx, ty)
    if key not in cache:
        if len(cache) > 300:
            cache.clear()
        ids = tiles.get((tx, ty))
        t = cache[key] = geometry.Tile(storage, ids, _state["kinds"]) if ids else None
        if t:
            t.quads = quads(t)
    return cache[key]


def bare_terrain(map_id, keys):
    """Retain terrain outside projected collision triangles' boxes and liquids.
    A placement can cross tile borders, so mask in world coordinates."""
    _, tiles = setup(map_id)
    models = _state["models"]
    wanted = set(keys)
    if not wanted:
        return
    ground, seen, bounds = {}, set(), {}
    # A whole model box masks bare ground under empty parts of the box.
    # Accumulate rectangles by their corners; account for the body radius.
    indices = np.array(sorted(wanted))[:, ::-1]
    lo_tile = (63-indices.max(0))*128
    size = (64-indices.min(0))*128 - lo_tile
    origin_xy = (lo_tile-4096)*UNIT
    cover = np.zeros(size+1, np.int32)
    for tx, ty in sorted(tiles):
        t = tile(map_id, tx, ty)
        if (tx, ty) in wanted:
            ground[tx, ty] = t.quads
        for key, (name, pos, rot, scale, doodads) in t.placements.items():
            if key in seen:
                continue
            seen.add(key)
            model = (key[0], name, doodads)
            if model not in bounds:
                if key[0] == "m2":
                    tris = models.m2(name)
                else:
                    tris = np.concatenate((models.wmo(name, doodads), models.liquid(name)[0]))
                if not len(tris):
                    bounds[model] = None
                else:
                    lo, hi = tris.min((0, 1)), tris.max((0, 1))
                    bounds[model] = ((lo.astype(float)+hi)/2, (hi.astype(float)-lo)/2, tris)
            if bounds[model] is None:
                continue
            center, extent, tris = bounds[model]
            mat, origin = geometry.placement(pos, rot, scale)
            xy = mat[:2] @ center + origin[:2]
            radius = np.abs(mat[:2]) @ extent + RADIUS
            if np.any(xy+radius < origin_xy) or np.any(xy-radius >= origin_xy+size*UNIT):
                continue
            world = tris @ mat[:2].T + origin[:2]
            i,j = np.clip(np.floor((world.min(1)-RADIUS)/UNIT).astype(int)+4096-lo_tile, 0, size).T
            u,v = np.clip(np.floor((world.max(1)+RADIUS)/UNIT).astype(int)+4097-lo_tile, 0, size).T
            np.add.at(cover,(i,j),1)
            np.add.at(cover,(i,v),-1)
            np.add.at(cover,(u,j),-1)
            np.add.at(cover,(u,v),1)
    cover.cumsum(0,out=cover)
    cover.cumsum(1,out=cover)
    for (tx, ty), (outer, inner, there, wet) in ground.items():
        i, j = (63-ty)*128-lo_tile[0], (63-tx)*128-lo_tile[1]
        valid = there & (cover[i:i+128, j:j+128] == 0)
        if len(wet):
            valid[wet[:, 0].astype(int), wet[:, 1].astype(int)] = False
        yield (tx, ty), outer, inner, valid


def widen(around):
    """The tile's quads with PAD more on every side from its neighbours: around[(du, dv)] is the quads of the tile
    du tiles further along u and dv along v (0, 0 the tile itself), None where the map has none. A line or corner
    tiles share is the same tile's in every bake that holds it (the one furthest along u, then v)."""
    n = 128 + 2 * PAD
    O = np.full((n + 1, n + 1), np.nan, np.float32)
    I = np.zeros((n, n), np.float32)
    T = np.zeros((n, n), bool)
    wet = []
    part = {-1: (128 - PAD, 128, 0), 0: (0, 128, PAD), 1: (0, PAD, PAD + 128)}
    for du, dv in sorted(around):
        q = around[du, dv]
        if q is None:
            continue
        (a0, a1, ad), (b0, b1, bd) = part[du], part[dv]
        outer, inner, there, liquid = q
        qs = (slice(ad, ad + a1 - a0), slice(bd, bd + b1 - b0))
        vs = (slice(ad, ad + a1 - a0 + 1), slice(bd, bd + b1 - b0 + 1))
        I[qs], T[qs] = inner[a0:a1, b0:b1], there[a0:a1, b0:b1]
        mine = outer[a0:a1 + 1, b0:b1 + 1]
        O[vs] = np.where(np.isnan(mine), O[vs], mine)
        ours = liquid[(liquid[:, 0] >= a0) & (liquid[:, 0] < a1) & (liquid[:, 1] >= b0) & (liquid[:, 1] < b1)]
        wet.append(ours + np.array([ad - a0, bd - b0, 0, 0], np.float32))
    return O, I, T, np.concatenate(wet) if wet else np.zeros((0, 4), np.float32)


def terrain_tris(q, x0, y0):
    """The widened quads as triangles (n,3,3; world yards): 4 a quad, to its middle height; holes left out."""
    O, I, T = q[:3]
    ii, jj = np.nonzero(T)
    X = lambda i: x0 + (i - PAD) * UNIT
    Y = lambda j: y0 + (j - PAD) * UNIT
    c00 = np.stack([X(ii), Y(jj), O[ii, jj]], 1)
    c10 = np.stack([X(ii + 1), Y(jj), O[ii + 1, jj]], 1)
    c11 = np.stack([X(ii + 1), Y(jj + 1), O[ii + 1, jj + 1]], 1)
    c01 = np.stack([X(ii), Y(jj + 1), O[ii, jj + 1]], 1)
    cc = np.stack([X(ii + 0.5), Y(jj + 0.5), I[ii, jj]], 1)
    t = np.concatenate([np.stack(v, 1) for v in ((c00, c10, cc), (c10, c11, cc), (c11, c01, cc), (c01, c00, cc))])
    return t[~np.isnan(t).any((1, 2))]


def liquid_quads(q, x0, y0):
    """The widened liquid quads as triangles (n,3,3; world yards) and their kinds."""
    wet = q[3]
    if not len(wet):
        return np.zeros((0, 3, 3)), np.zeros(0, np.uint8)
    I, J, z, k = wet[:, 0], wet[:, 1], wet[:, 2], wet[:, 3].astype(np.uint8)
    xa, ya = x0 + (I - PAD) * UNIT, y0 + (J - PAD) * UNIT
    xb, yb = xa + UNIT, ya + UNIT
    a, b, c, d = (np.stack(v, 1) for v in ((xa, ya, z), (xb, ya, z), (xb, yb, z), (xa, yb, z)))
    return np.concatenate([np.stack([a, b, c], 1), np.stack([a, c, d], 1)]), np.concatenate([k, k])


def inputs(map_id, tx, ty):
    """What rcbake takes for an ADT: triangles and their areas, liquids (triangles, kinds, floors), its least x, y."""
    around, placements = {}, {}
    for du in (-1, 0, 1):
        for dv in (-1, 0, 1):
            t = tile(map_id, tx - dv, ty - du)
            around[du, dv] = t.quads if t else None
            if t:
                placements.update(t.placements)
    cx, cy = geometry.corner(tx, ty)
    x0, y0 = cx - geometry.TILE, cy - geometry.TILE
    pad = PAD * UNIT + 2
    lo, hi = (x0 - pad, y0 - pad), (cx + pad, cy + pad)
    models = geometry.triangles(_state["models"], placements, lo, hi).astype(np.float64)
    pt, pk, pf = geometry.pools(_state["models"], placements, lo, hi)
    q = widen(around)
    tris = np.concatenate([terrain_tris(q, x0, y0), models])
    n = np.cross(tris[:, 1] - tris[:, 0], tris[:, 2] - tris[:, 0])
    L = np.linalg.norm(n, axis=1)
    keep = L > 0
    tris, n, L = tris[keep], n[keep], L[keep]
    area = np.where(n[:, 2] >= np.cos(np.radians(SLOPE)) * L, A_GROUND, 0).astype(np.uint8)
    lq, lk = liquid_quads(q, x0, y0)
    liq = np.concatenate([lq, pt.astype(np.float64)])
    kind = np.concatenate([lk, pk.astype(np.uint8)])
    floor = np.concatenate([np.full(len(lq), -1e9), pf.astype(np.float64)])
    swim = liq[kind == geometry.WATER].copy()
    swim[:, :, 2] -= SWIM
    return (np.concatenate([tris, swim]), np.concatenate([area, np.full(len(swim), A_WATER, np.uint8)]),
            liq, kind, floor, x0, y0)


def rc(p):
    """World (x north, y west, z up) to Recast (X = y, Y = z, Z = x): a rotation, so facings keep."""
    return p[..., [1, 2, 0]]


def write_in(path, tris, area, liq, kind, floor, x0, y0):
    with open(path, "wb") as f:
        f.write(b"RCB2")
        # Recast's X is world y, Z world x: the ADT's least corner there
        f.write(struct.pack("<12f", CS, CH, HEIGHT, STEP, RADIUS, MAX_ERR, MAX_EDGE, SWIM, DROP, SLOPE, y0, x0))
        f.write(struct.pack("<6i", TILE_CELLS, BORDER, NVP, MERGE, TILES, round(SPACING / CS)))
        t = rc(tris).astype(np.float32)
        f.write(struct.pack("<i", len(t)) + t.tobytes() + area.astype(np.uint8).tobytes())
        lq = rc(liq).astype(np.float32)
        f.write(struct.pack("<i", len(lq)) + lq.tobytes() + kind.astype(np.uint8).tobytes() + floor.astype(np.float32).tobytes())


LINK = ("poly", "edge", "slot", "slots", "take", "lx", "lz", "ly")


def read_out(path):
    """rcbake's answer: per Recast tile {ix, iz, bmin, verts (n,3 u16), polys (m, 2 nvp u16), areas, links (k,8 i32: LINK)}."""
    with open(path, "rb") as fh:
        b = fh.read()
    o, out = 0, []
    while o < len(b):
        ix, iz = struct.unpack_from("<2i", b, o)
        bmin = np.frombuffer(b, "<f4", 3, o + 8).copy()
        nv, npl, nvp = struct.unpack_from("<3i", b, o + 20)
        o += 32
        verts = np.frombuffer(b, "<u2", nv * 3, o).reshape(nv, 3).copy()
        o += nv * 6
        polys = np.frombuffer(b, "<u2", npl * 2 * nvp, o).reshape(npl, 2 * nvp).copy()
        o += npl * 4 * nvp
        areas = np.frombuffer(b, "u1", npl, o).copy()
        o += npl
        nl = struct.unpack_from("<i", b, o)[0]
        links = np.frombuffer(b, "<i4", nl * 8, o + 4).reshape(nl, 8).copy()
        o += 4 + nl * 32
        out.append(dict(ix=ix, iz=iz, bmin=bmin, verts=verts, polys=polys, areas=areas, links=links))
    return out


def run(tris, area, liq, kind, floor, x0, y0):
    """rcbake on one ADT's inputs (inputs()' shape; a test's own scene too): its Recast tiles (read_out's records,
    a tile's bands merged)."""
    exe = compiler()
    tmp = os.path.join(TARGET, "tmp")
    os.makedirs(tmp, exist_ok=True)
    stem = os.path.join(tmp, "%d_%x" % (os.getpid(), abs(hash((x0, y0, len(tris))))))
    fin, fout = stem + ".in", stem + ".out"
    write_in(fin, tris, area, liq, kind, floor, x0, y0)
    try:
        # Recast's own notes (a triangulation it skipped, regions it merged) are left out; ours are kept
        done = subprocess.run([exe, fin, fout], stderr=subprocess.PIPE, text=True)
        ours = [line for line in done.stderr.splitlines() if line.startswith("rcbake:")]
        if done.returncode or ours:
            sys.stderr.write("".join("%s (ADT at %.0f, %.0f)\n" % (line, x0, y0) for line in ours))
        if done.returncode:
            raise RuntimeError("rcbake failed (%d) on the ADT at %.0f, %.0f" % (done.returncode, x0, y0))
        tiles = {}
        for r in read_out(fout):
            tiles.setdefault((r["iz"], r["ix"]), []).append(r)
        return [merged(tiles[k]) for k in sorted(tiles)]
    finally:
        for f in (fin, fout):
            if os.path.exists(f):
                os.remove(f)


def merged(subs):
    """rcbake's records of one Recast tile (one a band of its heights, rcbake.cpp) as one: the vertices' heights over
    the lowest band's base (to a voxel: each band's base is its own), the polygons, neighbours and links renumbered."""
    if len(subs) == 1:
        return subs[0]
    low = min(float(s["bmin"][1]) for s in subs)
    verts, polys, areas, links = [], [], [], []
    nv = npl = 0
    for s in subs:
        up = int(round((float(s["bmin"][1]) - low) / CH))
        v = s["verts"].astype(np.int64)
        v[:, 1] += up
        P = s["polys"].astype(np.int64)
        idx, nei = P[:, :NVP], P[:, NVP:]
        idx = np.where(idx == 0xFFFF, idx, idx + nv)
        nei = np.where((nei == 0xFFFF) | (nei & 0x8000 > 0), nei, nei + npl)
        L = s["links"].astype(np.int64)
        L[:, 0] += npl
        L[:, 4] += up
        L[:, 7] += up
        verts.append(v)
        polys.append(np.concatenate([idx, nei], 1))
        areas.append(s["areas"])
        links.append(L)
        nv, npl = nv + len(v), npl + len(P)
    if nv > 65535:
        raise ValueError("more than 65535 vertices in a tile's bands")
    bmin = subs[0]["bmin"].copy()
    bmin[1] = low
    return dict(ix=subs[0]["ix"], iz=subs[0]["iz"], bmin=bmin, verts=np.concatenate(verts).astype(np.uint16),
                polys=np.concatenate(polys).astype(np.uint16), areas=np.concatenate(areas),
                links=np.concatenate(links).astype(np.int32))


def path(map_id, tx, ty):
    return os.path.join(folder(map_id), "%d_%d.npz" % (tx, ty))


def bake(map_id, tx, ty, force=False):
    """The ADT's Recast tiles (read_out's), baked or from the cache; None where the map has no such ADT."""
    out = path(map_id, tx, ty)
    if os.path.exists(out) and not force:
        return load(out)
    _, tiles = setup(map_id)
    if (tx, ty) not in tiles:
        return None
    subs = run(*inputs(map_id, tx, ty))
    os.makedirs(os.path.dirname(out), exist_ok=True)
    flat = {}
    for s in subs:
        for k, v in s.items():
            flat["%d_%d_%s" % (s["ix"], s["iz"], k)] = v
    np.savez(out + ".part.npz", **flat)
    os.replace(out + ".part.npz", out)
    return subs


def load(p):
    with np.load(p) as z:
        keys = sorted({tuple(map(int, k.split("_")[:2])) for k in z.files})
        return [dict(ix=ix, iz=iz, **{k: z["%d_%d_%s" % (ix, iz, k)] for k in ("bmin", "verts", "polys", "areas", "links")})
                for iz, ix in sorted((iz, ix) for ix, iz in keys)]


def _one(job):
    """A worker's ADT: (tx, ty, seconds, polygons, links)."""
    import time
    map_id, tx, ty, force = job
    t0 = time.time()
    subs = bake(map_id, tx, ty, force)
    return tx, ty, time.time() - t0, sum(len(s["polys"]) for s in subs or ()), sum(len(s["links"]) for s in subs or ())


def main(argv):
    import time
    force = "--force" in argv
    jobs = next((int(a.split("=", 1)[1]) for a in argv if a.startswith("--jobs=")), JOBS)
    args = [a for a in argv if not a.startswith("--")]
    map_id = int(args[0])
    _, tiles = setup(map_id)
    wanted = sorted(tiles) if len(args) < 3 else [(int(args[i]), int(args[i + 1])) for i in range(1, len(args), 2)]
    compiler()  # built once, before the workers
    start = time.time()
    work = [(map_id, tx, ty, force) for tx, ty in wanted]
    if jobs > 1 and len(work) > 1:
        import multiprocessing
        # runs of neighbouring ADTs a worker (each reads its neighbours' terrain once, from its own cache)
        pool = multiprocessing.Pool(jobs)
        done = pool.imap_unordered(_one, work, chunksize=8)
    else:
        pool, done = None, map(_one, work)
    for n, (tx, ty, sec, polys, links) in enumerate(done, 1):
        if n % 50 == 0 or len(wanted) < 50:
            print("%d/%d  %d_%d  %.1fs  polys %d links %d  (%.0fs)" % (n, len(wanted), tx, ty, sec, polys, links,
                                                                     time.time() - start), flush=True)
    if pool:
        pool.close()
        pool.join()
    print("%d tiles, %.0fs, %s" % (len(wanted), time.time() - start, folder(map_id)))


if __name__ == "__main__":
    main(sys.argv[1:])
