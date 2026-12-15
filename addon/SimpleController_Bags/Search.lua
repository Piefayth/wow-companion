-- The keyboard writes only to an unprotected box. Look.lua anchors it
-- above the bags and reserves room even while the search is hidden.

local B = SimpleControllerBags
local box

local function clear()
	if not box:IsShown() then return end
	box:SetText("")
	box:ClearFocus()
	box:Hide()
end

function B.BuildSearch(bags)
	box = CreateFrame("EditBox", "SimpleControllerBagsSearch", UIParent, "SearchBoxTemplate")
	box:SetSize(220, 20)
	box:SetFrameStrata("DIALOG")
	box:SetAutoFocus(false)
	box:HookScript("OnTextChanged", function(self) C_Container.SetItemSearch(self:GetText()) end)
	box:HookScript("OnEditFocusLost", function(self) if self:GetText() == "" then self:Hide() end end)
	box:Hide()
	bags:HookScript("OnHide", clear)
	return box
end

local function searching() return box:GetText() ~= "" end

B.MenuEntry{ label = function() return searching() and "Clear search" or (SEARCH or "Search") end,
	run = function()
		if searching() then clear() return end
		box:Show()
		box:SetFocus()
		if SimpleControllerKeyboard then
			SimpleControllerKeyboard.Edit(box, function() box:ClearFocus() end)
		end
	end }
