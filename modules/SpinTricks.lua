-- Spin tricks (the player, 2026-11-18): turning while airborne out of combat is
-- scored. Each full 360 in one jump counts; jumps that each spin at least once,
-- the next taken off within COMBO_GAP seconds of landing, chain into a combo.
-- One piece (the player: "tighter"): a ring of pips filling with the spin
-- under way, this jump's degrees counting up live in its middle (from 0 each
-- jump; past 360 within one jump; a pop on landing a spin), and one line under
-- it, the combo's count, then why it broke.
-- Facing comes from GetPlayerFacing (nil in instances: nothing scores there).
local M = WC.Module('SpinTricks')
-- rules: ok S is our saved settings (WC.Settings), not Blizzard's
local S = WC.Settings('SpinTricks', { bestSpin = 0, bestCombo = 0, bestDegrees = 0 })

local COMBO_GAP = 1.5
local TAU = 2 * math.pi
local PIPS = 24
local RADIUS = 50
local DISC = 'Interface\\CharacterFrame\\TempPortraitAlphaMask'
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
	f:SetSize(2 * RADIUS + 12, 2 * RADIUS + 12)
	f:SetPoint('CENTER', UIParent, 'CENTER', 0, 210)
	f:SetFrameStrata('HIGH')
	if not f.pips then
		f.pips = {}
		for i = 1, PIPS do
			local p = f:CreateTexture(nil, 'ARTWORK')
			p:SetTexture(DISC)
			p:SetSize(10, 10)
			local a = math.pi / 2 - (i - 0.5) / PIPS * TAU
			p:SetPoint('CENTER', f, 'CENTER', RADIUS * math.cos(a), RADIUS * math.sin(a))
			f.pips[i] = p
		end
		f.degrees = f:CreateFontString(nil, 'OVERLAY', 'GameFontNormalHuge')
		f.degrees:SetPoint('CENTER')
		f.degrees:SetFont(f.degrees:GetFont(), 30, 'THICKOUTLINE')
		f.line = f:CreateFontString(nil, 'OVERLAY', 'GameFontNormalHuge')
		f.line:SetPoint('TOP', f, 'BOTTOM', 0, 0)
		local pop = f:CreateAnimationGroup()
		local grow = pop:CreateAnimation('Scale')
		grow:SetTarget(f.degrees)
		grow:SetScaleFrom(1.5, 1.5); grow:SetScaleTo(1, 1); grow:SetDuration(0.18); grow:SetSmoothing('OUT')
		f.pop = pop
		local out = f:CreateAnimationGroup()
		local fade = out:CreateAnimation('Alpha')
		fade:SetFromAlpha(1); fade:SetToAlpha(0); fade:SetStartDelay(2); fade:SetDuration(0.5)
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
	f.degrees:SetTextColor(LIT[1], LIT[2], LIT[3])
	f.line:SetTextColor(HEAD[1], HEAD[2], HEAD[3])
	f.line:SetFont(f.line:GetFont(), 24, 'THICKOUTLINE')
	local air, last, turned = false, nil, 0
	local combo, degrees, landedAt = 0, 0, nil

	local function live()
		f.out:Stop()
		f:SetAlpha(1)
		f:Show()
	end

	-- the combo breaks: its count stays a moment with why, then fades
	local function endCombo(why)
		local record = combo >= 2 and combo > S.bestCombo
		if record then S.bestCombo = combo end -- rules: ok our settings
		if degrees > S.bestDegrees then S.bestDegrees = degrees end -- rules: ok our settings
		if f:IsShown() then
			ring(f, 0)
			f.line:SetText(record and ('|cffffd100x%d  best!|r'):format(combo)
				or ((combo > 0 and ('x%d  '):format(combo) or '') .. ('|cff9a9a9a%s|r'):format(why)))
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
				endCombo('combat')
			end
			return
		end
		if IsFalling() then
			local facing = GetPlayerFacing()
			if not facing then air, last = false, nil; return end
			if not air then
				air, last, turned = true, facing, 0
				if landedAt and now - landedAt > COMBO_GAP then endCombo('too slow') end
				return
			end
			local d = facing - last
			if d > math.pi then d = d - TAU elseif d < -math.pi then d = d + TAU end
			turned, last = turned + d, facing
			local deg = math.abs(turned) * 360 / TAU
			if deg >= 15 or combo > 0 then
				live()
				ring(f, math.floor((deg % 360) / (360 / PIPS)))
				f.degrees:SetText(commas(math.floor(deg)) .. '°')
				f.line:SetText(combo > 0 and ('x%d'):format(combo) or '')
			end
		elseif air then
			air = false
			local spins = math.floor(math.abs(turned) / TAU)
			turned = 0
			if spins == 0 then
				if combo > 0 or f:IsShown() then endCombo('short') end
				return
			end
			combo, degrees, landedAt = combo + 1, degrees + spins * 360, now
			if spins > S.bestSpin then S.bestSpin = spins end -- rules: ok our settings
			sound(spins)
			live()
			ring(f, PIPS)
			f.degrees:SetText(commas(spins * 360) .. '°')
			f.line:SetText(('x%d'):format(combo))
			f.pop:Stop()
			f.pop:Play()
		elseif landedAt and now - landedAt > COMBO_GAP then
			endCombo('too slow')
		end
	end)
	self.driver = driver
end

function M:Disable()
	if self.driver then self.driver:SetScript('OnUpdate', nil) end
	if WCSpinTricksFrame then WCSpinTricksFrame:Hide() end -- rules: ok our frame
end
