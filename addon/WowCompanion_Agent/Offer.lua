-- WowCompanion_Agent: the offer, what an agent left for the player to press.
-- Cross in focused Chat and the named mouse button under Chat press the same offer.
-- A release checks its conversation, input mode, focus and offer before running its macro.
--
-- Protected calls are refused from insecure code, but a key's press is trusted,
-- so what we cannot do ourselves is a macro on a secure button the key clicks.
-- Macro text is the limit of what it can do, which is also the limit of what the
-- player could type: it grants no power they lacked.

local BUTTON = "WowCompanionDo"
local offers = {}
local remember = WC.Companion.remember
local key = CreateFrame("Button", BUTTON, UIParent, "SecureActionButtonTemplate")
key:Hide()
key:SetAttribute("type", "macro")
key:SetAttribute("useOnKeyDown", false)
key:RegisterForClicks("LeftButtonDown", "LeftButtonUp")

local pressed, pointer, used, slot, shown
local function disarm() pressed, pointer = nil, nil end
local function current(mouse)
	local window = WC.Companion.built()
	if InCombatLockdown() or not window or (window.currentTab or 1) ~= 1 or not window:IsShown()
		or WC.Mouse() ~= mouse or WC.ConvMenu.Open() or slot ~= WowCompanion_ViewSlot() then return end
	if mouse and key:IsVisible() or not mouse and WC.IsFocused(window) then return offers[slot] end
end
key:HookScript("OnHide", disarm)
key:HookScript("OnLeave", function() if pointer then disarm() end end)
key:HookScript("OnMouseDown", function(_, button)
	if WC.Mouse() and button == "LeftButton" then pressed, pointer = current(true), true end
end)
key:SetScript("PreClick", function(self, button, down)
	if InCombatLockdown() then disarm(); return end
	self:SetAttribute("macrotext", nil)
	used = nil
	if button ~= "LeftButton" then return disarm() end
	if down then
		if not WC.Mouse() then pressed, pointer = current(false), false end
		return
	end
	if pressed and current(pointer) == pressed then
		used = pressed
		self:SetAttribute("macrotext", used.macro)
	end
	disarm()
end)
key:SetScript("PostClick", function(self, _, down)
	if down then return end
	if not InCombatLockdown() then self:SetAttribute("macrotext", nil) end
	if used and offers[slot] == used and used.left ~= 0 then
		used.left = (used.left or 1) - 1
		if used.left <= 0 then offers[slot] = nil end
	end
	used = nil
end)
local function labelOf(held)
	local left = held.left or 1
	return left > 1 and ("%s  x%d"):format(held.label, left) or held.label
end
local function showOffer()
	local view = WowCompanion_ViewSlot()
	if slot ~= view or shown ~= offers[view] then disarm() end
	slot, shown = view, offers[view]
	return shown and "shown" or "nothing"
end
local function foot(window, words)
	if not words then key:Hide(); return {} end
	if not key.SetLabel then WC.Style.ButtonLook(key) end
	if key:GetParent() ~= window then key:SetParent(window) end
	key:SetLabel(words)
	key:Show()
	return { key }
end

-- times: the presses it lasts (1 when not given), 0 until the conversation's next answer
local function offer(label, macro, slot, times)
	slot = slot or WC.Link.Current() or WowCompanion_ViewSlot()
	if InCombatLockdown() then
		WC.AfterCombat(function() offer(label, macro, slot, times) end)
		return "waiting for the fight to end"
	end
	offers[slot] = { label = label, macro = macro, left = tonumber(times) or 1 }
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
	if not offers[slot] then return "nothing offered" end
	offers[slot] = nil
	WC.AfterCombat(showOffer)
	return "offer withdrawn"
end
for kind, fn in pairs(handlers) do WC.Link.Handle(kind, fn) end

-- Waiting offers outlive a reload: they are kept in the saved table. A reload
-- offer is done by the reload that just happened, whoever offered it.
local login = CreateFrame("Frame")
login:RegisterEvent("PLAYER_LOGIN")
login:SetScript("OnEvent", function()
	local saved = type(WowCompanionAgentDB.offers) == "table" and WowCompanionAgentDB.offers or {}
	for slot, o in pairs(saved) do
		if type(slot) == "string" and type(o) == "table" and o.macro and o.macro ~= "/reload"
			and not offers[slot] then
			offers[slot] = o
		end
	end
	WowCompanionAgentDB.offers = offers
	WC.AfterCombat(showOffer)
end)

WC.Offer = {
	BUTTON = BUTTON,
	Show = showOffer, Foot = foot,
	Waiting = function()
		local held = offers[slot]
		return held and labelOf(held) or nil
	end,
}
