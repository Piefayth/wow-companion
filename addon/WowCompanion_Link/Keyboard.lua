-- The talk button tapped with a text box focused opens Simple Controller: Keyboard
-- over it, or cancels it. A focused box may swallow the button's binding, so the
-- press is read from the pad's state. `owned` is that press: its tap, if the binding
-- delivers one too, is not the Companion window's.

local function focusedBox()
	local box = GetCurrentKeyBoardFocus()
	return box and box.IsObjectType and box:IsObjectType("EditBox") and box:IsVisible() and box or nil
end

SimpleControllerKeyboard.OnBought(function(id, n) WC.Send("AH_BOUGHT", id, n) end)

local owned, wasDown, pressedAt, pressedBox
local watcher = CreateFrame("Frame")
watcher:SetScript("OnUpdate", function()
	local box = focusedBox()
	if not (box or owned or wasDown) then return end
	local isDown = WC.Pad.ChordDown("talk")
	if isDown and not wasDown then
		pressedAt, pressedBox = GetTime(), box
		owned = box ~= nil
	elseif wasDown and not isDown then
		if pressedBox and pressedBox == box and GetTime() - pressedAt <= WC.Link.TAP_MAX then
			SimpleControllerKeyboard.Toggle()
		end
		pressedBox = nil
	end
	wasDown = isDown
end)

WC.Tap.Answer(5, function()
	if owned then
		owned = false
		return true
	end
end)
