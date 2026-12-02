-- A chat draft never lingers. The controller's cancel takes the chat box's focus
-- away, and Blizzard closes the box then only if it is empty
-- (ShouldDeactivateChatOnEditFocusLost: GetText() == ""), so a draft stayed and came
-- back glued to the next line. EventRegistry tells addons the moment focus goes,
-- before that check, so emptying the box there lets Blizzard's own code close it.
-- Not while the gamepad chat menu is open: that takes focus too, and means to come back.
if not (EventRegistry and EventRegistry.RegisterCallback) then return end

local owner = {}
EventRegistry:RegisterCallback("ChatFrame.OnEditBoxFocusLost", function(_, box)
	if not (box and box.GetText and box.SetText) or (box:GetText() or "") == "" then return end
	local chat = box.chatFrame
	if chat and chat.IsGamepadMenuOpen and chat:IsGamepadMenuOpen() then return end
	box:SetText("")
end, owner)
