"""Compare navigation inputs. During a merge, pass --approvals FILE with the proposed commit message."""
import json
import os
import random
import shutil
import subprocess
import sys
import tempfile
from concurrent.futures import ThreadPoolExecutor
from contextlib import redirect_stdout
from io import StringIO
from pathlib import Path
from unittest import TestCase
from unittest.mock import Mock, patch

sys.path.insert(0, str(Path(__file__).resolve().parent))
import guard
import input_latency as il
import work_budget
from wowsim import native


def measure_raw(sid, addons, sim=None):
    """Run cold and warm for one scenario, returning every frame's raw phases, screen, settle, and summary."""
    mode, screen, setup, ops, *rest = il.SCENARIOS[sid]
    fixture = rest[0] if len(rest) >= 1 else ""
    observe = rest[1] if len(rest) >= 2 else il.OBSERVE
    check = rest[2] if len(rest) >= 3 else ""
    owned = sim is None
    if owned:
        sim = il.Sim(addons, snapshot=False)
    else:
        sim.reset()
    try:
        if sim.rich and fixture:
            sim.s.script(fixture)
        result = {}
        for phase in ("cold", "warm"):
            sim.open(mode, screen, setup)
            out = sim.measure(ops, observe=observe)
            if sim.rich and check:
                sim.s.script(check)
            result[phase] = {
                "summary": il.summarise(out),
                "screen": out["screen"],
                "settle": out["settle"],
                "phases": [
                    {k: p[k] for k in ("name", "ours", "blocks", "api", "bytes")}
                    for p in out["phases"]
                ],
            }
        return result
    finally:
        if owned:
            sim.close()


_PLANT_LEAKS_LUA = r"""
    -- 1. Distort _G hash table past rehash boundaries (table layout / placed / phead / ptail).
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
    -- 4. math.random state, VM counter state, and allocation trace state.
    math.randomseed(424242)
    for i = 1, 25 do math.random() end
    debug.counter(true)
    debug.allocrun()
    debug.alloctrace("leaked")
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
    local probe = { 1, 2, 3 }
    assert(probe[1] == 1 and #debug.allocreport() == 0, "alloc trace survived restore")
"""
def test_every_input(addon, commit, trailers):
    print("comparing inputs to", commit, flush=True)
    _, before = il.reference(commit)
    head = il.measure(addon)
    failed = [v for sid in il.SCENARIOS for phase in ("cold", "warm")
              for v in il.verdicts(sid, phase, head[sid][phase], before[sid][phase], trailers)]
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
        lines = list(il.verdicts("case", "cold", head, before))
        if lines and not (head["unsettled"] or before["unsettled"]):
            request = lines.pop()
            assert request.startswith("Input-Latency-Approve: ") and request.endswith(" reason=")
        return lines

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


