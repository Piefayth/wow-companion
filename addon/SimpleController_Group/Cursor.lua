-- The d-pad cursor while L1 is held: Simple Controller: Bars runs our `sc-move` snippet
-- (restricted code) for d-pad presses while L1's friendly targeting bar is the active bar
-- (SimpleControllerBars.SetGroupCursor). It picks the nearest shown cell that way (a cone,
-- then wrap along the row or column, then anything that side), moves the ring, and targets
-- through the targeter button: every press targets at once, in a fight too. Releasing L1
-- keeps the target. Blizzard's own group targeting still runs under ours on its faded frames.
local _, G = ...

local FRIENDLY = 'GamepadMainActionBarFramePageUnitFriendlyTargetingActionBar'

local MOVE = [[
	local dir = ...
	local count = self:GetAttribute("sc-count") or 0
	local cur = self:GetAttribute("sc-cur")
	local node = cur and self:GetFrameRef("node" .. cur)
	local pick
	if node and node:IsVisible() then
		local l, b, w, h = node:GetRect()
		local tx, ty = l + w / 2, b + h / 2
		local horizontal = dir == 1 or dir == 3
		local sign = (dir == 1 or dir == 4) and -1 or 1
		local cone, coneAt, wrap, wrapAt, any, anyAt
		for n = 1, count do
			local f = n ~= cur and self:GetFrameRef("node" .. n)
			if f and f:IsVisible() then
				local fl, fb, fw, fh = f:GetRect()
				if fl then
					local dx, dy = fl + fw / 2 - tx, fb + fh / 2 - ty
					local along = (horizontal and dx or dy) * sign
					local across = abs(horizontal and dy or dx)
					local dist = abs(dx) + abs(dy)
					if along > 1 then
						if along > across and (not coneAt or dist < coneAt) then cone, coneAt = n, dist end
						if not anyAt or dist < anyAt then any, anyAt = n, dist end
					elseif along < -1 and across < 1 then
						if not wrapAt or dist > wrapAt then wrap, wrapAt = n, dist end
					end
				end
			end
		end
		pick = cone or wrap or any or cur
	else
		local own = self:GetAttribute("sc-self")
		local f = own and self:GetFrameRef("node" .. own)
		if f and f:IsVisible() then
			pick = own
		else
			for n = 1, count do
				local g = self:GetFrameRef("node" .. n)
				if g and g:IsVisible() then pick = n break end
			end
		end
	end
	if not pick then return end
	self:SetAttribute("sc-cur", pick)
	local to = self:GetFrameRef("node" .. pick)
	local ring = self:GetFrameRef("ring")
	ring:ClearAllPoints()
	ring:SetPoint("TOPLEFT", to, "TOPLEFT", -6, 6)
	ring:SetPoint("BOTTOMRIGHT", to, "BOTTOMRIGHT", 6, -6)
	ring:Show()
	self:GetFrameRef("targeter"):SetAttribute("unit", to:GetAttribute("unit"))
	return "/click SimpleControllerGroupTargeter LeftButton 1"
]]

local cursor, ring

function G.Cursor() return cursor end
function G.HideRing() if ring then ring:Hide() end end

function G.BuildCursor(isOn)
	-- the ring: made with no parent, then parented to L1's friendly bar so it shows and hides
	-- with the hold, with no script of ours (game-code-rules: no frame made with a parent)
	ring = CreateFrame('Frame', 'SimpleControllerGroupRing', nil, 'SecureHandlerBaseTemplate, BackdropTemplate')
	ring:SetBackdrop({ edgeFile = 'Interface/DialogFrame/UI-DialogBox-Gold-Border', edgeSize = 20 })
	ring:SetBackdropBorderColor(1, 0.9, 0.6, 1)
	local glow = ring:CreateTexture(nil, 'ARTWORK')
	glow:SetPoint('TOPLEFT', 6, -6)
	glow:SetPoint('BOTTOMRIGHT', -6, 6)
	glow:SetTexture('Interface/Buttons/CheckButtonHilight')
	glow:SetBlendMode('ADD')
	glow:SetAlpha(0.6)
	ring:Hide()

	local targeter = CreateFrame('Button', 'SimpleControllerGroupTargeter', UIParent, 'SecureActionButtonTemplate')
	targeter:RegisterForClicks('AnyDown')
	targeter:SetAttribute('useOnKeyDown', true)
	targeter:SetAttribute('type', 'target')

	local cells = G.Cells()
	cursor = CreateFrame('Frame', 'SimpleControllerGroupCursor', UIParent, 'SecureHandlerBaseTemplate')
	for n, c in ipairs(cells) do SecureHandlerSetFrameRef(cursor, 'node' .. n, c) end
	SecureHandlerSetFrameRef(cursor, 'ring', ring)
	SecureHandlerSetFrameRef(cursor, 'targeter', targeter)
	cursor:SetAttribute('sc-count', #cells)
	cursor:SetAttribute('sc-self', 1)
	cursor:SetAttribute('sc-move', MOVE)

	local bar = _G[FRIENDLY]
	if not bar then G.Log('ERR no ' .. FRIENDLY .. ': the ring will not show') return end
	ring:SetParent(bar)
	ring:SetFrameStrata('HIGH')
	-- Blizzard's group targeting still starts under L1 and shows its navigation pointer on its
	-- faded frames; a looping alpha animation of ours aimed at it holds it at 0 while L1 is held
	-- in a group, and stopping it gives its alpha back.
	local hold
	if SmartNavigation then
		hold = CreateFrame('Frame'):CreateAnimationGroup()
		local a = hold:CreateAnimation('Alpha')
		a:SetTarget(SmartNavigation)
		a:SetFromAlpha(0)
		a:SetToAlpha(0)
		a:SetDuration(1)
		hold:SetLooping('REPEAT')
	end
	local watch = CreateFrame('Frame')
	watch:SetParent(bar)
	watch:SetScript('OnShow', function() if hold and isOn() and IsInGroup() then hold:Play() end end)
	watch:SetScript('OnHide', function() if hold then hold:Stop() end end)
end

-- out of a fight the cursor starts from the target's cell (restricted code cannot ask)
function G.SyncCursor()
	if InCombatLockdown() or not cursor then return end
	for n, c in ipairs(G.Cells()) do
		local same = UnitExists(c.unit) and c:IsVisible() and UnitIsUnit(c.unit, 'target')
		if not G.Secret(same) and same then cursor:SetAttribute('sc-cur', n) return end
	end
end
