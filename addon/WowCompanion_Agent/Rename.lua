-- WowCompanion_Agent: Rename, in a conversation's menu (ConvMenu.lua): a box of ours
-- over its tab with its name in it (WC.Companion.Rename). With the keyboard and mouse,
-- Enter keeps the name, Escape or a click elsewhere lets it go. With the controller it
-- is offered only with Simple Controller: Keyboard, whose keyboard opens on the box
-- (SimpleControllerKeyboard.Edit, which names it safe): closing the keyboard keeps what
-- is written. Kept through the companion (WC.Conversations.Rename); empty gives back
-- the default. The box is UIParent's, made at load and anchored to the protected
-- window: the keyboard writes into no box inside a protected frame.

-- (the box, the conversation being renamed (K.editing) and the hooks kept across this file's second
-- run: WC.Kept)
local K = WC.Kept("Agent/Rename")
if not K.box then
	K.box = CreateFrame("EditBox", "WowCompanionRenameBox", UIParent, "InputBoxTemplate")
	K.box:Hide()
end
local box = K.box
box:SetSize(150, 22)
box:SetAutoFocus(false)
box:SetMaxLetters(WC.Conversations.MAX_NAME)

local function finish(keep)
	local slot = K.editing
	if slot == nil then return end
	K.editing = nil
	local name = strtrim(box:GetText())
	box:ClearFocus()
	box:Hide()
	if keep and name ~= WC.Conversations.Label(slot) then WC.Conversations.Rename(slot, name) end
end
box:SetScript("OnEnterPressed", function() finish(true) end)
box:SetScript("OnEscapePressed", function() finish(false) end)
WC.KeptHook(K, "focusLost", box, "OnEditFocusLost", function() finish(false) end)
box:RegisterEvent("PLAYER_REGEN_DISABLED")
box:SetScript("OnEvent", function() finish(false) end)

-- whether Rename can be offered now: typing needs a keyboard, real or the controller's
function WC.Companion.CanRename()
	return not InCombatLockdown() and (WC.Mouse() or SimpleControllerKeyboard ~= nil)
end

function WC.Companion.Rename(slot)
	if InCombatLockdown() then return end
	local window = WC.Companion.built()
	-- on the title for the conversation in view, else on its name at the right
	local tab = window and window.convButtons and (slot == WowCompanion_ViewSlot() and window.convTitle or window.convButtons[slot])
	if not tab then return end
	finish(false)
	-- the window closing lets it go
	WC.KeptHook(K, "windowHidden", window, "OnHide", function() finish(false) end)
	K.editing = slot
	box:SetScale(window:GetEffectiveScale() / UIParent:GetEffectiveScale())
	box:SetFrameStrata(window:GetFrameStrata())
	box:SetFrameLevel(window:GetFrameLevel() + 40)
	box:ClearAllPoints()
	box:SetPoint("LEFT", tab, "LEFT", 0, 0)
	box:SetText(WC.Conversations.Label(slot))
	box:Show()
	box:SetFocus()
	box:HighlightText()
	-- after the menu has let the pad go
	if not WC.Mouse() then
		C_Timer.After(0, function()
			if K.editing == slot then SimpleControllerKeyboard.Edit(box, function() finish(true) end) end
		end)
	end
end
