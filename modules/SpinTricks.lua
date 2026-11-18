-- Spin tricks (the player, 2026-11-18): turning while airborne out of combat is
-- scored. Each full 360 in one jump counts; jumps that each spin at least once,
-- the next taken off within COMBO_GAP seconds of landing, chain into a combo.
-- While a combo is on, a ring of pips fills with the turn of the spin under way,
-- the combo's count is big in its middle, the degrees count up live under
-- it, and the combo stays on screen until it breaks,
-- saying why. Facing comes from GetPlayerFacing (nil in instances: nothing
-- scores there).
local M = WC.Module('SpinTricks')
local S = WC.Settings('SpinTricks', { bestSpin = 0, bestCombo = 0, bestDegrees = 0 })

local COMBO_GAP = 1.5
local TAU = 2 * math.pi
local PIPS = 24
local RADIUS = 58
local DISC = 'Interface\\CharacterFrame\\TempPortraitAlphaMask'
local NAMES = { 'Spin', 'Double Spin', 'Triple Spin', 'Quad Spin', 'Quint Spin' }
local SOUNDS = { 'IG_QUEST_LIST_COMPLETE', 'UI_GARRISON_TOAST_MISSION_COMPLETE', 'UI_ADVENTURES_ADVENTURER_LEVEL_UP' }

local HEAD = WowCompanion_Style and WowCompanion_Style.HEAD or { 0.93, 0.85, 0.68 }
local LIT = WowCompanion_Style and WowCompanion_Style.BRONZE_LIT or { 0.95, 0.80, 0.53 }

