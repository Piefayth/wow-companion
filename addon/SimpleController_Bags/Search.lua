-- Search (2026-11-28): Search in the item menu (Menu.lua) shows a box of ours over the
-- bags and opens the controller keyboard on it (Simple Controller: Keyboard, when
-- installed). The words go to C_Container.SetItemSearch, as Blizzard's bag search does;
-- the bags dim what does not match by the game's own isFiltered (Look.lua). Closing
-- the bags ends the search. The box is UIParent's, anchored to the protected window:
-- the keyboard writes into no box inside a protected frame.

local B = SimpleControllerBags
local box

local function clear()
	if not box then return end
	box:SetText("")
	box:ClearFocus()
	box:Hide()
end

local function make()
	box = CreateFrame("EditBox", "SimpleControllerBagsSearch", UIParent, "SearchBoxTemplate")
	box:SetSize(220, 20)
	box:SetFrameStrata("DIALOG")
	box:SetAutoFocus(false)
	box:SetPoint("BOTTOMLEFT", B.frame, "TOPLEFT", 18, 2)
	box:HookScript("OnTextChanged", function(self) C_Container.SetItemSearch(self:GetText()) end)
	box:HookScript("OnEnterPressed", function(self) self:ClearFocus() end)
	box:HookScript("OnEditFocusLost", function(self) if self:GetText() == "" then self:Hide() end end)
	box:Hide()
	B.frame:HookScript("OnHide", clear)
end

local function searching() return box and box:GetText() ~= "" end

B.MenuEntry{ label = function() return searching() and "Clear search" or (SEARCH or "Search") end,
	run = function()
		if searching() then clear() return end
		if not box then make() end
		box:Show()
		box:SetFocus()
		-- after the menu has let the pad go
		if SimpleControllerKeyboard then C_Timer.After(0, SimpleControllerKeyboard.Toggle) end
	end }
