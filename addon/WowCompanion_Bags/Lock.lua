-- Locked items (WC.BagsLock): items the player never wants sold, by item ID,
-- kept in WowCompanionBagsDB.locked through reloads, set from an item's
-- triangle menu in the bags. A locked item's verdict is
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

-- Lock / Unlock in the triangle menu of an item in the bags. A TRIAL
-- (2026-11-27): an entry added to this menu (tag MORE_CONTEXT_ACTIONS) once
-- broke the bag menus, A and B (docs/api-useful.md, 2026-11-14), but that entry
-- also read the item and the spellbook while the menu was built; this one only
-- asks the slot for its item ID. Kept only if the menus and A/B stay sound.
Menu.ModifyMenu("MORE_CONTEXT_ACTIONS", function(owner, root)
	local bag = owner and owner.GetBagID and owner:GetBagID()
	local id = bag and C_Container.GetContainerItemID(bag, owner:GetID())
	if not id then return end
	root:CreateButton(L.Is(id) and "Unlock" or "Lock against selling", function() L.Toggle(id) end)
end)
