-- Regression test for forbidden frames during controller trading
-- (TradePlayerInputMoneyFrame + SecureTransferDialog):
-- anchoring SmartNavigation to a forbidden button makes SmartNavigation and its
-- pointer cursor forbidden, while GetCurrentKeyBoardFocus() and currentButton
-- also return forbidden objects.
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

-- Install a realistic SmartNavigation frame + pointer cursor texture
local nav = CreateFrame("Frame", "SmartNavigation", UIParent)
nav.Pointer = CreateFrame("Frame", nil, nav)
nav.Pointer.Icon = CreateFrame("Frame", nil, nav.Pointer)
local curTex = nav.Pointer.Icon:CreateTexture(nil, "ARTWORK")
curTex:SetAtlas("gamepad-largecursor-white", true)
curTex:SetVertexColor(1, 0.9, 0.4, 1)
nav.Pointer.Icon.Cursor = curTex
function nav:GetCurrentButton() return self.currentButton end
nav:Show()

-- Track OPENCHAT override binding set/cleared by SimpleController_Keyboard's chatOwner
local chatBound = nil
local origGetBindingKey = GetBindingKey
local origSetOverrideBinding = SetOverrideBinding
local origClearOverrideBindings = ClearOverrideBindings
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

-- Scenario A: TradeFrame money EditBox is forbidden and holds both keyboard focus
-- and SmartNavigation's cursor (making SmartNavigation and its cursor forbidden too).
local tradeMoneyBox = CreateFrame("EditBox", "TradePlayerInputMoneyFrameGold", UIParent)
local tradeChild = CreateFrame("EditBox", nil, tradeMoneyBox)
makeForbidden(tradeMoneyBox, true)
makeForbidden(nav, true)
makeForbidden(nav.Pointer, true)
makeForbidden(curTex, true)

local origKeyFocus = GetCurrentKeyBoardFocus
GetCurrentKeyBoardFocus = function() return tradeMoneyBox end
nav.activeInfo = { frame = CreateFrame("Frame", nil, UIParent) }
nav.bindingActive = true
nav.currentButton = tradeMoneyBox

WC.FocusArt.Sync()
local standIn = WC.StandIn({
    name = "test-forbidden-pointer",
    frame = function() return ourWin end,
    open = function() return false end,
    close = function() end,
    show = function() end,
})
standIn.Opened()
standIn.Closed()
Tick(1 / 60, 4)
Clean()
assert(chatBound == nil, "OPENCHAT must not bind while forbidden SmartNavigation is active")
assert(SimpleControllerKeyboard.Writable(tradeMoneyBox) == false)
assert(SimpleControllerKeyboard.Writable(tradeChild) == false)
SimpleControllerKeyboard.Toggle()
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

-- Scenario B: Trade confirmation popup (SecureTransferDialog) opens; EditBox loses
-- keyboard focus while SmartNavigation stays forbidden and active.
GetCurrentKeyBoardFocus = function() return nil end
nav.currentButton = nil
Tick(1 / 60, 4)
Clean()
assert(chatBound == nil, "OPENCHAT must stay unbound while confirmation popup holds SmartNavigation")

-- Scenario C: Trade and popup close; SmartNavigation clears activeInfo/bindingActive
-- even if it remains forbidden. OPENCHAT should restore with zero errors.
nav.activeInfo = nil
nav.bindingActive = false
Tick(1 / 60, 4)
Clean()
assert(chatBound == "PADLSHOULDER", "OPENCHAT should restore once forbidden SmartNavigation is inactive")

-- Scenario D: SmartNavigation moves onto a normal button and is no longer forbidden;
-- FocusArt restores Blizzard's saved atlas cleanly.
makeForbidden(nav, false)
makeForbidden(nav.Pointer, false)
makeForbidden(curTex, false)
local normalBtn = CreateFrame("Button", nil, UIParent)
nav.currentButton = normalBtn
WC.FocusArt.Sync()
Clean()
assert(curTex:GetAtlas() == "gamepad-largecursor-white", "FocusArt should restore saved Blizzard atlas")

-- Scenario E: WC.Pointed with a forbidden frame under the mouse returns nil cleanly
local origMouse = WC.Mouse
local origMouseFoci = GetMouseFoci
WC.Mouse = function() return true end
GetMouseFoci = function() return { tradeMoneyBox } end
assert(WC.Pointed({ ourWin }) == nil)
WC.Mouse = origMouse
GetMouseFoci = origMouseFoci
Clean()

-- Restore globals
GetCurrentKeyBoardFocus = origKeyFocus
GetBindingKey = origGetBindingKey
SetOverrideBinding = origSetOverrideBinding
ClearOverrideBindings = origClearOverrideBindings
SmartNavigation = nil
