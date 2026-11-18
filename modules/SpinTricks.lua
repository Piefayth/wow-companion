-- Spin tricks (the player, 2026-11-18): turning while airborne out of combat is
-- scored. Each full 360 in one jump counts; jumps that each spin at least once,
-- the next taken off within COMBO_GAP seconds of landing, chain into a combo.
-- Facing comes from GetPlayerFacing (nil in instances: nothing scores there).
local M = WC.Module('SpinTricks')
local S = WC.Settings('SpinTricks', { bestSpin = 0, bestCombo = 0, bestDegrees = 0 })

local COMBO_GAP = 1.5
local TAU = 2 * math.pi
local NAMES = { 'Spin', 'Double Spin', 'Triple Spin', 'Quad Spin', 'Quint Spin' }
local SOUNDS = { 'IG_QUEST_LIST_COMPLETE', 'UI_GARRISON_TOAST_MISSION_COMPLETE', 'UI_ADVENTURES_ADVENTURER_LEVEL_UP' }

local HEAD = WowCompanion_Style and WowCompanion_Style.HEAD or { 0.93, 0.85, 0.68 }
local LIT = WowCompanion_Style and WowCompanion_Style.BRONZE_LIT or { 0.95, 0.80, 0.53 }

local function sound(spins)
	local key = SOUNDS[math.min(spins, #SOUNDS)]
	local id = SOUNDKIT and SOUNDKIT[key]
	if id then PlaySound(id) end
end

local function build()
	local f = WCSpinTricksFrame or CreateFrame('Frame', 'WCSpinTricksFrame', UIParent)
	f:SetSize(420, 120)
	f:SetPoint('CENTER', UIParent, 'CENTER', 0, 190)
	f:SetFrameStrata('HIGH')
	if not f.big then
		f.big = f:CreateFontString(nil, 'OVERLAY', 'GameFontNormalHuge')
		f.big:SetPoint('TOP', f, 'TOP', 0, 0)
		f.big:SetFont(f.big:GetFont(), 46, 'THICKOUTLINE')
		f.small = f:CreateFontString(nil, 'OVERLAY', 'GameFontNormalLarge')
		f.small:SetPoint('TOP', f.big, 'BOTTOM', 0, -6)
		f.best = f:CreateFontString(nil, 'OVERLAY', 'GameFontHighlight')
		f.best:SetPoint('TOP', f.small, 'BOTTOM', 0, -4)
		local pop = f:CreateAnimationGroup()
		local grow = pop:CreateAnimation('Scale')
		grow:SetScaleFrom(1.6, 1.6); grow:SetScaleTo(1, 1); grow:SetDuration(0.18); grow:SetSmoothing('OUT')
		local fade = pop:CreateAnimation('Alpha')
		fade:SetFromAlpha(1); fade:SetToAlpha(0); fade:SetStartDelay(2.2); fade:SetDuration(0.6)
		pop:SetScript('OnFinished', function() f:Hide() end)
		f.pop = pop
	end
	f:Hide()
	return f
end

local function show(f, big, small, best)
	f.big:SetText(big)
	f.big:SetTextColor(LIT[1], LIT[2], LIT[3])
	f.small:SetText(small or '')
	f.small:SetTextColor(HEAD[1], HEAD[2], HEAD[3])
	f.best:SetText(best or '')
	f:SetAlpha(1)
	f:Show()
	f.pop:Stop()
	f.pop:Play()
end

local function commas(n)
	local s = tostring(n)
	while true do
		local r, k = s:gsub('^(%d+)(%d%d%d)', '%1,%2')
		s = r
		if k == 0 then return s end
	end
end

function M:Enable()
	local f = build()
	local air, last, turned = false, nil, 0
	local combo, degrees, landedAt = 0, 0, nil

	local function endCombo()
		if combo >= 2 then
			local record = combo > S.bestCombo
			if record then S.bestCombo = combo end
			if degrees > S.bestDegrees then S.bestDegrees = degrees end
			show(f, ('Combo x%d'):format(combo), commas(degrees) .. ' degrees',
				record and '|cffffd100New best combo!|r' or ('Best combo x%d'):format(S.bestCombo))
		end
		combo, degrees, landedAt = 0, 0, nil
	end

	local driver = WCSpinTricksDriver or CreateFrame('Frame', 'WCSpinTricksDriver')
	driver:SetScript('OnUpdate', function()
		local now = GetTime()
		if InCombatLockdown() or IsFlying() or IsSwimming() then
			air, last = false, nil
			if combo > 0 then endCombo() end
			return
		end
		local falling = IsFalling()
		if falling then
			local facing = GetPlayerFacing()
			if not facing then air, last = false, nil; return end
			if not air then
				air, last, turned = true, facing, 0
				if landedAt and now - landedAt > COMBO_GAP then endCombo() end
			else
				local d = facing - last
				if d > math.pi then d = d - TAU elseif d < -math.pi then d = d + TAU end
				turned, last = turned + d, facing
			end
		elseif air then
			air = false
			local spins = math.floor(math.abs(turned) / TAU)
			if spins == 0 then
				endCombo()
				return
			end
			combo, degrees, landedAt = combo + 1, degrees + spins * 360, now
			local record = spins > S.bestSpin
			if record then S.bestSpin = spins end
			sound(spins)
			show(f, ('%d!'):format(spins * 360),
				(NAMES[spins] or (spins .. ' Spins')) .. (combo > 1 and ('   |cffffffffx%d|r'):format(combo) or ''),
				record and spins > 1 and '|cffffd100New best spin!|r' or nil)
		elseif landedAt and now - landedAt > COMBO_GAP then
			endCombo()
		end
	end)
	self.driver = driver
end

function M:Disable()
	if self.driver then self.driver:SetScript('OnUpdate', nil) end
	if WCSpinTricksFrame then WCSpinTricksFrame:Hide() end
end
