-- What each cell shows, from unit events. The rule of this file: a value from the game goes
-- straight to a sink that takes secrets (a StatusBar, SetText, SetAlphaFromBoolean); the only
-- branch on one is issecretvalue, and its other arm is a fixed look. Never an error on a
-- secret: a Lua error of ours inside an event in a match is a taint risk.
local _, G = ...
local secret, probe = G.Secret, G.Probe

local function exists(unit)
	local present = UnitExists(unit)
	return not secret(present) and present
end

-- the unit a cell shows: the vehicle while its player has the vehicle UI (as Blizzard's
-- CompactUnitFrame_UpdateInVehicle); the secure button swaps its own target (toggleForVehicle)
local function shown(c)
	local unit = c.unit
	local v = UnitHasVehicleUI(unit)
	if not secret(v) and v then
		local inRaid = UnitInRaid(unit)
		if secret(inRaid) then return unit end
		local vehicle = not inRaid or UnitTargetsVehicleInRaidUI(unit)
		if not secret(vehicle) and vehicle then
			local prefix, id = unit:match('^(%a-)(%d*)$')
			local pet = prefix == 'player' and 'pet' or (prefix .. 'pet' .. id)
			if exists(pet) then return pet end
		end
	end
	return unit
end

local function orZero(v) if secret(v) then return v end return v or 0 end

local P = {}

function P.health(c)
	local d = c.shown or c.unit
	local max = UnitHealthMax(d)
	probe('health', max)
	c.health:SetMinMaxValues(0, max)
	c.health:SetValue(UnitHealth(d))
	c.heal:SetMinMaxValues(0, max)
	c.absorb:SetMinMaxValues(0, max)
	c.healAbsorb:SetMinMaxValues(0, max)
	local heal = UnitGetIncomingHeals(d)
	probe('heals', heal)
	c.heal:SetValue(orZero(heal))
	c.absorb:SetValue(orZero(UnitGetTotalAbsorbs(d)))
	c.healAbsorb:SetValue(orZero(UnitGetTotalHealAbsorbs(d)))
end

function P.name(c)
	local n = UnitName(c.unit)
	probe('name', n)
	c.name:SetText(n)
	if (c.shown or c.unit) ~= c.unit then c.health:SetStatusBarColor(0, 0.6, 0.2) return end
	local _, class = UnitClass(c.unit)
	probe('class', class)
	local col = not secret(class) and class and RAID_CLASS_COLORS[class]
	if col then c.health:SetStatusBarColor(col.r, col.g, col.b) else c.health:SetStatusBarColor(0.2, 0.75, 0.3) end
end

function P.target(c)
	local is = UnitIsUnit(c.unit, 'target')
	probe('isTarget', is)
	c.mark:SetAlphaFromBoolean(is, 1, 0)
end

-- Blizzard's range fade: out of range at half alpha; yourself always full
function P.range(c)
	local me = UnitIsUnit(c.unit, 'player')
	if not secret(me) and me then c:SetAlpha(1) return end
	local inRange, checked = UnitInRange(c.unit)
	probe('range', inRange)
	if secret(inRange) or secret(checked) then
		c:SetAlphaFromBoolean(inRange, 1, 0.5)
	else
		c:SetAlpha((checked and not inRange) and 0.5 or 1)
	end
end

-- Offline, Dead, Ghost; a secret one shows nothing
function P.status(c)
	local unit = c.unit
	local online, ghost, dead = UnitIsConnected(unit), UnitIsGhost(unit), UnitIsDeadOrGhost(unit)
	probe('status', dead)
	if secret(online) or secret(ghost) or secret(dead) then c.status:SetText('') return end
	c.status:SetText(not online and PLAYER_OFFLINE or ghost and 'Ghost' or dead and DEAD or '')
end

function P.power(c)
	local d = c.shown or c.unit
	local ptype, token, ar, ag, ab = UnitPowerType(d)
	probe('power', ptype)
	c.power:SetMinMaxValues(0, UnitPowerMax(d, ptype))
	c.power:SetValue(UnitPower(d, ptype))
	local online = UnitIsConnected(c.unit)
	if not secret(online) and not online then c.power:SetStatusBarColor(0.5, 0.5, 0.5) return end
	local col = (not secret(token) and token and PowerBarColor[token]) or (not secret(ptype) and PowerBarColor[ptype])
	if col then c.power:SetStatusBarColor(col.r, col.g, col.b)
	elseif not secret(ar) and not secret(ag) and not secret(ab) and ar then c.power:SetStatusBarColor(ar, ag, ab)
	else c.power:SetStatusBarColor(0, 0, 1) end
end

-- aggro edge: 1 gaining (yellow), 2-3 has it (red); a secret threat shows no edge
function P.aggro(c)
	local t = UnitThreatSituation(c.shown or c.unit)
	probe('threat', t)
	if secret(t) or not t or t == 0 then c.aggro:Hide() return end
	if t >= 2 then c.aggro:SetColorTexture(1, 0, 0, 0.6) else c.aggro:SetColorTexture(1, 0.8, 0, 0.6) end
	c.aggro:Show()
end

