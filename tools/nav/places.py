"""Shipped travel stops and their contacts on the final walk tiles."""
from pathlib import Path
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
TOOLS = os.path.dirname(HERE)
ROOT = os.path.dirname(TOOLS)
sys.path.insert(0, TOOLS)
import luagame  # noqa: E402


def seeds(map_id):
    return [(x, y, z) for _, x, y, z in travel(walker().globals().WC.Travel.Data, map_id)]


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
    for n, node in sorted(D.nodes.items()):
        if node.c == map_id:
            yield f"n{n}", node.x, node.y, node.z
    for prefix, links, field in (("t", D.transports, "docks"), ("l", D.liftLinks, "stops"), ("p", D.passages, "stops")):
        for ident, link in sorted(links.items()):
            for i, stop in sorted((link[field] or {}).items()):
                if stop.c == map_id:
                    yield f"{prefix}{ident}.{i}", stop.x, stop.y, stop.z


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
