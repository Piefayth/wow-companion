-- Blizzard popups this client left without controller support, given it the
-- way Blizzard gives it to its own: the role poll tells the controller's
-- manager as it shows and hides (RolePoll.lua), calls SecureHelper wraps for
-- insecure callers (WC.PopupShown, WC.FrameHidden). Nothing is written into
-- their frames; we follow StaticPopupSpecial_Show/_Hide with post-hooks.
--   LFGInvitePopup: a Group Finder invite's role choice (roles, Accept, Decline)

local popups = { "LFGInvitePopup" }

local function ours(dialog)
	for _, name in ipairs(popups) do
		if dialog == _G[name] then return true end
	end
end

hooksecurefunc("StaticPopupSpecial_Show", function(dialog)
	if ours(dialog) then WC.PopupShown(dialog) end
end)

hooksecurefunc("StaticPopupSpecial_Hide", function(dialog)
	if ours(dialog) then WC.FrameHidden(dialog) end
end)
