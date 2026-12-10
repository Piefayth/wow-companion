-- WowCompanion_Agent: the item viewer.

-- The item viewer: an item someone linked, shown in a
-- window the controller can focus, closed with a button or circle; with Simple
-- Controller: Keyboard loaded, Newer / Older through the item links seen in chat
-- (SimpleControllerKeyboard.Links, which it keeps). The tooltip is our own
-- GameTooltip, a child of this window, so nothing of Blizzard's is shown or touched.
local viewer
local function buildViewer()
	if InCombatLockdown() then return nil end
	local made, frame = pcall(CreateFrame, "Frame", "WowCompanionItemView", UIParent, "BackdropTemplate")
	if not made or not frame then return nil end
	frame:SetSize(340, 200)
	frame:SetPoint("CENTER", UIParent, "CENTER", 220, 60)
	frame:SetFrameStrata("DIALOG")
	frame:SetClampedToScreen(true)
	frame:Hide()
	frame:SetBackdrop({
		bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background-Dark",
		edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
		edgeSize = 32,
		insets = { left = 11, right = 12, top = 12, bottom = 11 },
	})
	local caption = frame:CreateFontString(nil, "OVERLAY", WC.Style.FONT.caption)
	caption:SetPoint("TOPLEFT", 20, -18)
	caption:SetPoint("TOPRIGHT", -36, -18)
	caption:SetJustifyH("LEFT")
	frame.caption = caption

	local tip = CreateFrame("GameTooltip", "WowCompanionItemViewTip", frame, "GameTooltipTemplate")
	frame.tip = tip

	local close = CreateFrame("Button", nil, frame, "UIPanelCloseButton")
	close:SetPoint("TOPRIGHT", -6, -6)
	close:SetScript("OnClick", function() WC.HidePanel(frame) end)
	frame.CloseButton = close -- circle clicks this (SmartNavigation:AttemptClose)

	local function button(label)
		local b = WC.Style.Button(frame)
		b:SetLabel(label)
		WC.MarkFocusable(b)
		return b
	end
	frame.closeButton = button("Close")
	frame.closeButton:SetPoint("BOTTOMRIGHT", -36, 16)
	frame.closeButton:SetScript("OnClick", function() WC.HidePanel(frame) end)
	if SimpleControllerKeyboard then
		frame.nextButton = button("Older")
		frame.nextButton:SetPoint("RIGHT", frame.closeButton, "LEFT", -24, 0)
		frame.nextButton:SetScript("OnClick", function() WowCompanion_ShowItem((frame.index or 1) + 1) end)
		frame.prevButton = button("Newer")
		frame.prevButton:SetPoint("RIGHT", frame.nextButton, "LEFT", -24, 0)
		frame.prevButton:SetScript("OnClick", function() WowCompanion_ShowItem((frame.index or 1) - 1) end)
	end

	WC.MarkFocusable(frame)
	if UIPanelWindows then
		UIPanelWindows["WowCompanionItemView"] = { area = "center", pushable = 0, whileDead = 1, allowOtherPanels = 1 }
	end
	frame:SetScript("OnHide", function(self)
		self.tip:Hide()
		WC.FrameHidden(self)
	end)
	return frame
end

-- what: an item link, or (Simple Controller: Keyboard keeping them) an index into the
-- item links seen in chat (1 = newest)
function WowCompanion_ShowItem(what)
	local links, index, entry
	if type(what) == "string" then
		entry = { link = what }
	elseif not SimpleControllerKeyboard then
		WC.Problem("The links seen in chat are kept by Simple Controller: Keyboard, which is not loaded.")
		return false
	else
		links = SimpleControllerKeyboard.Links("item")
		index = math.max(1, math.min(tonumber(what) or 1, #links))
		entry = links[index]
	end
	if not entry then
		WC.Problem("No item link remembered yet: link one in chat, then ask again.")
		return false
	end
	viewer = viewer or buildViewer()
	if not viewer then return false end
	viewer.index = index
	viewer.caption:SetText(entry.from and ("Linked by %s in %s%s"):format(entry.from, entry.where or "chat",
		index and ("  (%d of %d)"):format(index, #links) or "") or "")
	if viewer.prevButton then
		viewer.prevButton:SetEnabled(index ~= nil and index > 1)
		viewer.nextButton:SetEnabled(index ~= nil and index < #links)
	end
	local tip = viewer.tip
	tip:SetOwner(viewer, "ANCHOR_NONE")
	tip:ClearAllPoints()
	tip:SetPoint("TOPLEFT", viewer, "TOPLEFT", 14, -34)
	tip:SetHyperlink(entry.link)
	tip:Show()
	-- the window wraps the tooltip, with room for the caption and the buttons
	viewer:SetSize(math.max(300, tip:GetWidth() + 28), tip:GetHeight() + 34 + 52)
	WC.ShowPanel(viewer)
	return true
end

WC.ItemView = {
	Ready = function() return viewer ~= nil end,
	Prepare = function()
		if not viewer and not InCombatLockdown() then viewer = buildViewer() end
		return viewer ~= nil
	end,
}

