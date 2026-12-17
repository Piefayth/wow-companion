"""How much Lua work each navigation input of the Companion window costs, measured offline in
WoWSim's native Lua 5.1 (crates/wowsim-core) on the rich fixtures or a copy of the player's saves.

    python -I tools/guard.py tools/input_latency.py [ID...]          today's numbers, cold and warm
    python -I tools/guard.py tools/input_latency.py --profile ID     the functions an input runs
    python -I tools/guard.py tools/input_latency.py --alloc ID       every allocation of the press and the
                                                                       observed frames, by its Lua stack
    python -I tools/guard.py tools/input_latency.py --saves [ID...]  on a copy of this PC's saves
    python -I tools/guard.py tools/input_latency.py --time [ID...]   wall milliseconds, no counting
    python -I tools/guard.py tools/input_latency.py --startup [--saves] [--profile]
                                                                     from boot until the Compendium's
                                                                       startup milestones: when each
                                                                       landed, each frame's work, the
                                                                       journal read's phases, the
                                                                       functions and lines it ran
    python -I tools/guard.py tools/input_latency.py --startup --saves --logout DIR
                                                                     then the background's keeping
                                                                       done, the saves the game would
                                                                       write at logout into DIR (the
                                                                       journal's as it was)
    python -I tools/guard.py tools/input_latency.py --startup --saves-from DIR
                                                                     the next login on those saves
    python -I tools/guard.py tools/input_latency.py --startup --saves --journal-through SEQ
                                                                     the journal as it was when chunk
                                                                       SEQ closed: a login before the
                                                                       later sessions were played
    python -I tools/guard.py tools/input_latency.py --base COMMIT [ID...]
                                                                     every increase and changed screen
                                                                       against COMMIT's addon tree

tools/test_input_latency.py runs these scenarios against Git trees of the working and
base addons with the same simulator, fixtures and probe. Every increase requires a recorded
reason at merge. A different settled screen also requires a branch test and orchestrator review.
Base measurements are cached by content (work_budget.reference), shared by this tool and the gate.

Each worker boots one native process, snapshots the VM right after boot and restores that
snapshot before each scenario. Open the screen with Navigate, let WoWSim settle
after navigation, explicit WAIT boundaries and setup, then press a WCWin* binding button, type,
click or wheel at a frame's centre. Repeat in that session for warm. The VM counts every instruction,
including in coroutines. Frame budgets use a fixed instruction clock. Wall time is diagnostic only.

Compare addon VM instructions, Lua library C basic blocks and API calls for the press
(including release), observation frames and reference frames, and the peak of each
counter over both frame intervals. Settle is the last frame with a changed screen fingerprint.

Bytes measure Lua heap growth with collection stopped, including simulator Lua.
"""
from __future__ import annotations

import argparse
import hashlib
import json
import re
import shutil
import statistics
import sys
import tempfile
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

TOOLS = Path(__file__).resolve().parent
if str(TOOLS) not in sys.path:
    sys.path.insert(0, str(TOOLS))

import guard  # noqa: E402
import work_budget  # noqa: E402
from work_budget import INSTR_PER_MS, extract, working_tree  # noqa: E402
from wowsim import native  # noqa: E402
from wowsim.native import Session  # noqa: E402

# Frozen scenario windows at WoWSim's 60 Hz. 6ad33332 recorded 120 observation
# and 60 reference frames. The extended window from 33516b54 covers the cold
# spell catalogue and full-bag Sell (185 and 191 frames on e77fa8a7).
# 5b25ca6d recorded the broad Home search window (596 frames on e77fa8a7).
OBSERVE = 120
EXTENDED_OBSERVE = 240
BROAD_OBSERVE = 720
REFERENCE = 60
METRICS = ("press", "press_c", "api", "press_alloc", "settle",
           "after", "after_c", "after_api", "alloc", "peak", "peak_c", "peak_api",
           "steady", "steady_c", "steady_api", "steady_alloc")


def pad(button, hold=0.0):
    return {"op": "pad", "button": button, "hold_s": hold}


def key(name):
    return {"op": "key", "key": name}


def click(target, button="LeftButton"):
    return {"op": "click", "target": target, "button": button}


def wheel(target, delta):
    return {"op": "wheel", "target": target, "delta": delta}


WAIT = {"op": "wait"}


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
TRADE_GOODS = SHELVES + [WAIT] + [pad("DOWN")] * 4 + [pad("CROSS")]
CLOTH = TRADE_GOODS + [WAIT, pad("CROSS")]
SEARCH = [pad("CROSS"), key("BACKSPACE")]

