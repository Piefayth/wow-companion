"""How much Lua work each navigation input of the Companion window costs, measured offline in
WoWSim's native Lua 5.1 (crates/wowsim-core) on the rich fixtures or a copy of the player's saves.

    python -I tools/guard.py tools/input_latency.py [ID...]          today's numbers, cold and warm
    python -I tools/guard.py tools/input_latency.py --profile ID     the functions an input runs
    python -I tools/guard.py tools/input_latency.py --saves [ID...]  on a copy of this PC's saves
    python -I tools/guard.py tools/input_latency.py --time [ID...]   wall milliseconds, no counting

tools/test_input_latency.py runs these scenarios against the working addon's files and a Git
archive of the base addon with the same simulator, fixtures and probe. Any increase fails. So
does a screen still changing at the end of OBSERVE. Only the base measurements are cached.

Each scenario boots a fresh native process. Open the screen with Navigate, wait SETTLE frames
after navigation and each setup input, then press a WCWin* binding button, type, click or wheel at
a frame's centre. Repeat in that session for warm. The VM counts every instruction, including
in coroutines. Frame budgets use a fixed instruction clock. Wall time is diagnostic only.

    press   addon instructions in non-frame dispatches, including release
    api     calls from the addon to the simulated API in those dispatches
    settle  last change of ScreenState in OBSERVE frames (geometry, alpha, text, texture,
            vertex colour of visible widgets). The first observation follows the input op's
            own frames, normally three.
    steady  median addon instructions per frame over REFERENCE more frames
    after   through settle, sum of each frame's addon instructions above steady
    alloc   Lua heap growth in the press plus each frame's growth above the reference median
            through settle, in bytes, including the simulator's Lua with collection stopped
"""
from __future__ import annotations

import argparse
import json
import shutil
import statistics
import sys
import tempfile
from pathlib import Path

TOOLS = Path(__file__).resolve().parent
if str(TOOLS) not in sys.path:
    sys.path.insert(0, str(TOOLS))

from wowsim.native import ROOT, Session  # noqa: E402

PROBE = TOOLS / "input_latency.lua"
SETTLE = 120
OBSERVE = 120
REFERENCE = 60
METRICS = ("press", "api", "alloc", "after", "settle", "steady")


def pad(button, hold=0.0):
    return {"op": "pad", "button": button, "hold_s": hold}


def key(name):
    return {"op": "key", "key": name}


def click(target, button="LeftButton"):
    return {"op": "click", "target": target, "button": button}


def wheel(target, delta):
    return {"op": "wheel", "target": target, "delta": delta}


def tab(name):
    return "WowCompanionLog.Tabs[TabIndex(%r)]" % name


ROW = "PageRow(%d)"

# The rich session has one plan. Add a standing errand so Down changes rows.
MAIL_ERRAND = """
assert(WC.Errands.Add({text="Collect auction sales", done={collected={source="auction"}},
    place={map=1454, x=74, y=29, name="Valley of Honor Mailbox"}}))
"""

KEYBOARD = "SimpleControllerKeyboard = {}"

# The Counter walk's 7,001 named bolts and the rich session's leather give
# Trade Goods two distinct shelves. The auctioneer belongs to the player's faction.
HOUSE = KEYBOARD + """
FIRE("AUCTION_HOUSE_CLOSED")
local exists = UnitExists
function UnitExists(unit) return unit == "npc" or exists(unit) end
C_PlayerInfo = {CanUseItem = function() return true end}
local items, names = {}, {}
for id = 100000, 107000 do
    items[id] = "5,500,2;10,1100,2;20,2400,1"
    names[id] = "Bolt of Cloth " .. id
end
local info = C_Item.GetItemInfo
function C_Item.GetItemInfo(id)
    if names[id] then
        return names[id], "item:" .. id, 1, 1, 1, "Trade Goods", "Other", 20, "", 134400, 1
    end
    return info(id)
end
items[8170] = WC.Market.Latest("Horde").items[8170]
table.insert(WowCompanionMarketDB.scans, {house="Horde", taken=time(), items=items})
FIRE("AUCTION_HOUSE_SHOW")
"""
SALES = HOUSE + """
local h = WowCompanionMarketDB.history.Horde
local a, b = h.times[#h.times - 1], h.times[#h.times]
local sales = ("%d,100,,0,10,0;%d,100,100:5,10,10,%d"):format(a, b, b - a)
for id in pairs(names) do h.items[id] = sales end
"""
FULL_BAG = HOUSE + """
local slots = C_Container.GetContainerNumSlots
local extra = 120
function C_Container.GetContainerNumSlots(bag) return slots(bag) + (bag == 0 and extra or 0) end
for id = 100001, 100000 + extra do AddBagItem(id, 5) end
"""
SHELVES = [pad("DOWN"), pad("CROSS")]
TRADE_GOODS = SHELVES + [pad("DOWN")] * 4 + [pad("CROSS")]
CLOTH = TRADE_GOODS + [pad("CROSS")]
SEARCH = [pad("CROSS"), key("BACKSPACE")]

