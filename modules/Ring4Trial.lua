-- Trial, round 2 of the four-way wheel: six looks at true size with real icons,
-- one piece lit on each. Shown after a reload; moving or a fight puts it away.
local M = WC.Module("Ring4Trial", {})

local LOOKS = { "Shield", "ShieldHub", "Bound", "Spoked", "WideHub", "Soft" }
local SPELLS = { 783, 768, 5487 }
local SIZE, STEP_X, STEP_Y, REACH = 368, 385, 385, 118
local ART = "Interface\\AddOns\\WowCompanion\\Art\\Ring4-"

local function wheel(parent, i, name)
	local f = CreateFrame("Frame", nil, parent)
	f:SetSize(SIZE, SIZE)
	f:SetPoint("CENTER", parent, "CENTER", ((i - 1) % 3 - 1) * STEP_X, i <= 3 and STEP_Y / 2 or -STEP_Y / 2)
	local rest = f:CreateTexture(nil, "ARTWORK", nil, 1)
	rest:SetAllPoints()
	rest:SetTexture(ART .. name .. "-Rest-2.tga")
	local lit = f:CreateTexture(nil, "ARTWORK", nil, 2)
	lit:SetAllPoints()
	lit:SetTexture(ART .. name .. "-Lit-2.tga")
	lit:SetRotation(-math.pi / 2) -- the right piece
	for s = 1, 4 do
		local angle = math.pi / 2 - (s - 1) * math.pi / 2
		local icon = f:CreateTexture(nil, "OVERLAY")
		icon:SetSize(36, 36)
		icon:SetPoint("CENTER", math.cos(angle) * REACH, math.sin(angle) * REACH)
		icon:SetTexture(SPELLS[s] and C_Spell.GetSpellTexture(SPELLS[s]) or 132115)
		local mask = f:CreateMaskTexture()
		mask:SetTexture("Interface\\CharacterFrame\\TempPortraitAlphaMask", "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
		mask:SetAllPoints(icon)
		icon:AddMaskTexture(mask)
		local border = f:CreateTexture(nil, "OVERLAY", nil, 2)
		border:SetAtlas("gamepad-actionbar-circleslot-border-normal")
		border:SetPoint("TOPLEFT", icon, -2, 2)
		border:SetPoint("BOTTOMRIGHT", icon, 2, -2)
	end
	local number = f:CreateFontString(nil, "OVERLAY", "GameFontNormalHuge")
	number:SetPoint("CENTER")
	number:SetText(i)
end

function M:Enable()
	local sheet = _G.WCRing4Trial
	if not sheet then
		sheet = CreateFrame("Frame", "WCRing4Trial", UIParent)
		sheet:SetFrameStrata("DIALOG")
		sheet:SetSize(1, 1)
		sheet:SetPoint("CENTER", 0, 40)
		sheet:Hide()
		for i, name in ipairs(LOOKS) do wheel(sheet, i, name) end
	end
	self:Event("PLAYER_ENTERING_WORLD", function() sheet:Show() end)
	self:Event("PLAYER_STARTED_MOVING", function() sheet:Hide() end)
	self:Event("PLAYER_REGEN_DISABLED", function() sheet:Hide() end)
end