def merge_approvals(*screens):
    """Exercise the same message before commit and in a shallow release checkout."""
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
        git("add", "addon")
        base_tree = git("rev-parse", "HEAD:addon")
        head_tree = git("write-tree", "--prefix=addon/")
        record = json.dumps(["shallow", None, base_tree, head_tree, {"work": [1, 2]}])
        request = f"Input-Latency-Approve: {record} reason="
        trailers = (*screens, request + "load the new fixture")
        block = "\n".join(trailers)
        message = Path(tmp, "message")
        message.write_text(f"Merge candidate\n\n{block}\n", encoding="utf-8")
        git("commit", "-q", "-F", message)
        candidate = git("rev-parse", "HEAD")
        measured = []

        def measure(addon):
            data = (addon / source.name).read_bytes()
            measured.append(data)
            return {"work": 2 if data == b"head" else 1}

        def run(*args):
            with patch.object(sys, "argv", ["probe", *args]), redirect_stdout(StringIO()) as log:
                result = work_budget.compare_to_base("shallow", measure, inputs=tuple)
            assert result == {"work": 2}
            assert trailers[-1] in log.getvalue()
            assert "shallow.work: 1 -> 2" in log.getvalue()

        with patch.object(work_budget, "ROOT", origin), patch.object(work_budget, "CACHE", origin / "target"):
            assert work_budget.comparison(base="HEAD^1") == (parent, ())
            git("switch", "-q", "main")
            git("merge", "-q", "--no-ff", "--no-commit", "candidate")
            assert work_budget.comparison() == (parent, ())
            # Approvals bind to the merge's first parent, never to another base.
            assert work_budget.comparison(message, base="candidate") == (candidate, ())
            with TestCase().assertRaises(AssertionError) as failed:
                run()
            assert str(failed.exception).splitlines()[-1] == request
            assert work_budget.comparison(message) == (parent, trailers)
            run("--approvals", str(message))
            git("commit", "-qm", "Merge candidate", "-m", block, "-m", "Quoted in the body only.")
            assert work_budget.comparison() == (parent, ())
            with TestCase().assertRaises(ValueError):
                run("--approvals", str(message))
            git("commit", "-q", "--amend", "-F", message)
            assert work_budget.comparison(base="HEAD^2") == (candidate, ())

        git("tag", "vtest")
        git("-c", "advice.detachedHead=false", "clone", "-q", "--no-local", "--depth=2",
            "-b", "vtest", ".", str(checkout))

        with patch.object(work_budget, "ROOT", checkout), patch.object(work_budget, "CACHE", checkout / "target"):
            assert work_budget.git("rev-parse", "--is-shallow-repository") == "true"
            assert not work_budget.git("branch", "--show-current")
            assert work_budget.comparison(base="HEAD^1") == (parent, trailers)
            commit, accepted = work_budget.comparison()
            assert (commit, accepted) == (parent, trailers)
            measured.clear()
            run()
            assert measured == [b"head", b"base"]
            with TestCase().assertRaises(AssertionError):
                work_budget.assert_no_regression("shallow", {"work": 2}, {"work": 1}, base_tree, head_tree, (request,))
            for name, metric, old, new, left, right in (
                ("other", "work", 1, 2, base_tree, head_tree),
                ("shallow", "other", 1, 2, base_tree, head_tree),
                ("shallow", "work", 0, 2, base_tree, head_tree),
                ("shallow", "work", 1, 3, base_tree, head_tree),
                ("shallow", "work", 1, 2, head_tree, head_tree),
                ("shallow", "work", 1, 2, base_tree, base_tree),
            ):
                with TestCase().assertRaises(AssertionError):
                    work_budget.assert_no_regression(name, {metric: new}, {metric: old}, left, right, accepted)
            work_budget.release(tmp)  # the copies in these folders, before they are removed
            return accepted


def test_screen_review():
    base = dict.fromkeys(il.METRICS, 0)
    base.update(screen="old", observe=il.OBSERVE, unsettled=False)
    matching = dict(base, press=1, api=1)
    changed = dict(matching, screen="new")
    costs = ["slower: case cold press 0 -> 1", "slower: case cold api 0 -> 1"]
    approvals = []
    for head in (matching, changed):
        *lines, request = il.verdicts("case", "cold", head, base)
        if head is changed:
            assert lines.pop(0).startswith("behaviour change: case cold")
        assert lines == costs
        assert request == (f'Input-Latency-Approve: ["case", "cold", "old", "{head["screen"]}", '
                           '{"press": [0, 1], "api": [0, 1]}] reason=')
        for invalid in (request.removesuffix(" reason="), request, request + "   "):
            assert list(il.verdicts("case", "cold", head, base, (invalid,)))[-1] == request
        approvals.append(request + "show the selected item")
    accepted = merge_approvals(*approvals)
    for head in (matching, changed):
        with redirect_stdout(StringIO()) as log:
            assert not list(il.verdicts("case", "cold", head, base, accepted))
        assert log.getvalue().splitlines()[1:] == costs
        assert list(il.verdicts("case", "cold", dict(head, press=2), base, accepted))
    for sid, phase, old, new in (
        ("other", "cold", base, changed), ("case", "warm", base, changed),
        ("case", "cold", dict(base, screen="other"), changed),
        ("case", "cold", base, dict(changed, screen="other")),
        ("case", "cold", base, dict(changed, after=1)),
        ("case", "cold", base, dict(changed, api=0)),
    ):
        assert list(il.verdicts(sid, phase, new, old, accepted)) == list(il.verdicts(sid, phase, new, old))


def test_input_owns_the_first_update(addon):
    sim = il.Sim(addon, counting=False)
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


