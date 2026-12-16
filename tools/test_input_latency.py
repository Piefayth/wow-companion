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


def test_a_planted_slowdown_fails_the_gate():
    sid = "tab.r1.compendium-counter"
    mode, screen, setup, ops = il.SCENARIOS[sid]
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


def test_extra_archive_build_check():
    from unittest.mock import patch
    import game

    with tempfile.TemporaryDirectory() as tmp:
        root = Path(tmp)
        archive = root / "Harvest_Archive"
        archive.mkdir()
        (archive / "Harvest_Archive.toc").write_text(
            "## Interface: 16001\n## Group: WowCompanion\nArchive.lua\n",
            encoding="utf-8",
        )
        (archive / "Archive.lua").write_text(
            'HarvestArchiveDB = { format = 20, build = "71427" }\n',
            encoding="utf-8",
        )
        sim = il.Sim(extra=(archive,), build="1.60.1.71427")
        try:
            got = sim.s.script("local v, b = GetBuildInfo() return { v, b, HarvestArchiveDB.build }")
            assert got == ["1.60.1", "71427", "71427"], got
            assert not (native.ROOT / "addon" / "Harvest_Archive").exists()
        finally:
            sim.close()

        try:
            il.Sim(extra=(archive,), build="1.60.1.99999")
            raise AssertionError("expected build mismatch failure")
        except ValueError as e:
            msg = str(e)
            assert "71427" in msg and "99999" in msg, msg

        (archive / "Archive.lua").write_text(
            'HarvestArchiveDB = { format = 19, build = "71427" }\n',
            encoding="utf-8",
        )
        try:
            il.Sim(extra=(archive,), build="1.60.1.71427")
            raise AssertionError("expected format mismatch failure")
        except ValueError as e:
            msg = str(e)
            assert "19" in msg and "20" in msg, msg

        empty_addons = root / "EmptyAddOns"
        empty_addons.mkdir()
        with patch.object(game, "addons", return_value=str(empty_addons)):
            try:
                il.installed_archive()
                raise AssertionError("expected missing archive exit")
            except SystemExit as e:
                assert "Harvest_Archive" in str(e), e


if __name__ == "__main__":
    test_extra_archive_build_check()
    test_every_input()
    test_a_planted_slowdown_fails_the_gate()
