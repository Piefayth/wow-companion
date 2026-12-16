"""Compare each navigation input to the base addon under the same native simulator and probe."""
import hashlib
import json
import random
import subprocess
import sys
import tempfile
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import guard
import input_latency as il
from wowsim import native

SHARED = "probe-windows-findings"
CACHE = native.ROOT / "target" / "input-latency"


def git(*args):
    return subprocess.check_output(["git", *args], cwd=native.ROOT, text=True).strip()


def base():
    if git("branch", "--show-current") == SHARED:
        return git("rev-parse", "HEAD^1")
    return git("merge-base", "HEAD", "refs/heads/" + SHARED)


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
    key = hashlib.sha256(tree.encode())
    for path in files:
        key.update(path.as_posix().encode() + b"\0")
        key.update(hashlib.sha256(path.read_bytes()).digest())
    return key.hexdigest()


def measure(addons):
    workers = guard.workers()
    buckets = [[] for _ in range(workers)]
    for i, sid in enumerate(il.SCENARIOS):
        buckets[i % workers].append(sid)

    def run_bucket(sids):
        if not sids:
            return {}
        sim = il.Sim(addons=addons, snapshot=True)
        try:
            return {sid: il.scenario(sid, addons=addons, sim=sim) for sid in sids}
        finally:
            sim.close()

    with ThreadPoolExecutor(workers) as pool:
        merged = {}
        for part in pool.map(run_bucket, buckets):
            merged.update(part)
        return {sid: merged[sid] for sid in il.SCENARIOS}


def measure_raw(sid, addons=native.ROOT / "addon", sim=None):
    """Run cold and warm for one scenario, returning every frame's raw phases, states, and summary."""
    mode, screen, setup, ops, *fixtures = il.SCENARIOS[sid]
    owned = sim is None
    if owned:
        sim = il.Sim(addons=addons, snapshot=False)
    else:
        sim.reset()
    try:
        for fixture in fixtures:
            sim.s.script(fixture)
        result = {}
        for phase in ("cold", "warm"):
            sim.open(mode, screen, setup)
            out = sim.measure(ops)
            result[phase] = {
                "summary": il.summarise(out),
                "before": out["before"],
                "states": out["states"],
                "phases": [
                    {k: p[k] for k in ("name", "ours", "api", "bytes")}
                    for p in out["phases"]
                ],
            }
        return result
    finally:
        if owned:
            sim.close()


_PLANT_LEAKS_LUA = r"""
    -- 1. Distort _G hash table past rehash boundaries (table layout / lastfree / iteration order).
    for i = 1, 400 do _G["__LEAK_GROW_" .. i] = i end
    for i = 1, 400 do _G["__LEAK_GROW_" .. i] = nil end
    -- 2. Non-table type metatables in G(L)->mt[].
    debug.setmetatable(0, { __index = { leak_num = true } })
    debug.setmetatable(nil, { __index = { leak_nil = true } })
    debug.setmetatable(true, { __index = { leak_bool = true } })
    debug.setmetatable(function() end, { __index = { leak_fn = true } })
    getmetatable("").leak_str = true
    -- 3. Registry named key, integer luaL_ref slot, and live suspended coroutine.
    local reg = debug.getregistry()
    reg.PLANTED_REG_KEY = "leak"
    reg[987654] = "ref_leak"
    local co = coroutine.create(function() coroutine.yield("alive") end)
    coroutine.resume(co)
    reg.PLANTED_REG_CO = co
    -- 4. math.random state.
    math.randomseed(424242)
    for i = 1, 25 do math.random() end
    -- 5. GC accounting & stopped state.
    collectgarbage("stop")
    local junk = {}
    for i = 1, 2000 do junk[i] = { k = "j" .. i } end
"""

_ASSERT_CLEAN_LUA = r"""
    assert(debug.getmetatable(0) == nil, "number metatable survived restore")
    assert(debug.getmetatable(nil) == nil, "nil metatable survived restore")
    assert(debug.getmetatable(true) == nil, "boolean metatable survived restore")
    assert(debug.getmetatable(function() end) == nil, "function metatable survived restore")
    assert(getmetatable("").leak_str == nil, "string metatable entry survived restore")
    local reg = debug.getregistry()
    assert(reg.PLANTED_REG_KEY == nil, "named registry key survived restore")
    assert(reg[987654] == nil, "integer registry slot survived restore")
    assert(reg.PLANTED_REG_CO == nil, "registry coroutine survived restore")
"""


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
        yield f"unsettled: {sid} {phase} still changing after {il.OBSERVE} frames"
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


