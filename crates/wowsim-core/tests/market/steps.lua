C_Map.GetPlayerMapPosition = function() return { x = 0.5, y = 0.6 } end
GetPlayerFacing = function() return 1 end
InCombatLockdown = function() return false end
local MAP_ART = { new = function() return {
	Draw = function() return { layerWidth = 1002, layerHeight = 668 } end, Layout = function() end, Shade = function() end } end }
WC.Has = function(cap) return cap == "mapArt" end
WC.Use = function(cap) return cap == "mapArt" and MAP_ART or nil end
local function place(name, map, x, y, npc) return { name = name, map = map, x = x, y = y, npc = npc } end
local A, B, C, D, F = place("Smith", 1454, 40, 50, 1), place("Innkeeper", 1454, 45, 55, 2), place("Mailbox", 1454, 52, 60, 3),
	place("Auction house", 1454, 60, 48, 4), place("Trak'gen", 1411, 30, 30, 5)
STEPS = {}
for i, s in ipairs({ { A, true }, { B, true }, { C }, { C }, { D }, { F } }) do
	STEPS[i] = { id = i, step = i, plan = "Town run", text = ("Step %d at %s"):format(i, s[1].name),
		place = { npc = s[1].npc }, at = s[1], done = {}, doneAt = s[2] and 1 or nil, added = 0 }
end
STEPS[4].done = { collected = { source = "auction" } }
STEPS[5].done = { bought = { item = 3730, count = 200, got = 0 } }
STEPS[5].failed = { why = "200 quoted at 1s77c each, limit 1s49c", at = 0 }
STANDING = { id = 9, text = "Scan the Orgrimmar house", place = { nearest = "auction" }, at = D, done = {}, added = 1 }
AIMED = nil
function RegisterStateDriver(button, name, condition)
	assert(name == "fight" and condition == "[combat] combat; free")
	ERRAND_ACTION = button
end
WC.Errands = {
	Plan = function(name) return name == "Town run" and STEPS or {} end,
	List = function()
		local out = {}
		for _, e in ipairs(STEPS) do if not e.doneAt then out[#out + 1] = e end end
		out[#out + 1] = STANDING
		return out
	end,
	Where = function(e) return e.at end, Measured = function(id) return { yards = 35 * id } end,
	Following = function() return "Town run" end, TrackerHidden = function() return false end,
	Aim = function(e) AIMED = e.id return true end,
	Pressing = function(e) PRESSING = e.id end,
	CurrentStep = function(plan)
		for _, e in ipairs(STEPS) do if e.plan == plan and not e.doneAt then return e end end
	end,
	Get = function(id)
		for _, e in ipairs(STEPS) do if e.id == id then return e end end
		if STANDING.id == id then return STANDING end
	end,
	HaveOf = function(c) return 0, c.items[1] end, SkillRank = function() return 0 end, ZoneName = function() return "A zone" end,
}
MAILOPEN = true
WC.Mail.CanCollect = function() return true end
WC.Mail.CanCompose = function() return true end
WC.Mail.House = function() end
COLLECTED = nil
WC.Mail.Collect = function(pick)
	assert(WC.Pressing() and pick == WC.Mail.House)
	COLLECTED = (COLLECTED or 0) + 1
end
