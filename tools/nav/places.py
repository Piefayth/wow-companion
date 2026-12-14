"""TaxiNodes seed directed reach. Fixed service contacts come from the shipped Lua walker."""
from pathlib import Path
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
TOOLS = os.path.dirname(HERE)
ROOT = os.path.dirname(TOOLS)
sys.path.insert(0, TOOLS)
import gamedata  # noqa: E402
import luagame  # noqa: E402


def seeds(map_id):
    out = []
    for r in gamedata.table("TaxiNodes"):
        if int(r["ContinentID"]) == map_id:
            out.append((float(r["Pos_0"]), float(r["Pos_1"]), float(r["Pos_2"])))
    # Also seed from wired docks and lift stops on this map (essential for continents
    # like Zephras Isle 2991 reached via airship docks with no player flight master).
    lua = walker()
    D = lua.globals().WC.Travel.Data
    for _, x, y, z in travel(D, map_id):
        if z is not None:
            out.append((x, y, z))
    return out


def walker(root=None):
    """Load service controls before Walk builds its survey index."""
    lua = luagame.runtime()
    lua.execute("WC = {}")
    tdir = Path(ROOT, "addon", "WowCompanion_Travel")
    for name in ("TravelData", "Travel", "Walk"):
        lua.execute((tdir / (name + ".lua")).read_bytes())
    game = lua.globals().WC.Travel.Game
    lua.execute("WC.Travel.Game.Inflate = function(s) return PY_DECOMPRESS(PY_B64DEC(s), 1) end")
    if root is not None:
        def load(name):
            lua.execute(Path(root, name, "Tiles.lua").read_bytes())
            return True
        game.AddOnExists = lambda name: Path(root, name, "Tiles.lua").is_file()
        game.LoadAddOn = load
    return lua


def travel(D, map_id):
    out = []
    if D.nodes:
        for n, e in sorted(D.nodes.items()):
            if int(e.c) == map_id:
                out.append(("n%d" % int(n), float(e.x), float(e.y), float(e.z) if e.z is not None else None))
    if D.transports:
        for tid, tr in sorted(D.transports.items()):
            if tr.docks:
                for k in range(1, len(tr.docks) + 1):
                    s = tr.docks[k]
                    if int(s.c) == map_id:
                        out.append(("t%d.%d" % (int(tid), k), float(s.x), float(s.y), float(s.z) if s.z is not None else None))
    if D.liftLinks:
        for lid, lf in sorted(D.liftLinks.items()):
            if lf.stops:
                for k in range(1, len(lf.stops) + 1):
                    s = lf.stops[k]
                    if int(s.c) == map_id:
                        out.append(("l%d.%d" % (int(lid), k), float(s.x), float(s.y), float(s.z) if s.z is not None else None))
    return out


def contacts(lua, map_id):
    """Resolve unindexed final tile bytes. All polygons at a valid contact share a component."""
    T = lua.globals().WC.Travel
    assert T.Maps[map_id].places is None
    locate = lua.eval("""function(c,x,y,z)
        local T, hold = WC.Travel, {}
        while not T.Load(c,x,y,hold) do end
        local at, why = T.Locate(c,x,y,z)
        if at then return hold[c*4096 + at.a].pc[at.p] end
        assert(why == "nowhere" or why == "floors", why)
        return nil
    end""")
    result = {}
    for pid, x, y, z in travel(T.Data, map_id):
        component = locate(map_id, x, y, z)
        result[pid] = (x, y, z, [] if component is None else [component])
    return result