def test_a_planted_slowdown_fails_the_gate():
    sid = "tab.r1.compendium-counter"
    mode, screen, setup, ops = il.SCENARIOS[sid]
    fresh = measure_raw(sid)
    sim = il.Sim(snapshot=True)
    try:
        clean_raw = measure_raw(sid, sim=sim)
        assert clean_raw == fresh, f"restored differs from fresh boot: {clean_raw['cold']['summary']} vs {fresh['cold']['summary']}"
        clean = clean_raw["cold"]["summary"]
        sim.reset()
        sim.s.script(_PLANT_LEAKS_LUA, name="@PlantedLeaks.lua")
        sim.s.script("""
            local select = WowCompanionLog.SelectTab
            WowCompanionLog.SelectTab = function(...) return select(...) end
        """, name="@WowCompanion_Window/Planted.lua")
        sim.open(mode, screen, setup)
        slowed = il.summarise(sim.measure(ops))
        sim.reset()
        sim.s.script(_ASSERT_CLEAN_LUA, name="@AssertClean.lua")
        after_raw = measure_raw(sid, sim=sim)
    finally:
        sim.close()
    assert after_raw == fresh, f"cross-scenario leak survived reset: {after_raw['cold']['summary']} vs {fresh['cold']['summary']}"
    assert any("cold press" in v for v in verdicts(sid, "cold", slowed, clean))


def test_restore_matches_fresh_boot_all_scenarios():
    """Proof: every latency scenario fresh-booted == restored in shuffled order, every frame, with planted leaks wiped."""
    addons = native.ROOT / "addon"
    sids = list(il.SCENARIOS)
    shuffled = list(sids)
    random.Random(20261216).shuffle(shuffled)

    with ThreadPoolExecutor(guard.workers()) as pool:
        fresh_map = dict(zip(sids, pool.map(lambda s: measure_raw(s, addons=addons), sids)))

    sim = il.Sim(addons=addons, snapshot=True)
    try:
        gc_clean = sim.s.script("return collectgarbage('count')")
        sim.reset()
        rand_clean = sim.s.script("return { math.random(1, 100000), math.random(1, 100000), math.random(1, 100000) }")
        for idx, sid in enumerate(shuffled):
            sim.reset()
            assert sim.s.script("return collectgarbage('count')") == gc_clean, f"GC count drifted before {sid}"
            sim.reset()
            assert sim.s.script(
                "return { math.random(1, 100000), math.random(1, 100000), math.random(1, 100000) }"
            ) == rand_clean, f"math.random drifted before {sid}"
            sim.reset()
            sim.s.script(_ASSERT_CLEAN_LUA, name="@AssertClean.lua")

            restored = measure_raw(sid, addons=addons, sim=sim)
            fresh = fresh_map[sid]
            for phase in ("cold", "warm"):
                assert restored[phase]["summary"] == fresh[phase]["summary"], (
                    f"[{idx}] {sid} {phase} summary mismatch:\n"
                    f"  restored={restored[phase]['summary']}\n"
                    f"  fresh   ={fresh[phase]['summary']}"
                )
                assert restored[phase]["before"] == fresh[phase]["before"], f"[{idx}] {sid} {phase} before state mismatch"
                assert restored[phase]["states"] == fresh[phase]["states"], f"[{idx}] {sid} {phase} states mismatch"
                assert restored[phase]["phases"] == fresh[phase]["phases"], f"[{idx}] {sid} {phase} per-frame phases mismatch"
            sim.s.script(_PLANT_LEAKS_LUA, name="@PlantedLeaks.lua")
    finally:
        sim.close()
    print(f"PROVED exact byte-for-byte parity across all {len(sids)} scenarios (shuffled order + planted leaks)", flush=True)


if __name__ == "__main__":
    if "--prove-restore" in sys.argv[1:]:
        test_restore_matches_fresh_boot_all_scenarios()
    else:
        test_every_input()
        test_a_planted_slowdown_fails_the_gate()
