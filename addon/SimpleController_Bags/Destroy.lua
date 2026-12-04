-- Destroying an item (SimpleControllerBags.ConfirmDestroy): a confirmation laid out as
-- Blizzard's StaticPopup, whose Destroy is the player's press (DeleteCursorItem needs a
-- hardware event: the pad press itself). Cross destroys, circle cancels, in a fight too:
-- the keys come from a catcher taking the pad while it shows (as the item menu's,
-- measured in a fight 2026-11-28), never override bindings, which a fight refuses. Picking
-- an item up from our code works in a fight (docs/history.md, trial 1). The item is
-- checked again at the press, so a sort in between cannot destroy the wrong one. Agent
-- code cannot delete, but may open this.

local B = SimpleControllerBags
local f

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

local yes, no

-- Blizzard's own pieces (GameDialog.xml / GameDialog.lua, read 2026-11-30): the diamond
-- dialog border over the dark dialog stone inset 7, the alert icon at the left, the text
-- in UserScaledFontGameHighlight, StaticPopupButtonTemplate's dialog buttons
local function dialogButton(name)
	local b = CreateFrame("Button", name, f)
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

local function build()
	f = CreateFrame("Frame", "SimpleControllerBagsDestroy", UIParent)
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
	yes = dialogButton("SimpleControllerBagsDestroyYes")
	yes:SetPoint("TOPRIGHT", f.text, "BOTTOM", -5, -9) -- buttons 9 under the text, 10 apart
	yes:SetText(YES or "Yes")
	yes:SetScript("OnClick", function()
		local now = C_Container.GetContainerItemInfo(f.bag, f.slot)
		if now and now.itemID == f.itemID then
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
	no = dialogButton("SimpleControllerBagsDestroyNo")
	no:SetPoint("TOPLEFT", f.text, "BOTTOM", 5, -9)
	no:SetText(NO or "No")
	no:SetScript("OnClick", function() f:Hide() end)
	-- Blizzard's own pad icon on a popup button (GamepadMode.AddGamepadIconToButton,
	-- FrameReformUtility.lua, read 2026-11-30): the icon is 0.8 of the button's height,
	-- just left of the label 3 apart, and the label moves right by half of that so the
	-- pair is centred together in the button.
	padIcon(yes, "PAD1")
	padIcon(no, "PAD2")
	f:EnableGamePadButton(true)
	f:SetPropagateKeyboardInput(false)
	f:SetScript("OnGamePadButtonDown", function(_, pressed)
		if pressed == "PAD1" then yes:Click() elseif pressed == "PAD2" then no:Click() end
	end)
	f:SetScript("OnHide", function(self)
		local done = self.onClose
		self.onClose = nil
		if done then pcall(done) end
	end)
	f:Hide()
end

function B.ConfirmDestroy(bag, slot, onClose)
	local info = C_Container.GetContainerItemInfo(bag, slot)
	if not info or not info.itemID then return false end
	if B.Lock.At(bag, slot) then B.Say("Locked: unlock it to destroy it.") return false end
	if not f then build() end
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
