"""An errand's done kinds (python -I tools/test_errand_kinds.py; needs lupa).

Loads the real Errands.lua on a stand-in of the game and holds its one table of kinds to what
reads it: an errand with no `done` is refused with every kind named; each kind's wrong shape is
refused with its own words and its right shape accepted; the events registered are the kinds'
own; a visit is seen at the window it names and a point reached on the two-second look; every
change (an errand added, edited, removed, done) is told on the bus as ERRANDS_CHANGED, which what
shows the errands draws from; and every kind is named, `kind=`, in the agents' rules (agent/*.md),
so a kind the agents cannot learn of fails here.
"""
import glob
import os
import re
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import luagame  # noqa: E402

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")
FILE = os.path.join(ROOT, "addon", "WowCompanion_Errands", "Errands.lua")

GAME = r"""
EVENTS, SCRIPTS = {}, {}
function CreateFrame()
	return {
		RegisterEvent = function(_, ev) EVENTS[ev] = true end,
		SetScript = function(_, k, f) SCRIPTS[k] = f end,
	}
end
WowCompanionErrandsDB = {}
SENT = {}
NPC, MAP, LEVEL, HERE = 0, 1, 10, { 1, 0, 0 }
WC = {
	Saved = function() end,
	Module = function() return { On = function() end } end,
	Send = function(msg) SENT[msg] = (SENT[msg] or 0) + 1 end,
	Export = { Section = function() end },
	Say = function() end,
	Safely = function(_, f) return f() end,
	Market = { Latest = function() return nil end },
	Use = function(cap)
		if cap == "nav" then
			return {
				here = function() return HERE[1], HERE[2], HERE[3] end,
				world = function(map, x, y) return map, x, y end,
			}
		end
	end,
}
C_Timer = { After = function() end }
function UnitFullName() return "Tester", "Realm" end
function GetNormalizedRealmName() return "Realm" end
function UnitGUID(unit) if unit == "npc" and NPC > 0 then return "Creature-0-0-0-0-" .. NPC .. "-0" end end
function UnitLevel() return LEVEL end
function UnitFactionGroup() return "Horde" end
function GetProfessions() return 1 end
function GetProfessionInfo() return "Skinning", nil, 50 end
function InCombatLockdown() return false end
function GetTime() return 0 end
function tContains(t, v) for _, x in ipairs(t) do if x == v then return true end end end
function strsplit(sep, s)
	local out = {}
	for part in (s .. sep):gmatch("(.-)" .. sep:gsub("%-", "%%-")) do out[#out + 1] = part end
	return unpack(out)
end
time = os.time
C_Item = { GetItemInfoInstant = function(id) return id < 100000 and id or nil end, GetItemCount = function() return 0 end }
C_Map = {
	GetMapInfo = function(id) if id < 5000 then return { name = "map " .. id, parentMapID = 0 } end end,
	GetBestMapForUnit = function() return MAP end,
}
C_TradeSkillUI = { GetTradeSkillDisplayName = function() return "?" end }
C_QuestLog = { IsQuestFlaggedCompleted = function() return false end, GetLogIndexForQuestID = function() end, IsComplete = function() return false end }
C_Spell = { GetSpellInfo = function(id) return id < 100000 and {} or nil end }
C_SpellBook = { IsSpellKnown = function() return false end }
Enum = { SpellBookSpellBank = { Player = 0 } }
C_CurrencyInfo = { GetCurrencyInfo = function(id) if id < 5000 then return { quantity = 0 } end end }
"""

# each kind: a wrong shape (refused with words naming the kind) and a right one not yet true
CASES = {
    "have": ("{ item = 'x' }", "{ item = 25, count = 2 }"),
    "bought": ("{ item = 25 }", "{ items = { 25, 26 } }"),
    "posted": ("{ item = 25 }", "{ item = 25, count = 3 }"),
    "visit": ("{ npc = 3, kind = 'mailbox' }", "{ npc = 3, kind = 'merchant' }"),
    "reach": ("{ map = 1, x = 500, y = 2 }", "{ map = 1, x = 50, y = 50, r = 10 }"),
    "quest": ("{ id = 7, state = 'begun' }", "{ id = 7 }"),
    "level": ("1", "20"),
    "skill": ("{ name = 'Juggling', rank = 1 }", "{ name = 'Skinning', rank = 100 }"),
    "known": ("{ spell = 999999 }", "{ spell = 133 }"),
    "scanned": ("{ house = 1 }", "{ house = 'Horde' }"),
    "currency": ("{ id = 9999, count = 1 }", "{ id = 3402, count = 5 }"),
}