# id: (mode, screen, setup ops, input ops, optional fixture Lua run once before cold)
SCENARIOS = {
    "tab.r1.chat-compendium": ("controller", "chat", [], [pad("R1")]),
    "tab.r1.compendium-counter": ("controller", "compendium:home", [], [pad("R1")]),
    "tab.r1.counter-errands": ("controller", "counter:front", [], [pad("R1")]),
    "tab.r1.errands-settings": ("controller", "errands:front", [], [pad("R1")]),
    "tab.r1.settings-chat": ("controller", "settings", [], [pad("R1")]),
    "tab.l1.compendium-chat": ("controller", "compendium:home", [], [pad("L1")]),
    "tab.mouse.chat-compendium": ("mouse", "chat", [], [click(tab("Compendium"))]),
    "tab.mouse.compendium-counter": ("mouse", "compendium:home", [], [click(tab("Counter"))]),
    "list.down.compendium-home": ("controller", "compendium:home", [], [pad("DOWN")]),
    "list.down.compendium-zone": ("controller", "compendium:zone", [], [pad("DOWN")]),
    "list.down.compendium-item": ("controller", "compendium:item", [], [pad("DOWN")]),
    "list.down.counter-front": ("controller", "counter:front", [], [pad("DOWN")]),
    "list.down.counter-sell": ("controller", "counter:sell", [], [pad("DOWN")]),
    "list.down.errands-front": ("controller", "errands:front", [], [pad("DOWN")], MAIL_ERRAND),
    "list.down.settings": ("controller", "settings", [], [pad("DOWN")]),
    "list.hold.compendium-zone": ("controller", "compendium:zone", [], [pad("DOWN", 0.5)]),
    "open.compendium-home": ("controller", "compendium:home", [pad("DOWN")], [pad("CROSS")]),
    "open.compendium-zone": ("controller", "compendium:zone", [pad("DOWN")], [pad("CROSS")]),
    "open.counter-front": ("controller", "counter:front", [pad("DOWN")], [pad("CROSS")]),
    "open.errands-front": ("controller", "errands:front", [pad("DOWN")], [pad("CROSS")]),
    "back.compendium-zone": ("controller", "compendium:zone", [], [pad("CIRCLE")]),
    "back.compendium-item": ("controller", "compendium:item", [], [pad("CIRCLE")]),
    "back.counter-sell": ("controller", "counter:sell", [], [pad("CIRCLE")]),
    "menu.chat": ("controller", "chat", [], [pad("TRIANGLE")]),
    "scroll.wheel.compendium-zone": ("mouse", "compendium:zone", [], [wheel(ROW % 3, -1)]),
    "panel.r2": ("controller", "panel", [], [pad("R2")]),
    "mouse.row.compendium-zone": ("mouse", "compendium:zone", [], [click(ROW % 2)]),
    "mouse.row.counter-front": ("mouse", "counter:front", [], [click(ROW % 1)]),
    "mouse.row.errands-front": ("mouse", "errands:front", [], [click(ROW % 1)]),
    "house.counter": ("controller", "compendium:home", [], [pad("R1")], FULL_BAG),
    "house.sell": ("controller", "counter:front", [pad("DOWN")], [pad("CROSS")], HOUSE),
    "house.sell.next": ("controller", "counter:sell", [pad("DOWN")], [pad("DOWN")], FULL_BAG),
    "house.buy": ("controller", "counter:front", [pad("DOWN")] * 4, [pad("CROSS")], HOUSE),
    "house.search": ("controller", "counter:buy", SEARCH, [key("b")], HOUSE),
    "house.search.mouse": ("mouse", "counter:buy", [click(ROW % 1), key("BACKSPACE")], [key("b")], HOUSE),
    "house.shelves": ("controller", "counter:buy", [pad("DOWN")], [pad("CROSS")], HOUSE),
    "house.sold": ("controller", "counter:buy", [pad("DOWN")] * 3, [pad("CROSS")], SALES),
    "house.trade-goods": ("controller", "counter:buy", TRADE_GOODS[:-1], [pad("CROSS")], HOUSE),
    "house.cloth": ("controller", "counter:buy", TRADE_GOODS, [pad("CROSS")], HOUSE),
    "house.item": ("controller", "counter:buy", TRADE_GOODS + [pad("DOWN"), pad("CROSS")], [pad("CROSS")], HOUSE),
    "house.last": ("controller", "counter:buy", CLOTH + [
        "local t = WC.AuctionBuying.Tool() t:Move(#t.items - 2)"], [pad("DOWN")], HOUSE),
    "spells.filter": ("controller", "compendium:spells", [pad("CROSS"), key("ESCAPE")], [pad("RIGHT")], KEYBOARD),
    "spells.search": ("controller", "compendium:spells", SEARCH, [key("f")], KEYBOARD),
    "home.search": ("mouse", "compendium:home", [click(ROW % 1), key("ESCAPE"), click(ROW % 1),
        *map(key, "firebal")], [key("l")]),
}

