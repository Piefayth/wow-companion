-- Two scan buttons on Auctionator's own tab, where its one Full Scan button runs
-- whichever its Replicate setting names (the player, 2026-11-30): "Replicate Scan"
-- and "Quick Scan" each run theirs, the setting untouched. Auctionator's frames,
-- not Blizzard's; its button is hidden while ours stand in its place, and its
-- Options button moves left of them. Market keeps a quick scan (QuickScan.lua)
-- however it was started.
local function scanButtons()
	local tab = _G.AuctionatorConfigFrame
	local theirs = tab and tab.ScanButton
	local state = Auctionator and Auctionator.State
	if not theirs or not state or _G.WowCompanionQuickScanButton then return end
	local function make(name, text, frameKey, anchor)
		local b = CreateFrame("Button", name, tab, "UIPanelDynamicResizeButtonTemplate")
		b:SetText(text)
		DynamicResizeButton_Resize(b)
		b:SetPoint("BOTTOMRIGHT", anchor, anchor == theirs and "BOTTOMRIGHT" or "BOTTOMLEFT", anchor == theirs and 0 or -4, 0)
		b:SetScript("OnClick", function()
			local f = state[frameKey]
			if f then f:InitiateScan() end
		end)
		return b
	end
	local full = make("WowCompanionFullScanButton", "Replicate Scan", "FullScanFrameRef", theirs)
	local quick = make("WowCompanionQuickScanButton", "Quick Scan", "IncrementalScanFrameRef", full)
	theirs:Hide()
	-- their Options button sat left of the one we hide: it moves left of ours
	if tab.OptionsButton then
		tab.OptionsButton:ClearAllPoints()
		tab.OptionsButton:SetPoint("TOPRIGHT", quick, "TOPLEFT", -4, 0)
	end
end
local ah = CreateFrame("Frame")
ah:RegisterEvent("AUCTION_HOUSE_SHOW")
ah:SetScript("OnEvent", function() C_Timer.After(0.5, function() WC.Perf.Call("Auctionator scan buttons", scanButtons) end) end)
