-- WowCompanion_Agent: the offer, what an agent left for the player to press.
-- With the controller no button is on screen: L3 presses it while the Companion
-- window has the controller's focus, and the legend names it. With the keyboard
-- and mouse (WC.Mouse()) it is a button in the window's foot, clicked (Jobs.lua
-- places both). The other files reach it through WC.Offer: Show() to follow the
-- conversation in view, Waiting() (its label while a press waits, else nil),
-- BUTTON (the key's target), Place(window, right) (out of combat: the button
-- shown left of `right` in the window's foot, or hidden with nil).
--
-- Protected calls are refused from insecure code, but a key's press is trusted,
-- so what we cannot do ourselves is a macro on a secure button the key clicks.
-- Macro text is the limit of what it can do, which is also the limit of what the
-- player could type: it grants no power they lacked.

-- One offer per conversation, so one agent's offer never replaces another's.
-- A secure button's action is written out of combat only: an offer that comes
-- in a fight waits for its end.
local BUTTON = "WowCompanionDo"
local offers = {} -- [slot] = { label, macro, left }; saved at login (below)
local remember = WC.Companion.remember
local function toast(...) return WC.Board.toast(...) end
local showOffer

-- our button's look, hidden until the mouse needs it (a hidden button is still
-- clicked by its binding)
local key = WC.Style.Button(UIParent, BUTTON, "SecureActionButtonTemplate")
key:Hide()
key:SetAttribute("type", "macro")
-- it acts as the key is let go: with useOnKeyDown off a key's macro runs on the
-- up edge alone, and a mouse click always does (SecureActionButton_OnClick)
key:SetAttribute("useOnKeyDown", false)
key:RegisterForClicks("AnyDown", "AnyUp")
-- a press uses one of the offer's presses; the last one ends it (left 0: it
-- lasts until the conversation's next answer)
key:SetScript("PostClick", function(self, _, down)
	if down then return end
	local held = self.slot and offers[self.slot]
	if held and held.left ~= 0 then
		held.left = (held.left or 1) - 1
		if held.left <= 0 then offers[self.slot] = nil end
	end
	WC.AfterCombat(showOffer)
end)

-- an offer's label, with the presses it has left when more than one
local function labelOf(held)
	local left = held.left or 1
	return left > 1 and ("%s  x%d"):format(held.label, left) or held.label
end

-- the key holds the offer of the conversation in view
showOffer = function()
	if InCombatLockdown() then
		WC.AfterCombat(showOffer)
		return "in combat"
	end
	local view = WowCompanion_ViewSlot()
	local held = offers[view]
	key.slot = held and view or nil
	key:SetAttribute("macrotext", held and held.macro or nil)
	return held and "shown" or "nothing"
end

-- times: the presses it lasts (1 when not given), 0 until the conversation's next answer
local offer
offer = function(label, macro, slot, times)
	slot = slot or WC.Link.Current() or WowCompanion_ViewSlot()
	if InCombatLockdown() then
		WC.AfterCombat(function() offer(label, macro, slot, times) end)
		return "waiting for the fight to end"
	end
	offers[slot] = { label = label, macro = macro, left = tonumber(times) or 1 }
	local bound = showOffer()
	-- show the macro, not just the label: the player is the one authorising this, and
	-- "Do it" tells them nothing about what they would be running
	-- L3 is the press with the controller; with the mouse, the button in the window
	local l3 = WC.Mouse() and "" or WowCompanion_Glyph("PADLSTICK")
	remember("claude", ("%s |cffffffff%s|r runs |cff9ad5ff%s|r"):format(l3, label, macro), nil, slot)
	toast(("|cffffd100%s|r  offers %s |cffffffff%s|r")
		:format(WC.Conversations.Label(slot), l3, label), 0.8, 0.8, 0.8, 30)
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
	Show = showOffer,
	Place = function(window, right)
		local held = right and key.slot and offers[key.slot]
		if not held then return key:Hide() end
		key:SetParent(window)
		key:SetFrameLevel(window:GetFrameLevel() + 5)
		key:SetLabel(labelOf(held))
		key:ClearAllPoints()
		key:SetPoint("RIGHT", right, "LEFT", -8, 0)
		key:Show()
		return key
	end,
	Waiting = function()
		local held = key.slot and offers[key.slot]
		return held and labelOf(held) or nil
	end,
}
