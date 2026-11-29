-- Destroying an item (SimpleControllerBags.ConfirmDestroy): a confirmation laid out as
-- Blizzard's StaticPopup, whose Destroy is the player's press (DeleteCursorItem needs a
-- hardware event: a key bound to the button). Cross destroys, circle cancels, out of a
-- fight. The bags' footer sets those keys again at its refreshes, so ours are set again
-- whenever they are not ours. The item is checked again at the press, so a sort in
-- between cannot destroy the wrong one. Agent code cannot delete, but may open this.

local B = SimpleControllerBags
local f

local function prompt(parent, key, text)
	local p = CreateFrame("Frame", nil, parent, "InputPromptOneIconWithTextTemplate")
	p:SetPromptInputIconKey(1, key)
	p:SetPromptText(text)
	p:RefreshInputPromptSize()
	return p
end

local KEYS = { PAD1 = "SimpleControllerBagsDestroyYes", PAD2 = "SimpleControllerBagsDestroyNo" }
local function bind()
	if InCombatLockdown() then return end
	for key, button in pairs(KEYS) do
		if GetBindingAction(key, true) ~= "CLICK " .. button .. ":LeftButton" then
			SetOverrideBindingClick(f, true, key, button)
		end
	end
end

local function build()
	f = CreateFrame("Frame", "SimpleControllerBagsDestroy", UIParent)
	f:SetSize(320, 150)
	f:SetPoint("TOP", 0, -135)
	f:SetFrameStrata("FULLSCREEN_DIALOG")
	CreateFrame("Frame", nil, f, "DialogBorderDarkTemplate"):SetAllPoints()
	local alert = f:CreateTexture(nil, "ARTWORK")
	alert:SetTexture("Interface\\DialogFrame\\UI-Dialog-Icon-AlertNew")
	alert:SetSize(36, 36)
	alert:SetPoint("TOPLEFT", 18, -16)
	f.text = f:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
	f.text:SetPoint("TOPLEFT", 60, -20)
	f.text:SetPoint("TOPRIGHT", -20, -20)
	f.text:SetJustifyH("CENTER")
	local yes = CreateFrame("Button", KEYS.PAD1, f, "UIPanelButtonTemplate")
	yes:SetSize(128, 24)
	yes:SetPoint("BOTTOMRIGHT", f, "BOTTOM", -22, 44)
	yes:SetText(YES or "Yes")
	yes:RegisterForClicks("AnyDown")
	yes:SetScript("OnClick", function()
		local now = C_Container.GetContainerItemInfo(f.bag, f.slot)
		if not InCombatLockdown() and now and now.itemID == f.itemID then
			ClearCursor()
			C_Container.PickupContainerItem(f.bag, f.slot)
			local kind, id = GetCursorInfo()
			if kind == "item" and id == f.itemID then
				DeleteCursorItem()
				B.Say("Destroyed " .. f.link)
			else
				ClearCursor()
			end
		else
			B.Say("Not destroyed: the item moved.")
		end
		f:Hide()
	end)
	local no = CreateFrame("Button", KEYS.PAD2, f, "UIPanelButtonTemplate")
	no:SetSize(128, 24)
	no:SetPoint("BOTTOMLEFT", f, "BOTTOM", 22, 44)
	no:SetText(NO or "No")
	no:RegisterForClicks("AnyDown")
	no:SetScript("OnClick", function() f:Hide() end)
	prompt(f, "PAD1", DELETE or "Destroy"):SetPoint("TOP", yes, "BOTTOM", 0, -6)
	prompt(f, "PAD2", CANCEL or "Cancel"):SetPoint("TOP", no, "BOTTOM", 0, -6)
	f:SetScript("OnUpdate", bind)
	f:SetScript("OnHide", function(self)
		if not InCombatLockdown() then ClearOverrideBindings(self) end
		local done = self.onClose
		self.onClose = nil
		if done then pcall(done) end
	end)
	f:RegisterEvent("PLAYER_REGEN_DISABLED")
	f:SetScript("OnEvent", function(self) self:Hide() end)
	f:Hide()
end

function B.ConfirmDestroy(bag, slot, onClose)
	if InCombatLockdown() then return false end
	local info = C_Container.GetContainerItemInfo(bag, slot)
	if not info or not info.itemID then return false end
	if not f then build() end
	f.bag, f.slot, f.itemID, f.onClose = bag, slot, info.itemID, onClose
	f.link = C_Container.GetContainerItemLink(bag, slot) or info.itemName or "?"
	-- Blizzard's own wording (DELETE_ITEM: "Do you want to destroy %s?")
	local name = f.link .. ((info.stackCount or 1) > 1 and (" x" .. info.stackCount) or "")
	f.text:SetText(DELETE_ITEM and DELETE_ITEM:format(name) or ("Do you want to destroy %s?"):format(name))
	f:SetHeight(math.max(150, f.text:GetStringHeight() + 110))
	f:Show()
	bind()
	return true
end