# Arguments to Sim.replay. Verify the destination after each measured Counter door press.
THROTTLED = "C_AuctionHouse.IsThrottledMessageSystemReady = function() return false end"
QUEUED = 'assert(WC.Market.ScanState().state == "queued")'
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
    "open.compendium-services": ("controller", "compendium:browse", [], [pad("CROSS")]),
    "open.compendium-city": ("controller", "compendium:browse",
                             [pad("DOWN"), pad("DOWN"), pad("DOWN"), pad("CROSS")], [pad("CROSS")]),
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
    # Row one sends a secure Scan. A throttled house queues it without starting
    # the live 15-minute countdown. The second click sees the pending request.
    "mouse.row.counter-front": ("mouse", "counter:front", [THROTTLED], [click(ROW % 1)], "", OBSERVE, QUEUED),
    "house.scan": ("mouse", "counter:front", [THROTTLED, "FIRE('AUCTION_HOUSE_CLOSED') FIRE('AUCTION_HOUSE_SHOW')"],
                   [click(ROW % 1)], "", OBSERVE, QUEUED),
    "mouse.row.errands-front": ("mouse", "errands:front", [], [click(ROW % 1)]),
    "house.counter": ("controller", "compendium:home", [], [pad("R1")], FULL_BAG),
    "house.sell": ("controller", "counter:front", [pad("DOWN")], [pad("CROSS")], FULL_BAG,
                   EXTENDED_OBSERVE, 'assert(Live().counter_id == "selling")'),
    "house.sell.next": ("controller", "counter:sell", [WAIT, pad("DOWN")], [pad("DOWN")], FULL_BAG),
    "house.buy": ("controller", "counter:front", [pad("DOWN")] * 4, [pad("CROSS")], HOUSE,
                  OBSERVE, 'assert(Live().counter_id == "buying")'),
    "house.search": ("controller", "counter:buy", SEARCH, [key("b")], HOUSE),
    "house.search.mouse": ("mouse", "counter:buy", [click(ROW % 1), key("BACKSPACE")], [key("b")], HOUSE),
    "house.shelves": ("controller", "counter:buy", [pad("DOWN")], [pad("CROSS")], HOUSE),
    "house.sold": ("controller", "counter:buy", [pad("DOWN")] * 3, [pad("CROSS")], SALES),
    "house.trade-goods": ("controller", "counter:buy", TRADE_GOODS[:-1], [pad("CROSS")], HOUSE),
    "house.cloth": ("controller", "counter:buy", TRADE_GOODS, [pad("CROSS")], HOUSE),
    "house.item": ("controller", "counter:buy", TRADE_GOODS + [WAIT, pad("DOWN"), pad("CROSS")], [pad("CROSS")], HOUSE),
    "house.last": ("controller", "counter:buy", CLOTH + [
        WAIT, "local t = WC.AuctionBuying.Tool() t:Move(#t.items - 2)"], [pad("DOWN")], HOUSE),
    "spells.filter": ("controller", "compendium:spells", [pad("CROSS"), key("ESCAPE")], [pad("RIGHT")], KEYBOARD, EXTENDED_OBSERVE),
    "spells.search": ("controller", "compendium:spells", SEARCH, [key("f")], KEYBOARD, EXTENDED_OBSERVE),
    "home.search": ("mouse", "compendium:home", [click(ROW % 1), key("ESCAPE"), click(ROW % 1)], [key("f")], "", BROAD_OBSERVE),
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
function Centre(f)
    local x, y = f:GetCenter()
    local s = f:GetEffectiveScale() / UIParent:GetEffectiveScale()
    return { x * s, y * s }
