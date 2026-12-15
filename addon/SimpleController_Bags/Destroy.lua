-- Hold cross and release to destroy, circle to cancel. The dialog takes
-- pad input while shown. Only a player's release can delete, after
-- checking the item identity, count and protection again.

local B = SimpleControllerBags

local function padIcon(button, key)
	local icon = CreateFrame("Frame", nil, button, "InputIconTextureFrameTemplate")
	icon:SetInputKey(key)
	local size = math.floor(button:GetHeight() * 0.8)
	icon:SetSize(size, size)
	local label = button:GetFontString()
	label:ClearAllPoints()
	label:SetPoint("CENTER", button, "CENTER", (size + 3) * 0.5, 0)
	icon:SetPoint("RIGHT", label, "LEFT", -3, 0)
	icon:Show()
	return icon
end

local HOLD = 0.8
local function guid(bag, slot)
	local loc = ItemLocation:CreateFromBagAndSlot(bag, slot)
	return loc:IsValid() and C_Item.GetItemGUID(loc) or nil
end

-- Blizzard's own pieces (GameDialog.xml / GameDialog.lua, read 2026-11-30): the diamond
-- dialog border over the dark dialog stone inset 7, the alert icon at the left, the text
-- in UserScaledFontGameHighlight, StaticPopupButtonTemplate's dialog buttons
local function dialogButton(parent, name)
	local b = CreateFrame("Button", name, parent)
	b:SetSize(128, 21)
	for _, s in ipairs({ { "SetNormalTexture", "Up" }, { "SetPushedTexture", "Down" }, { "SetHighlightTexture", "Highlight" } }) do
		b[s[1]](b, "Interface\\Buttons\\UI-DialogBox-Button-" .. s[2])
	end
	for _, t in ipairs({ b:GetNormalTexture(), b:GetPushedTexture(), b:GetHighlightTexture() }) do t:SetTexCoord(0, 1, 0, 0.71875) end
	b:GetHighlightTexture():SetBlendMode("ADD")
	b:SetNormalFontObject(UserScaledFontGameNormal or GameFontNormal)
	b:SetHighlightFontObject(UserScaledFontGameHighlight or GameFontHighlight)
	b:RegisterForClicks("AnyDown")
	return b
end

local dialog
function B.BuildDestroy()
	local f = CreateFrame("Frame", "SimpleControllerBagsDestroy", UIParent)
	f:Hide()
	f:SetSize(420, 78) -- Blizzard's alert dialogs are 420 wide (Mainline GameDialog GetInitialWidth)
	f:SetPoint("TOP", 0, -135)
	f:SetFrameStrata("FULLSCREEN_DIALOG")
	f:SetToplevel(true)
	local stone = f:CreateTexture(nil, "BACKGROUND", nil, -7)
	stone:SetAtlas("UI-DialogBox-Background-Dark")
	stone:SetPoint("TOPLEFT", 7, -7)
	stone:SetPoint("BOTTOMRIGHT", -7, 7)
	local border = f:CreateTexture(nil, "BACKGROUND", nil, -4)
	border:SetAtlas("UI-DiamondDialogBox-Border")
	border:SetAllPoints()
	local alert = f:CreateTexture(nil, "ARTWORK")
	alert:SetTexture("Interface\\DialogFrame\\UI-Dialog-Icon-AlertNew")
	alert:SetSize(36, 36)
	alert:SetPoint("LEFT", 24, 0)
	f.text = f:CreateFontString(nil, "ARTWORK", UserScaledFontGameHighlight and "UserScaledFontGameHighlight" or "GameFontHighlight")
	f.text:SetWidth(290) -- GetDesiredTextWidth
	f.text:SetPoint("TOP", 0, -16) -- TopSpacer
	f.text:SetJustifyH("CENTER")
	local yes = dialogButton(f, "SimpleControllerBagsDestroyYes")
	yes:SetPoint("TOPRIGHT", f.text, "BOTTOM", -5, -9) -- buttons 9 under the text, 10 apart
	yes:SetText("Hold: Destroy")
	local ring = padIcon(yes, "PAD1")
	ring:SetIsHoldAction(true)
	local source, began
	local function stop()
		source, began = nil, nil
		ring:EndHold()
	end
	local function begin(input)
		if source then return end
		source, began = input, GetTime()
		ring:BeginHold(HOLD)
	end
	local function release(input)
		if input ~= source then return end
		local elapsed = GetTime() - began
		stop()
		if elapsed < HOLD then return end
		local now = C_Container.GetContainerItemInfo(f.bag, f.slot)
		if now and guid(f.bag, f.slot) == f.guid and now.itemID == f.itemID and now.stackCount == f.count and not B.Lock.At(f.bag, f.slot) then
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
			B.Say("Not destroyed: the item changed or is locked.")
		end
		f:Hide()
	end
	yes:SetScript("OnMouseDown", function(_, key) if key == "LeftButton" then begin("mouse") end end)
	yes:SetScript("OnMouseUp", function(_, key) if key == "LeftButton" then release("mouse") end end)
	yes:SetScript("OnLeave", function() if source == "mouse" then stop() end end)
	local no = dialogButton(f, "SimpleControllerBagsDestroyNo")
	no:SetPoint("TOPLEFT", f.text, "BOTTOM", 5, -9)
	no:SetText(NO or "No")
	no:SetScript("OnClick", function() f:Hide() end)
	padIcon(no, "PAD2")
	f:EnableGamePadButton(true)
	f:SetPropagateKeyboardInput(false)
	f:SetScript("OnGamePadButtonDown", function(_, pressed)
		if pressed == "PAD1" then begin("pad") elseif pressed == "PAD2" then no:Click() end
	end)
	f:SetScript("OnGamePadButtonUp", function(_, pressed) if pressed == "PAD1" then release("pad") end end)
	f:SetScript("OnHide", function(self)
		stop()
		local done = self.onClose
		self.onClose = nil
		if done then pcall(done) end
	end)
	dialog = f
	return f
end

function B.ConfirmDestroy(bag, slot, onClose)
	local f = dialog
	if not f or f:IsShown() then return false end
	local info = C_Container.GetContainerItemInfo(bag, slot)
	if not info or not info.itemID then return false end
	if B.Lock.At(bag, slot) then B.Say("Locked: unlock it to destroy it.") return false end
	local id = guid(bag, slot)
	if not id then return false end
	f.guid, f.count = id, info.stackCount
	f.bag, f.slot, f.itemID, f.onClose = bag, slot, info.itemID, onClose
	f.link = C_Container.GetContainerItemLink(bag, slot) or info.itemName or "?"
	-- Blizzard's own wording (DELETE_ITEM: "Do you want to destroy %s?")
	local name = f.link .. ((info.stackCount or 1) > 1 and (" x" .. info.stackCount) or "")
	f.text:SetText(DELETE_ITEM and DELETE_ITEM:format(name) or ("Do you want to destroy %s?"):format(name))
	-- 16 above the text, 9 to the buttons, 21 of buttons, 16 under (heightPadding)
	f:SetHeight(16 + f.text:GetStringHeight() + 9 + 21 + 16)
	f:Show()
	return true
end
