-- Trainer windows: one "trainer" record whenever what the open window lists changes (a filter
-- switched, a service learned), from its first list with any service in it: the game fills a
-- trainer's list after TRAINER_SHOW, so a list with nothing at the show is not loaded, never
-- "teaches nothing" (every visit wrote one before schema 17, then the real list a second later:
-- the 2026-12-04 audit's 1). Per service the ID its own tooltip carries (a spell, or an item
-- where the tooltip is an item's: item, schema 17), its cost, the level and the skill rank it
-- needs (which skill line is the spell's own, in the client's tables), the skill line it teaches as
-- the game names it (profession: GetTrainerServiceSkillLine, "Fishing"; schema 24), and its state:
-- available, unavailable, or used (known: those rows are wrong in this game, fields.md, and
-- kept only as the game gave them). A service the game gave no ID for, or hid any part of, is
-- left out and counted (hid); filtered says the window's available or unavailable filter was
-- off. Either way that list proves no absence.
-- The trainer's kind (type: C_Trainer.GetTrainerType, Enum.TrainerType: 0 general (class
-- trainers and weapon masters; riding unmeasured), 2 tradeskills, 3 pet; schema 17), as Blizzard's
-- own trainer window tells them. A pet trainer's cost is training points, every other's copper.
-- The NPC's reaction to the player (reaction: UnitReaction) is written with the list: a cost falls
-- with the player's standing (8 spells 10% apart by character, the Fable audit's 1). The
-- used filter is not counted: its rows are wrong, and it is off by default (read
-- 2026-12-02: available and unavailable on, used off); before schema 5 filtered counted it
-- too. The window's place and the trainer's life are its dialog line's (Units.lua).
local H = Harvest
local M = H.Model

local SHOWN = { "available", "unavailable" } -- the filters a whole list needs on
local last -- the open window's last list, as a line without its time and place

local function row(i)
	local _, state, _, level = GetTrainerServiceInfo(i)
	state = H.Read("trainer.state", state)
	if state == "header" then return false end
	local data = C_TooltipInfo.GetTrainerService(i)
	local id = data and H.Read("trainer.spell", data.id)
	local kind = data and H.Read("trainer.kind", data.type)
	local item = kind == Enum.TooltipDataType.Item
	local _, rank = GetTrainerServiceSkillReq(i)
	local profession = H.Read("trainer.profession", GetTrainerServiceSkillLine(i))
	local r = { spell = not item and id or nil, item = item and id or nil, cost = H.Read("trainer.cost", GetTrainerServiceCost(i)),
		level = H.Read("trainer.level", level), rank = H.Read("trainer.rank", rank), state = state,
		profession = type(profession) == "string" and profession ~= "" and profession or nil }
	if not (id and kind and r.cost and r.state) then return nil end
	return r
end

local function read()
	local src, npc = H.Parse(H.Read("trainer.guid", UnitGUID("npc")))
	if src ~= "npc" then return end
	local n = H.Read("trainer.rows", GetNumTrainerServices())
	if not n then return end
	if n == 0 and not last then return H.Count("trainer.unloaded") end
	local rows, hid = {}, 0
	for i = 1, n do
		local r = row(i)
		if r then rows[#rows + 1] = r elseif r == nil then hid = hid + 1 end
	end
	local off, unknown = false, false
	for _, state in ipairs(SHOWN) do
		local shown = H.Read("trainer.filter", GetTrainerServiceTypeFilter(state))
		if shown == false then off = true elseif shown == nil then unknown = true end
	end
	local filtered = false
	if off then filtered = true elseif unknown then filtered = nil end
	local rec = { kind = "trainer", npc = npc, rows = rows, filtered = filtered, hid = hid > 0 and hid or nil,
		reaction = H.Read("trainer.reaction", UnitReaction("npc", "player")), type = H.Read("trainer.type", C_Trainer.GetTrainerType()) }
	local line = M.Line(rec, 0)
	if line == last then return end
	last = line
	rec.map, rec.x, rec.y = H.Place()
	H.Write(rec)
end

H.Events({
	TRAINER_SHOW = function() last = nil read() end,
	TRAINER_UPDATE = read,
	TRAINER_CLOSED = function() last = nil end,
})
