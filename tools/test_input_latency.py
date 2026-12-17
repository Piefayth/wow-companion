"""Compare each navigation input to the base addon under the same native simulator and probe."""
import hashlib
import json
import subprocess
import sys
import tempfile
from concurrent.futures import ThreadPoolExecutor
from functools import partial
from pathlib import Path
from unittest.mock import Mock

sys.path.insert(0, str(Path(__file__).resolve().parent))
import guard
import input_latency as il
import work_budget
from wowsim import native

CACHE = native.ROOT / "target" / "input-latency"


def cache_key(tree):
    # The executable includes the simulator's Lua, rich fixtures and VM.
    binary = native.executable()
    pack = native.PACK.parent
    files = [binary, Path(native.__file__), Path(__file__), Path(il.__file__),
             native.PACK, pack / "maps.tsv", *sorted((pack / "fonts").glob("*")),
             *sorted((pack / "atlases").glob("*.png")), *sorted((pack / "textures").glob("*.png"))]
    symbols = Path(r"C:\Windows\Fonts\seguisym.ttf")
    if symbols.is_file():
        files.append(symbols)
    key = hashlib.sha256(f"{tree}:{il.INSTR_PER_MS}".encode())
    for path in files:
        key.update(path.as_posix().encode() + b"\0")
        key.update(hashlib.sha256(path.read_bytes()).digest())
    return key.hexdigest()


def measure(addons):
    with ThreadPoolExecutor(guard.workers()) as pool:
        runs = pool.map(partial(il.scenario, addons=addons), il.SCENARIOS)
        return dict(zip(il.SCENARIOS, runs))


def reference(commit):
    tree = work_budget.git("rev-parse", commit + ":addon")
    path = CACHE / (cache_key(tree) + ".json")
    with guard.produce(path) as stage:
        if stage:
            with tempfile.TemporaryDirectory(dir=CACHE) as tmp:
                archive = Path(tmp) / "addon.tar"
                work_budget.git("archive", "--format=tar", "--output=" + str(archive), tree)
                subprocess.run(["tar", "-xf", archive, "-C", tmp], check=True)
                stage.write(json.dumps(measure(Path(tmp))).encode())
    return json.loads(path.read_bytes())


def verdicts(sid, phase, head, before):
    if head["observe"] != before["observe"]:
        raise ValueError(f"{sid} {phase} observation intervals differ")
    if head["unsettled"]:
        yield f"unsettled: {sid} {phase} changed at frame {head['settle']} (limit {head['observe']} frames)"
    for metric in il.METRICS:
        if head[metric] > before[metric]:
            yield f"slower: {sid} {phase} {metric} {before[metric]} -> {head[metric]}"


def test_every_input():
    commit = work_budget.base()
    print("comparing inputs to", commit, flush=True)
    before = reference(commit)
    head = measure(native.ROOT / "addon")
    failed = [v for sid in il.SCENARIOS for phase in ("cold", "warm")
              for v in verdicts(sid, phase, head[sid][phase], before[sid][phase])]
    assert not failed, "\n".join(failed)


def test_setup_only_settles_at_boundaries():
    """Sim.open() settles after navigation, explicit WAITs and once after setup, not per step."""
    sim = il.Sim.__new__(il.Sim)
    sim.s = Mock(spec=native.Session)
    sim.open("controller", "counter:front", [il.pad("DOWN")] * 4)
    assert sim.s.settle.call_count == 2
    sim.s.reset_mock()
    sim.open("controller", "counter:buy", il.TRADE_GOODS)
    assert sim.s.settle.call_count == 3


def test_full_bag_sell_and_broad_home_search():
    """Coverage guards: house.sell opens Sell on FULL_BAG and home.search measures broad 'f'."""
    assert il.FULL_BAG in il.SCENARIOS["house.sell"], "house.sell must exercise FULL_BAG"
    assert il.SCENARIOS["home.search"][3] == [il.key("f")], "home.search must measure broad 'f'"


def test_fixed_intervals():
    def trace(work, *, settle=2, press_bytes=0, frame_bytes=0, idle_bytes=0, last_idle=0, api=0, blocks=0):
        phases = [dict(name="press", ours=0, api=1, blocks=0, bytes=press_bytes, ms=0)]
        phases.extend(dict(name="frame", ours=n, blocks=blocks, api=api, bytes=0) for n in work)
        phases[-1]["bytes"] = frame_bytes
        phases.extend(dict(name="frame", ours=0, blocks=blocks, api=api, bytes=idle_bytes) for _ in range(il.REFERENCE))
        phases[-1]["ours"] = last_idle
        return il.summarise(dict(phases=phases, settle=settle, observe=len(work)))

    def compare(head, before):
        return list(verdicts("case", "cold", head, before))

    spread = trace([110, 110, 10, 10, 10])
    spike = trace([190, 30, 10, 10, 10])
    assert compare(spike, spread) == ["slower: case cold peak 110 -> 190"]
    post = trace([110, 110, 10, 60, 10])
    assert compare(post, spread) == ["slower: case cold after 250 -> 300"]
    assert not compare(spread, post)

    work = [1, 1, 1]
    for field, suffix in (("api", "api"), ("blocks", "c")):
        assert compare(trace(work, **{field: 1}), trace(work)) == [
            f"slower: case cold after_{suffix} 0 -> {len(work)}",
            f"slower: case cold peak_{suffix} 0 -> 1",
            f"slower: case cold steady_{suffix} 0 -> {il.REFERENCE}",
        ]
    # Moving a single byte between intervals must charge its destination.
    press = trace(work, press_bytes=1)
    last = trace(work, frame_bytes=1)
    idle = trace(work, idle_bytes=1)
    assert compare(last, press) == ["slower: case cold alloc 0 -> 1"]
    assert compare(press, last) == ["slower: case cold press_alloc 0 -> 1"]
    assert compare(idle, last) == [f"slower: case cold steady_alloc 0 -> {il.REFERENCE}"]
    busy = trace(work, last_idle=1)
    assert compare(busy, trace(work)) == ["slower: case cold steady 0 -> 1"]
    assert not compare(trace(work), busy)
    assert not compare(trace(work), idle)

    limit = il.BROAD_OBSERVE
    unsettled = trace([0] * limit, settle=limit)
    assert compare(unsettled, unsettled) == [
        f"unsettled: case cold changed at frame {limit} (limit {limit} frames)"
    ]


