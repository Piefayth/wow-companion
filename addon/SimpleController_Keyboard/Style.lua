-- The keyboard's look, WoW Companion's (its Style.lua): the dark dialog and its stone
-- buttons, bronze words, lit while the highlight is on them. Art/ holds copies of the
-- buttons' textures (tools/make_button_art.py draws them into WowCompanion/Art), so
-- it needs nothing of WoW Companion.
local _, KB = ...

local ART = [[Interface\AddOns\SimpleController_Keyboard\Art\]]
local BRONZE, BRONZE_LIT, DIM = { 0.78, 0.66, 0.45 }, { 0.95, 0.80, 0.53 }, { 0.5, 0.5, 0.5 }

function KB.Dialog(frame)
	CreateFrame("Frame", nil, frame, "DialogBorderDarkTemplate"):SetAllPoints()
end

local function font(name, colour)
	local f = CreateFont(name)
	f:CopyFontObject(GameFontHighlight)
	f:SetTextColor(unpack(colour))
	return f
end
local BUTTON_FONT = font("SimpleControllerKeyboardFont", BRONZE)
local BUTTON_FONT_OFF = font("SimpleControllerKeyboardFontOff", DIM)

-- A slab of dark stone with cut corners in a bark rim, its word in bronze: the art is
-- 160 x 36 with the 128 x 28 body in its middle, cut in three so the ends keep their
-- cuts. Lit (button:SetLit) or under the mouse it lights round; pressed it sinks.
local SLICES = { { 0, 28 }, { 28, 132 }, { 132, 160 } }
function KB.Button(parent)
	local b = CreateFrame("Button", nil, parent)
	b:SetSize(128, 28)
	local parts = {}
	for i, cut in ipairs(SLICES) do
		local t = b:CreateTexture(nil, "BACKGROUND")
		t:SetTexCoord(cut[1] / 160, cut[2] / 160, 0, 1)
		t:SetPoint("TOP", 0, 4)
		t:SetPoint("BOTTOM", 0, -4)
		parts[i] = t
	end
	parts[1]:SetWidth(28)
	parts[1]:SetPoint("LEFT", -16, 0)
	parts[3]:SetWidth(28)
	parts[3]:SetPoint("RIGHT", 16, 0)
	parts[2]:SetPoint("LEFT", parts[1], "RIGHT")
	parts[2]:SetPoint("RIGHT", parts[3], "LEFT")
	local word = b:CreateFontString(nil, "OVERLAY")
	b:SetFontString(word)
	b:SetNormalFontObject(BUTTON_FONT)
	b:SetDisabledFontObject(BUTTON_FONT_OFF)
	local over, held, lit = false, false, false
	local function paint()
		local on = b:IsEnabled()
		local state = on and (held and "Pushed" or (over or lit) and "Lit") or "Rest"
		for _, t in ipairs(parts) do
			t:SetTexture(ART .. "Button-" .. state .. "-1")
			t:SetDesaturated(not on)
		end
		word:SetPoint("CENTER", 0, held and 0 or 1)
		if on then word:SetTextColor(unpack((over or lit) and BRONZE_LIT or BRONZE)) end
	end
	b:HookScript("OnEnter", function() over = true paint() end)
	b:HookScript("OnLeave", function() over, held = false, false paint() end)
	b:HookScript("OnMouseDown", function() held = true paint() end)
	b:HookScript("OnMouseUp", function() held = false paint() end)
	function b:SetLit(on)
		lit = on
		paint()
	end
	paint()
	return b
end
