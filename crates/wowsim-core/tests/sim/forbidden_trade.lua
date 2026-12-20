-- Regression test for forbidden frames during controller trading:
-- TradeFrame's forbidden TradePlayerInputMoneyFrame and the forbidden
-- "Are you sure you want to accept this trade?" SecureTransferDialog popup.
-- Anchoring SmartNavigation to a forbidden button makes SmartNavigation and its
-- Pointer/Cursor children forbidden (captured in General.log: Keyboard.lua:943/995/1004,
-- FocusArt.lua:116, FrameControlsManager.lua:18/26).
local function makeForbidden(obj, on)
    local blocked = {
        "IsShown", "IsVisible", "IsObjectType", "GetParent", "GetName",
        "GetVertexColor", "GetAtlas", "SetTexture", "SetAtlas",
        "SetVertexColor", "SetAlpha", "SetPoint",
    }
    if on then
        obj._origMethods = obj._origMethods or {}
        obj.IsForbidden = function() return true end
        for _, m in ipairs(blocked) do
            if obj._origMethods[m] == nil then obj._origMethods[m] = obj[m] or false end
            obj[m] = function()
                error(("calling '%s' on bad self (Attempt to access forbidden object from code tainted by an AddOn)"):format(m))
            end
        end
    else
        obj.IsForbidden = function() return false end
        if obj._origMethods then
            for m, orig in pairs(obj._origMethods) do
                obj[m] = orig ~= false and orig or nil
            end
            obj._origMethods = nil
        end
    end
end

local function secureSetShown(frame, children, shown)
    makeForbidden(frame, false)
    for _, c in ipairs(children) do makeForbidden(c, false) end
    frame:SetShown(shown)
    for _, c in ipairs(children) do makeForbidden(c, true) end
    makeForbidden(frame, true)
end

local origSmartNav = _G.SmartNavigation
local origGamepadMode = _G.GamepadMode
local origKeyFocus = GetCurrentKeyBoardFocus
local origGetBindingKey = GetBindingKey
local origSetOverrideBinding = SetOverrideBinding
local origClearOverrideBindings = ClearOverrideBindings
local origMouse = WC.Mouse
local origMouseFoci = GetMouseFoci

-- Install a realistic SmartNavigation frame + pointer cursor texture
local nav = CreateFrame("Frame", "SmartNavigation", UIParent)
nav.Pointer = CreateFrame("Frame", nil, nav)
nav.Pointer.Icon = CreateFrame("Frame", nil, nav.Pointer)
local curTex = nav.Pointer.Icon:CreateTexture(nil, "ARTWORK")
curTex:SetAtlas("gamepad-largecursor-white", true)
curTex:SetVertexColor(1, 0.9, 0.4, 1)
nav.Pointer.Icon.Cursor = curTex
function nav:GetCurrentButton() return self.currentButton end
function nav:UpdateParent() end
function nav:SetTargetButtonForFrame() end
nav:Show()

-- Track OPENCHAT override binding set/cleared by SimpleController_Keyboard's chatOwner
local chatBound = nil
GetBindingKey = function(cmd)
    if cmd == "SIMPLECONTROLLER_KEYBOARD" then return "PADLSHOULDER" end
    return origGetBindingKey and origGetBindingKey(cmd)
end
SetOverrideBinding = function(owner, priority, key, cmd)
    if cmd == "OPENCHAT" then chatBound = key end
    if origSetOverrideBinding then origSetOverrideBinding(owner, priority, key, cmd) end
end
ClearOverrideBindings = function(owner)
    chatBound = nil
    if origClearOverrideBindings then origClearOverrideBindings(owner) end
end

-- First let FocusArt paint its bronze art onto a watched frame (populating K.saved)
local ourWin = CreateFrame("Frame", nil, UIParent)
local ourBtn = CreateFrame("Button", nil, ourWin)
WC.FocusArt.WatchPointer(ourWin, false)
nav.currentButton = ourBtn
WC.FocusArt.Sync()
assert(curTex:GetAtlas() == nil, "FocusArt should swap to bronze texture on watched frame")
local bronzeTex = curTex:GetTexture()
assert(bronzeTex and bronzeTex:find("Focus-Pointer", 1, true), "expected bronze pointer texture")

