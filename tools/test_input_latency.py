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
    files = [binary, Path(native.__file__), Path(__file__), Path(il.__file__), il.PROBE,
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
    def trace(work, *, settle=2, press_bytes=0, frame_bytes=0, idle=0, idle_bytes=0):
        phases = [dict(name="press", ours=0, api=1, bytes=press_bytes, ms=0)]
        phases.extend(dict(name="frame", ours=n, bytes=0) for n in work)
        phases[-1]["bytes"] = frame_bytes
        phases.extend(dict(name="frame", ours=idle, bytes=idle_bytes) for _ in range(il.REFERENCE))
        return il.summarise(dict(phases=phases, settle=settle, observe=len(work)))

    def compare(head, before):
        return list(verdicts("case", "cold", head, before))

    spread = trace([110, 110, 10, 10, 10])
    spike = trace([190, 30, 10, 10, 10])
    assert compare(spike, spread) == ["slower: case cold peak 110 -> 190"]
    post = trace([110, 110, 10, 60, 10])
    assert compare(post, spread) == ["slower: case cold after 250 -> 300"]
    assert not compare(spread, post)

    # Moving a single byte between intervals must charge its destination.
    work = [1, 1, 1]
    press = trace(work, press_bytes=1)
    last = trace(work, frame_bytes=1)
    idle = trace(work, idle_bytes=1)
    assert compare(last, press) == ["slower: case cold alloc 0 -> 1"]
    assert compare(press, last) == ["slower: case cold press_alloc 0 -> 1"]
    assert compare(idle, last) == [f"slower: case cold steady_alloc 0 -> {il.REFERENCE}"]
    assert not compare(trace(work), trace(work, idle=1, idle_bytes=1))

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


def test_planted_slowdown_in_preexisting_coroutine_fails_the_gate():
    """A coroutine created during setup (disarmed) must still charge measured addon instructions."""
    sid = "tab.r1.compendium-counter"
    mode, screen, setup, ops, *_ = il.SCENARIOS[sid]

    def run_with_work(iterations):
        sim = il.Sim()
        try:
            sim.s.script("""
                local iterations = ...
                local co = coroutine.create(function()
                    while true do
                        local s = 0
                        for i = 1, iterations do s = s + i end
                        coroutine.yield(s)
                    end
                end)
                -- Resume once during setup while counter is disarmed.
                assert(coroutine.resume(co))
                local select = WowCompanionLog.SelectTab
                WowCompanionLog.SelectTab = function(...)
                    assert(coroutine.resume(co))
                    return select(...)
                end
            """, name="@WowCompanion_Window/PlantedCoroutine.lua", args=iterations)
            sim.open(mode, screen, setup)
            return il.summarise(sim.measure(ops))
        finally:
            sim.close()

    base_co = run_with_work(0)
    slow_co = run_with_work(5000)
    clean = il.scenario(sid)["cold"]
    # 5,000 iterations of the coroutine loop add >= 10,000 addon instructions on top of the wrapper.
    assert slow_co["press"] - base_co["press"] >= 10000, (base_co["press"], slow_co["press"])
    assert any("cold press" in v for v in verdicts(sid, "cold", slow_co, clean))


if __name__ == "__main__":
    test_setup_only_settles_at_boundaries()
    test_full_bag_sell_and_broad_home_search()
    test_fixed_intervals()
    test_every_input()
    test_a_planted_slowdown_fails_the_gate()
    test_planted_slowdown_in_preexisting_coroutine_fails_the_gate()
