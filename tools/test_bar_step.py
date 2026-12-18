"""A bar step lands only on the slot it was written for (python -I tools/guard.py tools/test_bar_step.py; needs lupa).

Loads the real Chords.lua, Steps.lua and Export.lua on a stand-in of the game's action slots and
cursor that answers as the game does (a macro's slot gives its shown spell's ID and its name as the
slot's text; a spell's slot gives the form's version), and holds a `bar` step to what it says the
slot holds (`holds`):
  - what the action slots section begins a slot's line with is what the step is compared with: a
    spell by its base spell, a macro by its name;
  - a step whose holds is right lands through the reply's act handler;
  - the same step after the player moved the button leaves the slot as it is and is refused with
    what it holds, in the steps run the agent reads live and in the player's chat;
  - a form changing the spell a slot shows, or a macro's shown spell, is no move: the step lands;
  - two macros showing one spell are told apart: one swapped for the other is a move;
  - an answer's bar steps land together or not at all: a swap whose second slot changed places
    nothing, its first slot included, and one refusal names the slot;
  - a swap from bars as they stand lands whole, each later step holding what the earlier placed;
  - no holds, or "empty" over a filled slot, is refused; emptying asks the same.
WC.Sandbox.Record is a stand-in here; tools/test_sandbox.py holds the real one.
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
-- the macros: index -> { name, the spell it shows }; Forms and Cat both show Cat Form
MACROS = { [1] = { "Forms", 768 }, [2] = { "Food", 0 }, [3] = { "Cat", 768 } }
SPELLS = { Wrath = 5179, ["Healing Touch"] = 9889 }
NAMES = { [5179] = "Wrath", [9889] = "Healing Touch", [768] = "Cat Form", [99999] = "Wrath (Moonkin)" }
BASE = { [99999] = 5179 } -- a form's version of a spell -> its base
FORM = false -- in the form, Wrath's slot shows its version
-- what sits on a slot: { "spell", base } or { "macro", index }
SLOTS = { [25] = { "macro", 1 }, [49] = { "spell", 5179 } }
CURSOR = nil
local function shown(s)
	if s[1] == "spell" then return "spell", (FORM and s[2] == 5179) and 99999 or s[2], "spell" end
	local m = MACROS[s[2]]
	if m[2] > 0 then return "macro", m[2], "spell" end
	return "macro", s[2], ""
end
function HasAction(slot) return SLOTS[slot] ~= nil end
function GetActionInfo(slot) local s = SLOTS[slot] if s then return shown(s) end end
function GetActionText(slot) local s = SLOTS[slot] if s and s[1] == "macro" then return MACROS[s[2]][1] end end
function GetMacroInfo(i) return MACROS[i] and MACROS[i][1] end
function GetMacroIndexByName(name) for i, m in pairs(MACROS) do if m[1] == name then return i end end return 0 end
function InCombatLockdown() return false end
function ClearCursor() CURSOR = nil end
function GetCursorInfo() return CURSOR and CURSOR[1] end
function PickupAction(slot) CURSOR, SLOTS[slot] = SLOTS[slot], nil end
function PickupMacro(i) CURSOR = { "macro", i } end
function PlaceAction(slot) CURSOR, SLOTS[slot] = SLOTS[slot], CURSOR end
C_Spell = {
	PickupSpell = function(name) local id = SPELLS[name] or tonumber(name) if id then CURSOR = { "spell", id } end end,
	GetSpellInfo = function(id) return NAMES[id] and { name = NAMES[id] } end,
}
C_SpellBook = { FindBaseSpellByID = function(id) return BASE[id] or id end }
C_Item = { PickupItem = function() end, GetItemInfo = function() end }
C_CVar = { GetCVar = function() return "0" end }
WC = {
	Saved = function() end,
	Kept = function() return {} end,
	Send = function() end,
	Companion = { remember = function() end, modules = function() return {} end },
	Link = {
		Handle = function(kind, fn) HANDLERS[kind] = fn end,
		Current = function() return "" end,
	},
	Module = function() return { On = function(_, ev, fn) HEARS[ev] = fn end } end,
	Problem = function(text) PROBLEMS[#PROBLEMS + 1] = text end,
	Safely = function(_, f) return f() end,
	-- Sandbox.lua's record, as it keeps it (tools/test_sandbox.py holds the real one)
	Sandbox = {
		Busy = function() return false end,
		Runs = function() return WowCompanionAgentDB.runs or {} end,
		Record = function(label, outcome)
			WowCompanionAgentDB.runs = WowCompanionAgentDB.runs or {}
			table.insert(WowCompanionAgentDB.runs, { at = 0, label = label, printed = "", outcome = outcome })
		end,
	},
}
-- an answer's steps as the Link hands them over
function ANSWER(steps) HANDLERS.act({ steps = steps }) end
"""