# setup helpers the scenarios' targets name; never measured
HELPERS = r"""
function TabIndex(name)
    for i, b in ipairs(WowCompanionLog.Tabs) do if b.Text:GetText() == name then return i end end
    error("no tab " .. name)
end
-- the n-th row of a list painted on the window, top first: a shown frame holding an entry
function PageRow(n)
    local found = {}
    local function walk(f)
        if not f:IsVisible() then return end
        if type(f.entry) == "table" and f:GetTop() then found[#found + 1] = f end
        for _, c in ipairs({ f:GetChildren() }) do walk(c) end
    end
    walk(WowCompanionLog)
    table.sort(found, function(a, b) return a:GetTop() > b:GetTop() end)
    return assert(found[n], "no painted row " .. n)
end
-- what the player sees of our window, its panel, its menu, a tooltip and the simulator's menus, as one number: every
-- shown frame's and region's place, size, alpha, colour, words and art, mixed in a fixed order
local ids, count = {}, 0
local function sid(s)
    local v = ids[s]
    if not v then count = count + 1 v = count ids[s] = v end
    return v
end
function ScreenState()
    local h = 0
    local function mix(v) h = (h * 31 + (v or -1)) % 2147483629 end
    local function walk(f)
        if not f:IsVisible() then return end
        local l, b, w, t = f:GetRect()
        mix(l) mix(b) mix(w) mix(t) mix(f:GetAlpha())
        if f.GetText then local s = f:GetText() if s then mix(sid(s)) end end
        if f.GetTexture then local s = f:GetTexture() if s then mix(sid(tostring(s))) end end
        if f.GetVertexColor then local r, g, b2, a = f:GetVertexColor() mix(r) mix(g) mix(b2) mix(a) end
        if f.GetChildren then for _, c in ipairs({ f:GetChildren() }) do walk(c) end end
        if f.GetRegions then for _, r in ipairs({ f:GetRegions() }) do walk(r) end end
    end
    for _, root in ipairs({ WowCompanionLog, WC.Panel.Frame() or false, WCConvMenu or false, GameTooltip, _UI_ACTIVE_MENU or false }) do
        if root then walk(root) end
    end
    return h
end
function Centre(f)
    local x, y = f:GetCenter()
    local s = f:GetEffectiveScale() / UIParent:GetEffectiveScale()
    return { x * s, y * s }
end
"""


