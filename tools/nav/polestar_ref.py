"""Polestar's walking maps, asked the way the game asks them: only to measure ours against.

Runs the installed Polestar_Nav's own engine (its Lua, under Lua 5.1) and asks its
Polestar_NavEngine.Ground for a tile: nothing of its maps is copied into ours, and nothing
here is a build input (compare.py is this file's only reader).

    ground(map id, tx, ty) -> None, or (kind (128,128) uint8: 0 none, 1 ground, 2 water;
                              floors: {cell: [z...]} for cells of more than one surface;
                              spread (128,128))   cell = I * 128 + J as ours
"""
import base64
import os
import re
import sys
import zlib

import numpy as np

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
import game  # noqa: E402
from lupa import lua51  # noqa: E402

from geometry import TILE, corner  # noqa: E402

PARTS = {0: "Polestar_Nav_EK", 1: "Polestar_Nav_Kalimdor"}
_engine = None


def _files(folder):
    """An addon's Lua files in its .toc's order (a Nav.xml's scripts in theirs)."""
    out = []
    toc = next(n for n in os.listdir(folder) if n.endswith(".toc"))
    for line in open(os.path.join(folder, toc), encoding="utf-8"):
        line = line.strip()
        if line.endswith(".lua"):
            out.append(os.path.join(folder, line))
        elif line.endswith(".xml"):
            xml = os.path.join(folder, line)
            for name in re.findall(r'<Script file="([^"]+)"', open(xml, encoding="utf-8").read()):
                out.append(os.path.join(os.path.dirname(xml), name))
    return out


def engine():
    global _engine
    if _engine:
        return _engine
    addons = game.addons()
    lua = lua51.LuaRuntime(encoding="latin-1", unpack_returned_tuples=True)
    run = lua.eval("function(src, name, addon, ns) local f = assert(loadstring(src, name)) return f(addon, ns) end")
    ns = lua.table()

    def load(folder):
        for path in _files(os.path.join(addons, folder)):
            run(open(path, "rb").read().decode("latin-1"), "@" + os.path.basename(path), folder, ns)

    g = lua.globals()
    wrap = lua.eval("function(f) return function(...) return f(...) end end")  # the engine asks type() == "function"
    g.C_EncodingUtil = lua.table(
        DecodeBase64=wrap(lambda s: base64.b64decode(s).decode("latin-1")),
        DecompressString=wrap(lambda s, _=None: zlib.decompress(s.encode("latin-1")).decode("latin-1")))
    lua.execute("Enum = { CompressionMethod = { Zlib = 1 } }")
    g.C_AddOns = lua.table(LoadAddOn=wrap(load))
    load("Polestar_Nav")
    # every surface of a tile with its height, read as the engine's own Ground reads them (Routing/Ground.lua's
    # read: the base surface of each cell, then the floors), single surfaces' heights too
    surfaces = lua.eval("""function(ns, map, x, y)
        local Grid = ns.PathGrid
        local st = Grid.State(map)
        if not st then return nil end
        local k = Grid.locate(st, x, y)
        local c = k and Grid.grid(st, k)
        if not c then return nil end
        local N, out, n = st.C * st.C, {}, 0
        local function count(node, cell)
            local v = Grid.VAL[string.byte(c.kind, node + 1)]
            if v ~= 0 then
                out[n + 1], out[n + 2], out[n + 3] = cell, Grid.zOf(c, node), v
                n = n + 3
            end
        end
        for lc = 1, N do
            if string.byte(c.kind, lc) >= Grid.KINDS then count(lc - 1, lc - 1) end
        end
        for f = N, c.T - 1 do count(f, Grid.floorCell(c, f)) end
        return out
    end""")
    _engine = (lua, g.Polestar_NavEngine, lambda *a: surfaces(ns, *a))
    return _engine


def surfaces_of(map_id, tx, ty):
    """None, or (kind (128,128), count (128,128), cell (n), z (n)): every surface of the tile."""
    if ground(map_id, tx, ty) is None:
        return None
    cx, cy = corner(tx, ty)
    out = engine()[2](map_id, cx - TILE / 2, cy - TILE / 2)
    if out is None:
        return None
    flat = np.array(list(out.values()), np.float64).reshape(-1, 3)
    cell, z, v = flat[:, 0].astype(np.int64), flat[:, 1], flat[:, 2].astype(np.int64)
    kind = np.zeros(128 * 128, np.uint8)
    kind[cell[v == 2]] = 2
    kind[cell[v != 2]] = 1
    count = np.zeros(128 * 128, np.int32)
    np.add.at(count, cell, 1)
    return kind.reshape(128, 128), count.reshape(128, 128), cell, z


def ground(map_id, tx, ty):
    lua, E = engine()[:2]
    cx, cy = corner(tx, ty)
    if not E.Resident(map_id):
        lua.execute("C_AddOns.LoadAddOn(%r)" % PARTS[map_id])
    r = E.Ground(map_id, cx - TILE / 2, cy - TILE / 2)
    if not isinstance(r, tuple) or not r[0]:
        return None
    s, x0, y0, cs, C, spread, floors = r
    if C != 128 or abs(x0 - (cx - TILE)) > 0.01 or abs(y0 - (cy - TILE)) > 0.01:
        raise ValueError("Polestar's tile is not ours: %r" % ((x0, y0, cs, C),))
    kind = np.frombuffer(s.encode("latin-1"), dtype=np.uint8).reshape(128, 128)
    sp = np.frombuffer(spread.encode("latin-1"), dtype=np.uint8).reshape(128, 128)
    fl = {int(k) - 1: [float(v) for v in t.values()] for k, t in floors.items()} if floors else {}
    return kind, fl, sp
