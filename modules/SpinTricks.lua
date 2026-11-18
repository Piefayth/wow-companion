-- Spin tricks (the player, 2026-11-18): turning while airborne out of combat is
-- scored. Every full circle in the air adds one to the combo, stamped down big
-- the moment it completes, with a chime. Landing confirms nothing: the combo
-- goes on while each next jump, taken off within COMBO_GAP seconds of landing,
-- makes at least one circle; it ends timed out, missed (a jump with no circle)
-- or in combat, saying so under it.
-- A ring of pips fills with the circle under way, this jump's degrees counting
-- live in its middle (from 0 each jump).
-- Facing comes from GetPlayerFacing (nil in instances: nothing scores there).
local M = WC.Module('SpinTricks')
-- rules: ok S is our saved settings (WC.Settings), not Blizzard's
local S = WC.Settings('SpinTricks', { bestSpin = 0, bestCombo = 0 })

local COMBO_GAP = 1.5
-- a circle counts at 357 real degrees; the 3 forgiven are spread evenly over
-- the circle (every degree shown is 360/357 of one turned), so nothing jumps
local STRETCH = 360 / (360 - 3)
local TAU = 2 * math.pi
local PIPS = 24
local RADIUS = 50
local DISC = 'Interface\\CharacterFrame\\TempPortraitAlphaMask'
local SOUNDS = { 'IG_QUEST_LIST_COMPLETE', 'UI_GARRISON_TOAST_MISSION_COMPLETE', 'UI_ADVENTURES_ADVENTURER_LEVEL_UP' }

local HEAD = WowCompanion_Style and WowCompanion_Style.HEAD or { 0.93, 0.85, 0.68 }
local LIT = WowCompanion_Style and WowCompanion_Style.BRONZE_LIT or { 0.95, 0.80, 0.53 }

local function sound(circles)
	local id = SOUNDKIT and SOUNDKIT[SOUNDS[math.min(circles, #SOUNDS)]]
	if id then PlaySound(id) end
end

local function build()
	local f = WCSpinFrame or CreateFrame('Frame', 'WCSpinFrame', UIParent)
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
		f.combo = f:CreateFontString(nil, 'OVERLAY', 'GameFontNormalHuge')
		f.combo:SetPoint('TOP', f, 'BOTTOM', 0, -2)
		f.line = f:CreateFontString(nil, 'OVERLAY', 'GameFontNormalLarge')
		f.line:SetPoint('TOP', f.combo, 'BOTTOM', 0, -2)
		-- the stamp: the combo drops in from twice its size
		local stamp = f:CreateAnimationGroup()
		local drop = stamp:CreateAnimation('Scale')
		drop:SetTarget(f.combo)
		drop:SetScaleFrom(2.2, 2.2); drop:SetScaleTo(1, 1); drop:SetDuration(0.14); drop:SetSmoothing('IN')
		f.stamp = stamp
		local out = f:CreateAnimationGroup()
		local fade = out:CreateAnimation('Alpha')
		fade:SetFromAlpha(1); fade:SetToAlpha(0); fade:SetStartDelay(2); fade:SetDuration(0.5)
		out:SetScript('OnFinished', function() f:Hide() end)
		f.out = out
	end
	f:Hide()
	return f
end

-- the ring: `fill` pips of the circle under way lit
local function ring(f, fill)
	for i, p in ipairs(f.pips) do
		if i <= fill then p:SetVertexColor(LIT[1], LIT[2], LIT[3], 1) else p:SetVertexColor(0.35, 0.3, 0.22, 0.6) end
	end
end

function M:Enable()
	local f = build()
	f.degrees:SetFont(f.degrees:GetFont(), 30, 'THICKOUTLINE')
	f.degrees:SetTextColor(LIT[1], LIT[2], LIT[3])
	f.combo:SetFont(f.combo:GetFont(), 44, 'THICKOUTLINE')
	f.combo:SetTextColor(HEAD[1], HEAD[2], HEAD[3])
	f.line:SetTextColor(0.6, 0.6, 0.6)
	local air, last, turned, circles = false, nil, 0, 0
	local combo, landedAt = 0, nil

	local function live()
		f.out:Stop()
		f:SetAlpha(1)
		f:Show()
	end

	-- the combo ends: its count stays a moment with why, then fades
	local function endCombo(why)
		local record = combo >= 2 and combo > S.bestCombo
		if record then S.bestCombo = combo end -- rules: ok our settings
		if f:IsShown() then
			ring(f, 0)
			f.line:SetText(record and '|cffffd100best!|r' or why)
			f.out:Play()
		end
		combo, landedAt = 0, nil
	end

	local driver = WCSpinTricksDriver or CreateFrame('Frame', 'WCSpinTricksDriver')
	driver:SetScript('OnUpdate', function()
		local now = GetTime()
		if InCombatLockdown() or IsFlying() or IsSwimming() then
			if air or combo > 0 then
				air, last, turned, circles = false, nil, 0, 0
				endCombo('combat')
			end
			return
		end
		if IsFalling() then
			local facing = GetPlayerFacing()
			if not facing then air, last = false, nil; return end
			if not air then
				air, last, turned, circles = true, facing, 0, 0
				return
			end
			local d = facing - last
			if d > math.pi then d = d - TAU elseif d < -math.pi then d = d + TAU end
			turned, last = turned + d, facing
			local deg = math.abs(turned) * 360 / TAU * STRETCH
			if deg >= 15 or combo > 0 then
				live()
				f.line:SetText('')
				ring(f, math.floor((deg % 360) / (360 / PIPS)))
				f.degrees:SetText(math.floor(deg) .. '°')
				f.combo:SetText(combo > 0 and ('x%d'):format(combo) or '')
			end
			local done = math.floor(deg / 360)
			if done > circles then
				circles, combo = done, combo + 1
				if circles > S.bestSpin then S.bestSpin = circles end -- rules: ok our settings
				sound(circles)
				f.combo:SetText(('x%d'):format(combo))
				f.stamp:Stop()
				f.stamp:Play()
			end
		elseif air then
			air, turned = false, 0
			if circles > 0 then
				landedAt = now
			elseif combo > 0 then
				endCombo('missed')
			elseif f:IsShown() then
				f.out:Play()
			end
		elseif landedAt and now - landedAt > COMBO_GAP then
			endCombo('timed out')
		end
	end)
	self.driver = driver
end

function M:Disable()
	if self.driver then self.driver:SetScript('OnUpdate', nil) end
	if WCSpinFrame then WCSpinFrame:Hide() end -- rules: ok our frame
end