-- Build TradeFrame's forbidden money input and the forbidden trade confirmation popup
-- ("Are you sure you want to accept this trade?" = SecureTransferDialog).
local tradeFrame = CreateFrame("Frame", "TradeFrame", UIParent)
local tradeMoneyBox = CreateFrame("EditBox", "TradePlayerInputMoneyFrameGold", tradeFrame)
local tradeChild = CreateFrame("EditBox", nil, tradeMoneyBox)
tradeFrame:Show()
tradeMoneyBox:Show()

local confirmDialog = CreateFrame("Frame", "SecureTransferDialog", UIParent)
confirmDialog.smartNavigationIgnored = true
confirmDialog.Text = confirmDialog:CreateFontString(nil, "ARTWORK")
confirmDialog.Text:SetText("Are you sure you want to accept this trade?")
confirmDialog.Button1 = CreateFrame("Button", nil, confirmDialog)
confirmDialog.Button2 = CreateFrame("Button", nil, confirmDialog)
confirmDialog.CoverFrame = CreateFrame("Frame", nil, confirmDialog)
confirmDialog:Hide()

makeForbidden(tradeMoneyBox, true)
makeForbidden(confirmDialog, true)
makeForbidden(confirmDialog.Button1, true)
makeForbidden(confirmDialog.CoverFrame, true)

-- Scenario A: TradeFrame opens in controller mode; SmartNavigation anchors to the
-- forbidden money input, making SmartNavigation and its Pointer/Cursor forbidden.
makeForbidden(nav, true)
makeForbidden(nav.Pointer, true)
makeForbidden(curTex, true)

GetCurrentKeyBoardFocus = function() return tradeMoneyBox end
nav.currentButton = tradeMoneyBox

assert(SimpleController.KeyFocus() == nil)
assert(SimpleController.SmartNav() == nil)
assert(SimpleController.SmartNavButton() == nil)
assert(SimpleController.SmartNavPointer() == nil)
assert(WC.KeyFocus() == nil)
assert(WC.SmartNav() == nil)
assert(WC.SmartNavButton() == nil)
assert(WC.SmartNavPointer() == nil)

-- FocusArt.Sync under forbidden SmartNavigation must bail cleanly and preserve saved art
WC.FocusArt.Sync()
Settle()
assert(chatBound == nil, "OPENCHAT must not bind while SmartNavigation is forbidden")
assert(SimpleControllerKeyboard.Writable(tradeMoneyBox) == false)
assert(SimpleControllerKeyboard.Writable(tradeChild) == false)

-- Keyboard.Toggle while focused on the forbidden money box must leave keyboard closed
SimpleControllerKeyboard.Toggle()
assert(not SimpleControllerKeyboardFrame:IsShown(), "keyboard must not open on forbidden box")
Clean()

