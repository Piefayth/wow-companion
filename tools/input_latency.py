"""How much Lua work each navigation input of the Companion window costs, measured offline in
WoWSim's native Lua 5.1 (crates/wowsim-core) on the rich fixtures or a copy of the player's saves.

    python -I tools/guard.py tools/input_latency.py [ID...]          today's numbers, cold and warm
    python -I tools/guard.py tools/input_latency.py --profile ID     the functions an input runs
    python -I tools/guard.py tools/input_latency.py --saves [ID...]  on a copy of this PC's saves
    python -I tools/guard.py tools/input_latency.py --time [ID...]   wall milliseconds, no counting
    python -I tools/guard.py tools/input_latency.py --record [ID...] record the baseline, deliberately

An input is one scenario: a fresh simulator booted, a screen opened through the session's own
Navigate, 120 frames to settle, then the input (a pad button through its WCWin* binding button, a
click or wheel at a frame's centre), OBSERVE frames after it, then REFERENCE frames of the screen
it leaves standing. Each scenario runs twice in its process: cold (the first time) and warm (the
same setup and input again). What is counted (tools/input_latency.lua) is the same for the same code
and data but for one thing the simulator does not hold still: where its heap lies, which differs per
process (Windows places it; measured with ASLR off and a private heap too). Our code walks some
tables keyed by tables or functions, whose order follows their addresses, so a few counts move by a
few events from one process to the next (a press by up to about a thousand instructions):

    press   our instructions in the input's own dispatches: the frame the press lands in
    api     calls from our code into the game's API (C functions and the simulator's widget Lua;
            Lua's own library not counted) in those dispatches
    settle  frames until what the player sees stops changing: the last frame in which any shown
            frame or region of our window, its panel, the tooltip or an open menu moved, resized,
            faded, recoloured or changed its words or art (ScreenState); the simulator's input op
            runs 3 frames after a press, so a result shown within them reads 3
    after   our instructions in the frames up to settle beyond the standing screen's own a frame
    alloc   bytes our code allocated in the press and, beyond the standing screen's, up to settle
    steady  our instructions a frame on the screen the input leaves standing (the median frame of
            REFERENCE: work every frame does, never a timer's occasional one)

The baseline (tools/input_latency_baseline.json) holds each value from RUNS fresh processes. A
metric's noise is the widest spread (highest less lowest) any scenario's runs showed for it, cold or
warm: that movement comes from the simulator, not the input, so every input of the metric gets it.
tools/test_input_latency.py fails a value above its recorded highest by more than the noise (a
slowdown) or below its lowest by more (a gain, to be recorded with --record, so the baseline only
falls).
"""
from __future__ import annotations

import json
import os
import shutil
import statistics
import sys
import tempfile
from pathlib import Path

TOOLS = Path(__file__).resolve().parent
if str(TOOLS) not in sys.path:
    sys.path.insert(0, str(TOOLS))

from wowsim.native import Session  # noqa: E402

BASELINE = TOOLS / "input_latency_baseline.json"
PROBE = TOOLS / "input_latency.lua"
RUNS = 5
SETTLE = 120
# frames watched after an input (2 s at 60 a second): a screen still changing at the last is
# reported unsettled and fails the gate; the longest settle recorded is well inside it
OBSERVE = 120
# frames of the standing screen after those, whose median frame is its steady work
REFERENCE = 60
METRICS = ("press", "api", "alloc", "after", "settle", "steady")


def pad(button, hold=0.0):
    return {"op": "pad", "button": button, "hold_s": hold}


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
-- the largest shown frame of the window that takes the mouse wheel
function WheelArea()
    local best, area = nil, 0
    local function walk(f)
        if not f:IsVisible() then return end
        if f:GetScript("OnMouseWheel") then
            local w, h = f:GetSize()
            if w * h > area then best, area = f, w * h end
        end
        for _, c in ipairs({ f:GetChildren() }) do walk(c) end
    end
    walk(WowCompanionLog)
    return assert(best, "no wheel area")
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

    def __init__(self, saves=(), counting=True, rate=None):
        self.s = Session()
        self.s.script("local a = ... _INPUT_LATENCY_OFF = a[1] _INPUT_LATENCY_RATE = tonumber(a[2])",
                      args=[not counting, rate or 0])
        self.s.script(PROBE.read_text(encoding="utf-8"), name="@input_latency.lua")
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
        if op["op"] == "pad":
            self.s.call("pad", button=op["button"], hold_s=op["hold_s"])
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
        "steady": round(steady),
        "unsettled": settle >= OBSERVE,
        "ms": sum(p["ms"] for p in press),
    }


def rate():
    """The clock's instructions a millisecond: the baseline's, so every run reads the same clock;
    measured on this PC (Rate in the probe) when there is none or it is being recorded."""
    if BASELINE.exists():
        return json.loads(BASELINE.read_text(encoding="utf-8"))["rate"]
    return measure_rate()


