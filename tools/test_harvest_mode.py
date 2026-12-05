"""Harvest mode's settings (addon/Harvest/Mode.lua): the plate settings kept and put back, and the
friendly soft-target beam as temporary values over Blizzard's own.

    python -I tools/test_harvest_mode.py

Runs Mode.lua on the game's Lua 5.1 (tools/luagame.py) with a stand-in C_CVar that holds saved and
temporary values as the game does (measured 2026-12-04: a temporary value hides the saved one, and
C_CVar.SetCVar changes only the saved one).
"""
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import luagame  # noqa: E402

ROOT = os.path.dirname(HERE)
MODE = os.path.join(ROOT, "addon", "Harvest", "Mode.lua")

STAND_IN = r"""
saved = { SoftTargetFriend = "0", SoftTargetFriendArc = "2", SoftTargetFriendRange = "45.000000",
	SoftTargetEnemy = "1", SoftTargetEnemyArc = "1", SoftTargetInteractArc = "1", nameplateMaxDistance = "60" }
temp = {}
C_CVar = {
	GetCVar = function(n) local v = temp[n] or saved[n] or "0" return v end,
	SetCVar = function(n, v) saved[n] = tostring(v) end,
	SetTempCVar = function(n, v) temp[n] = tostring(v) end,
	RemoveTempCVar = function(n) temp[n] = nil end,
}
-- Blizzard_Gamepad's Core.lua at entering gamepad mode
function blizzardGamepad()
	temp.SoftTargetFriend, temp.SoftTargetFriendArc = "0", "2"
	temp.SoftTargetEnemy, temp.SoftTargetEnemyArc, temp.SoftTargetInteractArc = "1", "1", "1"
end
fight = false
function InCombatLockdown() return fight end
later = {}
C_Timer = { After = function(_, fn) later[#later + 1] = fn end }
function frames() local due = later later = {} for _, fn in ipairs(due) do fn() end end
HarvestDB = {}
handlers = {}
Harvest = { model = true,
	Calm = function(fn) return function() if not fight then fn() end end end,
	Events = function(h) for k, fn in pairs(h) do handlers[k] = fn end end }
function fire(e, ...) handlers[e](...) end
function get(n) return C_CVar.GetCVar(n) end
"""


def main():
    lua = luagame.runtime()
    lua.execute(STAND_IN)
    blizzard = lua.globals().blizzardGamepad
    blizzard()
    lua.execute(open(MODE, encoding="utf-8").read())
    g = lua.globals()
    problems = []

    def expect(what, name, value):
        got = g.get(name)
        same = got == value or (got is not None and value is not None and _num(got) == _num(value))
        if not same:
            problems.append(f"{what}: {name} is {got}, expected {value}")

    def enemy_untouched(what):
        for n, v in (("SoftTargetEnemy", "1"), ("SoftTargetEnemyArc", "1"), ("SoftTargetInteractArc", "1")):
            expect(what, n, v)

    g.fire("PLAYER_LOGIN")
    expect("off at login", "SoftTargetFriend", "0")
    g.HarvestDB.mode = True
    g.Harvest.ModeApply()
    expect("on", "SoftTargetFriend", "3")
    expect("on", "SoftTargetFriendArc", "0")
    expect("on", "SoftTargetFriendRange", "45")
    enemy_untouched("on")
    if g.saved.SoftTargetFriend != "0" or g.saved.SoftTargetFriendArc != "2":
        problems.append("on: the beam changed a saved value")
    # an input-mode change: Blizzard sets its temporary values again, the beam goes over them the frame after
    blizzard()
    g.fire("INPUT_DEVICE_INTERFACE_TRANSITION")
    expect("after Blizzard's reset, same frame", "SoftTargetFriendArc", "2")
    g.frames()
    expect("after Blizzard's reset", "SoftTargetFriendArc", "0")
    expect("after Blizzard's reset", "SoftTargetFriend", "3")
    enemy_untouched("after Blizzard's reset")
    # off: what the beam covered is back
    g.HarvestDB.mode = False
    g.Harvest.ModeApply()
    expect("off", "SoftTargetFriend", "0")
    expect("off", "SoftTargetFriendArc", "2")
    expect("off", "SoftTargetFriendRange", "45")
    enemy_untouched("off")
    # a fight holds the beam back
    g.fight = True
    g.HarvestDB.mode = True
    g.Harvest.ModeApply()
    expect("in a fight", "SoftTargetFriendArc", "2")
    # nothing saved to put back at logout
    g.fight = False
    g.Harvest.ModeApply()
    g.fire("PLAYER_LOGOUT")
    if g.saved.SoftTargetFriend != "0" or g.saved.SoftTargetFriendArc != "2":
        problems.append("logout: a saved friend setting changed")
    for p in problems:
        print(p)
    print(f"harvest mode: {len(problems)} problems")
    sys.exit(1 if problems else 0)


def _num(v):
    try:
        return float(v)
    except (TypeError, ValueError):
        return v


if __name__ == "__main__":
    main()