def main():
    lua = luagame.runtime()
    lua.execute(GAME)
    lua.execute(open(FILE, encoding="utf-8").read())
    fails = []

    def want(what, got, expect):
        if got != expect:
            fails.append(f"{what}: {got!r}, wanted {expect!r}")

    add = lua.eval("function(done) local id, why = WC.Errands.Add{ text = done, done = loadstring('return ' .. done)() } return id or false, why or false end")
    _, why = add("{}")
    listed = re.search(r"\((.*)\)$", why or "")
    kinds = listed.group(1).split(", ") if listed else []
    want("the no-done refusal names every kind", sorted(kinds), sorted(CASES))

    for kind, (wrong, right) in CASES.items():
        _, why = add(f"{{ {kind} = {wrong} }}")
        if not (why and why.startswith(kind)):
            fails.append(f"{kind}'s wrong shape {wrong}: {why!r}")
        id_, why = add(f"{{ {kind} = {right} }}")
        if not id_:
            fails.append(f"{kind}'s right shape {right} refused: {why!r}")

    for ev in ("PLAYER_LOGIN", "BAG_UPDATE_DELAYED", "QUEST_LOG_UPDATE", "PLAYER_LEVEL_UP", "SKILL_LINES_CHANGED",
               "MERCHANT_SHOW", "BANKFRAME_OPENED", "ZONE_CHANGED", "ZONE_CHANGED_NEW_AREA"):
        if not lua.eval(f"EVENTS.{ev}"):
            fails.append(f"{ev} not registered")
    want("TICK is no game event", lua.eval("EVENTS.TICK"), None)

    def open_kinds():
        return [re.match(r"\{ (\w+)", e.text).group(1) for e in lua.eval("WC.Errands.List()").values()]

    # a merchant window with another NPC sees nothing; with the visit's NPC it is done
    lua.execute("NPC = 4 SCRIPTS.OnEvent(nil, 'MERCHANT_SHOW')")
    want("a visit to another NPC", "visit" in open_kinds(), True)
    lua.execute("NPC = 3 SCRIPTS.OnEvent(nil, 'MERCHANT_SHOW')")
    want("a visit to its NPC", "visit" in open_kinds(), False)
    # the point reached is seen on the two-second look
    lua.execute("HERE = { 1, 52, 50 } SCRIPTS.OnUpdate(nil, 2.5)")
    want("a point reached", "reach" in open_kinds(), False)
    lua.execute("LEVEL = 20 SCRIPTS.OnEvent(nil, 'PLAYER_LEVEL_UP')")
    want("a level reached", "level" in open_kinds(), False)

    def told(what, code):
        before = lua.eval("SENT.ERRANDS_CHANGED or 0")
        lua.execute(code)
        if lua.eval("SENT.ERRANDS_CHANGED or 0") <= before:
            fails.append(f"{what} sends no ERRANDS_CHANGED: a page showing the errands is never drawn again")

    told("an errand added", "WC.Errands.Add{ text = 'told', done = { level = 30 } }")
    told("an errand edited", "WC.Errands.Edit('told', { text = 'told again' })")
    told("an errand removed", "WC.Errands.Remove('told again')")
    lua.execute("WC.Errands.Add{ text = 'done soon', done = { level = 30 } }")
    told("an errand done", "LEVEL = 30 SCRIPTS.OnEvent(nil, 'PLAYER_LEVEL_UP')")

    rules = "".join(open(p, encoding="utf-8").read() for p in glob.glob(os.path.join(ROOT, "agent", "*.md")))
    for kind in CASES:
        if not re.search(r"\b" + kind + r"\s*=", rules):
            fails.append(f"agent/*.md never names {kind}=")

    for f in fails:
        print("FAIL", f)
    print(f"errand kinds: {len(CASES)} kinds, {len(fails)} failed")
    sys.exit(1 if fails else 0)


if __name__ == "__main__":
    main()
