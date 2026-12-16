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


def test_input_owns_the_first_update():
    sim = il.Sim(counting=False)
    try:
        for sid in ("menu.chat", "list.down.compendium-home", "open.errands-front", "panel.r2",
                    "tab.mouse.chat-compendium", "scroll.wheel.compendium-zone"):
            mode, screen, setup, ops, *_ = il.SCENARIOS[sid]
            sim.open(mode, screen, setup)
            sim.s.script("""
                local turns, firstTurn = {}
                WC.Background(function() return true end, turns, true)
                C_Timer.After(0, function() firstTurn = turns.input == 1 and not turns.ran end)
                function InputYielded() return firstTurn and turns.ran == 1 end
            """)
            for op in ops:
                sim.run(op)
            assert sim.s.script("return InputYielded()"), sid
    finally:
        sim.close()


def test_planted_changes():
    sid = "tab.r1.compendium-counter"
    mode, screen, setup, ops, *_ = il.SCENARIOS[sid]
    clean = il.scenario(sid)["cold"]

    def run_planted(lua, after_open=False, args=None):
        sim = il.Sim()
        try:
            if not after_open:
                sim.s.script(lua, name="@WowCompanion_Window/Planted.lua", args=args)
            sim.open(mode, screen, setup)
            if after_open:
                sim.s.script(lua, name="@WowCompanion_Window/Planted.lua", args=args)
            return il.summarise(sim.measure(ops))
        finally:
            sim.close()

    # Pure press slowdown fails on press.
    press_slow = run_planted("""
        local select = WowCompanionLog.SelectTab
        WowCompanionLog.SelectTab = function(...) return select(...) end
    """)
    assert any("cold press" in v for v in verdicts(sid, "cold", press_slow, clean))

    # Pure settling-frame slowdown fails on after and alloc without moving steady.
    settle_slow = run_planted("""
        local limit = ...
        local n, sink = 0, {}
        local f = CreateFrame("Frame")
        f:SetScript("OnUpdate", function()
            n = n + 1
            if n <= limit then
                local t = {}
                for i = 1, 80 do t[i] = i end
                sink[n] = t
            else
                f:Hide()
            end
        end)
    """, after_open=True, args=clean["settle"])
    settle_fail = list(verdicts(sid, "cold", settle_slow, clean))
    assert any("cold after" in v for v in settle_fail), settle_fail
    assert any("cold alloc" in v for v in settle_fail), settle_fail

    # Pure idle work (after settle): removing it passes the gate; adding it fails on steady.
    idle_heavy = run_planted("""
        local settle = ...
        local n, sink = 0, {}
        CreateFrame("Frame"):SetScript("OnUpdate", function()
            n = n + 1
            if n > settle then
                local t = {}
                for i = 1, 80 do t[i] = i end
                sink[n] = t
            end
        end)
    """, after_open=True, args=clean["settle"])
    assert idle_heavy["steady"] > clean["steady"]
    assert not list(verdicts(sid, "cold", clean, idle_heavy)), list(verdicts(sid, "cold", clean, idle_heavy))
    assert any("cold steady" in v for v in verdicts(sid, "cold", idle_heavy, clean))


if __name__ == "__main__":
    test_every_input()
    test_input_owns_the_first_update()
    test_planted_changes()