def test_a_planted_slowdown_fails_the_gate():
    sid = "tab.r1.compendium-counter"
    mode, screen, setup, ops, *_ = il.SCENARIOS[sid]
    sim = il.Sim()
    try:
        sim.s.script("""
            local select = WowCompanionLog.SelectTab
            WowCompanionLog.SelectTab = function(...) return select(...) end
        """, name="@WowCompanion_Window/Planted.lua")
        sim.open(mode, screen, setup)
        slowed = il.summarise(sim.measure(ops))
    finally:
        sim.close()
    clean = il.scenario(sid)["cold"]
    assert any("cold press" in v for v in verdicts(sid, "cold", slowed, clean))


# Matched hooks from the gate review. Install after setup so OnUpdate 1 belongs
# to the input. The coroutine has already yielded once before counting starts.
PLANT = """
local plan = ...
local function sum()
    local s = 0
    for i = 1, plan.iterations do s = s + i end
    return s
end
local co = coroutine.create(function()
    while true do coroutine.yield(sum()) end
end)
assert(coroutine.resume(co))
local function work()
    if plan.entries then
        local t = {}
        for i = 1, plan.entries do t[i] = i end
    elseif plan.resume then
        assert(coroutine.resume(co))
    else
        sum()
    end
end
local select = WowCompanionLog.SelectTab
WowCompanionLog.SelectTab = function(...)
    if plan.press then work() end
    return select(...)
end
local n = 0
local child = CreateFrame("Frame", nil, WowCompanionLog)
child:SetAllPoints()
child:SetScript("OnUpdate", function()
    n = n + 1
    if n == plan.paint then child:SetAlpha(0.5) end
    if n == plan.frame or (n > 3 and (plan.every or n % 3 == 0 and plan.third)) then work() end
end)
"""


def planted(*, mouse=False, paint=3, iterations=3000, **plan):
    sid = "mouse.row.counter-front" if mouse else "tab.r1.compendium-counter"
    mode, screen, setup, ops, *_ = il.SCENARIOS[sid]
    sim = il.Sim()
    try:
        sim.open(mode, screen, setup)
        if mouse:
            sim.measure(ops)
            sim.open(mode, screen, setup)
        sim.s.script(PLANT, name="@WowCompanion_Window/Planted.lua",
                     args=dict(plan, paint=paint, iterations=iterations))
        return il.summarise(sim.measure(ops))
    finally:
        sim.close()


def test_planted_regressions():
    iterations = 5000
    cases = {
        "clean": {},
        "late": dict(paint=10),
        "masked": dict(frame=2, iterations=1100),
        "press": dict(press=True),
        "press_co": dict(press=True, resume=True),
        "frame2": dict(frame=2),
        "frame2_co": dict(frame=2, resume=True),
        "frame4": dict(frame=4),
        "frame4_co": dict(frame=4, resume=True),
        "small": dict(frame=2, entries=32),
        "large": dict(frame=4, entries=8192),
        "every": dict(every=True, iterations=2000),
        "third": dict(third=True, iterations=2000),
        "mouse": dict(mouse=True, paint=False),
        "filled": dict(mouse=True, paint=False, frame=1, entries=100000),
    }
    for metric, location in (("press", dict(press=True)), ("after", dict(frame=4))):
        cases[metric + "_empty"] = dict(location, resume=True, iterations=0)
        cases[metric + "_full"] = dict(location, resume=True, iterations=iterations)
    with ThreadPoolExecutor(guard.workers()) as pool:
        results = dict(zip(cases, pool.map(lambda plan: planted(**plan), cases.values())))

    def check(name, before, *required):
        failures = list(verdicts(name, "plant", results[name], results[before]))
        if not required:
            assert not failures, failures
        for metric in required:
            assert any(f"plant {metric} " in v for v in failures), (name, before, metric, failures)

    assert (results["clean"]["settle"], results["late"]["settle"]) == (3, 10)
    check("clean", "late")
    check("masked", "late", "after")
    check("small", "clean", "alloc")
    check("late", "small", "settle")
    check("large", "clean", "alloc")
    check("press", "clean", "press")
    check("press_co", "clean", "press")
    for name in ("frame2", "frame4"):
        check(name, "clean", "after")
        check(name, "press", "after")
        check(name + "_co", "clean", "after")

    # ADD and FORLOOP each execute once per extra iteration in Lua 5.1.
    for metric in ("press", "after"):
        full, empty = metric + "_full", metric + "_empty"
        assert results[full][metric] - results[empty][metric] == 2 * iterations
        check(full, empty, metric)
    for cadence in ("every", "third"):
        check(cadence, "clean", "steady")
        check("clean", cadence)

    assert results["mouse"]["settle"] == results["filled"]["settle"] == 0
    check("filled", "mouse", "after", "alloc", "peak")


if __name__ == "__main__":
    test_setup_only_settles_at_boundaries()
    test_full_bag_sell_and_broad_home_search()
    test_fixed_intervals()
    test_a_planted_slowdown_fails_the_gate()
    test_planted_regressions()
    test_every_input()
