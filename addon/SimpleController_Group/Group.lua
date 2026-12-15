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
	g.a:SetFromAlpha(to)
	g.a:SetToAlpha(to)
	g.to = to
	g:Play()
end

-- Two parts of each Blizzard group cell ignore their parent's alpha, so the fade above leaves
-- them on screen under ours: the target border (selectionHighlight, RaidFrame-TargetFrame) and
-- the ready check icon (CompactUnitFrame.xml:50, 87). Each gets its own fade, found by walking
-- Blizzard's containers (reads only), out of a fight; new cells are picked up as they come.
local function strays(f, out, depth)
	if depth > 4 then return end
	if f.selectionHighlight then out[#out + 1] = f.selectionHighlight end
	if f.readyCheckIcon then out[#out + 1] = f.readyCheckIcon end
	for _, child in ipairs({ f:GetChildren() }) do strays(child, out, depth + 1) end
end
local function fadeStrays(to)
	if InCombatLockdown() then return end
	for _, n in ipairs({ 'CompactPartyFrame', 'CompactRaidFrameContainer' }) do
		local list = {}
		if _G[n] then strays(_G[n], list, 0) end
		for _, region in ipairs(list) do
			local g = fades[region]
			if g and g.to ~= to or not g and to == 0 then fade(region, to) end
		end
	end
end
local on = false
local function isOn() return on end
local function hideStrays() if on then fadeStrays(0) end end

local function turnOn()
	on = true
	local party, raid = G.Holders()
	RegisterStateDriver(party, 'visibility', '[group:raid] hide; [group:party] show; hide')
	RegisterStateDriver(raid, 'visibility', '[group:raid] show; hide')
	for _, n in ipairs(THEIRS) do fade(_G[n], 0) end
	fadeStrays(0)
	SimpleControllerBars.SetGroupCursor(G.Cursor())
	G.PaintAll()
	G.SyncCursor()
end

local function turnOff()
	on = false
	local party, raid = G.Holders()
	UnregisterStateDriver(party, 'visibility')
	UnregisterStateDriver(raid, 'visibility')
	party:Hide()
	raid:Hide()
	G.HideRing()
	for _, n in ipairs(THEIRS) do fade(_G[n], 1) end
	fadeStrays(1)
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
		G.Build(db.layout)
		G.BuildCursor(isOn)
		G.StartPainting(isOn, hideStrays)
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
		if not G.Built() then return end
		if msg == 'on' then turnOn() else turnOff() end
		say(msg == 'on' and 'Group frames on.' or "Group frames off: Blizzard's are back.")
	end)
end
