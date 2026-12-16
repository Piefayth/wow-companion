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

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import luagame  # noqa: E402  (contained)
import game  # noqa: E402
from pathlib import Path  # noqa: E402
from harness_arrow import ARROW, STAND_IN, game as stand_in  # noqa: E402
from wowsim.client import _compile_cached  # noqa: E402

ADDON = os.path.join(os.path.dirname(HERE), "addon")
# Masters a level 40 Horde character of the player's knows (their WowCompanionNavKnown, 2026-12-10)
KNOWN = [10, 11, 13, 17, 18, 20, 21, 22, 23, 25, 29, 30, 38, 40, 42, 44, 48, 53, 55, 56, 58, 61, 69, 70, 72, 75, 76, 77,
         79, 80, 559, 3203, 3242]
RUN, SWIM = 7.0, 4.72
# name: (start c, x, y, z or None, aim c, x, y): the player's kinds of trip that plan slowly. Orgrimmar's start is by
# its flight master on a Harvest breadcrumb's height (30.9: floors lie over each other there; test_arrow's); an aim in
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
    lua.execute("function _SIM_COMPILE(src, name) local fn, err = loadstring(src, name) return fn, err or '' end")
    stand_in(lua)
    lua.execute(luagame.ENCODING)
    lua.globals().FPS = fps
    travel = os.path.join(ADDON, "WowCompanion_Travel")
    for name in ("TravelData.lua", "Travel.lua", "Plan.lua", "Walk.lua"):
        path = Path(walk if walk and name == "Walk.lua" else os.path.join(travel, name))
        _compile_cached(lua, path, path.name)()
    _compile_cached(lua, Path(ARROW), "Arrow.lua")()
    lua.execute("WC.Kept = function() return {} end")
    _compile_cached(lua, Path(ADDON, "WowCompanion", "Background.lua"), "Background.lua")()
    g = lua.globals()

    def load(name):
        name = luagame._raw(name).decode()
        folder = Path(ADDON, name)
        for f in sorted(os.listdir(folder)):
            if f.endswith(".lua"):
                _compile_cached(lua, folder / f, f"{name}/{f}")()
        return True

    g.PY_LOAD = load
    g.PY_HAS = lambda name: os.path.isdir(os.path.join(ADDON, luagame._raw(name).decode()))
    lua.execute(r"""
local T = WC.Travel
function UnitGUID(unit) assert(unit == "player") return "Player-1-00000001" end
function C_AddOns.IsAddOnLoadable(n, character, demandLoaded)
    assert(character == UnitGUID("player") and demandLoaded)
    return PY_HAS(n)
end
T.Game.LoadAddOn = function(n) return PY_LOAD(n) end
T.Game.Inflate = function(s) return C_EncodingUtil.DecompressString(C_EncodingUtil.DecodeBase64(s), 1) end
date = os.date
WC.Problem = error
-- the game's clock: FPS frames a second, each frame's own work its CPU (a frame that works past its period
-- puts the next one back)
local wall, frameCpu = 0, 0
function debugprofilestop() return wall + CPU_MS() - frameCpu end
function GetTimePreciseSec() return debugprofilestop() / 1000 end
function NEXT_FRAME()
	wall = math.max(wall + 1000 / FPS, debugprofilestop())
	frameCpu = CPU_MS()
end
Harvest = { Height = function(done)
	if Player.busy and Player.busy > 0 then Player.busy=Player.busy-1 return false,"busy" end
	done(Player.z,Player.ze)
	return true
end }
function WC.Arrow.Jumps() return JUMPS and #JUMPS>0 and JUMPS or nil end
function UnitFactionGroup() return Player.side end
ARROW_FRAME.IsVisible = ARROW_FRAME.IsShown
ARROW_FRAME.GetEffectiveAlpha = function(self) return self.alpha end
BUSY = 0
function compete(tier)
	WC.Schedule({key="contender",step=function(stop)
		while debugprofilestop()<stop do BUSY=BUSY+1 end
		return false
	end},tier)
end
function busy(on)
	if not on then return end
	-- the Compendium's kind of job: wants its whole slice every frame, never done
	WC.Background(function(stop) while debugprofilestop() < stop do BUSY = BUSY + 1 end return false end)
end
function replay(r, label)
	WowCompanionNavKnown = {}
	for _, n in ipairs(r.known) do WowCompanionNavKnown[n] = true end
	JUMPS = r.jumps
	Maps[3000] = { cont = r.to.c, north0 = r.to.x, west0 = r.to.y, name = label }
	local p = Player
	p.ze,p.swim,p.busy,p.side=r.ze,r.swim,r.busy or 0,r.side
	p.cont, p.north, p.west, p.z, p.speed, p.run, p.facing, p.taxi, p.time = r.c, r.x, r.y, r.z, 0, r.run, 0, false, r.now
	local runner = Made[#Made]
	local traced = #TRACES
	PROVIDED.aim(3000, 0, 0, label, r.to)
	local worst, total = 0, 0
	for i = 1, FRAMES do
		NEXT_FRAME()
		local t = CPU_MS()
		ARROW_FRAME:OnUpdate(1 / FPS)
		if runner:IsShown() then runner:OnUpdate(1 / FPS) end
		local dt = CPU_MS() - t
		total = total + dt
		if dt > worst then worst = dt end
		if #TRACES > traced then
			local tr = TRACES[#TRACES]
		LAST = WC.Arrow.Display()
			PROVIDED.release()
			return DESCRIBE.plan(tr), i, total, worst
		end
	end
	PROVIDED.release()
	local words
	for _, m in pairs(Made) do if m.kind == "FontString" then words = words or m:GetText() end end
	return "no first direction in " .. FRAMES .. " frames: " .. tostring(words), FRAMES, total, worst
end
""")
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