-- Dictation while a forbidden EditBox has focus must refuse cleanly without erroring
local KB = C_AddOns.GetAddOnLocalTable("SimpleController_Keyboard")
assert(KB.PathOf(tradeMoneyBox) == "forbidden")
local origSay = WC.Say
local said = {}
WC.Say = function(msg) said[#said + 1] = msg end
local ok, dictationResult = WC.Link.Dispatch({ kind = "dictation", text = "50", job = 1 }, "Mail.write", "test-trade")
assert(ok, "dictation dispatch failed")
assert(dictationResult == "refused: not a box addons may write to", tostring(dictationResult))
assert(#said > 0 and said[#said]:find("50", 1, true), "dictation refusal should echo spoken words")
WC.Say = origSay
Clean()

-- StandIn opening while SmartNavigation.Pointer is forbidden must skip pointerUnseen
-- without erroring, stand in normally, and close cleanly.
local standInFrame = CreateFrame("Frame", nil, UIParent)
standInFrame:SetSize(400, 300)
standInFrame:Show()
local standInOpen, standInShown = true, false
local standIn = WC.StandIn({
    name = "test-forbidden-pointer",
    frame = function() return standInFrame end,
    open = function() return standInOpen end,
    close = function() standInOpen = false standInFrame:Hide() end,
    show = function() standInShown = true end,
})
standIn.Opened()
Settle(nil, function() return standInShown and standIn.Standing() end)
assert(standInShown, "StandIn should still show its tab when SmartNavigation.Pointer is forbidden")
assert(standIn.Standing(), "StandIn should report standing after Opened")
standInOpen = false
standInFrame:Hide()
standIn.Closed()
Settle(nil, function() return not standIn.Standing() end)
assert(not standIn.Standing(), "StandIn should clear standing after Closed")

-- Scenario B: Player accepts trade and the forbidden confirmation popup
-- ("Are you sure you want to accept this trade?" = SecureTransferDialog) takes focus.
-- TradePlayerInputMoneyFrameGold loses keyboard focus (CoverFrame/popup owns input)
-- while SmartNavigation remains forbidden through the popup (HideCursor keeps its anchor).
_G.GamepadMode = {
    FrameControlsManager = {
        isUIFocused = true,
        focusedFrame = confirmDialog,
        shownFrames = { tradeFrame, confirmDialog },
        FrameHidden = function() end,
    },
}
local confirmChildren = { confirmDialog.Button1, confirmDialog.CoverFrame }
secureSetShown(confirmDialog, confirmChildren, true)
GetCurrentKeyBoardFocus = function() return confirmDialog.CoverFrame end
nav.currentButton = confirmDialog.Button1
WC.FocusArt.Sync()
Settle()
assert(chatBound == nil, "OPENCHAT must stay unbound while trade confirmation popup is shown")
SimpleControllerKeyboard.Toggle()
assert(not SimpleControllerKeyboardFrame:IsShown(), "keyboard must not open on trade confirmation popup")

-- Once SecureTransferDialog finishes HandlePanelOpen (smartNavigationIgnored -> currentButton = nil,
-- keyboard focus cleared), SmartNavigation is still forbidden and OnUpdate hits cursorBox().
GetCurrentKeyBoardFocus = function() return nil end
nav.currentButton = nil
WC.FocusArt.Sync()
Settle()
assert(chatBound == nil, "OPENCHAT must stay unbound while forbidden SmartNavigation persists on popup")

-- WC.Pointed with the forbidden confirmation popup under the mouse returns nil cleanly
WC.Mouse = function() return true end
GetMouseFoci = function() return { confirmDialog } end
assert(WC.MouseFocus() == nil)
assert(WC.Pointed({ ourWin }) == nil)
WC.Mouse = origMouse
GetMouseFoci = origMouseFoci
Clean()

-- Scenario C: Trade confirmation popup and TradeFrame close; SmartNavigation detaches
-- to a normal button (no longer forbidden). First check FocusArt preserved bronze art
-- untouched while forbidden, then verify Sync restores Blizzard's saved atlas and color.
secureSetShown(confirmDialog, confirmChildren, false)
secureSetShown(tradeFrame, { tradeMoneyBox }, false)
makeForbidden(nav, false)
makeForbidden(nav.Pointer, false)
makeForbidden(curTex, false)

assert(curTex:GetAtlas() == nil and curTex:GetTexture() == bronzeTex,
    "FocusArt must have left pointer untouched while forbidden")
assert(SimpleController.SmartNav() == nav)
assert(SimpleController.SmartNavPointer() == nav.Pointer)
assert(WC.SmartNav() == nav)
assert(WC.SmartNavPointer() == nav.Pointer)

local normalBtn = CreateFrame("Button", nil, UIParent)
nav.currentButton = normalBtn
assert(SimpleController.SmartNavButton() == normalBtn)
assert(WC.SmartNavButton() == normalBtn)
WC.FocusArt.Sync()
Clean()
assert(curTex:GetAtlas() == "gamepad-largecursor-white", "FocusArt should restore saved Blizzard atlas")
local r, g, b, a = curTex:GetVertexColor()
assert(math.abs(r - 1) < 1e-4 and math.abs(g - 0.9) < 1e-4 and math.abs(b - 0.4) < 1e-4 and math.abs(a - 1) < 1e-4,
    "FocusArt should restore saved Blizzard vertex color")

-- Hiding SmartNavigation restores OPENCHAT binding
nav:Hide()
Settle(nil, function() return chatBound == "PADLSHOULDER" end)
assert(chatBound == "PADLSHOULDER", "OPENCHAT should restore once SmartNavigation hides")

-- Clean teardown: unwatch ourWin and restore all globals to their prior values
WC.FocusArt.WatchPointer(ourWin, nil)
assert(WC.Kept("Window/FocusArt").pointers[ourWin] == nil, "ourWin should no longer be watched")
ourWin:Hide()
_G.SmartNavigation = origSmartNav
_G.GamepadMode = origGamepadMode
GetCurrentKeyBoardFocus = origKeyFocus
GetBindingKey = origGetBindingKey
SetOverrideBinding = origSetOverrideBinding
ClearOverrideBindings = origClearOverrideBindings