end
"""


class Sim:
    """One native simulator, optionally snapshotted right after boot for exact reuse."""

    def __init__(self, addons, saves=(), counting=True, extra=(), build=None, snapshot=False):
        self.s = Session(addons, extra=extra)
        try:
            self.s.call("probe", per_ms=INSTR_PER_MS if counting else False)
            self.rich = not saves
            boot = {"rich": self.rich, "saves": [str(p) for p in saves]}
            if build is not None:
                boot["build"] = build
            self.s.call("boot", **boot)
            if extra:
                self._verify_archive()
            self.s.script(HELPERS, name="@input_latency_helpers")
            if snapshot:
                self.s.snapshot("boot")
        except Exception:
            self.s.close()
            raise
        self.height = 800

    def reset(self):
        self.s.restore("boot")

    def _verify_archive(self):
        info = self.s.script("""
            if not C_AddOns.DoesAddOnExist("Harvest_Archive") then return nil end
            local db = _G.HarvestArchiveDB
            return {
                loaded = C_AddOns.IsAddOnLoaded("Harvest_Archive"),
                present = type(db) == "table",
                build = type(db) == "table" and db.build or nil,
                format = type(db) == "table" and db.format or nil,
                expected_build = select(2, GetBuildInfo()),
                expected_format = HarvestChecklist and HarvestChecklist.Checkpoint and HarvestChecklist.Checkpoint.FORMAT or nil,
            }
        """)
        if info is None:
            return
        if not info["loaded"] or not info["present"]:
            raise ValueError("installed Harvest_Archive did not load HarvestArchiveDB; rebuild with tools/harvest_archive.py")
        if info["build"] != info["expected_build"]:
            raise ValueError(
                "installed Harvest_Archive build %r does not match client build %r; rebuild with tools/harvest_archive.py"
                % (info["build"], info["expected_build"])
            )
        if info["expected_format"] is not None and info["format"] != info["expected_format"]:
            raise ValueError(
                "installed Harvest_Archive format %r does not match expected format %r; rebuild with tools/harvest_archive.py"
                % (info["format"], info["expected_format"])
            )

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
        self.s.script("_INPUT_LATENCY.Arm()")
        self.s.call("size", size="medium")
        self.s.call("mode", mode=mode)
        self.s.call("goto", screen=screen)
        self.s.settle()
        for op in setup:
            if op is WAIT:
                self.s.settle()
            elif isinstance(op, str):
                self.s.script(op)
            else:
                self.run(op)
        if setup:
            self.s.settle()
        # what the boot or the setup said is not the input's
        self.s.script("Diagnostics(true)")

    def measure(self, ops, profile=False, observe=OBSERVE, alloc=False):
        """Frames run by the input itself count toward the fixed observation interval."""
        self.s.script("_INPUT_LATENCY.Press(...)", args=dict(observe=observe, profile=profile, alloc=alloc))
        for op in ops:
            self.run(op)
        remaining = self.s.script("return _INPUT_LATENCY.Remaining()")
        self.s.tick(frames=remaining + REFERENCE)
        out = self.s.script("return _INPUT_LATENCY.Disarm()")
        problems = self.s.script("return Diagnostics(true)")
        if problems["errors"] or problems["problems"]:
            raise RuntimeError("the input raised: %s" % json.dumps(problems)[:2000])
        return out

    def replay(self, mode, screen, setup, ops, fixture="", observe=OBSERVE, check="", *, profile, alloc=False):
        if self.rich and fixture:
            self.s.script(fixture)
        result = {}
        for phase in ("cold", "warm"):
            self.open(mode, screen, setup)
            out = self.measure(ops, profile=profile and phase == "warm", observe=observe, alloc=alloc)
            if self.rich and check:
                self.s.script(check)
            result[phase] = summarise(out)
            if "profile" in out:
                result["profile"] = out["profile"]
        if alloc:
            # read once, after both runs: reading creates Lua objects the warm run must not see
            result["alloc"] = self.s.script("return debug.allocreport()")
        return result


def summarise(out):
    phases = out["phases"]
    frames = [p for p in phases if p["name"] == "frame"]
    press = [p for p in phases if p["name"] != "frame"]
    limit = out["observe"]
    if len(frames) != limit + REFERENCE:
        raise ValueError(f"expected {limit} observation and {REFERENCE} reference frames, got {len(frames)}")
    observe, reference = frames[:limit], frames[limit:]
    return {
        "press": sum(p["ours"] for p in press),
        "press_c": sum(p["blocks"] for p in press),
        "api": sum(p["api"] for p in press),
        "press_alloc": sum(p["bytes"] for p in press),
        "after": sum(p["ours"] for p in observe),
        "after_c": sum(p["blocks"] for p in observe),
        "after_api": sum(p["api"] for p in observe),
        "alloc": sum(p["bytes"] for p in observe),
        "peak": max(p["ours"] for p in frames),
        "peak_c": max(p["blocks"] for p in frames),
        "peak_api": max(p["api"] for p in frames),
        "screen": out["screen"],
        "settle": out["settle"],
        "steady": sum(p["ours"] for p in reference),
        "steady_c": sum(p["blocks"] for p in reference),
        "steady_api": sum(p["api"] for p in reference),
        "steady_alloc": sum(p["bytes"] for p in reference),
        "observe": limit,
        "unsettled": out["settle"] >= limit,
        "ms": sum(p["ms"] for p in press),
    }


def scenario(sid, addons, saves=(), counting=True, profile=False, extra=(), build=None, alloc=False, sim=None):
    """Cold then warm for one scenario, each a summary; with profile, the warm input's functions;
    with alloc, every allocation site of both runs."""
    owned = sim is None
    if owned:
        sim = Sim(addons, saves, counting, extra=extra, build=build)
    else:
        sim.reset()
    try:
        return sim.replay(*SCENARIOS[sid], profile=profile, alloc=alloc)
    finally:
        if owned:
            sim.close()


def measure(addons, ids=tuple(SCENARIOS), saves=(), extra=(), build=None):
    """Cold and warm summaries of the given scenarios on one addon tree, in the bounded worker pool."""
    workers = min(guard.workers(), max(1, len(ids)))
    buckets = [[] for _ in range(workers)]
    for i, sid in enumerate(ids):
        buckets[i % workers].append(sid)

    def run_bucket(sids):
        if not sids:
            return {}
        sim = Sim(addons, saves, extra=extra, build=build, snapshot=True)
        try:
            return {sid: scenario(sid, addons, saves, extra=extra, build=build, sim=sim) for sid in sids}
        finally:
            sim.close()

    with ThreadPoolExecutor(workers) as pool:
        merged = {}
        for part in pool.map(run_bucket, buckets):
            merged.update(part)
        return {sid: merged[sid] for sid in ids}


def reference(commit, ids=tuple(SCENARIOS), saves=(), extra=(), build=None):
    """The scenarios measured on a commit's addon tree, keyed by everything the measurement reads."""
    def digest(p):
        return hashlib.sha256(p.read_bytes()).hexdigest()

    # The saves are copies in a fresh folder, so their names and bytes key them, never their path.
    data = {p.name: digest(p) for p in saves}
    data.update({f"{Path(folder).name}/{p.relative_to(folder).as_posix()}": digest(p)
                 for folder in extra for p in Path(folder).rglob("*") if p.is_file()})
    fixture = {"ids": list(ids), "build": build, "data": data}
    return work_budget.reference(
        "input_latency", commit, lambda addons: measure(addons, ids, saves, extra, build),
        [Path(__file__), Path(native.__file__), *native.work_inputs()], fixture)