def main():
    lua = luagame.runtime()
    lua.execute(GAME)
    for name in ("AgentStore.lua", "Chords.lua", "Steps.lua", "Export.lua"):
        lua.execute(open(os.path.join(AGENT, name), encoding="utf-8").read())
    fails = []

    def want(what, got, expect):
        if got != expect:
            fails.append(f"{what}: {got!r}, wanted {expect!r}")

    def lua_step(slot, what, name=None, holds=None):
        fields = ["kind = 'bar'", f"slot = {slot}", f"what = {what!r}"]
        if name:
            fields.append(f"name = {name!r}")
        if holds is not None:
            fields.append(f"holds = {holds!r}")
        return "{ %s }" % ", ".join(fields)

    def answer(*steps):
        before = lua.eval("#(WowCompanionAgentDB.runs or {})")
        lua.execute("ANSWER{ %s }" % ", ".join(steps))
        runs = lua.eval("WowCompanionAgentDB.runs")
        return [f"{runs[i].label}: {runs[i].outcome}" for i in range(before + 1, len(runs) + 1)]

    def holds(n):
        return lua.eval(f"WC.Chords.slotHolds({n})")

    def problems():
        return lua.eval("#PROBLEMS")

    # what the file begins a slot's line with is what the step is compared with
    lines = lua.eval('WowCompanion_ExportText("action slots")')
    want("a macro's line", re.search(r"^ 25: (.*)$", lines, re.M).group(1), "macro Forms [spell]")
    want("a spell's line", re.search(r"^ 49: (.*)$", lines, re.M).group(1), "spell 5179 (Wrath) [spell]")
    want("a macro's holds", holds(25), "macro Forms")
    want("a spell's holds", holds(49), "spell 5179")

    # written from the file as it stands: lands
    out = answer(lua_step(60, "macro", "Food", "empty"))
    want("a right holds lands", holds(60), "macro Food")
    if not (len(out) == 1 and out[0].startswith("bar 60: slot 60: macro Food, was empty")):
        fails.append(f"its record: {out!r}")

    # the player moves the button: the same step again leaves the slot
    lua.execute("SLOTS[61], SLOTS[60] = SLOTS[60], nil")
    was = problems()
    out = answer(lua_step(60, "spell", "Healing Touch", "macro Food"))
    want("a stale step leaves the slot", holds(60), "empty")
    want("a stale step's refusal says what the slot holds", out,
         ["bar steps: refused, none of this answer's bar steps placed: slot 60 holds empty, not macro Food"])
    if "slot 60 holds empty, not macro Food" not in lua.eval('WowCompanion_ExportText("steps run")'):
        fails.append("the refusal is not in the live steps run")
    want("the refusal in the player's chat", problems(), was + 1)

    # a form changes the spell the slot shows: no move
    lua.execute("FORM = true")
    want("a form's version, by its base", holds(49), "spell 5179")
    if "spell 5179 (Wrath), now 99999 (Wrath (Moonkin))" not in lua.eval('WowCompanion_ExportText("action slots")'):
        fails.append("the line does not say the form's version")
    answer(lua_step(49, "spell", "Healing Touch", "spell 5179"))
    want("a step over a form's version lands", holds(49), "spell 9889")
    lua.execute("FORM = false")

    # two macros showing one spell: one swapped for the other is a move
    lua.execute("SLOTS[25] = { 'macro', 3 }")
    answer(lua_step(25, "macro", "Food", "macro Forms"))
    want("another macro showing the same spell is not the one named", holds(25), "macro Cat")

    # a swap whose second slot changed: nothing placed, its first slot included
    lua.execute("SLOTS[25], SLOTS[49], SLOTS[50] = { 'macro', 1 }, { 'spell', 5179 }, nil")
    out = answer(lua_step(25, "spell", "Wrath", "macro Forms"), lua_step(49, "macro", "Forms", "spell 9889"))
    want("a half-stale swap places nothing", (holds(25), holds(49)), ("macro Forms", "spell 5179"))
    want("one refusal names the slot", out,
         ["bar steps: refused, none of this answer's bar steps placed: slot 49 holds spell 5179 (Wrath) [spell], not spell 9889"])

    # a swap from the bars as they stand lands whole, each later step holding what the earlier placed
    answer(lua_step(25, "spell", "Wrath", "macro Forms"), lua_step(49, "macro", "Forms", "spell 5179"))
    want("a swap lands whole", (holds(25), holds(49)), ("spell 5179", "macro Forms"))
    answer(lua_step(25, "empty", holds="spell 5179"), lua_step(25, "macro", "Food", "empty"))
    want("a slot's later step holds what its earlier placed", holds(25), "macro Food")

    # no holds, or "empty" over a filled slot: refused, untouched
    out = answer(lua_step(49, "spell", "Wrath"))
    want("a step with no holds", (holds(49), out), ("macro Forms", [
        "bar steps: refused, none of this answer's bar steps placed: slot 49 holds macro Forms [spell], not no holds"]))
    answer(lua_step(49, "spell", "Wrath", "empty"))
    want("holds empty over a filled slot", holds(49), "macro Forms")
    answer(lua_step(49, "empty", holds="macro Food"))
    want("emptying with the wrong holds", holds(49), "macro Forms")
    answer(lua_step(49, "empty", holds="macro Forms"))
    want("emptying with the right holds", holds(49), "empty")
    # The second placement checks what the first actually left in the slot.
    out = answer(lua_step(25, "macro", "Forms", "macro Food"), lua_step(25, "empty", holds="macro Food"))
    want("a stale second placement", (holds(25), out[-1]),
         ("macro Forms", "bar 25: refused: slot 25 holds macro Forms [spell], not macro Food"))

    rules = open(os.path.join(ROOT, "agent", "rules.md"), encoding="utf-8").read() + "\n" + \
        open(os.path.join(ROOT, "agent", "gear.md"), encoding="utf-8").read()
    for example in ('"spell 5179"', '"macro Forms"', '"empty"'):
        if example not in rules:
            fails.append(f"agent/rules.md or agent/gear.md does not show a bar step's holds as {example}")

    for f in fails:
        print("FAIL", f)
    print(f"bar step: {len(fails)} failed")
    sys.exit(1 if fails else 0)


if __name__ == "__main__":
    main()