def test_a_planted_slowdown_fails_the_gate(addon):
    sid = "tab.r1.compendium-counter"
    mode, screen, setup, ops, *_ = il.SCENARIOS[sid]
    fresh = measure_raw(sid, addon)
    sim = il.Sim(addon, snapshot=True)
    try:
        clean_raw = measure_raw(sid, addon, sim=sim)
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
        after_raw = measure_raw(sid, addon, sim=sim)
    finally:
        sim.close()
    assert after_raw == fresh, f"cross-scenario leak survived reset: {after_raw['cold']['summary']} vs {fresh['cold']['summary']}"
    assert any("cold press" in v for v in il.verdicts(sid, "cold", slowed, clean))


def planted_commit(iterations):
    """The working addon tree with a counted loop opening SelectTab, as a commit of its own."""
    window = "addon/WowCompanion_Window/Window.lua"
    source = (work_budget.ROOT / window).read_bytes()
    body = source.index(b"\n", source.index(b"function frame.SelectTab(name)")) + 1
    planted = source[:body] + b"local s = 0 for i = 1, %d do s = s + i end\n" % iterations + source[body:]
    blob = work_budget.git("hash-object", "-w", "--stdin", input=planted)
    with tempfile.TemporaryDirectory(dir=work_budget.CACHE) as tmp:
        env = dict(os.environ, GIT_INDEX_FILE=str(Path(tmp) / "index"))
        work_budget.git("read-tree", "--prefix=addon/", work_budget.working_tree(), env=env)
        work_budget.git("update-index", "--cacheinfo", f"100644,{blob},{window}", env=env)
        tree = work_budget.git("write-tree", env=env)
    return work_budget.git("commit-tree", tree, "-m", f"plant {iterations} iterations", env=dict(
        os.environ, **{k: "Test" for k in ("GIT_AUTHOR_NAME", "GIT_COMMITTER_NAME")},
        **{k: "test@example.org" for k in ("GIT_AUTHOR_EMAIL", "GIT_COMMITTER_EMAIL")},
        **{k: "2026-01-01T00:00:00Z" for k in ("GIT_AUTHOR_DATE", "GIT_COMMITTER_DATE")}))


def test_explicit_base():
    """--base measures against any commit: one differing only by a planted loop reports exactly its cost."""
    # The plants differ only in the loop's bound. ADD and FORLOOP run once per iteration in Lua 5.1.
    before, after = 1000, 1500
    base = planted_commit(before)
    head = work_budget.extract(work_budget.git("rev-parse", planted_commit(after) + ":addon"))
    sid, untouched = "tab.r1.compendium-counter", "list.down.settings"
    with redirect_stdout(StringIO()) as log:
        il.main(["--base", base, sid, untouched], head)
    changes = log.getvalue().split(f"compared to {base}:\n", 1)[1].splitlines()
    costs = [line for line in changes if not line.startswith("Input-Latency-Approve: ")]
    assert [line.rsplit(" ", 3)[0] for line in costs] == [f"slower: {sid} cold press", f"slower: {sid} warm press"], changes
    for line in costs:
        old, arrow, new = line.rsplit(" ", 3)[1:]
        assert int(new) - int(old) == 2 * (after - before), line


def test_saved_problems_are_the_past(addon):
    """A save's Problems list (kept through reloads) is not this session's: a run on the player's saves
    once reported three of 2026-12-13/14 as its own errors."""
    with tempfile.TemporaryDirectory() as tmp:
        save = Path(tmp) / "WowCompanion.lua"
        save.write_text('WowCompanionDB = { problems = { { at = 1, text = "a problem of an earlier session" } } }\n',
                        encoding="utf-8")
        sim = il.Sim(addon, saves=[save])
        try:
            assert sim.s.wc_problems == [], sim.s.wc_problems
            sim.s.script('WC.Problem("a problem of this session")')
            assert sim.s.wc_problems == ["a problem of this session"], sim.s.wc_problems
        finally:
            sim.close()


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
            'HarvestArchiveDB = { format = 21, build = "71427" }\n',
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
            'HarvestArchiveDB = { format = 20, build = "71427" }\n',
            encoding="utf-8",
        )
        try:
            il.Sim(addon, extra=(archive,), build="1.60.1.71427")
            raise AssertionError("expected format mismatch failure")
        except ValueError as e:
            msg = str(e)
            assert "20" in msg and "21" in msg, msg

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