def measure_rate():
    sim = Sim(counting=False)
    try:
        return sim.s.script("return _INPUT_LATENCY.Rate()")
    finally:
        sim.close()


def scenario(sid, saves=(), counting=True, profile=False, clock=None):
    """Cold then warm for one scenario, each a summary; with profile, the warm input's functions."""
    mode, screen, setup, ops, *fixtures = SCENARIOS[sid]
    sim = Sim(saves, counting, clock or rate())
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


def record(ids):
    """The scenarios named RUNS times each, each run a fresh process, into the baseline, written after
    each so a long recording can be done a few at a time. The clock keeps the baseline's rate; with
    no baseline (delete it to measure the rate again) it is measured now. Scenarios no longer
    defined leave it."""
    data = json.loads(BASELINE.read_text(encoding="utf-8")) if BASELINE.exists() else None
    if not data or (data["runs"], data["observe"], data["reference"]) != (RUNS, OBSERVE, REFERENCE):
        data = {"runs": RUNS, "observe": OBSERVE, "reference": REFERENCE,
                "rate": data["rate"] if data else measure_rate(), "scenarios": {}}
    kept = data["scenarios"]
    for sid in list(kept):
        if sid not in SCENARIOS:
            del kept[sid]
    for sid in ids:
        rs = [scenario(sid, clock=data["rate"]) for _ in range(RUNS)]
        kept[sid] = {phase: {m: [r[phase][m] for r in rs] for m in METRICS} for phase in ("cold", "warm")}
        BASELINE.write_text(json.dumps(data, indent=1, sort_keys=True) + "\n", encoding="utf-8")
        print("recorded", sid, flush=True)


def noise(scenarios):
    """Each metric's widest spread over every scenario's recorded runs, cold and warm."""
    return {m: max(max(v[phase][m]) - min(v[phase][m]) for v in scenarios.values() for phase in ("cold", "warm"))
            for m in METRICS}


def compare(sid, phase, metric, value, recorded, margin):
    """None when value is within the recorded runs' range widened by the metric's noise; else the verdict."""
    low, high = min(recorded), max(recorded)
    if value > high + margin:
        return "slower: %s %s %s %d, recorded %d..%d, noise %d" % (sid, phase, metric, value, low, high, margin)
    if value < low - margin:
        return "faster: %s %s %s %d, recorded %d..%d, noise %d (record the gain: --record)" % (
            sid, phase, metric, value, low, high, margin)
    return None


HEAD = "%-32s %5s " % ("input", "") + " ".join("%9s" % m for m in METRICS)


def rows(sid, r):
    for phase in ("cold", "warm"):
        v = r[phase]
        print("%-32s %5s " % (sid if phase == "cold" else "", phase)
              + " ".join("%9d" % v[m] for m in METRICS) + ("  UNSETTLED" if v["unsettled"] else ""), flush=True)


def show_profile(sid, prof, top=30):
    print("\n%s, warm: functions by our instructions (inclusive, self)" % sid)
    for k, v in sorted(prof["incl"].items(), key=lambda kv: -kv[1])[:top]:
        print("  %9d %9d  %s" % (v, prof["self"].get(k, 0), k))
    print("  calls into the API:", ", ".join("%s %d" % kv for kv in sorted(prof["api"].items(), key=lambda kv: -kv[1])[:20]))


def main(argv):
    args = [a for a in argv if not a.startswith("--")]
    flags = {a for a in argv if a.startswith("--")}
    unknown = [a for a in args if a not in SCENARIOS]
    if unknown:
        sys.exit("unknown scenario %s; known: %s" % (unknown, " ".join(SCENARIOS)))
    ids = args or list(SCENARIOS)
    if "--record" in flags:
        record(ids)
        return
    saves = ()
    if "--saves" in flags:
        folder, saves = copy_saves()
    try:
        if "--time" in flags:
            for sid in ids:
                ms = [scenario(sid, saves, counting=False)["warm"]["ms"] for _ in range(5)]
                print("%-32s warm press %.2f ms median of 5 (%.2f..%.2f)" % (sid, statistics.median(ms), min(ms), max(ms)))
            return
        print(HEAD)
        failed = []
        for sid in ids:
            try:
                r = scenario(sid, saves, profile="--profile" in flags)
            except RuntimeError as e:
                failed.append(sid)
                print("%-32s failed: %s" % (sid, str(e).splitlines()[0][:300]), flush=True)
                continue
            rows(sid, r)
            if "--profile" in flags:
                show_profile(sid, r["profile"])
        if failed:
            sys.exit("%d inputs failed: %s" % (len(failed), " ".join(failed)))
    finally:
        if saves:
            shutil.rmtree(folder, ignore_errors=True)


if __name__ == "__main__":
    main(sys.argv[1:])
