"""The arrow's plans replayed offline: the real Arrow.lua, Background.lua, Travel.lua, Walk.lua and Plan.lua under Lua
5.1 (luagame) on shipped walking maps, with the player stationary and the real shared frame deadline.

    python tools/guard.py tools/plan_replay.py [trip ...]        the trips below (all without a name)
    python tools/guard.py tools/plan_replay.py --saved [n]       the newest n plans the game kept (WowCompanionDB's
                                                                 perf.traces.plan: WC.Perf.Trace, Arrow.lua), each
                                                                 request replayed: start, aim, masters known,
                                                                 speeds, side, jumps
    --busy    a job of the Compendium's kind beside it, wanting every frame's slice (WC.Background's queue)
    --list    the trips
    --fps     the game's frames a second (60)

Each plan is replayed from cold, as the first after a login: no map read yet.

Each plan says what the game's trace says (Arrow.lua's WC.Perf.Describe("plan")): frames and seconds (60 frames a
second unless --fps) to the first direction, the plan's CPU and its worst frame, its stages (bound, approach, walks, settle),
the maps' reads (loads, inflates, decoding) and every walk searched (endpoints, yards, CPU, slices, expanded).
"""
import argparse
import os
import sys
from pathlib import Path

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import luagame  # noqa: E402  (contained)
import game  # noqa: E402

ADDON = os.path.join(os.path.dirname(HERE), "addon")
FIXTURES = Path(ADDON).parent / "crates/wowsim-core/tests/addons/arrow"
STAND_IN = (FIXTURES / "stand_in.lua").read_text(encoding="utf8")
# Masters a level 40 Horde character of the player's knows (their WowCompanionNavKnown, 2026-12-10)
KNOWN = [10, 11, 13, 17, 18, 20, 21, 22, 23, 25, 29, 30, 38, 40, 42, 44, 48, 53, 55, 56, 58, 61, 69, 70, 72, 75, 76, 77,
         79, 80, 559, 3203, 3242]
RUN, SWIM = 7.0, 4.72
# name: (start c, x, y, z or None, aim c, x, y): the player's kinds of trip that plan slowly. Orgrimmar's start is by
# its flight master on a Harvest breadcrumb's height (30.9: floors lie over each other there); an aim in
# an instance (its map: 43 the Wailing Caverns, 389 Ragefire Chasm) is planned to its entrance
ORGRIMMAR = (1, 1707.59, -4295.71, 30.9)
TRIPS = {
    "orgrimmar-thunderbluff": ORGRIMMAR + (1, -1250.0, 60.0),
    "orgrimmar-undercity": ORGRIMMAR + (0, 1700.0, 250.0),
    "durotar-feralas": (1, 300.0, -4700.0, None, 1, -4400.0, 220.0),
    "barrens-stranglethorn": (1, -440.0, -2650.0, None, 0, -12400.0, 160.0),
    "orgrimmar-wailingcaverns": ORGRIMMAR + (43, 0.0, 0.0),
    "orgrimmar-ragefire": ORGRIMMAR + (389, 0.0, 0.0),
    # on the floor of Orgrimmar's auction house (18.5: its floor 1891), to errand 989 on Durotar's mountain ring (the arrow sat on
    # "Finding direction..." there, 2026-12-10)
    "auctionhouse-mountainring": (1, 1670.70, -4436.90, 18.5, 1, -415.94, -4928.79),
}
FRAMES = 60 * 120  # frames a plan may take before the replay calls it lost (two minutes at 60 a second)
# --fps: the game's frames a second (the scheduler's slice shrinks as frames grow longer than 60 a second's: Background's
# headroom); the player's plan of 2026-12-10 ran at 43


def native(**extra):
    """The same stand-in game for the native simulator's examples (nav_experience): its harness, globals and masters"""
    return dict(harness="function debugstack() return 'nav' end\n" + luagame.KEPT + STAND_IN, strict=luagame.STRICT,
                widget=dict.fromkeys(luagame.widget(), True), masters=KNOWN, **extra)


def runtime(fps, walk=None):
    """The runtime, the plan replayed in it; walk: a Walk.lua of another version's in place of the checkout's"""
    lua = luagame.runtime()
    luagame.strict(lua)
    lua.execute(STAND_IN)
    lua.execute(luagame.SAVED)
    lua.execute(luagame.ENCODING)
    lua.globals().FPS = fps
    travel = os.path.join(ADDON, "WowCompanion_Travel")
    for name in ("TravelData.lua", "Travel.lua", "Plan.lua", "Walk.lua"):
        path = Path(walk if walk and name == "Walk.lua" else os.path.join(travel, name))
        luagame.execute_file(lua, path, path.name)
    luagame.execute_file(lua, Path(ADDON, "WowCompanion_Nav", "Arrow.lua"), "Arrow.lua")
    lua.execute("date = os.date; WC.Kept = function() return {} end")
    luagame.execute_file(lua, Path(ADDON, "WowCompanion", "Background.lua"), "Background.lua")
    g = lua.globals()

    def load(name):
        name = luagame._raw(name).decode()
        folder = Path(ADDON, name)
        for f in sorted(os.listdir(folder)):
            if f.endswith(".lua"):
                luagame.execute_file(lua, folder / f, f"{name}/{f}")
        return True

    lua.execute((FIXTURES / "plan_replay.lua").read_text(encoding="utf8"), load,
                lambda name: os.path.isdir(os.path.join(ADDON, luagame._raw(name).decode())))
    g.FRAMES = FRAMES
    return lua


