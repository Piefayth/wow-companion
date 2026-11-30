-- The character sheet's gear set list, given its place (2026-11-29). Blizzard's
-- PaperDollEquipmentManagerPaneMixin re-anchors the list at each controller switch to
-- CharacterFrame.InsetRight, which Forever's character sheet does not have, by its top
-- left alone: the list is anchored to nothing, 0 wide, and no set shows (measured: one
-- point, relative nil, width 0, the Cat set's row in it). Each time the pane shows
-- while that frame is missing, the list is anchored in the pane as its XML has it,
-- down to the Equip and Save buttons, or to New Set where the controller hid them.
-- A plain child of the pane says it showed; nothing of Blizzard's is written.

local pane = PaperDollFrame and PaperDollFrame.EquipmentManagerPane
if not pane then return end

local watch = CreateFrame("Frame", nil, pane)
watch:SetScript("OnShow", function()
	if CharacterFrame.InsetRight then return end
	local list = pane.ScrollBox
	list:ClearAllPoints()
	list:SetPoint("TOPLEFT", pane, "TOPLEFT", 5, -8)
	list:SetPoint("BOTTOMRIGHT", pane, "BOTTOMRIGHT", -22, pane.EquipSet:IsShown() and 105 or 88)
end)
