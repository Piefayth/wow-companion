-- A send closes the chat box (the player, 2026-11-28). With the controller on and
-- the IM chat style (the only style the controller's chat works in: Classic hides
-- the box, which the cursor then cannot reach), Blizzard's send only empties the box
-- and keeps it open. Nothing of ours touches the box: while it has focus, confirm
-- (Blizzard's Send) is bound to a secure button of ours whose macro clicks Blizzard's
-- own buttons behind the footer's Send and then behind Back, which closes an empty
-- box: one real press, as the editor's hand-over press is (Editor.lua). Blizzard's
-- gamepad UI sets its own binding of the key again at every change, so ours is set
-- again whenever it is not ours. Out of a fight only (an addon's binding is refused
-- there). Secure code could set it in a fight, but it would need a protected frame
-- inside Blizzard's chat frame to know the box is open, and that made the chat
-- frame protected: its own layout code failed ("Cannot anchor protected frames to
-- regions", FloatingChatFrame.lua:1161, 2026-11-28).
local SEND, BACK = GAMEPAD_FACE_BOTTOM, GAMEPAD_FACE_RIGHT
local SEND_BUTTON, BACK_BUTTON = "InputFunctionBindingButton_" .. SEND, "InputFunctionBindingButton_" .. BACK

local press = CreateFrame("Button", "SimpleControllerChatSend", UIParent, "SecureActionButtonTemplate")
press:RegisterForClicks("AnyDown")
press:SetAttribute("type", "macro")
press:SetAttribute("macrotext", ("/click %s LeftButton true\n/click %s LeftButton true"):format(SEND_BUTTON, BACK_BUTTON))
local BOUND = "CLICK SimpleControllerChatSend:LeftButton"

local owner = CreateFrame("Frame")
local armed = false
local function disarm()
	if not armed then return end
	ClearOverrideBindings(owner)
	armed = false
end
-- a fight's first moment still takes our calls
local fightBegins = CreateFrame("Frame")
fightBegins:RegisterEvent("PLAYER_REGEN_DISABLED")
fightBegins:SetScript("OnEvent", disarm)

-- the chat box the controller is typing in: Blizzard's Send is on the confirm button then
local function typing()
	if not (InputUtil and InputUtil.IsGamepadUIEnabled and InputUtil.IsGamepadUIEnabled()) then return false end
	local get = ChatFrameUtil and ChatFrameUtil.GetActiveWindow
	local box = get and get()
	return box ~= nil and box:HasFocus() and _G[SEND_BUTTON] ~= nil and _G[BACK_BUTTON] ~= nil
end

-- Chat messaging lockdown (a battleground, 2026-12-04): a chat send from a macro is
-- refused (SendChatMessage is RestrictedForMacroChatMessages), and our press is a
-- macro. There Blizzard's own confirm sends; the box only stays open after it.
local function locked()
	local lock = C_ChatInfo and C_ChatInfo.InChatMessagingLockdown
	if lock and lock() then return true end
	local _, kind = IsInInstance()
	return kind == "pvp" or kind == "arena"
end

local watcher = CreateFrame("Frame")
watcher:SetScript("OnUpdate", function()
	if InCombatLockdown() then return end
	if locked() or not typing() then return disarm() end
	if armed and GetBindingAction(SEND, true) == BOUND then return end
	ClearOverrideBindings(owner)
	SetOverrideBindingClick(owner, true, SEND, "SimpleControllerChatSend", "LeftButton")
	armed = true
end)
