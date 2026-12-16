"""Input snappiness held to its recorded baseline (python -I tools/guard.py tools/test_input_latency.py):
every navigation input tools/input_latency.py measures (tab changes by shoulder and mouse, list
cursor moves, opening and leaving a place, scrolling, the panel, a menu), cold and warm, against
tools/input_latency_baseline.json. A value fails above its recorded runs' highest by more than its
metric's noise (the widest spread any scenario's runs showed: input_latency.py's docstring says why
the simulator moves at all), and below their lowest by as much: the gain is recorded with
`input_latency.py --record`, so the baseline only falls. An input whose screen is still changing
at the last frame watched fails too. A slowdown planted in our own code fails the comparison.
"""
import json
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import input_latency as il  # noqa: E402

PLANTED = r"""
-- a slowdown in our code's path: every tab chosen runs a loop first
local select = WowCompanionLog.SelectTab
WowCompanionLog.SelectTab = function(...)
    local n = 0
    for i = 1, 20000 do n = n + i end
    return select(...)
end
"""


def baseline():
    data = json.loads(il.BASELINE.read_text(encoding="utf-8"))
    assert data["observe"] == il.OBSERVE and data["reference"] == il.REFERENCE and data["runs"] == il.RUNS, \
        "the baseline was recorded with other windows or runs: record it again (--record)"
    return data["scenarios"]


def verdicts(sid, result, recorded, margins):
    out = []
    for phase in ("cold", "warm"):
        if result[phase]["unsettled"]:
            out.append("unsettled: %s %s still changing %d frames after the input" % (sid, phase, il.OBSERVE))
        for m in il.METRICS:
            v = il.compare(sid, phase, m, result[phase][m], recorded[phase][m], margins[m])
            if v:
                out.append(v)
    return out


def test_every_input_holds_its_baseline():
    recorded = baseline()
    assert sorted(recorded) == sorted(il.SCENARIOS), \
        "scenarios and baseline differ: %s; record it (--record)" % sorted(set(recorded) ^ set(il.SCENARIOS))
    margins = il.noise(recorded)
    failed = []
    for sid in il.SCENARIOS:
        failed += verdicts(sid, il.scenario(sid), recorded[sid], margins)
    assert not failed, "\n".join(failed)


def test_input_owns_the_first_update():
    sim = il.Sim(counting=False)
    try:
        for sid in ("menu.chat", "list.down.compendium-home", "open.errands-front", "panel.r2",
                    "tab.mouse.chat-compendium", "scroll.wheel.compendium-zone"):
            mode, screen, setup, ops = il.SCENARIOS[sid]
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


def test_the_noise_is_the_widest_recorded_spread():
    runs = {"a": {"cold": {m: [10, 10] for m in il.METRICS}, "warm": {m: [10, 14] for m in il.METRICS}},
            "b": {"cold": {m: [50, 51] for m in il.METRICS}, "warm": {m: [7, 7] for m in il.METRICS}}}
    assert il.noise(runs) == {m: 4 for m in il.METRICS}
    # recorded 100..110 with a noise of 10: 120 and 90 are inside, 121 slower, 89 faster
    assert il.compare("x", "warm", "press", 120, [100, 105, 110], 10) is None
    assert il.compare("x", "warm", "press", 90, [100, 105, 110], 10) is None
    assert il.compare("x", "warm", "press", 121, [100, 105, 110], 10).startswith("slower")
    assert il.compare("x", "warm", "press", 89, [100, 105, 110], 10).startswith("faster")
    # no noise: any change either way fails
    assert il.compare("x", "warm", "press", 101, [100, 100], 0).startswith("slower")
    assert il.compare("x", "warm", "press", 99, [100, 100], 0).startswith("faster")


def test_a_planted_slowdown_fails_the_gate():
    sid = "tab.r1.compendium-counter"
    mode, screen, setup, ops = il.SCENARIOS[sid]
    recorded = baseline()
    sim = il.Sim(rate=il.rate())
    try:
        # loaded as one of our files: its instructions are ours, as a slowdown of ours would be
        sim.s.script(PLANTED, name="@WowCompanion_Window/Planted.lua")
        sim.open(mode, screen, setup)
        result = il.summarise(sim.measure(ops))
    finally:
        sim.close()
    found = il.compare(sid, "cold", "press", result["press"], recorded[sid]["cold"]["press"], il.noise(recorded)["press"])
    assert found and found.startswith("slower"), found


if __name__ == "__main__":
    for name, fn in list(globals().items()):
        if name.startswith("test_") and callable(fn):
            fn()
            print("ok", name, flush=True)
