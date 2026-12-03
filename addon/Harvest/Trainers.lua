-- Trainer windows: one "trainer" record when one opens and again whenever what it lists
-- changes while it is open (a filter switched, a service learned). Per service its spell
-- (the ID the game's own tooltip for it carries), its cost in copper, the level and the
-- skill rank it needs (which skill line is the spell's own, in the client's tables), and
-- its state: available, unavailable, or used (known: those rows are wrong in this game,
-- fields.md, and kept only as the game gave them). A service the game gave no spell for,
-- or hid any part of, is left out and counted (hid); filtered says the window's
-- available or unavailable filter was off. Either way that list proves no absence.
-- The NPC's reaction to the player (reaction: UnitReaction) is written with the list: a cost falls
-- with the player's standing (8 spells 10% apart by character, the Fable audit's 1). The
-- used filter is not counted: its rows are wrong, and it is off by default (read
-- 2026-12-02: available and unavailable on, used off); before schema 5 filtered counted it
-- too.
local H = Harvest
local M = H.Model

local SHOWN = { "available", "unavailable" } -- the filters a whole list needs on
local last -- the open window's last list, as a line without its time and place

local function row(i)
	local _, state, _, level = GetTrainerServiceInfo(i)
	state = H.Read("trainer.state", state)
	if state == "header" then return false end
	local data = C_TooltipInfo.GetTrainerService(i)
	local _, rank = GetTrainerServiceSkillReq(i)
	local r = { spell = data and H.Read("trainer.spell", data.id), cost = H.Read("trainer.cost", GetTrainerServiceCost(i)),
		level = H.Read("trainer.level", level), rank = H.Read("trainer.rank", rank), state = state }
	if not (r.spell and r.cost and r.state) then return nil end
	return r
end

local function read()
	local src, npc = H.Parse(H.Read("trainer.guid", UnitGUID("npc")))
	if src ~= "npc" then return end
	local rows, hid = {}, 0
	for i = 1, H.Read("trainer.rows", GetNumTrainerServices()) or 0 do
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
		reaction = H.Read("trainer.reaction", UnitReaction("npc", "player")) }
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