def planted(addon, *, sim=None, mouse=False, paint=3, iterations=3000, **plan):
    sid = "mouse.row.counter-front" if mouse else "tab.r1.compendium-counter"
    mode, screen, setup, ops, *_ = il.SCENARIOS[sid]
    owned = sim is None
    if owned:
        sim = il.Sim(addon)
    else:
        sim.reset()
    try:
        sim.open(mode, screen, setup)
        if mouse:
            sim.measure(ops)
            sim.open(mode, screen, setup)
        sim.s.script(PLANT, name="@WowCompanion_Window/Planted.lua",
                     args=dict(plan, paint=paint, iterations=iterations))
        return il.summarise(sim.measure(ops))
    finally:
        if owned:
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
    workers = guard.workers()
    items = list(cases.items())
    buckets = [[] for _ in range(workers)]
    for i, item in enumerate(items):
        buckets[i % workers].append(item)

    def run_bucket(bucket):
        if not bucket:
            return {}
        sim = il.Sim(addon, snapshot=True)
        try:
            return {name: planted(addon, sim=sim, **plan) for name, plan in bucket}
        finally:
            sim.close()

    with ThreadPoolExecutor(workers) as pool:
        results = {}
        for part in pool.map(run_bucket, buckets):
            results.update(part)

    def check(name, before, *required):
        failures = list(il.verdicts(name, "plant", results[name], results[before]))
        if not required:
            assert not failures, failures
        for metric in required:
            assert any(f"plant {metric} " in v for v in failures), (name, before, metric, failures)

    assert (results["clean"]["settle"], results["late"]["settle"]) == (3, 10)
    message, *costs = il.verdicts("paint", "cold", results["clean"], results["unpainted"])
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


def test_restore_matches_fresh_boot_all_scenarios(addon):
    """Proof: every latency scenario fresh-booted == restored in shuffled order, every frame, with planted leaks wiped."""
    sids = list(il.SCENARIOS)
    shuffled = list(sids)
    random.Random(20261216).shuffle(shuffled)

    with ThreadPoolExecutor(guard.workers()) as pool:
        fresh_map = dict(zip(sids, pool.map(lambda s: measure_raw(s, addon), sids)))

    sim = il.Sim(addon, snapshot=True)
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

            restored = measure_raw(sid, addon, sim=sim)
            fresh = fresh_map[sid]
            for phase in ("cold", "warm"):
                assert restored[phase]["summary"] == fresh[phase]["summary"], (
                    f"[{idx}] {sid} {phase} summary mismatch:\n"
                    f"  restored={restored[phase]['summary']}\n"
                    f"  fresh   ={fresh[phase]['summary']}"
                )
                assert restored[phase]["screen"] == fresh[phase]["screen"], f"[{idx}] {sid} {phase} screen mismatch"
                assert restored[phase]["settle"] == fresh[phase]["settle"], f"[{idx}] {sid} {phase} settle mismatch"
                assert restored[phase]["phases"] == fresh[phase]["phases"], f"[{idx}] {sid} {phase} per-frame phases mismatch"
            sim.s.script(_PLANT_LEAKS_LUA, name="@PlantedLeaks.lua")
    finally:
        sim.close()
    print(f"PROVED exact byte-for-byte parity across all {len(sids)} scenarios (shuffled order + planted leaks)", flush=True)


if __name__ == "__main__":
    parser = work_budget.approval_parser(description=__doc__)
    parser.add_argument("--prove-restore", action="store_true",
                        help="prove fresh-boot vs restored byte-for-byte parity across every scenario")
    args = parser.parse_args()
    addon = work_budget.extract(work_budget.working_tree())
    if args.prove_restore:
        test_restore_matches_fresh_boot_all_scenarios(addon)
    else:
        commit, trailers = work_budget.comparison(args.approvals, args.base)
        test_setup_only_settles_at_boundaries()
        test_full_bag_sell_and_broad_home_search()
        test_fixed_intervals()
        test_screen_review()
        test_saved_problems_are_the_past(addon)
        test_extra_archive_build_check(addon)
        test_phase_clocks_and_random_stream(addon)
        test_checkout_paths(addon)
        test_input_owns_the_first_update(addon)
        test_a_planted_slowdown_fails_the_gate(addon)
        test_explicit_base()
        test_planted_regressions(addon)
        test_every_input(addon, commit, trailers)