def verdicts(sid, phase, head, before):
    """Diagnostic comparison between head and base for --base profiling and planted-work tests."""
    if head["observe"] != before["observe"]:
        raise ValueError(f"{sid} {phase} observation intervals differ")
    if head["unsettled"] or before["unsettled"]:
        yield (f"unsettled: {sid} {phase} last change at frame {before['settle']} -> {head['settle']} "
               f"(limit {head['observe']} frames)")
        return
    increases = {m: [before[m], head[m]] for m in METRICS if head[m] > before[m]}
    changed = head["screen"] != before["screen"]
    if changed:
        def describe(row):
            return f"screen={row['screen']} " + " ".join(f"{m}={row[m]}" for m in METRICS)

        yield (f"behaviour change: {sid} {phase}\n"
               f"  base {describe(before)}\n  head {describe(head)}")
    for metric, (old, new) in increases.items():
        yield f"slower: {sid} {phase} {metric} {old} -> {new}"


def check_frame_physics(sid, phase, row):
    """Real 60 Hz physics check: scenario must settle within its window and no press or frame
    may exceed one 60 Hz frame budget (16.67 ms = work_budget.FRAME_BUDGET_INSTR)."""
    if row["unsettled"]:
        yield f"unsettled: {sid} {phase} last change at frame {row['settle']} (limit {row['observe']} frames)"
    limit = work_budget.FRAME_BUDGET_INSTR
    for metric in ("press", "peak"):
        if row[metric] > limit:
            ms = row[metric] / INSTR_PER_MS
            yield f"frame budget exceeded: {sid} {phase} {metric}={row[metric]} ({ms:.2f} ms > 16.67 ms)"


def installed_archive():
    """This PC's installed Harvest_Archive addon folder and active Forever client version (read only)."""
    import game
    addons_dir = game.addons()
    if not addons_dir:
        game.need()
    archive = Path(addons_dir) / "Harvest_Archive"
    if not (archive / "Harvest_Archive.toc").is_file():
        sys.exit(f"installed Harvest_Archive not found at {archive}; rebuild with tools/harvest_archive.py")
    build = game.db2_build()
    if not build:
        sys.exit("no active Forever client in the configured installation")
    return archive, build


def copy_saves(addons):
    """This PC's saves of the addons the simulator loads, copied (read only) to a temporary folder."""
    import game
    from wowsim.boot import discover_companion_addons
    specs = discover_companion_addons(addons)
    out = Path(tempfile.mkdtemp(prefix="input_latency_saves_"))
    for directory in sorted((Path(game.need()) / "WTF" / "Account").glob("*/SavedVariables")):
        found = [p for p in directory.glob("*.lua") if p.stem in specs]
        if found:
            for p in found:
                shutil.copyfile(p, out / p.name)
            return out, sorted(out.glob("*.lua"))
    sys.exit("no saves of our addons found under the game's WTF folder")


# --slice: each frame's addon work counted; a frame wanted is also sampled every 100 addon
# instructions by the stack of Lua functions it ran under, each named by its file and first line.
SLICE_PROBE = r"""
local getinfo = debug.getinfo
local prof
local function sample(value)
    if type(value) ~= "number" then return end
    local chain, level = {}, 2
    while true do
        local info = getinfo(level, "S")
        if not info then break end
        if info.what == "Lua" then chain[#chain + 1] = info.short_src .. ":" .. info.linedefined end
        level = level + 1
    end
    local key = table.concat(chain, "<")
    prof[key] = (prof[key] or 0) + value
end
_SLICE = {}
function _SLICE.Begin(wanted)
    prof = wanted and {} or nil
    debug.counter(true, wanted and sample or nil)
end
function _SLICE.End()
    local ours = debug.counter()
    local out = { ours = ours, stacks = prof }
    prof = nil
    return out
end
"""
SLICE_KNOWN = Path(__file__).resolve().parent / "slice_known.txt"


def function_name(addons, site):
    """'Addon/File.lua:LINE' as 'Addon/File.lua name', the function defined on that line named as
    its source names it (or the site itself when the line names none)."""
    path, line = site.rsplit(":", 1)
    try:
        text = (addons / path).read_text(encoding="utf-8", errors="replace").splitlines()[int(line) - 1]
    except (OSError, IndexError, ValueError):
        return site
    m = re.search(r"function\s+([\w.:]+)\s*\(", text) or re.search(r"([\w.\[\]\"']+)\s*=\s*function\s*\(", text)
    return "%s %s" % (path, m.group(1)) if m else site


def slice_frames(addons, saves, extra, build, frames, wanted):
    """Every frame's addon work from boot on the saves; each frame wanted is also run sampled from
    a snapshot taken just before it, and then again unsampled from that snapshot, so the sampling
    (its own instructions are on the clock that ends a slice) never changes the frames after it.
    The sampled runs: frame -> (its addon work, its stacks)."""
    sim = Sim(addons, saves, extra=extra, build=build)
    try:
        sim.s.script(SLICE_PROBE, name="@slice_probe")
        budget = sim.s.script("return WC.SLICE + WC.STEP + WC.RESERVE")
        work, sampled = [], {}
        for frame in range(1, frames + 1):
            if frame in wanted:
                sim.s.snapshot("slice")
                sim.s.script("_SLICE.Begin(true)")
                sim.s.tick()
                r = sim.s.script("return _SLICE.End()")
                sampled[frame] = (r["ours"], r["stacks"] or {})
                sim.s.restore("slice")
            sim.s.script("_SLICE.Begin(false)")
            sim.s.tick()
            work.append(sim.s.script("return _SLICE.End()")["ours"])
        return budget, work, sampled
    finally:
        sim.close()


