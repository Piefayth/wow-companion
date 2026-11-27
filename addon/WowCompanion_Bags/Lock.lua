-- Locked items (WC.BagsLock): items the player never wants sold, by item ID,
-- kept in WowCompanionBagsDB.locked through reloads. R3 on an item in the bags
-- locks or unlocks it (the legend's Lock): bound to our button only while the
-- cursor is on a bag item, out of a fight (R3 is Ping otherwise). No entry in
-- the item's triangle menu: any entry of ours fails the controller there
-- (docs/api-useful.md). A locked item's verdict is
-- Keep, so nothing of ours offers it for sale or auction; while a vendor is
-- open the game's own item lock (C_Item.LockItem, measured holding 2026-11-27)
-- is put on every slot holding one, as Blizzard does to an item in the auction
-- sell slot, so a press on it does nothing, and taken off when the vendor closes.

local L = {}
WC.BagsLock = L

local function store()
	WowCompanionBagsDB.locked = WowCompanionBagsDB.locked or {}
	return WowCompanionBagsDB.locked
end

function L.Is(id) return id and WowCompanionBagsDB and WowCompanionBagsDB.locked
	and WowCompanionBagsDB.locked[id] or false end

-- the slots the game lock is on now, so closing the vendor frees exactly those
local held = {}
local atVendor = false

local function each(fn)
	for bag = BACKPACK_CONTAINER, NUM_BAG_SLOTS do
		for slot = 1, C_Container.GetContainerNumSlots(bag) do fn(bag, slot, C_Container.GetContainerItemID(bag, slot)) end
	end
end

local function release()
	for key, loc in pairs(held) do
		if loc:IsValid() then C_Item.UnlockItem(loc) end
		held[key] = nil
	end
end

-- the game lock on exactly the slots holding a locked item (they move: sorting,
-- a swap, a stack split)
local function hold()
	release()
	each(function(bag, slot, id)
		if L.Is(id) then
			local loc = ItemLocation:CreateFromBagAndSlot(bag, slot)
			C_Item.LockItem(loc)
			held[bag * 100 + slot] = loc
		end
	end)
end

-- how many of each locked item the bags hold, to notice one gone at a vendor
local function counts()
	local n = {}
	each(function(_, _, id) if L.Is(id) then n[id] = (n[id] or 0) + 1 end end)
	return n
end
local before = {}

function L.Toggle(id)
	if not id then return end
	local name = C_Item.GetItemNameByID(id) or ("item " .. id)
	store()[id] = not L.Is(id) or nil
	WC.Say(L.Is(id) and ("Locked " .. name .. ": it will not be sold.") or ("Unlocked " .. name .. "."))
	if atVendor then hold() before = counts() end
	if WCBags and WCBags:IsShown() then WCBags:Paint() end
	if L.Legend then L.Legend() end
end

local f = CreateFrame("Frame")
f:RegisterEvent("MERCHANT_SHOW")
f:RegisterEvent("MERCHANT_CLOSED")
f:RegisterEvent("BAG_UPDATE_DELAYED")
f:SetScript("OnEvent", function(_, event)
	if event == "MERCHANT_SHOW" then
		atVendor = true
		hold()
		before = counts()
	elseif event == "MERCHANT_CLOSED" then
		atVendor = false
		release()
	elseif atVendor then
		-- a locked item gone from the bags and newest on the vendor's Buyback
		-- tab was sold past the lock: say so while it can be bought back
		local now = counts()
		local last = GetBuybackItemLink(GetNumBuybackItems())
		local sold = last and C_Item.GetItemInfoInstant(last)
		for id, n in pairs(before) do
			if (now[id] or 0) < n and id == sold then
				WC.Say(("%s was sold although locked: buy it back on the Buyback tab.")
					:format(C_Item.GetItemNameByID(id) or ("item " .. id)))
			end
		end
		before = now
		hold()
	end
end)

-- R3 while the cursor is on an item in the bags
local key = CreateFrame("Button", "WCBagsLockKey", UIParent)
local at
key:SetScript("OnClick", function()
	local id = at and C_Container.GetContainerItemID(at[1], at[2])
	if id then L.Toggle(id) end
end)
local bound = false
local function bind(on)
	if on == bound or InCombatLockdown() then return end
	bound = on
	if on then SetOverrideBindingClick(key, true, "PADRSTICK", "WCBagsLockKey")
	else ClearOverrideBindings(key) end
end
local function legend()
	local pr = WCBags and WCBags.lockPrompt
	if not (pr and pr.SetPromptText) then return end
	local id = at and C_Container.GetContainerItemID(at[1], at[2])
	pcall(pr.SetPromptText, pr, L.Is(id) and "Unlock" or "Lock")
	pr:SetAlpha(bound and 1 or 0.4)
end
L.Legend = legend
local function follow(_, _, bag, slot)
	at = bag and { bag, slot } or nil
	bind(at ~= nil and C_Container.GetContainerItemID(bag, slot) ~= nil)
	legend()
end
local hooked = CreateFrame("Frame")
hooked:RegisterEvent("PLAYER_LOGIN")
hooked:RegisterEvent("PLAYER_REGEN_DISABLED")
hooked:RegisterEvent("PLAYER_REGEN_ENABLED")
hooked:SetScript("OnEvent", function(_, event)
	-- the bags are built at load, or when a fight at load ends
	if WCBags and not hooked.done then
		hooked.done = true
		hooksecurefunc(WCBags, "Mark", follow)
		WCBags:HookScript("OnHide", function() at = nil bind(false) end)
	end
	if event == "PLAYER_LOGIN" then return
	elseif event == "PLAYER_REGEN_DISABLED" then
		-- R3 is Ping again in a fight (still allowed as the fight begins)
		ClearOverrideBindings(key) bound = false legend()
	elseif WCBags and WCBags:IsShown() and at then
		bind(C_Container.GetContainerItemID(at[1], at[2]) ~= nil) legend()
	end
end)