local function sound(spins)
	local id = SOUNDKIT and SOUNDKIT[SOUNDS[math.min(spins, #SOUNDS)]]
	if id then PlaySound(id) end
end

local function commas(n)
	local s = tostring(n)
	while true do
		local r, k = s:gsub('^(%d+)(%d%d%d)', '%1,%2')
		s = r
		if k == 0 then return s end
	end
end

local function build()
	local f = WCSpinTricksFrame or CreateFrame('Frame', 'WCSpinTricksFrame', UIParent)
	f:SetSize(2 * RADIUS + 20, 2 * RADIUS + 20)
	f:SetPoint('CENTER', UIParent, 'CENTER', 0, 210)
	f:SetFrameStrata('HIGH')
	if not f.pips then
		f.pips = {}
		for i = 1, PIPS do
			local p = f:CreateTexture(nil, 'ARTWORK')
			p:SetTexture(DISC)
			p:SetSize(11, 11)
			local a = math.pi / 2 - (i - 0.5) / PIPS * TAU
			p:SetPoint('CENTER', f, 'CENTER', RADIUS * math.cos(a), RADIUS * math.sin(a))
			f.pips[i] = p
		end
		-- the combo is the big number in the ring, the degrees under it
		f.combo = f:CreateFontString(nil, 'OVERLAY', 'GameFontNormalHuge')
		f.combo:SetPoint('CENTER', f, 'CENTER', 0, 10)
		f.combo:SetFont(f.combo:GetFont(), 42, 'THICKOUTLINE')
		f.degrees = f:CreateFontString(nil, 'OVERLAY', 'GameFontNormalHuge')
		f.degrees:SetPoint('TOP', f.combo, 'BOTTOM', 0, -2)
		f.degrees:SetFont(f.degrees:GetFont(), 20, 'OUTLINE')
		f.trick = f:CreateFontString(nil, 'OVERLAY', 'GameFontNormalHuge')
		f.trick:SetPoint('BOTTOM', f, 'TOP', 0, 4)
		f.trick:SetFont(f.trick:GetFont(), 40, 'THICKOUTLINE')
		f.note = f:CreateFontString(nil, 'OVERLAY', 'GameFontHighlight')
		f.note:SetPoint('TOP', f, 'BOTTOM', 0, -2)
		local pop = f:CreateAnimationGroup()
		local grow = pop:CreateAnimation('Scale')
		grow:SetTarget(f.trick)
		grow:SetScaleFrom(1.6, 1.6); grow:SetScaleTo(1, 1); grow:SetDuration(0.18); grow:SetSmoothing('OUT')
		f.pop = pop
		local out = f:CreateAnimationGroup()
		local fade = out:CreateAnimation('Alpha')
		fade:SetFromAlpha(1); fade:SetToAlpha(0); fade:SetStartDelay(2.5); fade:SetDuration(0.6)
		out:SetScript('OnFinished', function() f:Hide() end)
		f.out = out
	end
	f:Hide()
	return f
end

-- the ring: `fill` pips of the spin under way lit
local function ring(f, fill)
	for i, p in ipairs(f.pips) do
		if i <= fill then p:SetVertexColor(LIT[1], LIT[2], LIT[3], 1) else p:SetVertexColor(0.35, 0.3, 0.22, 0.6) end
	end
end

function M:Enable()
	local f = build()
	f.combo:SetTextColor(LIT[1], LIT[2], LIT[3])
	f.degrees:SetTextColor(HEAD[1], HEAD[2], HEAD[3])
	f.trick:SetTextColor(LIT[1], LIT[2], LIT[3])
	local air, last, turned = false, nil, 0
	local combo, degrees, landedAt = 0, 0, nil

	local function live()
		f.out:Stop()
		f:SetAlpha(1)
		f:Show()
	end

	-- the combo breaks: its total stays a moment with why, then fades
	local function endCombo(why)
		local record = combo >= 2 and combo > S.bestCombo
		if record then S.bestCombo = combo end
		if degrees > S.bestDegrees then S.bestDegrees = degrees end
		if f:IsShown() then
			ring(f, 0)
			f.degrees:SetText(commas(degrees) .. '°')
			f.combo:SetText(combo >= 1 and ('x%d'):format(combo) or '')
			f.note:SetText((record and '|cffffd100New best combo!|r  ' or '') .. (why or '')
				.. ('   |cff9a9a9abest x%d|r'):format(S.bestCombo))
			f.out:Play()
		end
		combo, degrees, landedAt = 0, 0, nil
	end

	local driver = WCSpinTricksDriver or CreateFrame('Frame', 'WCSpinTricksDriver')
	driver:SetScript('OnUpdate', function()
		local now = GetTime()
		if InCombatLockdown() or IsFlying() or IsSwimming() then
			if air or combo > 0 then
				air, last, turned = false, nil, 0
				endCombo('combat, swimming or flying')
			end
			return
		end
		if IsFalling() then
			local facing = GetPlayerFacing()
			if not facing then air, last = false, nil; return end
			if not air then
				air, last, turned = true, facing, 0
				if landedAt and now - landedAt > COMBO_GAP then endCombo('too long on the ground') end
				if combo == 0 then f.trick:SetText('') end
				return
			end
			local d = facing - last
			if d > math.pi then d = d - TAU elseif d < -math.pi then d = d + TAU end
			turned, last = turned + d, facing
			local deg = math.abs(turned) * 360 / TAU
			if deg >= 15 or combo > 0 then
				live()
				ring(f, math.floor((deg % 360) / (360 / PIPS)))
				f.degrees:SetText(commas(degrees + math.floor(deg)) .. '°')
				f.combo:SetText(combo > 0 and ('x%d'):format(combo) or '')
				f.note:SetText('')
			end
		elseif air then
			air = false
			local spins = math.floor(math.abs(turned) / TAU)
			if spins == 0 then
				local short = math.floor(math.abs(turned) * 360 / TAU)
				turned = 0
				if combo > 0 or short >= 15 then endCombo(('landed at %d°, short of a full spin'):format(short)) end
				return
			end
			turned = 0
			combo, degrees, landedAt = combo + 1, degrees + spins * 360, now
			local record = spins > S.bestSpin
			if record then S.bestSpin = spins end
			sound(spins)
			live()
			ring(f, PIPS)
			f.degrees:SetText(commas(degrees) .. '°')
			f.combo:SetText(('x%d'):format(combo))
			f.trick:SetText(('%d!  %s'):format(spins * 360, NAMES[spins] or (spins .. ' Spins')))
			f.note:SetText(record and spins > 1 and '|cffffd100New best spin!|r' or 'jump again!')
			f.pop:Stop()
			f.pop:Play()
		elseif landedAt and now - landedAt > COMBO_GAP then
			endCombo('too long on the ground')
		end
	end)
	self.driver = driver
end

function M:Disable()
	if self.driver then self.driver:SetScript('OnUpdate', nil) end
	if WCSpinTricksFrame then WCSpinTricksFrame:Hide() end
end
