"""The Bear set plan of 2026-11-29, made into errands by tools/plan.py and ordered by the
game's own route code (addon/WowCompanion_Errands/Route.lua), run under LuaJIT.

    python -I player/tools/test_plan_route.py        (needs lupa: tools/requirements.txt)

Its steps are the plan exactly as plan.py made it that day. What must hold:
  1. each step waits on what it truly needs and nothing else: filling the crates on the crates
     and the struts, the hand-in on the filling, each pattern bought with Favor on the hand-in,
     a learn on its pattern, a craft on its learn and its materials; every other buy, take and
     mail on nothing
  2. the order walked keeps every step after what it needs
  3. no place is visited twice: every step at one place (the auction house, the bank, the
     mailbox, a vendor) is done in one visit
  4. no place is visited only for steps another place on the walk does too: an item many
     vendors sell is bought at one already on the way
The plan that sent the player to Pawani before the buying was done and back to the auction
house failed 1 and 3; the one that sent them to Thunder Bluff for Heavy Silken Thread, which
the basket beside Pawani and Orgrimmar's vendors sell, failed 4.
"""
import os
import sys
import tempfile

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..")
sys.path.insert(0, os.path.join(ROOT, "tools"))
import plan  # noqa: E402  (first: through game, it puts the tools' packages in reach)
from lupa import luajit21  # noqa: E402

CRATE, STRUT, SEALED = "248710", "4387", "248772"
FAVOR_PATS = ["252850", "252855", "252862", "252874"]
GAUNT_PAT = "252869"
THICK, CHEAVY, PHIDE, SILK, EARTH, PLEATH, HSILK, CTHICK, RUGGED = (
    "4304", "4236", "249428", "4291", "7067", "249427", "8343", "8172", "8170")
# spell: (pattern, product, reagents), in learn order
CRAFTS = [
    ("1255057", "252850", "252536", {THICK: 10, CHEAVY: 3, PHIDE: 4, SILK: 2, EARTH: 3, PLEATH: 2}),
    ("1255052", "252855", "252541", {THICK: 12, CHEAVY: 4, PHIDE: 6, HSILK: 2, EARTH: 4, PLEATH: 3}),
    ("1255045", "252862", "252470", {THICK: 16, CTHICK: 2, PHIDE: 8, HSILK: 2, EARTH: 6, PLEATH: 4}),
    ("1255038", GAUNT_PAT, "252549", {THICK: 16, CTHICK: 2, EARTH: 4}),
    ("1255033", "252874", "252475", {RUGGED: 12, CTHICK: 4, PHIDE: 10, HSILK: 2, EARTH: 8, PLEATH: 5}),
]


class Data:
    recipes = {sp: {"name": "craft " + sp, "reagents": r, "makes": made} for sp, _, made, r in CRAFTS}

    @staticmethod
    def name(i):
        return "item " + i


def bear_steps():
    crates = {"crate": CRATE, "bundle": STRUT, "per": 8, "count": 10, "sealed": SEALED, "need": 400}
    s = [
        {"kind": "ah", "item": CRATE, "n": 10, "cost": 32},
        {"kind": "ah", "item": STRUT, "n": 80, "cost": 880},
        {"kind": "fill", "crates": crates, "n": 10},
        {"kind": "handin", "npc": "248201", "crates": crates},
    ] + [{"kind": "vendor", "item": p, "n": 1, "have": 1, "npc": "248201", "favor": 100, "cost": 0}
         for p in FAVOR_PATS] + [
        {"kind": "ah", "item": GAUNT_PAT, "n": 1, "cost": 43},
        {"kind": "mail", "item": THICK, "n": 43, "from": "Bank Fayth", "have": 43},
        {"kind": "ah", "item": CHEAVY, "n": 7, "cost": 87},
        {"kind": "ah", "item": PHIDE, "n": 28, "cost": 72},
        {"kind": "mail", "item": SILK, "n": 2, "from": "Bank Fayth", "have": 2},
        {"kind": "bank", "item": EARTH, "n": 13, "have": 13},
        {"kind": "ah", "item": EARTH, "n": 12, "cost": 312},
        {"kind": "ah", "item": PLEATH, "n": 14, "cost": 18},
        {"kind": "vendor", "item": HSILK, "n": 6, "have": 6, "cost": 108},
        {"kind": "ah", "item": CTHICK, "n": 8, "cost": 83},
        {"kind": "mail", "item": RUGGED, "n": 7, "from": "Bank Fayth", "have": 7},
        {"kind": "ah", "item": RUGGED, "n": 5, "cost": 97},
    ]
    for sp, pat, made, _ in CRAFTS:
        s.append({"kind": "learn", "spell": sp, "pattern": pat})
        s.append({"kind": "craft", "spell": sp, "makes": made, "have": 1})
    return s


