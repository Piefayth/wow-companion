-- Only the marked addon diagnostics should be reported.
local f = CreateFrame("Frame", "WCControl", UIParent)
ChatFrame_OpenChat("")                                   -- open-blizzard
ChatFrame1EditBox.chatType = "PARTY"                     -- blizzard-write
ContainerFrameCombinedBags:SetPoint("CENTER")            -- blizzard-call
f.useCustomNavigation = true                             -- custom-nav
function f:FocusGamepad() end                            -- custom-nav
EventRegistry:TriggerEvent("UIParentPanelManager.ShowUIPanel", f) -- panel-event
local b = CreateFrame("Button", "WCControlButton", UIParent, "SecureActionButtonTemplate")
b:RegisterForClicks("AnyUp")                             -- click-edge
print("hello")                                           -- chat-print
DEFAULT_CHAT_FRAME:AddMessage("hello")                   -- chat-print
local function onShow()
	if InCombatLockdown() then return end
	SmartNavigation_MarkFrameFocusable(f)                -- engine-only (a guard here does not make it fine)
end
local function fine()
	WC.Say("hello")                                      -- our toast: not reported
	WC.Problem("hello")                                  -- our one chat writer: not reported
	WC.MarkFocusable(f)                                 -- Engine's helper: not reported
	WCControl:SetPoint("CENTER")                         -- our own frame: not reported
	WowCompanionDB.control = true                        -- our saved table: not reported
	GameTooltip:Show()                                   -- shared tooltip: not reported
	SlashCmdList.WCCONTROL = function() end              -- sanctioned: not reported
end
hooksecurefunc(C_AuctionHouse, "ConfirmCommoditiesPurchase", function() end) -- api-hook
hooksecurefunc("JumpOrAscendStart", function() end)     -- api-hook
hooksecurefunc("StaticPopupSpecial_Show", function() end) -- Blizzard's Lua: not reported
EditMacro(1, "x", nil, "/wave")                         -- macro-edit
local bad = CreateFrame("CheckButton", nil, UIParent, "ActionBarButtonTemplate") -- bar-template
local fine = CreateFrame("Button", nil, UIParent, "SecureActionButtonTemplate") -- a press: not reported
local name = C_Item.GetItemNameByID(25)                 -- game-read
local hidden = issecretvalue                             -- game-read
local _, class = UnitClass("player")                     -- game-read
C_Timer.After(1, fine)                                   -- a timer reads nothing: not reported
CloseAllBags() -- rules: ok this line only
EditMacro(1) -- macro-edit
CloseAllBags() -- rules: ok(open-blizzard) this rule only
CloseAllBags(); EditMacro(1) -- rules: ok(open-blizzard) -- macro-edit
local quoted = "\"-- rules: ok"; EditMacro(1) -- macro-edit
local single = '-- rules: ok(macro-edit)'; EditMacro(1) -- macro-edit
local multi = [==[
-- rules: ok
]==]; EditMacro(1) -- macro-edit
local long = [[-- rules: ok]]; EditMacro(1) -- macro-edit
EditMacro(1) --[=[-- rules: ok]=] -- macro-edit
EditMacro(1) -- rules: okay -- macro-edit
EditMacro(1) -- rules: ok(macro-edit) only this occurrence
EditMacro(1) -- macro-edit
p.valuation(item, "Horde") -- faction-literal
local factions = { "Horde", "Alliance" }                 -- a table of them: not reported
if side == "Alliance" then f(side, "x") end              -- compared: not reported
