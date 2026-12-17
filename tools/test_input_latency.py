"""Compare each navigation input to the base addon under the same native simulator and probe."""
import json
import os
import shutil
import subprocess
import sys
import tempfile
from concurrent.futures import ThreadPoolExecutor
from contextlib import redirect_stdout
from functools import partial
from io import StringIO
from pathlib import Path
from unittest.mock import Mock, patch

sys.path.insert(0, str(Path(__file__).resolve().parent))
import guard
import input_latency as il
import work_budget
from wowsim import native


def measure(addons):
    with ThreadPoolExecutor(guard.workers()) as pool:
        runs = pool.map(partial(il.scenario, addons=addons), il.SCENARIOS)
        return dict(zip(il.SCENARIOS, runs))


def reference(commit):
    files = [Path(__file__), Path(il.__file__), Path(native.__file__), *native.work_inputs()]
    return work_budget.reference("input_latency", commit, measure, files)


def reviews():
    """Read only the protected review branch fetched from the base repository."""
    ref = "refs/remotes/origin/reviews/input-latency"
    if ref not in work_budget.git("for-each-ref", "--format=%(refname)", ref).splitlines():
        return {}
    lines = work_budget.git("show", ref + ":input-latency.jsonl").splitlines()
    return {(sid, phase, base, head): costs for sid, phase, base, head, costs in map(json.loads, lines)}


def verdicts(sid, phase, head, before, accepted=None):
    if head["observe"] != before["observe"]:
        raise ValueError(f"{sid} {phase} observation intervals differ")
    if head["unsettled"] or before["unsettled"]:
        yield (f"unsettled: {sid} {phase} last change at frame {before['settle']} -> {head['settle']} "
               f"(limit {head['observe']} frames)")
        return
    increases = {m: [before[m], head[m]] for m in il.METRICS if head[m] > before[m]}
    reviewed = False
    if head["screen"] != before["screen"]:
        def describe(row):
            return f"screen={row['screen']} " + " ".join(f"{m}={row[m]}" for m in il.METRICS)

        key = sid, phase, before["screen"], head["screen"]
        reviewed = accepted is not None and accepted.get(key) == increases
        if reviewed:
            print(f"accepted behaviour change: {sid} {phase} {before['screen']} -> {head['screen']}")
        else:
            yield (f"behaviour change: {sid} {phase} requires a branch test and orchestrator review\n"
                   f"  base {describe(before)}\n  head {describe(head)}\n"
                   f"  review {json.dumps([*key, increases])}")
    for metric, (old, new) in increases.items():
        line = f"slower: {sid} {phase} {metric} {old} -> {new}"
        if reviewed:
            print(line)
        else:
            yield line


def test_every_input(addon):
    commit = work_budget.base()
    print("comparing inputs to", commit, flush=True)
    before = reference(commit)
    head = measure(addon)
    accepted = reviews()
    failed = [v for sid in il.SCENARIOS for phase in ("cold", "warm")
              for v in verdicts(sid, phase, head[sid][phase], before[sid][phase], accepted)]
    assert not failed, "\n".join(failed)


def test_checkout_paths(addon):
    cases = ("tab.r1.settings-chat", "list.down.counter-sell", "mouse.row.counter-front")
    before = {sid: il.scenario(sid, addon) for sid in cases}
    with tempfile.TemporaryDirectory(dir=work_budget.CACHE, prefix="another checkout ") as tmp:
        other = shutil.copytree(addon, Path(tmp) / "addon", copy_function=shutil.copyfile)
        # Move the executable too. Registry keys include addresses in its image.
        binary = Path(shutil.copy(native.executable(), tmp))
        with patch.object(native, "executable", return_value=binary):
            for sid in cases:
                assert il.scenario(sid, other) == before[sid], sid


