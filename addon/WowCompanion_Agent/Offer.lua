-- WowCompanion_Agent: the offer, what an agent left for the player to press.
-- Cross in focused Chat and the named mouse button under Chat press the same offer.
-- A release checks its conversation, input mode, focus and offer before running its macro.
--
-- Protected calls are refused from insecure code, but a key's press is trusted,
-- so what we cannot do ourselves is a macro on a secure button the key clicks.
-- Macro text is the limit of what it can do, which is also the limit of what the
-- player could type: it grants no power they lacked.

local BUTTON = "WowCompanionDo"
local K = WC.Kept("Agent/Offer") -- kept across this file's second run (Startup.lua's WC.Kept)
K.offers = K.offers or {}
local remember = WC.Companion.remember
if not K.key then
	K.key = CreateFrame("Button", BUTTON, UIParent, "SecureActionButtonTemplate")
	K.key:Hide()
end
K.key:SetAttribute("type", "macro")
K.key:SetAttribute("useOnKeyDown", false)
K.key:RegisterForClicks("LeftButtonDown", "LeftButtonUp")

local function disarm() K.pressed, K.pointer = nil, nil end
local function current(mouse)
	local window = WC.Companion.built()
	if InCombatLockdown() or not window or (window.currentTab or 1) ~= 1 or not window:IsShown()
		or WC.Mouse() ~= mouse or WC.ConvMenu.Open() or K.viewing ~= WowCompanion_ViewSlot() then return end
	if mouse and K.key:IsVisible() or not mouse and WC.IsFocused(window) then return K.offers[K.viewing] end
end
WC.KeptHook(K, "hide", K.key, "OnHide", disarm)
WC.KeptHook(K, "leave", K.key, "OnLeave", function() if K.pointer then disarm() end end)
WC.KeptHook(K, "down", K.key, "OnMouseDown", function(_, button)
	if WC.Mouse() and button == "LeftButton" then K.pressed, K.pointer = current(true), true end
end)
K.key:SetScript("PreClick", function(self, button, down)
	if InCombatLockdown() then disarm(); return end
	self:SetAttribute("macrotext", nil)
	K.used = nil
	if button ~= "LeftButton" then return disarm() end
	if down then
		if not WC.Mouse() then K.pressed, K.pointer = current(false), false end
		return
	end
	if K.pressed and current(K.pointer) == K.pressed then
		K.used = K.pressed
		self:SetAttribute("macrotext", K.used.macro)
	end
	disarm()
end)
K.key:SetScript("PostClick", function(self, _, down)
	if down then return end
	if not InCombatLockdown() then self:SetAttribute("macrotext", nil) end
	if K.used and K.offers[K.viewing] == K.used and K.used.left ~= 0 then
		K.used.left = (K.used.left or 1) - 1
		if K.used.left <= 0 then K.offers[K.viewing] = nil end
	end
	K.used = nil
end)
local function labelOf(held)
	local left = held.left or 1
	return left > 1 and ("%s  x%d"):format(held.label, left) or held.label
end
local function showOffer()
	local view = WowCompanion_ViewSlot()
	if K.viewing ~= view or K.shown ~= K.offers[view] then disarm() end
	K.viewing, K.shown = view, K.offers[view]
	return K.shown and "shown" or "nothing"
end
local function foot(window, words)
	if not words then K.key:Hide(); return {} end
	if not K.key.SetLabel then WC.Style.ButtonLook(K.key) end
	if K.key:GetParent() ~= window then K.key:SetParent(window) end
	K.key:SetLabel(words)
	K.key:Show()
	return { K.key }
end

-- times: the presses it lasts (1 when not given), 0 until the conversation's next answer
local function offer(label, macro, slot, times)
	slot = slot or WC.Link.Current() or WowCompanion_ViewSlot()
	if InCombatLockdown() then
		WC.AfterCombat(function() offer(label, macro, slot, times) end)
		return "waiting for the fight to end"
	end
	K.offers[slot] = { label = label, macro = macro, left = tonumber(times) or 1 }
	local bound = showOffer()
	-- show the macro, not just the label: the player is the one authorising this, and
	-- "Do it" tells them nothing about what they would be running
	local glyph = WC.Mouse() and "" or WowCompanion_Glyph("PAD1")
	remember("claude", ("%s |cffffffff%s|r runs |cff9ad5ff%s|r"):format(glyph, label, macro), nil, slot)
	WC.Say(("%s offers %s |cffffffff%s|r"):format(WC.Conversations.Label(slot), glyph, label))
	return ("offering %q which runs %q, %s"):format(label, macro, bound)
end

-- ReloadUI is protected, so a reload is an offer like any other.
local handlers = {}
function handlers.reload(inbox)
	return offer("Reload UI", "/reload", inbox and inbox.slot)
end
function handlers.press(inbox)
	return offer(inbox.label or "Do it", inbox.macro or "", inbox.slot, inbox.times)
end
-- an answer with no button: the conversation's last offer is over
function handlers.unoffer(inbox)
	local slot = inbox.slot or WC.Link.Current() or WowCompanion_ViewSlot()
	if not K.offers[slot] then return "nothing offered" end
	K.offers[slot] = nil
	WC.AfterCombat(showOffer)
	return "offer withdrawn"
end
for kind, fn in pairs(handlers) do WC.Link.Handle(kind, fn) end

-- Waiting offers outlive a reload: they are kept in the saved table. A reload
-- offer is done by the reload that just happened, whoever offered it.
K.login = K.login or CreateFrame("Frame")
K.login:RegisterEvent("PLAYER_LOGIN")
K.login:SetScript("OnEvent", function()
	local saved = type(WowCompanionAgentDB.offers) == "table" and WowCompanionAgentDB.offers or {}
	for slot, o in pairs(saved) do
		if type(slot) == "string" and type(o) == "table" and o.macro and o.macro ~= "/reload"
			and not K.offers[slot] then
			K.offers[slot] = o
		end
	end
	WowCompanionAgentDB.offers = K.offers
	WC.AfterCombat(showOffer)
end)

WC.Offer = {
	BUTTON = BUTTON,
	Show = showOffer, Foot = foot,
	Waiting = function()
		local held = K.offers[K.viewing]
		return held and labelOf(held) or nil
	end,
}