def check_slice(addons, saves, extra, build, frames):
    """No frame from boot does more addon work than the scheduler's slice and one step's unit
    (WC.SLICE + WC.STEP + WC.RESERVE: a step checks its deadline at least every unit), but for the work of the functions tools/slice_known.txt names, each
    with what removes it: a frame passes when what it did outside them fits."""
    known = {}
    for line in SLICE_KNOWN.read_text(encoding="utf-8").splitlines():
        if line.strip() and not line.startswith("#"):
            name, _, why = line.partition("  ")
            known[name.strip()] = why.strip()
    budget, work, _ = slice_frames(addons, saves, extra, build, frames, set())
    limit = budget * INSTR_PER_MS
    over = {i + 1 for i, w in enumerate(work) if w > limit}
    _, again, sampled = slice_frames(addons, saves, extra, build, frames, over)
    if again != work:
        frame = next(i + 1 for i, (a, b) in enumerate(zip(work, again)) if a != b)
        sys.exit("frame %d did %d instructions, then %d: the run is not deterministic" % (frame, work[frame - 1], again[frame - 1]))
    names, seen, failed = {}, {}, []
    for frame in sorted(over):
        ours, stacks = sampled[frame]
        listed, rest = 0, {}
        for key, n in stacks.items():
            chain = [names.setdefault(s, function_name(addons, s)) for s in key.split("<") if s]
            hit = next((c for c in chain if c in known), None)
            if hit:
                listed += n
                seen[hit] = True
            else:
                for f in set(chain):
                    rest[f] = rest.get(f, 0) + n
        if ours - listed > limit:
            failed.append(frame)
            top = sorted(rest.items(), key=lambda kv: -kv[1])[:6]
            print("frame %5d: %.2f ms of addon work, %.2f ms outside the known, by function: %s" % (
                frame, work[frame - 1] / INSTR_PER_MS, (ours - listed) / INSTR_PER_MS,
                ", ".join("%s %.2f ms" % (k, v / INSTR_PER_MS) for k, v in top)))
    print("%d frames; slice and a unit %.2f ms; %d over it, %d with the known work taken out; worst %.2f ms (frame %d)" % (
        frames, budget, len(over), len(failed), max(work) / INSTR_PER_MS, work.index(max(work)) + 1))
    for name in known:
        if name not in seen:
            print("  known, not met in these frames: %s" % name)
    if failed:
        sys.exit("%d frames over the slice outside tools/slice_known.txt" % len(failed))


HEAD = "%-32s %5s " % ("input", "") + " ".join(m.rjust(9) for m in METRICS)


def rows(sid, r):
    for phase in ("cold", "warm"):
        v = r[phase]
        print("%-32s %5s " % (sid if phase == "cold" else "", phase)
              + " ".join(str(v[m]).rjust(max(9, len(m))) for m in METRICS)
              + ("  UNSETTLED" if v["unsettled"] else ""), flush=True)


def show_profile(sid, prof, top=30):
    print("\n%s, warm: functions by our instructions (inclusive, self)" % sid)
    for k, v in sorted(prof["incl"].items(), key=lambda kv: -kv[1])[:top]:
        print("  %9d %9d  %s" % (v, prof["self"].get(k, 0), k))
    print("  calls into the API:", ", ".join("%s %d" % kv for kv in sorted(prof["api"].items(), key=lambda kv: -kv[1])[:20]))


def show_alloc(sid, sites, r):
    """Every allocation site of the press and the observed frames, by run, net bytes first; with the
    measured totals, which the sites of each sum to."""
    for run, phase in ((1, "cold"), (2, "warm")):
        for label, metric in (("press", "press_alloc"), ("observe", "alloc")):
            mine = [s for s in sites if s["run"] == run and s["label"] == label and s["bytes"]]
            print("\n%s, %s %s: traced %d bytes, measured %d" % (sid, phase, label, sum(s["bytes"] for s in mine), r[phase][metric]))
            for s in mine:
                print("  %9d %6d  %s" % (s["bytes"], s["calls"], s["stack"]))