class Sim:
    """One fresh simulator for one scenario: the probe in before anything boots."""

    def __init__(self, saves=(), counting=True, addons=ROOT / "addon"):
        self.s = Session(addons)
        self.s.script(PROBE.read_text(encoding="utf-8"), name="@input_latency.lua", args=counting)
        self.s.call("boot", rich=not saves, saves=[str(p) for p in saves])
        self.s.script(HELPERS, name="@input_latency_helpers")
        self.height = 800

    def close(self):
        self.s.close()

    def centre(self, target):
        x, y = self.s.script("return Centre(%s)" % target)
        scale = self.s.script("return UIParent:GetEffectiveScale()")
        return x * scale, self.height - y * scale

    def run(self, op):
        if op["op"] in ("pad", "key"):
            self.s.call(**op)
        elif op["op"] == "click":
            x, y = self.centre(op["target"])
            self.s.call("mouse", action="click", x=x, y=y, button=op["button"])
        elif op["op"] == "wheel":
            x, y = self.centre(op["target"])
            self.s.call("mouse", action="wheel", x=x, y=y, delta=op["delta"])
        else:
            raise ValueError(op)

    def open(self, mode, screen, setup):
        self.s.call("size", size="medium")
        self.s.call("mode", mode=mode)
        self.s.call("goto", screen=screen)
        self.s.tick(frames=SETTLE)
        for op in setup:
            if isinstance(op, str):
                self.s.script(op)
            else:
                self.run(op)
            self.s.tick(frames=SETTLE)
        # what the boot or the setup said is not the input's
        self.s.script("Diagnostics(true)")

    def measure(self, ops, profile=False):
        """The input's phases and every frame to OBSERVE then REFERENCE more, with the screen's
        state (ScreenState) before the input and after each frame watched."""
        before = self.s.script("return ScreenState()")
        self.s.script("_INPUT_LATENCY.Arm(...)", args=profile)
        for op in ops:
            self.run(op)
        # the simulator's input ops run their own frames (3 after a press): the first state read
        # is after them
        seen = self.s.script(
            "local n = 0 for _, p in ipairs(_INPUT_LATENCY.phases) do if p.name == 'frame' then n = n + 1 end end return n")
        states = {seen: self.s.script("return _INPUT_LATENCY.Quiet(ScreenState)")}
        for n in range(seen + 1, OBSERVE + 1):
            self.s.tick()
            states[n] = self.s.script("return _INPUT_LATENCY.Quiet(ScreenState)")
        if profile:
            self.s.script("_INPUT_LATENCY.sampling = false")
        self.s.tick(frames=REFERENCE)
        out = self.s.script("return _INPUT_LATENCY.Disarm()")
        problems = self.s.script("return Diagnostics(true)")
        if problems["errors"] or problems["problems"]:
            raise RuntimeError("the input raised: %s" % json.dumps(problems)[:2000])
        out["before"], out["states"] = before, states
        return out


def settled(before, states):
    """The frame after which the screen no longer changes: the last frame whose state differs from
    the one before it (the first state read stands for every frame up to it)."""
    frames = sorted(states)
    last, prev = 0, before
    for n in frames:
        if states[n] != prev:
            last = n
        prev = states[n]
    return last


def summarise(out):
    phases = out["phases"]
    frames = [p for p in phases if p["name"] == "frame"]
    # the dispatches that are not frames are the press (a held press's release among them)
    press = [p for p in phases if p["name"] != "frame"]
    observe, reference = frames[:OBSERVE], frames[OBSERVE:]
    settle = settled(out["before"], out["states"])
    steady = statistics.median(p["ours"] for p in reference)
    steady_bytes = statistics.median(p["bytes"] for p in reference)
    until = observe[:settle]
    return {
        "press": sum(p["ours"] for p in press),
        "api": sum(p["api"] for p in press),
        "alloc": sum(p["bytes"] for p in press) + sum(max(0, p["bytes"] - steady_bytes) for p in until),
        "after": sum(max(0, p["ours"] - steady) for p in until),
        "settle": settle,
        "steady": steady,
        "unsettled": settle >= OBSERVE,
        "ms": sum(p["ms"] for p in press),
    }