def request(trip):
    c, x, y, z, tc, tx, ty = trip
    return {"c": c, "x": x, "y": y, "z": z, "to": {"c": tc, "x": tx, "y": ty}, "known": KNOWN, "run": RUN, "swim": SWIM,
            "side": "Horde", "now": 1796500000, "jumps": []}


def _copy(value):
    if hasattr(value, "items"):
        return {k: _copy(v) for k, v in value.items()}
    return value


def saved(n):
    """The newest n plan requests the game kept, newest first: (label, request)."""
    out = []
    root = os.path.join(game.client(), "WTF", "Account")
    lua = luagame.runtime()
    for dirpath, _, files in os.walk(root):
        if "WowCompanion.lua" in files and os.path.basename(dirpath) == "SavedVariables" and \
                os.path.basename(os.path.dirname(dirpath)) != "SavedVariables":
            path = os.path.join(dirpath, "WowCompanion.lua")
            lua.execute("WowCompanionDB = nil")
            lua.execute(open(path, "rb").read())
            db = lua.globals().WowCompanionDB
            traces = db and db.perf and db.perf.traces and db.perf.traces.plan
            for t in (traces.values() if traces else []):
                for e in (t.starts.values() if t.starts else []):
                    if e.known and e.to:
                        out.append((t.when or 0, "%s (%s)" % (t.destination, e.reason or "first"), {
                            "c": e.c, "x": e.x, "y": e.y, "z": e.z, "ze": e.ze, "to": _copy(e.to),
                            "known": list(e.known.values()), "run": e.run, "swim": e.swim, "side": e.side, "now": e.now,
                            "jumps": _copy(e.jumps) or []}))
    out.sort(key=lambda o: -o[0])
    return [(label, r) for _, label, r in out[:n]]


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("trips", nargs="*")
    ap.add_argument("--saved", type=int, nargs="?", const=5)
    ap.add_argument("--busy", action="store_true")
    ap.add_argument("--list", action="store_true")
    ap.add_argument("--fps", type=float, default=60.0)
    a = ap.parse_args()
    if a.list:
        for k, v in TRIPS.items():
            print(k, v)
        return 0
    if a.saved:
        runs = saved(a.saved)
        if not runs:
            print("no plan traces in the saved WowCompanionDB (a reload writes them)")
    else:
        names = a.trips or list(TRIPS)
        runs = [(k, request(TRIPS[k])) for k in names]
    for label, r in runs:
        # each from cold, as the first plan after a login: nothing read yet (a later plan finds what the earlier read)
        lua = runtime(a.fps)
        g = lua.globals()
        g.busy(a.busy)
        req = lua.table_from(r, recursive=True)
        before = luagame.cpu_ms()
        text, frames, cpu, worst = g.replay(req, label)
        print(text)
        print("  replay: %d frames (%.1f s at %g a second), %.0f ms CPU in them, worst frame %.1f ms; %.1f s here" % (
            frames, frames / a.fps, a.fps, cpu, worst, (luagame.cpu_ms() - before) / 1000), flush=True)
    return 0


# Client C_Map map origin, size and art, build 71346. The journal uses thousandths.
READER = """
local P = HarvestChecklist.Places
maps={
 [1454]={1,2176,2273.8771972656,-3680.6010742188,1402.6044921875,935.41662597656},
 [1458]={0,2163,1877.9453125,873.19262695312,959.375,640.10412597656},
 [1449]={1,2184,-5966.6665039062,533.33331298828,3699.9997558594,2466.6665039062},
 [1416]={0,2133,1500,783.33331298828,2800,1866.6666259766},
 [1451]={1,2177,-5958.333984375,2537.5,3483.333984375,2322.916015625}}
function surfaces(f,id,map,service,art,confirmed)
    local c,a,x,y,w,h=unpack(maps[map])
    return P.Surfaces(f,id,map,c,art or a,service,x,y,{w=w,h=h},nil,nil,confirmed)
end
function reader()
    local f, scope, inside = P.Facts()
    local kinds={instance=true}
    for _,k in ipairs(P.KINDS) do kinds[k]=true end
    local function take(r,t)
        if r.kind=="session" then
            if r.start=="login" or r.start=="reload" or not scope then scope=r.time end
            inside=r.instance and r.instance~="none"
        elseif r.kind=="instance" then inside=r.type and r.type~="none" end
        if inside then r.map=nil end
        P.Add(f,r,t,scope,45)
    end
    return f,function(ch) HarvestChecklist.Records.Reader(ch,kinds)(take) end
end
"""


if __name__ == "__main__":
    sys.exit(main())
