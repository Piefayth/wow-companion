"""Compare each navigation input to the base addon under the same native simulator and probe."""
import hashlib
import json
import subprocess
import sys
import tempfile
from concurrent.futures import ThreadPoolExecutor
from functools import partial
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import guard
import input_latency as il
import work_budget
from wowsim import native

CACHE = native.ROOT / "target" / "input-latency"


def git(*args):
    return work_budget.git(*args, root=native.ROOT)


def base():
    return work_budget.base(native.ROOT)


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
    tree = git("rev-parse", commit + ":addon")
    path = CACHE / (cache_key(tree) + ".json")
    with guard.produce(path) as stage:
        if stage:
            with tempfile.TemporaryDirectory(dir=CACHE) as tmp:
                archive = Path(tmp) / "addon.tar"
                git("archive", "--format=tar", "--output=" + str(archive), tree)
                subprocess.run(["tar", "-xf", archive, "-C", tmp], check=True)
                stage.write(json.dumps(measure(Path(tmp))).encode())
    return json.loads(path.read_bytes())


def verdicts(sid, phase, head, before):
    if head["unsettled"]:
        yield f"unsettled: {sid} {phase} still changing after {head.get('observe', il.OBSERVE)} frames"
    for metric in il.METRICS:
        if head[metric] > before[metric]:
            yield f"slower: {sid} {phase} {metric} {before[metric]} -> {head[metric]}"


def test_every_input():
    commit = base()
    print("comparing inputs to", commit, flush=True)
    before = reference(commit)
    head = measure(native.ROOT / "addon")
    failed = [v for sid in il.SCENARIOS for phase in ("cold", "warm")
              for v in verdicts(sid, phase, head[sid][phase], before[sid][phase])]
    assert not failed, "\n".join(failed)


def test_setup_only_settles_at_boundaries():
    """Sim.open() settles after navigation, explicit WAITs and once after setup, not per step."""
    ticks = []

    class FakeSession:
        def call(self, *_, **__):
            pass

        def script(self, *_, **__):
            pass

        def tick(self, frames=1):
            ticks.append(frames)

    sim = il.Sim.__new__(il.Sim)
    sim.s = FakeSession()
    sim.run = lambda op: None
    sim.open("controller", "counter:front", [il.pad("DOWN")] * 4)
    assert ticks == [il.SETTLE, il.SETTLE], f"expected 2 settles for 4 cursor steps, got {ticks}"
    ticks.clear()
    sim.open("controller", "counter:buy", il.TRADE_GOODS)
    assert ticks == [il.SETTLE, il.SETTLE, il.SETTLE], f"expected 3 settles for TRADE_GOODS, got {ticks}"


def test_full_bag_sell_and_broad_home_search():
    """Coverage guards: house.sell opens Sell on FULL_BAG and home.search measures broad 'f'."""
    assert il.FULL_BAG in il.SCENARIOS["house.sell"], "house.sell must exercise FULL_BAG"
    assert il.SCENARIOS["home.search"][3] == [il.key("f")], "home.search must measure broad 'f'"


def test_verdicts_catch_peak_concentration_post_settle_work_and_observe_limit():
    """peak catches single-frame concentration; after catches post-settle work; observe reports actual limit."""
    def make_out(frame_ours, states, observe=10):
        phases = [{"name": "press", "ours": 100, "api": 1, "bytes": 0, "ms": 0}]
        phases += [{"name": "frame", "ours": v, "api": 0, "bytes": 0, "ms": 0} for v in frame_ours]
        phases += [{"name": "frame", "ours": 10, "api": 0, "bytes": 0, "ms": 0} for _ in range(5)]
        return {"phases": phases, "before": 0, "states": states, "observe": observe}

    # Same total work (200) and same settle (2), concentrated into 1 frame vs spread across 2 frames.
    spread = il.summarise(make_out([110, 110, 10, 10, 10], {1: 1, 2: 2, 3: 2, 4: 2, 5: 2}, observe=5))
    spiked = il.summarise(make_out([190, 30, 10, 10, 10], {1: 1, 2: 2, 3: 2, 4: 2, 5: 2}, observe=5))
    assert spread["after"] == spiked["after"] and spread["settle"] == spiked["settle"]
    assert any("cold peak" in v for v in verdicts("case", "cold", spiked, spread))

    # One-off post-settle work (smaller than peak) after settle frame 2.
    post = il.summarise(make_out([110, 110, 10, 60, 10], {1: 1, 2: 2, 3: 2, 4: 2, 5: 2}, observe=5))
    assert post["peak"] == spread["peak"] and post["steady"] == spread["steady"]
    assert any("cold after" in v for v in verdicts("case", "cold", post, spread))

    # Unsettled message reports the scenario's actual observe window (e.g., 720, not 120).
    unsettled_out = il.summarise(make_out([10] * 720, {720: 1}, observe=il.BROAD_OBSERVE))
    msgs = list(verdicts("home.search", "cold", unsettled_out, spread))
    assert any(f"after {il.BROAD_OBSERVE} frames" in v for v in msgs), msgs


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
    test_verdicts_catch_peak_concentration_post_settle_work_and_observe_limit()
    test_every_input()
    test_a_planted_slowdown_fails_the_gate()
    test_planted_slowdown_in_preexisting_coroutine_fails_the_gate()
