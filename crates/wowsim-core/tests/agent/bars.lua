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