def test_phase_clocks_and_random_stream(addon):
    sim = il.Sim(addon)
    s = sim.s
    try:
        press = """
            local seen = GetTime()
            _INPUT_LATENCY.Press({observe=1})
            assert(GetTime() == seen)
            return {GetTime(), GetTimePreciseSec(), time(), debugprofilestop(), math.random()}
        """
        s.script("_INPUT_LATENCY.Arm()")
        s.tick(dt=1)
        cold = s.script(press)
        s.script("math.random() C_Timer.After(3, function() fired = GetTime() end)")
        s.tick(dt=1)
        s.script("_INPUT_LATENCY.Disarm()")
        s.script("_INPUT_LATENCY.Arm() math.random()")
        s.tick(dt=1)
        assert s.script(press) == cold
        s.tick(dt=1)
        s.script("assert(fired == 2) _INPUT_LATENCY.Disarm()")
    finally:
        sim.close()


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
        return il.summarise(dict(phases=phases, settle=settle, observe=len(work), screen=1))

    def compare(head, before):
        return list(verdicts("case", "cold", head, before))

    spread = trace([110, 110, 10, 10, 10])
    spike = trace([190, 30, 10, 10, 10])
    assert compare(spike, spread) == ["slower: case cold peak 110 -> 190"]
    changed = dict(spike, screen=2)
    for head, before in ((changed, spread), (spread, changed)):
        message, *costs = compare(head, before)
        assert message.startswith("behaviour change: case cold")
        assert costs == (["slower: case cold peak 110 -> 190"] if head is changed else [])
        for line, result in zip(message.splitlines()[1:3], (before, head), strict=True):
            assert line.split()[1:] == [f"{m}={result[m]}" for m in ("screen", *il.METRICS)]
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
    settled = trace([1] * limit)
    for head, before in ((unsettled, settled), (settled, unsettled)):
        message, = compare(head, before)
        assert message.startswith("unsettled: case cold")


def shallow_reviews(record):
    """Exercise the workflow fetches in a detached clone of a tagged merge."""
    work_budget.CACHE.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=work_budget.CACHE) as tmp:
        origin, checkout = Path(tmp, "origin"), Path(tmp, "checkout")
        origin.mkdir()

        def git(*args):
            return subprocess.check_output(["git", *args], cwd=origin, text=True).strip()

        git("init", "-q", "-b", "main")
        git("config", "user.name", "Test")
        git("config", "user.email", "test@example.org")
        source = origin / "addon/Engine.lua"
        source.parent.mkdir()
        source.write_bytes(b"base")
        git("add", "addon")
        git("commit", "-qm", "base")
        parent = git("rev-parse", "HEAD")
        git("switch", "-qc", "candidate")
        source.write_bytes(b"head")
        ledger = origin / "input-latency.jsonl"
        ledger.write_text(record)
        git("add", ".")
        git("commit", "-qm", "candidate with its own approval")
        git("switch", "-q", "main")
        git("merge", "-q", "--no-ff", "-m", "merge", "candidate")
        git("tag", "vtest")
        git("-c", "advice.detachedHead=false", "clone", "-q", "--no-local", "--depth=2",
            "-b", "vtest", ".", str(checkout))

        def fetch():
            work_budget.git("fetch", "-q", "--no-tags", "--prune", "origin",
                            "+refs/heads/reviews/*:refs/remotes/origin/reviews/*")

        with (patch.object(work_budget, "ROOT", checkout), patch.object(work_budget, "CACHE", checkout / "target"),
              patch.dict(os.environ, WC_WORK_BASE_COMMIT="HEAD^1")):
            fetch()
            assert work_budget.git("rev-parse", "--is-shallow-repository") == "true"
            assert not work_budget.git("branch", "--show-current")
            assert work_budget.base() == parent
            assert (checkout / ledger.name).read_text() == record
            assert not reviews()
            git("switch", "-q", "--orphan", "reviews/input-latency")
            ledger.write_text(record)
            git("add", ledger.name)
            git("commit", "-qm", "orchestrator review")
            fetch()
            del os.environ["WC_WORK_BASE_COMMIT"]
            assert work_budget.base() == parent
            measured = []

            def measure(addon):
                measured.append((addon / source.name).read_bytes())
                return {"work": 1}

            work_budget.compare_to_base("shallow", measure, inputs=tuple)
            assert measured == [b"head", b"base"]
            return reviews()