def scenario(sid, saves=(), counting=True, profile=False, addons=ROOT / "addon"):
    """Cold then warm for one scenario, each a summary; with profile, the warm input's functions."""
    mode, screen, setup, ops, *fixtures = SCENARIOS[sid]
    sim = Sim(saves, counting, addons)
    try:
        if not saves:
            for fixture in fixtures:
                sim.s.script(fixture)
        result = {}
        for phase in ("cold", "warm"):
            sim.open(mode, screen, setup)
            out = sim.measure(ops, profile=profile and phase == "warm")
            result[phase] = summarise(out)
            if profile and phase == "warm":
                result["profile"] = {k: out.get(k, {}) for k in ("incl", "self", "api")}
        return result
    finally:
        sim.close()


def copy_saves():
    """This PC's saves of the addons the simulator loads, copied (read only) to a temporary folder."""
    import game
    from wowsim.boot import discover_companion_addons
    specs = discover_companion_addons(TOOLS.parent / "addon")
    out = Path(tempfile.mkdtemp(prefix="input_latency_saves_"))
    for directory in sorted((Path(game.need()) / "WTF" / "Account").glob("*/SavedVariables")):
        found = [p for p in directory.glob("*.lua") if p.stem in specs]
        if found:
            for p in found:
                shutil.copyfile(p, out / p.name)
            return out, sorted(out.glob("*.lua"))
    sys.exit("no saves of our addons found under the game's WTF folder")


HEAD = "%-32s %5s " % ("input", "") + " ".join("%9s" % m for m in METRICS)


def rows(sid, r):
    for phase in ("cold", "warm"):
        v = r[phase]
        print("%-32s %5s " % (sid if phase == "cold" else "", phase)
              + " ".join("%9.15g" % v[m] for m in METRICS) + ("  UNSETTLED" if v["unsettled"] else ""), flush=True)


def show_profile(sid, prof, top=30):
    print("\n%s, warm: functions by our instructions (inclusive, self)" % sid)
    for k, v in sorted(prof["incl"].items(), key=lambda kv: -kv[1])[:top]:
        print("  %9d %9d  %s" % (v, prof["self"].get(k, 0), k))
    print("  calls into the API:", ", ".join("%s %d" % kv for kv in sorted(prof["api"].items(), key=lambda kv: -kv[1])[:20]))


def main(argv):
    parser = argparse.ArgumentParser()
    parser.add_argument("--saves", action="store_true")
    group = parser.add_mutually_exclusive_group()
    group.add_argument("--time", action="store_true")
    group.add_argument("--profile", action="store_true")
    parser.add_argument("ids", nargs="*")
    args = parser.parse_args(argv)
    ids = args.ids or SCENARIOS
    unknown = set(ids) - SCENARIOS.keys()
    if unknown:
        parser.error("unknown scenario %s; known: %s" % (sorted(unknown), " ".join(SCENARIOS)))
    saves = ()
    if args.saves:
        folder, saves = copy_saves()
    try:
        if args.time:
            for sid in ids:
                ms = [scenario(sid, saves, counting=False)["warm"]["ms"] for _ in range(5)]
                print("%-32s warm press %.2f ms median of 5 (%.2f..%.2f)" % (sid, statistics.median(ms), min(ms), max(ms)))
            return
        print(HEAD)
        failed = []
        for sid in ids:
            try:
                r = scenario(sid, saves, profile=args.profile)
            except RuntimeError as e:
                failed.append(sid)
                print("%-32s failed: %s" % (sid, str(e).splitlines()[0][:300]), flush=True)
                continue
            rows(sid, r)
            if args.profile:
                show_profile(sid, r["profile"])
        if failed:
            sys.exit("%d inputs failed: %s" % (len(failed), " ".join(failed)))
    finally:
        if saves:
            shutil.rmtree(folder, ignore_errors=True)


if __name__ == "__main__":
    main(sys.argv[1:])
