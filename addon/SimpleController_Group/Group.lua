-- Simple Controller: Group, started at login. Ours stand over Blizzard's party and raid
-- frames, which are faded by an alpha animation of ours, never hidden or stopped: Forever's
-- d-pad group targeting walks them. /scgroup off gives Blizzard's back (out of a fight).
local _, G = ...

local THEIRS = { 'CompactPartyFrame', 'CompactRaidFrameContainer', 'PartyFrame' }
local fades = {}
local function fade(target, to)
	if not target then return end
	local g = fades[target]
	if not g then
		g = CreateFrame('Frame'):CreateAnimationGroup()
		g.a = g:CreateAnimation('Alpha')
		g.a:SetDuration(0.01)
		g.a:SetTarget(target)
		g:SetToFinalAlpha(true)
		fades[target] = g
	end
	g:Stop()
	g.a:SetFromAlpha(target:GetAlpha())
	g.a:SetToAlpha(to)
	g:Play()
end

local function turnOn()
	G.on = true
	RegisterStateDriver(G.party, 'visibility', '[group:raid] hide; [group:party] show; hide')
	RegisterStateDriver(G.raid, 'visibility', '[group:raid] show; hide')
	for _, n in ipairs(THEIRS) do fade(_G[n], 0) end
	SimpleControllerBars.SetGroupCursor(G.cursor)
	G.PaintAll()
	G.SyncCursor()
end

local function turnOff()
	G.on = false
	UnregisterStateDriver(G.party, 'visibility')
	UnregisterStateDriver(G.raid, 'visibility')
	G.party:Hide()
	G.raid:Hide()
	G.ring:Hide()
	for _, n in ipairs(THEIRS) do fade(_G[n], 1) end
	SimpleControllerBars.SetGroupCursor(nil)
end

local function say(s) SimpleController.Say(s, 'Group') end

local f = CreateFrame('Frame')
f:RegisterEvent('PLAYER_LOGIN')
f:RegisterEvent('ADDON_ACTION_BLOCKED')
f:RegisterEvent('ADDON_ACTION_FORBIDDEN')
f:SetScript('OnEvent', function(_, event, who, what)
	if event ~= 'PLAYER_LOGIN' then
		if who == 'SimpleController_Group' then G.Log(event .. ' ' .. tostring(what)) end
		return
	end
	local db = SimpleControllerGroupDB or {}
	SimpleControllerGroupDB = db
	for k, v in pairs(G.DEFAULTS) do if db[k] == nil then db[k] = v end end
	for k, v in pairs(G.DEFAULTS.layout) do if db.layout[k] == nil then db.layout[k] = v end end
	G.WatchTaint()
	SimpleController.AfterCombat(function()
		G.Build()
		G.StartPainting()
		if db.enabled then turnOn() end
		G.Log('login, ' .. (db.enabled and 'on' or 'off'))
	end)
end)

SLASH_SCGROUP1 = '/scgroup'
SlashCmdList.SCGROUP = function(msg)
	msg = (msg or ''):lower()
	if msg ~= 'on' and msg ~= 'off' then say('/scgroup on or /scgroup off') return end
	SimpleControllerGroupDB.enabled = msg == 'on'
	SimpleController.AfterCombat(function()
		if not G.built then return end
		if msg == 'on' then turnOn() else turnOff() end
		say(msg == 'on' and 'Group frames on.' or "Group frames off: Blizzard's are back.")
	end)
end