# where each place is, and the player in Ashenvale
NEAREST = {"auction": (1454, 55.8, 64.8), "bank": (1454, 49.0, 69.0), "mailbox": (1454, 50.7, 70.4)}
NPCS = {248201: (1413, 49.6, 29.6)}
# who sells what, of the Horde's or neutral (Polestar's Codex, 2026-11-29): Shadi Mistrunner in
# Thunder Bluff, the Basket of Textile Supplies beside Pawani, two in Orgrimmar
SELLERS = {int(HSILK): [(1456, 40.6, 63.2), (1413, 49.6, 29.6), (1454, 63.0, 51.0), (1454, 62.0, 46.0)]}
PLAYER = (1440, 73.6, 60.9)

STUBS = r"""
local nearest, npcs, sellers, here = ...
local scripts = {}
function CreateFrame() local f = {} function f:SetScript(_, fn) scripts[#scripts+1] = fn end
  function f:Show() end function f:Hide() end return f end
function GetTime() return 0 end
time = os.time
C_Map = { GetBestMapForUnit = function() return here[1] end,
  GetPlayerMapPosition = function() return { x = here[2] / 100, y = here[3] / 100 } end }
local items, nextId = {}, 1
local E = { }
function E.Store() E.s = E.s or { items = items } return E.s end
function E.Plan(name) local all = {}
  for _, e in ipairs(items) do if e.plan == name then all[#all+1] = e end end
  table.sort(all, function(a, b) return (a.step or 0) < (b.step or 0) end) return all end
function E.Get(id) for _, e in ipairs(items) do if e.id == id then return e end end end
function E.Spots(e) local p, out = e.place, {}
  local list = p.nearest and { nearest[p.nearest] } or p.npc and { npcs[p.npc] } or sellers[p.sells]
  for _, t in ipairs(list) do out[#out+1] = { map = t[1], x = t[2], y = t[3] } end
  return out end
function E.Where(e) if e.at then return e.at end return E.Spots(e)[1] end
function E.Add(e) for _, id in ipairs(e.needs or {}) do assert(E.Get(id), "needs no errand " .. id) end
  e.id = nextId nextId = nextId + 1 items[#items+1] = e return e.id end
function E.Remove(id) for i, e in ipairs(items) do if e.id == id then table.remove(items, i) return true end end end
function E.Show() end function E.Aim() end
function E.MinutesText(s) return tostring(s) end
local nav = { jumps = function() return {} end,
  travel = function(m1, x1, y1, m2, x2, y2)
    if m1 == m2 then return math.sqrt((x1-x2)^2 + (y1-y2)^2) * 3 end
    return 300 end }
WC = { Errands = E, Use = function(c) if c == "nav" then return nav end end, Say = function() end, Problem = error }
WowCompanion_Strip = { Send = function(t) STRIP = t end }
function RUN() for _ = 1, 100000 do for _, fn in ipairs(scripts) do fn() end end end
"""


