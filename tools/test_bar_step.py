"""A bar step lands only on the slot it was written for (python -I tools/test_bar_step.py; needs lupa).

Loads the real Chords.lua, Steps.lua and Export.lua on a stand-in of the game's action slots and
cursor, and holds a `bar` step to what it says the slot holds (`holds`): a step whose holds is
the slot's kind and ID as the action slots section writes them lands; the same step after the
player moved the button (the slot holds something else now) leaves the slot as it is and is
refused with what it holds, in the steps run the agent reads live and in the player's chat; a
step with no holds, or holding "empty" over a filled slot, is refused; emptying a slot asks the
same; and every filled slot's "kind ID" in the action slots section is exactly what the step is
compared with, so a holds copied from the file matches a slot that has not changed.
"""
import os
import re
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import luagame  # noqa: E402

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")
AGENT = os.path.join(ROOT, "addon", "WowCompanion_Agent")

GAME = r"""
date = function() return "2026-12-06 12:00:00" end
WowCompanionAgentDB = {}
PROBLEMS, HANDLERS, HEARS = {}, {}, {}
-- the game: slot -> { kind, id, sub }, what the cursor holds, the macros and spells by name
SLOTS = { [25] = { "macro", 1, "" }, [49] = { "spell", 5179, "spell" } }
CURSOR = nil
MACROS = { [1] = "Forms", [2] = "Food" }
SPELLS = { Wrath = 5179, ["Healing Touch"] = 9889 }
NAMES = { [5179] = "Wrath", [9889] = "Healing Touch" }
function HasAction(slot) return SLOTS[slot] ~= nil end
function GetActionInfo(slot) local s = SLOTS[slot] if s then return s[1], s[2], s[3] end end
function GetActionText() end
function GetMacroInfo(i) return MACROS[i] end
function GetMacroIndexByName(name) for i, n in pairs(MACROS) do if n == name then return i end end return 0 end
function InCombatLockdown() return false end
function ClearCursor() CURSOR = nil end
function GetCursorInfo() return CURSOR and CURSOR[1] end
function PickupAction(slot) CURSOR, SLOTS[slot] = SLOTS[slot], nil end
function PickupMacro(i) CURSOR = { "macro", i, "" } end
function PlaceAction(slot) CURSOR, SLOTS[slot] = SLOTS[slot], CURSOR end
C_Spell = {
	PickupSpell = function(name) local id = SPELLS[name] or tonumber(name) if id then CURSOR = { "spell", id, "spell" } end end,
	GetSpellInfo = function(id) return NAMES[id] and { name = NAMES[id] } end,
}
C_Item = { PickupItem = function() end, GetItemInfo = function() end }
C_CVar = { GetCVar = function() return "0" end }
WC = {
	Companion = { remember = function() end, modules = function() return {} end },
	Link = { Handle = function(kind, fn) HANDLERS[kind] = fn end },
	Module = function() return { On = function(_, ev, fn) HEARS[ev] = fn end } end,
	Problem = function(text) PROBLEMS[#PROBLEMS + 1] = text end,
	Safely = function(_, f) return f() end,
	-- Sandbox.lua's record, as it keeps it
	Sandbox = { Record = function(label, outcome)
		WowCompanionAgentDB.runs = WowCompanionAgentDB.runs or {}
		table.insert(WowCompanionAgentDB.runs, { at = 0, label = label, printed = "", outcome = outcome })
	end },
}
-- a step as the Link runs it: the handler, then what it did told to Steps.lua (LINK_STEP)
function STEP(step)
	local outcome = HANDLERS.bar(step)
	HEARS.LINK_STEP(step, true, outcome)
	return outcome
end
"""


def main():
    lua = luagame.runtime()
    lua.execute(GAME)
    for name in ("Chords.lua", "Steps.lua", "Export.lua"):
        lua.execute(open(os.path.join(AGENT, name), encoding="utf-8").read())
    fails = []

    def want(what, got, expect):
        if got != expect:
            fails.append(f"{what}: {got!r}, wanted {expect!r}")

    def step(slot, what, name=None, holds=None):
        fields = [f"slot = {slot}", f"what = {what!r}"]
        if name:
            fields.append(f"name = {name!r}")
        if holds is not None:
            fields.append(f"holds = {holds!r}")
        return lua.eval("STEP{ kind = 'bar', %s }" % ", ".join(fields))

    def slot(n):
        return lua.eval(f"WC.Chords.slotHolds({n})")

    def last_run():
        return lua.eval("WowCompanionAgentDB.runs[#WowCompanionAgentDB.runs].label .. ': ' .. WowCompanionAgentDB.runs[#WowCompanionAgentDB.runs].outcome")

    # every filled slot's "kind ID" in the file is what the step is compared with
    lines = lua.eval('WowCompanion_ExportText("action slots")')
    for m in re.finditer(r"^ *(\d+): (\S+ \S+)", lines, re.M):
        want(f"slot {m.group(1)}'s holds as the file writes it", m.group(2), slot(int(m.group(1))))

    # written from the file as it stands: lands
    out = step(25, "spell", "Wrath", "macro 1")
    want("a step whose holds is right lands", slot(25), "spell 5179")
    want("its record", last_run(), "bar 25: " + out)
    if "was macro 1 (Forms)" not in out:
        fails.append(f"a placement does not name what it replaced: {out!r}")

    # the same step again: the slot changed since, so nothing moves
    problems = lua.eval("#PROBLEMS")
    out = step(25, "macro", "Food", "macro 1")
    want("a stale step leaves the slot", slot(25), "spell 5179")
    want("a stale step's refusal says what the slot holds", out, "refused: slot 25 holds spell 5179 (Wrath) [spell], not macro 1")
    want("the refusal in the steps run", last_run(), "bar 25: " + out)
    if "refused: slot 25 holds spell 5179" not in lua.eval('WowCompanion_ExportText("steps run")'):
        fails.append("the refusal is not in the live steps run")
    want("the refusal in the player's chat", lua.eval("#PROBLEMS"), problems + 1)

    # no holds, or "empty" over a filled slot: refused, untouched
    want("a step with no holds", step(49, "spell", "Healing Touch")[:8], "refused:")
    want("its slot untouched", slot(49), "spell 5179")
    want("holds empty over a filled slot", step(49, "spell", "Healing Touch", "empty")[:8], "refused:")
    want("an empty slot taken with holds empty", (step(60, "macro", "Food", "empty"), slot(60))[1], "macro 2")
    want("emptying with the wrong holds", step(60, "empty", holds="macro 1")[:8], "refused:")
    want("its slot still filled", slot(60), "macro 2")
    step(60, "empty", holds="macro 2")
    want("emptying with the right holds", slot(60), "empty")

    rules = open(os.path.join(ROOT, "agent", "rules.md"), encoding="utf-8").read()
    if not re.search(r"`holds`", rules):
        fails.append("agent/rules.md never names a bar step's holds")

    for f in fails:
        print("FAIL", f)
    print(f"bar step: {len(fails)} failed")
    sys.exit(1 if fails else 0)


if __name__ == "__main__":
    main()
