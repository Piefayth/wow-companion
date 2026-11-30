-- Quick cast targeted abilities, on Simple Controller: Bars (the player's own, not
-- released; 2026-11-30). A bar slot holding a spell or item placed on the ground (one with
-- a circle, qc.GROUND) is given a tap and a hold through Bars' API (SimpleControllerBars):
-- the press casts it as the bar does, so Blizzard's circle is up while held; a hold's
-- release places it at the circle ([@cursor] with the circle up places there, measured);
-- a tap's drops the circle and casts at the aim point ([@cursor]: in gamepad mode the
-- game's cursor sits at the screen's centred aim point, measured). Disable the addon to
-- turn it off.
local _, qc = ...

-- The line that casts slot's spell or item at the aim point, or nil when it is not one
-- placed on the ground.
local function groundCast(slot)
	local kind, id = GetActionInfo(slot)
	if kind == "spell" and id and qc.GROUND[id] then
		local name = C_Spell.GetSpellName(id)
		if not name then return nil end
		local rank = C_Spell.GetSpellSubtext(id)
		if rank and rank:find("%d") then name = ("%s(%s)"):format(name, rank) end
		return "/cast [@cursor] " .. name
	elseif kind == "item" and id then
		local _, spell = C_Item.GetItemSpell(id)
		if spell and qc.GROUND[spell] then return "/use [@cursor] item:" .. id end
	end
end

local function sync()
	local presses = {}
	for _, slot in ipairs(SimpleControllerBars.Slots()) do
		local text = groundCast(slot)
		if text then presses[slot] = { down = true, tap = "/stopspelltarget\n" .. text, hold = text } end
	end
	SimpleControllerBars.SetPresses("QuickCast", presses)
end

-- the events come in bursts (every slot at login): one sync after each burst
local pending
local events = CreateFrame("Frame")
for _, event in ipairs({ "PLAYER_ENTERING_WORLD", "ACTIONBAR_SLOT_CHANGED", "SPELLS_CHANGED" }) do
	events:RegisterEvent(event)
end
events:SetScript("OnEvent", function()
	if pending then return end
	pending = true
	C_Timer.After(0, function()
		pending = nil
		sync()
	end)
end)
