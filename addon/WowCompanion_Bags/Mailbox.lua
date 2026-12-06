-- At a mailbox the Companion's Counter is the mailbox, at its mailbox doors (the player, 2026-12-06: "take over the
-- mailbox the way we did for the auction house too"). Blizzard's MailFrame closes the mailbox as it
-- hides (its OnHide calls CloseMail), so it stays shown for the visit, unseen, and the Companion
-- window stands in for it (StandIn.lua, the mechanics as measured at the auction house; their
-- placement beside a left panel, which MailFrame is, not yet measured live). At each opening ours
-- shows the inbox, whatever place the last visit left the tab in; closing ours closes the mailbox
-- (CloseMail, the game's own call, after which Blizzard's interaction manager hides their frame). In a
-- fight Blizzard's window shows, and ours stands in when the fight ends.
if not (WC.StandIn and WC.Mail) then return end

local stand = WC.StandIn({
	frame = function() return MailFrame end,
	open = function() return WC.Mail.Open() end,
	close = function() CloseMail() end,
	show = function()
		-- the Counter at its home, the cursor on the mailbox's first door (Inbox)
		local tool = WC.AuctionBuying and WC.AuctionBuying.tool
		if tool then
			tool:Home()
			tool.chosen = "inbox"
		end
		WC.Companion.ShowTab("Counter")
	end,
})

local events = CreateFrame("Frame")
events:RegisterEvent("PLAYER_INTERACTION_MANAGER_FRAME_SHOW")
events:RegisterEvent("PLAYER_INTERACTION_MANAGER_FRAME_HIDE")
events:SetScript("OnEvent", function(_, event, kind)
	if kind ~= Enum.PlayerInteractionType.MailInfo then return end
	if event == "PLAYER_INTERACTION_MANAGER_FRAME_SHOW" then stand.Opened() else stand.Closed() end
end)
