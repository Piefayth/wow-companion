-- Type over the title with a keyboard or Simple Controller. A bare pad
-- spells a name with the same drawer and controls as every other choice.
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

function WC.Companion.CanRename()
	return not InCombatLockdown()
end

local function spell(window, slot, text)
	local list = {}
	local function back() spell(window, slot, text) end
	local function append(letter)
		if text == "" or text:sub(-1) == " " then letter = letter:upper() end
		spell(window, slot, text .. letter)
	end
	if #text < WC.Conversations.MAX_NAME then
		for _, group in ipairs({ "abcdef", "ghijkl", "mnopqr", "stuvwx", "yz-'.!", "0123456789" }) do
			list[#list + 1] = { group:upper(), function()
				local letters = {}
				for letter in group:gmatch(".") do
					letters[#letters + 1] = { letter:upper(), function() append(letter) end }
				end
				WC.ConvMenu.Show(letters, window.chatWell, window, back)
			end }
		end
		if text ~= "" then list[#list + 1] = { "Space", function() append(" ") end } end
	end
	if text ~= "" then
		list[#list + 1] = { "Backspace", function() spell(window, slot, text:sub(1, -2)) end }
		list[#list + 1] = { "Save · " .. text, function() WC.Conversations.Rename(slot, text) end }
	end
	WC.ConvMenu.Show(list, window.chatWell, window)
end

function WC.Companion.Rename(slot)
	if InCombatLockdown() then return end
	local window = WC.Companion.built()
	if not WC.Mouse() and not SimpleControllerKeyboard then return spell(window, slot, "") end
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