# Each frame of a startup: the milestones newly marked, whether background work waits, and the
# journal read's own instructions so far by phase. Read uncounted, after the frame.
STARTUP_WATCH = r"""
local alone = ...
local marks, seen = WC.Kept("Startup").marks, {}
local stats = WC.WorkStats
return function(frame)
    local new
    for k in pairs(marks) do
        if not seen[k] then seen[k] = true new = new or {} new[#new + 1] = k end
    end
    -- a frame profiled alone: split before it and after it
    if alone[frame + 1] then new = new or {} new[#new + 1] = "frame " .. frame end
    if alone[frame] then new = new or {} new[#new + 1] = "frame " .. frame .. " alone" end
    local r = HarvestChecklist.LoadLog.read
    local phases
    if r then
        phases = {}
        for name, p in pairs(r.phases) do phases[name] = p.ms end
    end
    -- the rows the open Compendium list holds
    local list = WowCompanionCompendium and WowCompanionCompendium.BookList
    local items = list and list.items and list.items()
    return {marks = new, split = new and table.concat(new, ", "), ran = stats.frames, steps = stats.steps,
        phases = phases, clock = debug.instructions(), rows = items and #items or 0}
end
"""
STARTUP_MILESTONES = ("Journal folded", "Pack claims ready", "Zone places found", "Compendium warm")
STARTUP_EVERY = 4096  # addon instructions between a startup profile's stack samples
STARTUP_LIMIT = 36000  # frames: ten minutes of the game's


def startup(sim, screen, profile, limit=STARTUP_LIMIT, alone=()):
    """Boot to every startup milestone with the given screen open from the first frame: the frames
    and their rows, the milestone frames and, with profile, the samples."""
    sim.s.script("_INPUT_LATENCY.Arm()")
    sim.s.call("size", size="medium")
    sim.s.call("mode", mode="controller")
    sim.s.script("local a = ... local alone = {} for _, f in ipairs(a.alone) do alone[f] = true end "
                 "_INPUT_LATENCY.Startup(assert(loadstring(a.watch))(alone), a)",
                 args=dict(watch=STARTUP_WATCH, profile=profile, every=STARTUP_EVERY, alone=list(alone)))
    sim.s.call("goto", screen=screen)
    frames = 0
    landed = {}
    while frames < limit and not all(m in landed for m in STARTUP_MILESTONES):
        sim.s.tick(frames=60)
        frames += 60
        for m in sim.s.script("local out = {} for k in pairs(WC.Kept('Startup').marks) do out[#out + 1] = k end return out") or []:
            landed.setdefault(m, frames)
    return sim.s.script("return _INPUT_LATENCY.Disarm()")


# Every global a save file sets, written back as the game writes SavedVariables at logout.
SAVE_WRITER = r"""
local names = ...
local out, n = {}, 0
local function put(s) n = n + 1 out[n] = s end
local function key(k)
    if type(k) == "string" then return ("[%q]"):format(k) end
    return ("[%.17g]"):format(k)
end
local function value(v)
    local t = type(v)
    if t == "string" then put(("%q"):format(v))
    elseif t == "number" then put(("%.17g"):format(v))
    elseif t == "boolean" then put(tostring(v))
    elseif t == "table" then
        put("{\n")
        for k, x in pairs(v) do
            local kt, xt = type(k), type(x)
            if (kt == "string" or kt == "number") and (xt == "string" or xt == "number" or xt == "boolean" or xt == "table") then
                put(key(k)) put(" = ") value(x) put(",\n")
            end
        end
        put("}")
    else put("nil") end
end
for _, name in ipairs(names) do
    put(name) put(" = ") value(_G[name]) put("\n")
end
return table.concat(out)
"""
# done: the checkpoint's write ended and the Compendium has no work left (what it solves, draws and
# keeps for the open page all finished), as a session ends after the player has looked a while
KEEPING = """local kept = HarvestChecklist.LoadLog.read and HarvestChecklist.LoadLog.read.kept
if kept and not (kept.ended or kept.error) then return false end
return next(HarvestChecklist.BookStore.jobs) == nil"""


# The journal as it stood when chunk `through` closed: later chunks and their manifest roots gone.
JOURNAL_THROUGH = r"""
local through = ...
local d, m = HarvestDB, HarvestDB.manifest
assert(through <= m.cut and m.roots[through], "the journal's manifest never reached that chunk")
for seq = through + 1, d.seq do
    if d.chunks[seq] then m.bytes = m.bytes - #d.chunks[seq] end
    d.chunks[seq], m.roots[seq] = nil, nil
end
d.seq, m.cut, m.root = through, through, m.roots[through]
"""


def journal_through(addons, saves, through, journal="Harvest.lua"):
    """Rewrite the copied journal save as it stood when chunk `through` closed."""
    path = next(p for p in saves if p.name == journal)
    s = Session(addons)
    try:
        s.script(path.read_text(encoding="utf-8", errors="replace"), name="@SavedVariables/" + journal)
        s.script(JOURNAL_THROUGH, args=through)
        path.write_text(s.script(SAVE_WRITER, args=["HarvestDB"]), encoding="utf-8")
    finally:
        s.close()


def logout(sim, addons, saves, out, journal="Harvest.lua"):
    """Run until the Compendium's work is done, log out, and write each addon's save (its .toc's
    SavedVariables, load-on-demand ones too) but the journal's into out as the game would: the next
    login reads an unchanged journal."""
    frames = 0
    while not sim.s.script(KEEPING):
        if frames >= STARTUP_LIMIT:
            sys.exit("the Compendium's work did not finish")
        sim.s.tick(frames=60)
        frames += 60
    sim.s.script("FIRE('PLAYER_LOGOUT')")
    from wowsim.boot import discover_companion_addons
    out.mkdir(parents=True, exist_ok=True)
    for path in saves:
        if path.name == journal:
            shutil.copyfile(path, out / path.name)
    present = "local names = ... local out = {} for _, n in ipairs(names) do if _G[n] ~= nil then out[#out + 1] = n end end return out"
    for name, spec in discover_companion_addons(addons, include_lod=True).items():
        if name + ".lua" == journal or not spec.saved_variables:
            continue
        names = sim.s.script(present, args=list(spec.saved_variables)) or []
        if names:
            (out / (name + ".lua")).write_text(sim.s.script(SAVE_WRITER, args=list(names)), encoding="utf-8")
    print("saves after %d more frames written to %s" % (frames, out))