local ROLE = { TANK = 'roleicon-tiny-tank', HEALER = 'roleicon-tiny-healer', DAMAGER = 'roleicon-tiny-dps' }
local READY = { ready = 'UI-LFG-ReadyMark', notready = 'UI-LFG-DeclineMark', waiting = 'UI-LFG-PendingMark' }
function P.icons(c)
	local unit = c.unit
	local role = UnitGroupRolesAssigned(unit)
	probe('role', role)
	if not secret(role) and role and ROLE[role] then c.role:SetAtlas(ROLE[role]) c.role:Show() else c.role:Hide() end
	local i = GetRaidTargetIndex(unit)
	probe('marker', i)
	if not secret(i) and i then SetRaidTargetIconTexture(c.marker, i) c.marker:Show() else c.marker:Hide() end
	local r = GetReadyCheckStatus(unit)
	if not secret(r) and r and READY[r] then c.ready:SetAtlas(READY[r]) c.ready:Show() else c.ready:Hide() end
end

-- centre: summon, incoming resurrection, another phase
local SUMMON = { 'RaidFrame-Icon-SummonPending', 'RaidFrame-Icon-SummonAccepted', 'RaidFrame-Icon-SummonDeclined' }
function P.center(c)
	local unit, atlas = c.unit, nil
	local has = C_IncomingSummon.HasIncomingSummon(unit)
	if not secret(has) and has then
		local s, E = C_IncomingSummon.IncomingSummonStatus(unit), Enum.SummonStatus
		if not secret(s) then
			atlas = (s == E.Pending and SUMMON[1]) or (s == E.Accepted and SUMMON[2]) or (s == E.Declined and SUMMON[3]) or nil
		end
	end
	local rez = UnitHasIncomingResurrection(unit)
	if not atlas and not secret(rez) and rez then atlas = 'RaidFrame-Icon-Rez' end
	local ph = UnitPhaseReason(unit)
	if not atlas and not secret(ph) and ph then atlas = 'RaidFrame-Icon-Phasing' end
	if atlas then c.center:SetAtlas(atlas) c.center:Show() else c.center:Hide() end
end

function G.Full(c)
	if not exists(c.unit) then return end
	c.shown = shown(c)
	P.name(c) P.health(c) P.target(c) P.range(c) P.status(c) P.power(c) P.aggro(c) P.icons(c) P.center(c)
	G.AuraUnit(c)
end
function G.PaintAll() for _, c in ipairs(G.Cells()) do G.Full(c) end end

-- unit events: each names the parts it changes
local ON = {
	UNIT_HEALTH = { P.health, P.status }, UNIT_MAXHEALTH = { P.health },
	UNIT_HEAL_PREDICTION = { P.health }, UNIT_ABSORB_AMOUNT_CHANGED = { P.health },
	UNIT_HEAL_ABSORB_AMOUNT_CHANGED = { P.health }, UNIT_NAME_UPDATE = { P.name },
	UNIT_CONNECTION = { P.status, P.power }, UNIT_FLAGS = { P.status },
	UNIT_IN_RANGE_UPDATE = { P.range }, UNIT_POWER_UPDATE = { P.power }, UNIT_MAXPOWER = { P.power },
	UNIT_DISPLAYPOWER = { P.power }, UNIT_THREAT_SITUATION_UPDATE = { P.aggro },
	UNIT_PHASE = { P.center }, INCOMING_RESURRECT_CHANGED = { P.center }, INCOMING_SUMMON_CHANGED = { P.center },
	UNIT_ENTERED_VEHICLE = 'full', UNIT_EXITED_VEHICLE = 'full', UNIT_PET = 'full',
}

-- every cell showing a unit, by its own token or the vehicle it shows
local function cellsOf(u)
	local out = {}
	for _, c in ipairs(G.CellsByUnit(u) or {}) do out[#out + 1] = c end
	for _, c in ipairs(G.Cells()) do if c.shown == u and c.unit ~= u then out[#out + 1] = c end end
	return out
end

function G.StartPainting(isOn, fadeStrays)
	local f = CreateFrame('Frame')
	for e in pairs(ON) do f:RegisterEvent(e) end
	for _, e in ipairs({ 'GROUP_ROSTER_UPDATE', 'PLAYER_TARGET_CHANGED', 'RAID_TARGET_UPDATE',
		'PLAYER_ROLES_ASSIGNED', 'READY_CHECK', 'READY_CHECK_CONFIRM', 'READY_CHECK_FINISHED',
		'PLAYER_REGEN_ENABLED', 'PLAYER_ENTERING_WORLD' }) do f:RegisterEvent(e) end
	f:SetScript('OnEvent', function(_, event, u)
		local parts = ON[event]
		if parts then
			if secret(u) or type(u) ~= 'string' then return end
			for _, c in ipairs(cellsOf(u)) do
				if exists(c.unit) then
					if parts == 'full' then G.Full(c) else for _, p in ipairs(parts) do p(c) end end
				end
			end
		elseif event == 'PLAYER_TARGET_CHANGED' then
			for _, c in ipairs(G.Cells()) do if exists(c.unit) then P.target(c) end end
			G.SyncCursor()
		elseif event == 'RAID_TARGET_UPDATE' or event == 'PLAYER_ROLES_ASSIGNED' or event:match('^READY_CHECK') then
			for _, c in ipairs(G.Cells()) do if exists(c.unit) then P.icons(c) end end
			if event == 'READY_CHECK_FINISHED' then
				C_Timer.After(5, function() for _, c in ipairs(G.Cells()) do c.ready:Hide() end end)
			end
		else
			G.PaintAll()
			G.SyncCursor()
			fadeStrays()
		end
	end)
	-- range also on a clock: the event does not fire for every change of distance
	C_Timer.NewTicker(2, fadeStrays)
	C_Timer.NewTicker(0.5, function()
		if not isOn() then return end
		for _, c in ipairs(G.Cells()) do if c:IsVisible() and exists(c.unit) then P.range(c) end end
	end)
end