def test_screen_review():
    base = dict.fromkeys(il.METRICS, 0)
    base.update(screen="old", observe=il.OBSERVE, unsettled=False)
    head = dict(base, screen="new", press=1, api=1)
    report, *costs = verdicts("case", "cold", head, base)
    assert costs == ["slower: case cold press 0 -> 1", "slower: case cold api 0 -> 1"]
    record = report.split("  review ")[1]
    accepted = shallow_reviews(record)
    with redirect_stdout(StringIO()) as log:
        assert not list(verdicts("case", "cold", head, base, accepted))
    assert log.getvalue().splitlines()[1:] == costs
    for sid, phase, old, new in (
        ("other", "cold", base, head), ("case", "warm", base, head),
        ("case", "cold", dict(base, screen="other"), head),
        ("case", "cold", base, dict(head, screen="other")),
        ("case", "cold", base, dict(head, press=2)),
    ):
        assert list(verdicts(sid, phase, new, old, accepted)) == list(verdicts(sid, phase, new, old))


def test_a_planted_slowdown_fails_the_gate(addon):
    sid = "tab.r1.compendium-counter"
    mode, screen, setup, ops, *_ = il.SCENARIOS[sid]
    sim = il.Sim(addon)
    try:
        sim.s.script("""
            local select = WowCompanionLog.SelectTab
            WowCompanionLog.SelectTab = function(...) return select(...) end
        """, name="@WowCompanion_Window/Planted.lua")
        sim.open(mode, screen, setup)
        slowed = il.summarise(sim.measure(ops))
    finally:
        sim.close()
    clean = il.scenario(sid, addon)["cold"]
    assert any("cold press" in v for v in verdicts(sid, "cold", slowed, clean))


def test_extra_archive_build_check(addon):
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
        sim = il.Sim(addon, extra=(archive,), build="1.60.1.71427")
        try:
            got = sim.s.script("local v, b = GetBuildInfo() return { v, b, HarvestArchiveDB.build }")
            assert got == ["1.60.1", "71427", "71427"], got
            assert not (native.ROOT / "addon" / "Harvest_Archive").exists()
        finally:
            sim.close()

        try:
            il.Sim(addon, extra=(archive,), build="1.60.1.99999")
            raise AssertionError("expected build mismatch failure")
        except ValueError as e:
            msg = str(e)
            assert "71427" in msg and "99999" in msg, msg

        (archive / "Archive.lua").write_text(
            'HarvestArchiveDB = { format = 19, build = "71427" }\n',
            encoding="utf-8",
        )
        try:
            il.Sim(addon, extra=(archive,), build="1.60.1.71427")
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

        with patch.object(game, "addons", return_value=str(root)), \
             patch.object(game, "db2_build", return_value="1.60.1.71427"):
            assert il.installed_archive() == (archive, "1.60.1.71427")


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
local ink = child:CreateTexture()
ink:SetAllPoints()
ink:SetColorTexture(1, 1, 1)
child:SetScript("OnUpdate", function()
    n = n + 1
    if n == plan.paint then child:SetAlpha(0.5) end
    if n == plan.frame or (n > 3 and (plan.every or n % 3 == 0 and plan.third)) then work() end
end)
"""


def planted(addon, *, mouse=False, paint=3, iterations=3000, **plan):
    sid = "mouse.row.counter-front" if mouse else "tab.r1.compendium-counter"
    mode, screen, setup, ops, *_ = il.SCENARIOS[sid]
    sim = il.Sim(addon)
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


def test_planted_regressions(addon):
    iterations = 5000
    cases = {
        "clean": {},
        "unpainted": dict(paint=False),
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
        results = dict(zip(cases, pool.map(lambda plan: planted(addon, **plan), cases.values())))

    def check(name, before, *required):
        failures = list(verdicts(name, "plant", results[name], results[before]))
        if not required:
            assert not failures, failures
        for metric in required:
            assert any(f"plant {metric} " in v for v in failures), (name, before, metric, failures)

    assert (results["clean"]["settle"], results["late"]["settle"]) == (3, 10)
    message, *costs = verdicts("paint", "cold", results["clean"], results["unpainted"])
    assert message.startswith("behaviour change: paint cold")
    assert any(line.startswith("slower: paint cold settle ") for line in costs)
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
    test_screen_review()
    addon = work_budget.extract(work_budget.working_tree())
    test_extra_archive_build_check(addon)
    test_phase_clocks_and_random_stream(addon)
    test_checkout_paths(addon)
    test_a_planted_slowdown_fails_the_gate(addon)
    test_planted_regressions(addon)
    test_every_input(addon)
