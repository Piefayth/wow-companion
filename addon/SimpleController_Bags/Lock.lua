-- Locked items (SimpleControllerBags.Lock): single items the player never wants sold, by
-- the item's own GUID (one copy, never every copy of its kind), kept in
-- SimpleControllerBagsDB.locked through reloads. Locked and unlocked from the item
-- menu (Menu.lua). ByGUID checks that choice alone. At also protects gear sets
-- while the item belongs to one. While a vendor is open the game's own item lock
-- (C_Item.LockItem, measured holding 2026-11-27) is on each one, as Blizzard
-- does to an item in the auction sell slot, and taken off when the vendor closes.

local B = SimpleControllerBags
local L = {}
B.Lock = L

local function store()
	SimpleControllerBagsDB = SimpleControllerBagsDB or {}
	SimpleControllerBagsDB.locked = SimpleControllerBagsDB.locked or {}
	return SimpleControllerBagsDB.locked
end

local function guid(bag, slot)
	local loc = ItemLocation:CreateFromBagAndSlot(bag, slot)
	return loc:IsValid() and C_Item.GetItemGUID(loc) or nil
end

function L.InSet(bag, slot)
	return (C_Container.GetContainerItemEquipmentSetInfo(bag, slot))
end

function L.ByGUID(bag, slot)
	local locked = SimpleControllerBagsDB and SimpleControllerBagsDB.locked
	return locked and locked[guid(bag, slot)] or false
end

function L.At(bag, slot)
	return L.InSet(bag, slot) or L.ByGUID(bag, slot)
end

-- the slots the game lock is on now, so closing the vendor frees exactly those
local held = {}
local atVendor = false

local function each(fn)
	for bag = BACKPACK_CONTAINER, NUM_BAG_SLOTS do
		for slot = 1, C_Container.GetContainerNumSlots(bag) do fn(bag, slot) end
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
	each(function(bag, slot)
		if L.At(bag, slot) then
			local loc = ItemLocation:CreateFromBagAndSlot(bag, slot)
			C_Item.LockItem(loc)
			held[bag * 100 + slot] = loc
		end
	end)
end

-- the locked items in the bags now, GUID -> item ID, to notice one gone at a vendor
local function present()
	local n = {}
	each(function(bag, slot) if L.At(bag, slot) then n[guid(bag, slot)] = C_Container.GetContainerItemID(bag, slot) end end)
	return n
end
local before = {}
local onChange
function L.OnChange(fn) onChange = fn end

function L.Toggle(bag, slot)
	local g = guid(bag, slot)
	if not g or L.InSet(bag, slot) then return end
	local locked = store()
	locked[g] = not locked[g] or nil
	if atVendor then hold() before = present() end
	if onChange then onChange() end
end

SimpleController.Events("Bags/Lock", { "MERCHANT_SHOW", "MERCHANT_CLOSED", "BAG_UPDATE_DELAYED" }, function(_, event)
	if event == "MERCHANT_SHOW" then
		atVendor = true
		hold()
		before = present()
	elseif event == "MERCHANT_CLOSED" then
		atVendor = false
		release()
	elseif atVendor then
		-- a locked item gone from the bags while its kind is newest on the
		-- vendor's Buyback tab was sold past the lock: say so while it can be
		-- bought back
		local now = present()
		local last = GetBuybackItemLink(GetNumBuybackItems())
		local sold = last and C_Item.GetItemInfoInstant(last)
		for g, id in pairs(before) do
			if not now[g] and id == sold then
				B.Say(("%s was sold although locked: buy it back on the Buyback tab.")
					:format(C_Item.GetItemNameByID(id) or ("item " .. id)))
			end
		end
		before = now
		hold()
	end
end)
