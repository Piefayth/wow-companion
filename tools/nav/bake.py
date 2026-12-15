"""Our walking mesh, baked from the client's terrain with Recast: one cached result per map tile (ADT).

    python -I tools/nav/bake.py <map id> [tx ty ...] [--force] [--jobs=N]

Reads the game's files (casc.py, geometry.py), feeds them to rcbake (rcbake.cpp: upstream Recast, vendored in
tools/nav/recast at a pinned commit, and our three additions: sunk ground, step-over, drops) and keeps each
ADT's mesh in <checkout>/target/nav/<client build>/<map>-<settings>/<tx>_<ty>.npz (on the checkout's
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
TEST_CACHE = os.path.join(CHECKOUT, "target", "nav-test-cache")
EXE = os.path.join(TARGET, "rcbake.exe")
CL_FLAGS = "/nologo /O2 /EHsc /MD /std:c++17"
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
TILE_CELLS = 1024  # one complete ADT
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
    h = hashlib.sha256(repr((SLOPE, HEIGHT, STEP, SWIM, DROP, RADIUS, CS, CH, MAX_ERR, MAX_EDGE, NVP, MERGE, TILE_CELLS,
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


def compiler_digest():
    """SHA-256 of compiler flags and every rcbake/Recast source file (invalidates cache on any C++ edit)."""
    if "compiler_digest" not in _state:
        h = hashlib.sha256(CL_FLAGS.encode())
        for f in SOURCES:
            h.update(os.path.relpath(f, HERE).encode())
            h.update(b"\0")
            with open(f, "rb") as fh:
                h.update(fh.read())
            h.update(b"\0")
        _state["compiler_digest"] = h.digest()
    return _state["compiler_digest"]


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
                fh.write('@call "%s" >nul\r\n@cl %s /I"%s" /Fo"%s\\\\" %s /Fe"%s"\r\n' % (
                    vcvars, CL_FLAGS, os.path.join(HERE, "recast", "Include"), obj, " ".join('"%s"' % f for f in cpp), os.path.join(tmp, "rcbake.exe")))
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


def _wmo_surface_quads(wmo_tris, x0, y0):
    """Vectorized lowest walkable floor Z on a tile's 129x129 outer & 128x128 inner grid for a large outdoor WMO."""
    n = np.cross(wmo_tris[:, 1] - wmo_tris[:, 0], wmo_tris[:, 2] - wmo_tris[:, 0])
    L = np.linalg.norm(n, axis=1)
    ok = (L > 0) & (n[:, 2] >= math.cos(math.radians(SLOPE)) * L)
    wt = wmo_tris[ok]
    if not len(wt):
        return None, None, None

    def rasterize(gx_off, gz_off, shape):
        nz, nx = shape
        xs, ys, zs = wt[:, :, 0], wt[:, :, 1], wt[:, :, 2]
        iz0 = np.clip(np.ceil((xs.min(1) - x0) / UNIT - gz_off).astype(np.int32), 0, nz - 1)
        iz1 = np.clip(np.floor((xs.max(1) - x0) / UNIT - gz_off).astype(np.int32), 0, nz - 1)
        ix0 = np.clip(np.ceil((ys.min(1) - y0) / UNIT - gx_off).astype(np.int32), 0, nx - 1)
        ix1 = np.clip(np.floor((ys.max(1) - y0) / UNIT - gx_off).astype(np.int32), 0, nx - 1)
        ns_z, ns_x = iz1 - iz0 + 1, ix1 - ix0 + 1
        m = (ns_z > 0) & (ns_x > 0)
        if not m.any():
            return np.full(shape, np.nan, np.float32)
        xs, ys, zs = xs[m], ys[m], zs[m]
        iz0, ix0, ns_z, ns_x = iz0[m], ix0[m], ns_z[m], ns_x[m]
        counts = ns_z * ns_x
        total = int(counts.sum())
        tri_id = np.repeat(np.arange(len(counts), dtype=np.int32), counts)
        starts = np.cumsum(counts) - counts
        local = np.arange(total, dtype=np.int32) - np.repeat(starts, counts)
        nx_rep = np.repeat(ns_x, counts)
        gz = np.repeat(iz0, counts) + (local // nx_rep)
        gx = np.repeat(ix0, counts) + (local % nx_rep)
        wx = x0 + (gz + gz_off) * UNIT
        wy = y0 + (gx + gx_off) * UNIT
        ax, ay, az = xs[tri_id, 0], ys[tri_id, 0], zs[tri_id, 0]
        bx, by, bz = xs[tri_id, 1], ys[tri_id, 1], zs[tri_id, 1]
        cx, cy, cz = xs[tri_id, 2], ys[tri_id, 2], zs[tri_id, 2]
        den = (by - cy) * (ax - cx) + (cx - bx) * (ay - cy)
        vd = np.abs(den) > 1e-9
        gz, gx, wx, wy = gz[vd], gx[vd], wx[vd], wy[vd]
        ax, ay, az, bx, by, bz, cx, cy, cz, den = (
            ax[vd], ay[vd], az[vd], bx[vd], by[vd], bz[vd], cx[vd], cy[vd], cz[vd], den[vd]
        )
        inv = 1.0 / den
        l1 = ((by - cy) * (wx - cx) + (cx - bx) * (wy - cy)) * inv
        l2 = ((cy - ay) * (wx - cx) + (ax - cx) * (wy - cy)) * inv
        l3 = 1.0 - l1 - l2
        hit = (l1 >= -1e-5) & (l2 >= -1e-5) & (l3 >= -1e-5)
        gz, gx = gz[hit], gx[hit]
        hz = (l1[hit] * az[hit] + l2[hit] * bz[hit] + l3[hit] * cz[hit]).astype(np.float32)
        zmin = np.full(shape, np.inf, np.float32)
        np.minimum.at(zmin, (gz, gx), hz)
        return np.where(np.isfinite(zmin), zmin, np.nan)

    outer = rasterize(0.0, 0.0, (129, 129))
    inner = rasterize(0.5, 0.5, (128, 128))
    c00, c10, c01, c11 = outer[:-1, :-1], outer[1:, :-1], outer[:-1, 1:], outer[1:, 1:]
    has_all = np.isfinite(inner) & np.isfinite(c00) & np.isfinite(c10) & np.isfinite(c01) & np.isfinite(c11)
    qmin = np.minimum(np.minimum(c00, c10), np.minimum(c01, c11))
    qmax = np.maximum(np.maximum(c00, c10), np.maximum(c01, c11))
    valid = has_all & (qmax - qmin <= 8.0) & (inner >= qmin - 4.0) & (inner <= qmax + 4.0)
    return outer, inner, valid


def bare_terrain(map_id, keys):
    """Retain terrain outside projected collision triangles' boxes and liquids, ignoring high overhead canopies
    (> 30 yd above terrain) and capturing smooth outdoor city WMO ground floors where ADT terrain is covered.
    Single pass over CASC tiles; a placement can cross tile borders, so mask in world coordinates."""
    _, tiles = setup(map_id)
    models = _state["models"]
    wanted = set(keys)
    if not wanted:
        return
    ground, seen, bounds = {}, set(), {}
    indices = np.array(sorted(wanted))[:, ::-1]
    lo_tile = (63-indices.max(0))*128
    size = (64-indices.min(0))*128 - lo_tile
    origin_xy = (lo_tile-4096)*UNIT
    chunk_zmax = np.full((64 * 16, 64 * 16), np.inf, np.float32)
    placements = []
    # Single pass over tiles so CASC ADTs are never evicted and re-read.
    for tx, ty in sorted(tiles):
        t = tile(map_id, tx, ty)
        if (tx, ty) in wanted:
            ground[tx, ty] = t.quads
            inner, there = t.quads[1], t.quads[2]
            cz = np.where(there, inner, -np.inf).reshape(16, 8, 16, 8).max((1, 3))
            ci, cj = (63 - ty) * 16, (63 - tx) * 16
            chunk_zmax[ci:ci + 16, cj:cj + 16] = np.where(np.isfinite(cz), cz, np.inf)
        for key, pl in t.placements.items():
            if key not in seen:
                seen.add(key)
                placements.append((key, pl))
    cover = np.zeros(size+1, np.int32)
    large_wmos = []  # (xy_lo, xy_hi, world_walkable_wmo_tris)
    cos_slope = math.cos(math.radians(SLOPE))
    for key, (name, pos, rot, scale, doodads) in placements:
        model = (key[0], name, doodads)
        if model not in bounds:
            if key[0] == "m2":
                tris = models.m2(name)
                wtris = None
            else:
                wtris = models.wmo(name, doodads)
                tris = np.concatenate((wtris, models.liquid(name)[0]))
            if not len(tris):
                bounds[model] = None
            else:
                lo, hi = tris.min((0, 1)), tris.max((0, 1))
                bounds[model] = ((lo.astype(float)+hi)/2, (hi.astype(float)-lo)/2, tris, wtris)
        if bounds[model] is None:
            continue
        center, extent, tris, wtris = bounds[model]
        mat, origin = geometry.placement(pos, rot, scale)
        xy = mat[:2] @ center + origin[:2]
        radius = np.abs(mat[:2]) @ extent + RADIUS
        if np.any(xy+radius < origin_xy) or np.any(xy-radius >= origin_xy+size*UNIT):
            continue
        mat32 = mat.astype(np.float32)
        org32 = origin.astype(np.float32)
        world_xy = tris @ mat32[:2].T + org32[:2]
        is_city_wmo = wtris is not None and len(wtris) >= 50000
        if is_city_wmo:
            # Major city WMOs (e.g. Orgrimmar over dummy ADT ground) always mask underlying terrain.
            wxy = world_xy
        else:
            # Exclude overhead canopies (> 30 yd above local terrain max, e.g. trees and Nordrassil) so bare ground stays valid.
            world_z = tris @ mat32[2].T + org32[2]
            tri_zmin = world_z.min(1)
            mid_xy = world_xy.mean(1)
            ci = np.clip(np.floor(mid_xy[:, 0] / (UNIT * 8)).astype(np.int32) + 512, 0, 1023)
            cj = np.clip(np.floor(mid_xy[:, 1] / (UNIT * 8)).astype(np.int32) + 512, 0, 1023)
            wxy = world_xy[tri_zmin <= chunk_zmax[ci, cj] + 30.0]
        if len(wxy):
            i, j = np.clip(np.floor((wxy.min(1)-RADIUS)/UNIT).astype(int)+4096-lo_tile, 0, size).T
            u, v = np.clip(np.floor((wxy.max(1)+RADIUS)/UNIT).astype(int)+4097-lo_tile, 0, size).T
            np.add.at(cover, (i, j), 1)
            np.add.at(cover, (i, v), -1)
            np.add.at(cover, (u, j), -1)
            np.add.at(cover, (u, v), 1)
        # Pre-transform walkable triangles ONCE per major outdoor city WMO (>= 50k tris)
        if is_city_wmo:
            wt = wtris @ mat32.T + org32
            n = np.cross(wt[:, 1] - wt[:, 0], wt[:, 2] - wt[:, 0])
            L = np.linalg.norm(n, axis=1)
            ok = (L > 0) & (n[:, 2] >= cos_slope * L)
            if ok.any():
                wt_ok = wt[ok]
                large_wmos.append((xy - radius, xy + radius, wt_ok, wt_ok[:, :, 0].min(1), wt_ok[:, :, 0].max(1), wt_ok[:, :, 1].min(1), wt_ok[:, :, 1].max(1)))
    cover.cumsum(0, out=cover)
    cover.cumsum(1, out=cover)
    for (tx, ty), (outer, inner, there, wet) in ground.items():
        i, j = (63-ty)*128-lo_tile[0], (63-tx)*128-lo_tile[1]
        valid = there & (cover[i:i+128, j:j+128] == 0)
        if len(wet):
            valid[wet[:, 0].astype(int), wet[:, 1].astype(int)] = False
        # Supplement covered non-wet quads of major city WMOs without altering any existing bare-terrain corner
        if large_wmos:
            cx, cy = geometry.corner(tx, ty)
            x0, y0 = cx - geometry.TILE, cy - geometry.TILE
            tlo, thi = np.array([x0, y0]), np.array([cx, cy])
            parts = []
            for wlo, whi, wt_ok, xmn, xmx, ymn, ymx in large_wmos:
                if np.all(whi >= tlo) and np.all(wlo <= thi):
                    m = (xmx >= x0) & (xmn <= cx) & (ymx >= y0) & (ymn <= cy)
                    if m.any():
                        parts.append(wt_ok[m])
            if parts:
                wouter, winner, wvalid = _wmo_surface_quads(np.concatenate(parts), x0, y0)
                if wvalid is not None and wvalid.any():
                    if len(wet):
                        wi, wj, wz = wet[:, 0].astype(int), wet[:, 1].astype(int), wet[:, 2]
                        # Only mask WMO quads actually submerged by liquid (not dummy ADT water far underneath a city WMO)
                        sub = wz > np.where(np.isfinite(winner[wi, wj]), winner[wi, wj], -1e9) - SWIM
                        if sub.any():
                            wvalid[wi[sub], wj[sub]] = False
                    bare_c = np.zeros((129, 129), bool)
                    bare_c[:-1, :-1] |= valid
                    bare_c[1:, :-1] |= valid
                    bare_c[:-1, 1:] |= valid
                    bare_c[1:, 1:] |= valid
                    safe_q = (~valid) & wvalid & (~bare_c[:-1, :-1]) & (~bare_c[1:, :-1]) & (~bare_c[:-1, 1:]) & (~bare_c[1:, 1:])
                    if safe_q.any():
                        outer = outer.copy()
                        inner = inner.copy()
                        fill_c = np.zeros((129, 129), bool)
                        fill_c[:-1, :-1] |= safe_q
                        fill_c[1:, :-1] |= safe_q
                        fill_c[:-1, 1:] |= safe_q
                        fill_c[1:, 1:] |= safe_q
                        outer = np.where(fill_c, wouter, outer)
                        inner = np.where(safe_q, winner, inner)
                        valid = valid | safe_q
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


def pack_in(tris, area, liq, kind, floor, x0, y0):
    """Exact binary input buffer read by rcbake (bake params + triangles + liquids)."""
    t = rc(tris).astype(np.float32)
    lq = rc(liq).astype(np.float32)
    return b"".join((
        b"RCB2",
        # Recast's X is world y, Z world x: the ADT's least corner there
        struct.pack("<12f", CS, CH, HEIGHT, STEP, RADIUS, MAX_ERR, MAX_EDGE, SWIM, DROP, SLOPE, y0, x0),
        struct.pack("<6i", TILE_CELLS, BORDER, NVP, MERGE, 1, round(SPACING / CS)),
        struct.pack("<i", len(t)), t.tobytes(), area.astype(np.uint8).tobytes(),
        struct.pack("<i", len(lq)), lq.tobytes(), kind.astype(np.uint8).tobytes(), floor.astype(np.float32).tobytes(),
    ))


def write_in(path, tris, area, liq, kind, floor, x0, y0):
    with open(path, "wb") as f:
        f.write(pack_in(tris, area, liq, kind, floor, x0, y0))


LINK = ("poly", "edge", "slot", "slots", "take", "lx", "lz", "ly")


def read_out_bytes(b):
    """rcbake's answer from raw bytes: per Recast tile {ix, iz, bmin, verts (n,3 u16), polys (m, 2 nvp u16), areas, links (k,8 i32: LINK)}."""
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


def read_out(path):
    with open(path, "rb") as fh:
        return read_out_bytes(fh.read())


def _exec_rcbake(payload, x0, y0, tag):
    exe = compiler()
    tmp = os.path.join(TARGET, "tmp")
    os.makedirs(tmp, exist_ok=True)
    stem = os.path.join(tmp, "%d_%s" % (os.getpid(), tag))
    fin, fout = stem + ".in", stem + ".out"
    with open(fin, "wb") as f:
        f.write(payload)
    try:
        # Recast's own notes (a triangulation it skipped, regions it merged) are left out; ours are kept
        done = subprocess.run([exe, fin, fout], stderr=subprocess.PIPE, text=True)
        ours = [line for line in done.stderr.splitlines() if line.startswith("rcbake:")]
        if done.returncode or ours:
            sys.stderr.write("".join("%s (ADT at %.0f, %.0f)\n" % (line, x0, y0) for line in ours))
        if done.returncode:
            raise RuntimeError("rcbake failed (%d) on the ADT at %.0f, %.0f" % (done.returncode, x0, y0))
        with open(fout, "rb") as fh:
            return fh.read()
    finally:
        for f in (fin, fout):
            if os.path.exists(f):
                os.remove(f)


def run(tris, area, liq, kind, floor, x0, y0, cache_dir=None):
    """Bake one complete ADT, merging its height bands. When cache_dir is given, cache raw rcbake output by content hash."""
    payload = pack_in(tris, area, liq, kind, floor, x0, y0)
    if cache_dir:
        key = hashlib.sha256(compiler_digest() + payload).hexdigest()
        cached = os.path.join(cache_dir, key + ".rcb")
        if os.path.exists(cached):
            with open(cached, "rb") as fh:
                raw = fh.read()
        else:
            with guard.produce(cached) as stage:
                if stage is not None:
                    raw = _exec_rcbake(payload, x0, y0, key[:16])
                    bands = read_out_bytes(raw)
                    if not bands or any(b["ix"] or b["iz"] for b in bands):
                        raise ValueError("expected one complete ADT at (0, 0)")
                    stage.write(raw)
                    return merged(bands)
            with open(cached, "rb") as fh:
                raw = fh.read()
    else:
        raw = _exec_rcbake(payload, x0, y0, "%x" % abs(hash((x0, y0, len(tris)))))
    bands = read_out_bytes(raw)
    if not bands or any(b["ix"] or b["iz"] for b in bands):
        raise ValueError("expected one complete ADT at (0, 0)")
    return merged(bands)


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
    """The ADT's mesh (read_out's), baked or from the cache; None where the map has no such ADT."""
    out = path(map_id, tx, ty)
    if os.path.exists(out) and not force:
        return load(out)
    _, tiles = setup(map_id)
    if (tx, ty) not in tiles:
        return None
    adt = run(*inputs(map_id, tx, ty))
    os.makedirs(os.path.dirname(out), exist_ok=True)
    np.savez(out + ".part.npz", **adt)
    os.replace(out + ".part.npz", out)
    return adt


def load(p):
    with np.load(p) as z:
        if set(z.files) != {"ix", "iz", "bmin", "verts", "polys", "areas", "links"} or z["ix"] or z["iz"]:
            raise ValueError(f"{p}: expected one complete ADT at (0, 0)")
        return dict(z)


def _one(job):
    """A worker's ADT: (tx, ty, seconds, polygons, links)."""
    import time
    map_id, tx, ty, force = job
    t0 = time.time()
    adt = bake(map_id, tx, ty, force)
    if adt is None:
        return tx, ty, time.time() - t0, 0, 0
    return tx, ty, time.time() - t0, len(adt["polys"]), len(adt["links"])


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