def main():
    data = Data()
    steps = bear_steps()
    needs = plan.step_needs(steps, data)
    fails = []

    # 1. the true needs, by step number
    by_item = {}
    for i, s in enumerate(steps, 1):
        if "item" in s and s["kind"] != "craft":
            by_item.setdefault(s["item"], []).append(i)
    fill = next(i for i, s in enumerate(steps, 1) if s["kind"] == "fill")
    handin = next(i for i, s in enumerate(steps, 1) if s["kind"] == "handin")
    want = {}
    for i, s in enumerate(steps, 1):
        k = s["kind"]
        if k == "fill":
            want[i] = sorted(by_item[CRATE] + by_item[STRUT])
        elif k == "handin":
            want[i] = [fill]
        elif k == "vendor" and s.get("favor"):
            want[i] = [handin]
        elif k == "learn":
            want[i] = by_item[s["pattern"]]
        elif k == "craft":
            n = {i - 1}
            for item in data.recipes[s["spell"]]["reagents"]:
                n.update(by_item[item])
            want[i] = sorted(n)
        else:
            want[i] = []
    for i in want:
        if needs[i] != want[i]:
            fails.append("step %d (%s) waits on %s, truly on %s" % (i, steps[i - 1]["kind"], needs[i], want[i]))

    # the errands plan.py writes, run with the game's route code
    path = os.path.join(tempfile.mkdtemp(), "errands.lua")
    plan.write_errands(path, steps, data, "Bear set", None, "165")
    lua = luajit21.LuaRuntime(unpack_returned_tuples=True)
    tbl = lambda d: lua.table_from({k: lua.table_from(list(v)) for k, v in d.items()})
    sellers = lua.table_from({k: lua.table_from([lua.table_from(list(t)) for t in v]) for k, v in SELLERS.items()})
    lua.execute(STUBS, tbl(NEAREST), tbl(NPCS), sellers, lua.table_from(list(PLAYER)))
    lua.execute(open(os.path.join(ROOT, "addon", "WowCompanion_Errands", "Route.lua"), encoding="utf-8").read())
    lua.execute(open(path, encoding="utf-8").read())
    strip = lua.globals().STRIP or ""
    if "route: true" not in strip:
        fails.append("the plan was not routed: " + strip.splitlines()[-1] if strip else "nothing sent")
    lua.globals().RUN()
    walked = list(lua.eval("WC.Errands.Plan('Bear set')").values())
    if len(walked) != len(steps):
        fails.append("%d errands, %d steps" % (len(walked), len(steps)))
    ids = [e.id for e in lua.eval("WC.Errands.Store().items").values()]
    num = {eid: i for i, eid in enumerate(ids, 1)}  # added in step order
    pos = {num[e.id]: p for p, e in enumerate(walked)}

    # 2. after what it needs
    for i, w in want.items():
        for x in w:
            if pos.get(x, -1) > pos.get(i, -1):
                fails.append("step %d is walked before step %d, which it needs" % (i, x))
    # 3. one visit per place, where the route chose to do each step
    spot = lambda t: "%d %.1f,%.1f" % (t[1], t[2], t[3])
    places, at, last = [], {}, None
    for e in walked:
        if e.place is None:
            continue
        if e.at is None:
            fails.append("%s: the route chose no spot" % e.text)
            continue
        key = spot((None, e.at.map, e.at.x, e.at.y))
        at.setdefault(key, []).append(e)
        if key != last:
            places.append(key)
            last = key
    for p in set(places):
        if places.count(p) > 1:
            fails.append("%s visited %d times: %s" % (p, places.count(p), " > ".join(places)))
    # 4. no place only for steps another place on the walk does
    for p, es in at.items():
        if all(any(spot((None, s.map, s.x, s.y)) in at and spot((None, s.map, s.x, s.y)) != p
                   for s in lua.eval("WC.Errands.Spots")(e).values()) for e in es):
            fails.append("%s visited only for %s, which another stop does too" % (p, ", ".join(e.text for e in es)))

    print("walked: " + " > ".join(map(str, places)))
    for f in fails:
        print("FAIL " + f)
    print("ok" if not fails else "%d failed" % len(fails))
    sys.exit(1 if fails else 0)


if __name__ == "__main__":
    main()