def show_startup(out, top=40):
    per_frame = INSTR_PER_MS * 1000 / 60
    rows = [p for p in out["phases"] if p["name"] == "frame"]
    print("frames run: %d (%.1f s at 60 Hz)" % (len(rows), len(rows) / 60))
    work = 0
    marks = {}
    for i, r in enumerate(rows, 1):
        work += r["ours"]
        for m in (r.get("watch") or {}).get("marks") or []:
            marks[m] = (i, work)
    counts = [(r.get("watch") or {}).get("rows", 0) for r in rows]
    if counts:
        last = max(i for i in range(1, len(counts) + 1) if i == 1 or counts[i - 1] != counts[i - 2])
        marks["(the open list's last change: %d rows)" % counts[last - 1]] = (last, sum(r["ours"] for r in rows[:last]))
    for m, (i, w) in sorted(marks.items(), key=lambda kv: kv[1][0]):
        print("  %-36s frame %6d  %7.1f s  addon work %13d instr (%7.1f s of clock)" % (m, i, i / 60, w, w / INSTR_PER_MS / 1000))
    ready = marks.get("Journal folded", (len(rows), 0))[0]
    # the journal read's phases, by the instructions its own clock gave each up to every milestone
    last = {}
    for r in rows[:ready]:
        last = (r.get("watch") or {}).get("phases") or last
    print("\njournal read phases to ready (ms of instruction clock):")
    for name, ms in sorted(last.items(), key=lambda kv: -kv[1]):
        print("  %-24s %10.1f" % (name, ms))
    before = rows[:ready]
    total = sum(r["ours"] for r in before)
    read_ms = sum(last.values())
    print("\nto Journal folded: %d frames, addon work %.1f s of clock, the read's own %.1f s (%.0f%%)"
          % (ready, total / INSTR_PER_MS / 1000, read_ms / 1000, 100 * read_ms * INSTR_PER_MS / max(1, total)))
    buckets = [0, 0, 0, 0]
    for r in before:
        share = r["ours"] / per_frame
        buckets[0 if share < 0.1 else 1 if share < 0.18 else 2 if share < 0.5 else 3] += 1
    print("frames by addon work, share of a 60 Hz frame: <10%%: %d  10-18%%: %d  18-50%%: %d  >=50%%: %d"
          % tuple(buckets))
    clocks = [(r.get("watch") or {}).get("clock") for r in rows]
    if clocks and clocks[0] is not None:
        spans = [(1, marks.get("Journal folded", (len(rows),))[0])]
        for m in ("Pack claims ready", "Compendium warm", "Zone places found"):
            if m in marks:
                spans.append((spans[-1][1] + 1, marks[m][0]))
        print("clock (addon and simulator) and addon work by interval, ms a frame:")
        for a, b in spans:
            if b < a:
                continue
            clock = clocks[b - 1] - (clocks[a - 2] if a > 1 else clocks[0] - rows[0]["ours"])
            ours = sum(r["ours"] for r in rows[a - 1:b])
            n = b - a + 1
            print("  frames %5d-%5d: clock %.2f, addon %.2f, simulator %.2f" % (
                a, b, clock / n / INSTR_PER_MS, ours / n / INSTR_PER_MS, (clock - ours) / n / INSTR_PER_MS))
    heavy = sorted(range(len(rows)), key=lambda i: -rows[i]["ours"])[:5]
    print("heaviest frames:", ", ".join("%d (%.2f ms)" % (i + 1, rows[i]["ours"] / INSTR_PER_MS) for i in heavy))
    print("mean %.2f ms, max %.2f ms of addon work a frame" % (
        total / max(1, len(before)) / INSTR_PER_MS, max((r["ours"] for r in before), default=0) / INSTR_PER_MS))
    if out.get("profile"):
        parts, start = [], 1
        for p in out.get("profiles") or []:
            parts.append(("frames %d-%d, up to %s" % (start, p["upto"], p["label"]), p["profile"]))
            start = p["upto"] + 1
        parts.append(("frames %d-%d, the rest" % (start, len(rows)), out["profile"]))
        for title, prof in parts:
            total = sum(prof["self"].values())
            if not total:
                continue
            print("\n==== %s: %d sampled instructions" % (title, total))

            def table(head, data, n):
                print(head)
                for k, v in sorted(data.items(), key=lambda kv: -kv[1])[:n]:
                    print("  %13d %5.1f%%  %s" % (v, 100 * v / total, k))
            table("functions, inclusive", prof["incl"], top)
            table("functions, self", prof["self"], top // 2)
            table("lines, self", prof["lines"], top // 2)
            print("calls into the API:", ", ".join("%s %d" % kv for kv in sorted(prof["api"].items(), key=lambda kv: -kv[1])[:20]))


def main(argv, addons):
    parser = argparse.ArgumentParser()
    parser.add_argument("--saves", action="store_true")
    group = parser.add_mutually_exclusive_group()
    group.add_argument("--time", action="store_true")
    group.add_argument("--profile", action="store_true")
    group.add_argument("--alloc", action="store_true")
    parser.add_argument("--slice", type=int, metavar="FRAMES",
                        help="with --saves: FRAMES frames from boot, none over the scheduler's slice outside tools/slice_known.txt")
    parser.add_argument("--startup", nargs="?", const="compendium:home", metavar="SCREEN")
    parser.add_argument("--setup", metavar="LUA", help="with --startup: a chunk run right after boot, before the first frame")
    parser.add_argument("--frames", type=int, default=STARTUP_LIMIT, help="with --startup: at most this many frames")
    parser.add_argument("--alone", type=int, nargs="*", default=(), metavar="FRAME",
                        help="with --startup --profile: these frames each profiled on their own")
    parser.add_argument("--logout", metavar="DIR", type=Path, help="with --startup --saves: the saves written at logout")
    parser.add_argument("--saves-from", metavar="DIR", type=Path, help="the saves in DIR (a --logout's) for this PC's")
    parser.add_argument("--archive", metavar="DIR", type=Path, help="with --saves: this Harvest_Archive folder for the installed one")
    parser.add_argument("--journal-through", metavar="SEQ", type=int, help="with --saves: the journal as it was when chunk SEQ closed")
    parser.add_argument("--eval", metavar="LUA", help="with --startup: a chunk run once the milestones landed, its result printed")
    work_budget.base_option(parser)
    parser.add_argument("ids", nargs="*")
    args = parser.parse_args(argv)
    if args.slice is not None:
        if not args.saves:
            parser.error("--slice measures the saves' startup: give --saves")
        archive, build = installed_archive()
        folder, saves = copy_saves(addons)
        try:
            return check_slice(addons, saves, (args.archive or archive,), build, args.slice)
        finally:
            shutil.rmtree(folder, ignore_errors=True)
    ids = tuple(args.ids or SCENARIOS)
    unknown = set(ids) - SCENARIOS.keys()
    if unknown:
        parser.error("unknown scenario %s; known: %s" % (sorted(unknown), " ".join(SCENARIOS)))
    if args.base and args.time:
        parser.error("--time measures wall time, which no base measurement records")
    saves, extra, build = (), (), None
    if args.logout and not (args.startup and args.saves):
        parser.error("--logout writes the saves a --startup --saves ran on")
    if args.saves_from and not args.saves:
        parser.error("--saves-from stands in for this PC's saves: give --saves")
    if args.saves:
        archive, build = installed_archive()
        extra = (args.archive or archive,)
        if args.saves_from:
            folder = Path(tempfile.mkdtemp(prefix="input_latency_saves_"))
            for p in args.saves_from.glob("*.lua"):
                shutil.copyfile(p, folder / p.name)
            saves = sorted(folder.glob("*.lua"))
        else:
            folder, saves = copy_saves(addons)
        if args.journal_through:
            journal_through(addons, saves, args.journal_through)
    sim = None
    try:
        if args.base:
            base = work_budget.commit(args.base)
            _, before = reference(base, ids, saves, extra, build)
        if args.startup:
            sim = Sim(addons, saves, extra=extra, build=build)
            if args.setup:
                sim.s.script(args.setup)
            show_startup(startup(sim, args.startup, args.profile, args.frames, args.alone))
            if args.eval:
                print(json.dumps(sim.s.script(args.eval), indent=1, sort_keys=True))
            if args.logout:
                logout(sim, addons, saves, args.logout)
            return
        sim = Sim(addons, saves, counting=not args.time, extra=extra, build=build, snapshot=True)
        if args.time:
            for sid in ids:
                ms = [scenario(sid, addons, saves, counting=False, extra=extra, build=build, sim=sim)["warm"]["ms"] for _ in range(5)]
                print("%-32s warm press %.2f ms median of 5 (%.2f..%.2f)" % (sid, statistics.median(ms), min(ms), max(ms)))
            return
        print(HEAD)
        failed, changes = [], []
        for sid in ids:
            try:
                r = scenario(sid, addons, saves, profile=args.profile, extra=extra, build=build, alloc=args.alloc, sim=sim)
            except RuntimeError as e:
                failed.append(sid)
                print("%-32s failed: %s" % (sid, str(e).splitlines()[0][:300]), flush=True)
                continue
            rows(sid, r)
            if args.profile:
                show_profile(sid, r["profile"])
            if args.alloc:
                show_alloc(sid, r["alloc"], r)
            if args.base:
                changes += [v for phase in ("cold", "warm") for v in verdicts(sid, phase, r[phase], before[sid][phase])]
        if args.base:
            print("\ncompared to %s:" % base)
            print("\n".join(changes) if changes else "no increase and no changed screen")
        if failed:
            sys.exit("%d inputs failed: %s" % (len(failed), " ".join(failed)))
    except ValueError as e:
        sys.exit(str(e))
    finally:
        if sim is not None:
            sim.close()
        if saves:
            shutil.rmtree(folder, ignore_errors=True)


if __name__ == "__main__":
    main(sys.argv[1:], extract(working_tree()))
