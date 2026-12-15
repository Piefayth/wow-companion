-- Bags: a verdict for every item (docs/proposals/bags.md), given to Simple
-- Controller: Bags as its sections when it is loaded (the junk coin recoloured by
-- verdict).
--
-- WC.BagsEval.Of(bag, slot) -> section key, reason ("empty" for an empty slot).
-- Keys, in display order: equip, sets, quest, use, mats, keep, other, auction, sell.
-- New things are not a section: the bags glow them for one opening.

WC.Saved("WowCompanion_Bags", "WowCompanionBagsDB")

WC.BagsEval = WC.BagsEval or {}
local E = WC.BagsEval
if WC.Provide then WC.Provide("bagsEval", "WowCompanion_Bags", E) end

E.ORDER = { "equip", "sets", "quest", "use", "mats", "keep", "other", "auction", "sell" }
E.TITLE = { equip = "Upgrades", sets = "Gear sets", quest = "Quest", use = "Consumables",
	mats = "Profession goods", keep = "Keep", other = "Uncategorized", auction = "Auction", sell = "Sell" }
-- the junk coin's colour per verdict (only these three show it)
E.COIN = { sell = { 1, 0.82, 0 }, auction = { 0.35, 0.65, 1 }, equip = { 0.2, 1, 0.2 } }

-- never sold or suggested for room: hearthstone and gathering tools (MakeRoom
-- reads it too)
E.KEEP = { [6948] = true, [7005] = true, [2901] = true, [5956] = true, [6256] = true,
	[6365] = true, [12225] = true, [6219] = true, [10498] = true, [7189] = true }

-- inventory slots for an equip location
local SLOT = { INVTYPE_HEAD = { 1 }, INVTYPE_NECK = { 2 }, INVTYPE_SHOULDER = { 3 },
	INVTYPE_CHEST = { 5 }, INVTYPE_ROBE = { 5 }, INVTYPE_WAIST = { 6 }, INVTYPE_LEGS = { 7 },
	INVTYPE_FEET = { 8 }, INVTYPE_WRIST = { 9 }, INVTYPE_HAND = { 10 }, INVTYPE_FINGER = { 11, 12 },
	INVTYPE_TRINKET = { 13, 14 }, INVTYPE_CLOAK = { 15 }, INVTYPE_2HWEAPON = { 16 },
	INVTYPE_WEAPON = { 16, 17 }, INVTYPE_WEAPONMAINHAND = { 16 }, INVTYPE_WEAPONOFFHAND = { 17 },
	INVTYPE_SHIELD = { 17 }, INVTYPE_HOLDABLE = { 17 }, INVTYPE_RANGED = { 18 },
	INVTYPE_RANGEDRIGHT = { 18 }, INVTYPE_THROWN = { 18 }, INVTYPE_RELIC = { 18 } }

local secret = issecretvalue or function() return false end
local function ilvl(link)
	if secret(link) or not link then return end
	local ok, level = pcall(C_Item.GetDetailedItemLevelInfo, link)
	if ok and not secret(level) and type(level) == "number" and level > 0 then return level end
	WC.ItemAsk(link)
end

-- The one auction rule (WCAuctionPost posts by it, the Auction section and
-- tab show it): per unit, auction price p, vendor pay v; a sale nets
-- p * (1 - cut) >= margin * v and gains at least `gain` copper over vendoring
-- all q. The deposit comes back on a sale, so it is no part of this. The cut is
-- the open house's (E.house), away from one the player's faction's. The player's
-- terms (E.Rule(), the settings page's Auction rows), kept in
-- WowCompanionBagsDB.auction; length: the game's auction length, 1 to 3.
function E.House() return WC.Market and WC.Market.Open and WC.Market.Open() or E.house end
function E.Cut() return WC.House.Cut(E.House()) end
local RULE = { margin = 1.25, gain = 200, length = 1 }
function E.Rule()
	local db = WowCompanionBagsDB
	if not db then return RULE end
	db.auction = db.auction or {}
	for k, v in pairs(RULE) do if db.auction[k] == nil then db.auction[k] = v end end
	return db.auction
end
function E.Worth(p, v, q)
	local r = E.Rule()
	local net = WC.House.Pays(p, E.House())
	return net >= r.margin * v and q * (net - v) >= r.gain
end

local function worthAuction(info)
	if info.isBound or not WC.Has("price", "auction") then return false end
	local p = WC.Use("price")
	local ah, vendor = p.auction(info.hyperlink), p.vendor(info.itemID)
	return ah and vendor and E.Worth(ah, vendor, info.stackCount) or false
end

-- the player's own verdicts, by item ID (WowCompanionBagsDB.marks): an agent
-- sets them on their word with E.Mark(id, section), nil to clear
function E.Mark(id, section)
	WowCompanionBagsDB.marks = WowCompanionBagsDB.marks or {}
	WowCompanionBagsDB.marks[id] = section
end

-- BagSwap and the verdict use the same localized capacity line. A spare
-- can first appear in combat, so read tooltip data without creating a frame.
local slotsPattern
function E.SlotsOf(bag, slot)
	local data = C_TooltipInfo.GetBagItem(bag, slot)
	if not data then return end
	if not slotsPattern then
		local text = CONTAINER_SLOTS:gsub("%%%d*%$?([ds])", "\1%1")
		text = text:gsub("[%^%$%(%)%%%.%[%]%*%+%-%?]", "%%%0")
		slotsPattern = "^" .. text:gsub("\1d", "(%%d+)"):gsub("\1s", ".-") .. "$"
	end
	for i = 2, #data.lines do
		local text = data.lines[i].leftText
		local n = text and text:match(slotsPattern)
		if n then return tonumber(n) end
	end
end

local function smallestBag()
	local n
	for b = 1, 4 do
		local s = C_Container.GetContainerNumSlots(b) or 0
		if s == 0 then return 0 end
		n = math.min(n or s, s)
	end
	return n or 0
end

-- A provider's decline leaves its comparison unresolved. Without a
-- provider, only comparable slots with readable levels support disposal.
local function compare(link, loc)
	local slots = SLOT[loc]
	if not slots or secret(link) or not link then return end
	local mine = ilvl(link)
	if not mine then return end
	local provider = WC.Has("gear", "upgrade") and WC.Use("gear")
	local better
	for _, slot in ipairs(slots) do
		local worn = GetInventoryItemLink("player", slot)
		if secret(worn) then return end
		if not worn then
			local id = GetInventoryItemID("player", slot)
			if secret(id) or id or slot == 17 then return end
			better = "the slot is empty"
		else
			local level = ilvl(worn)
			if not level then return end
			if mine > level then better = ("item level %d over %d"):format(mine, level) end
		end
	end
	if provider then
		local up, why = provider.upgrade(link)
		if not secret(up) and type(up) == "boolean" then return up and "equip" or "sell", why end
		return
	end
	if better then return "equip", better end
	return "sell", "no higher item level than what you wear"
end

-- items a quest in the log asks for, by name (its item objectives, "2/4 Name"
-- or "Name: 2/4"), rebuilt when the log changes
local wanted
WC.KeptEvents("Bags/Evaluate", "QUEST_LOG_UPDATE", function() wanted = nil end)
local function questWants()
	if wanted then return wanted end
	wanted = {}
	for i = 1, C_QuestLog.GetNumQuestLogEntries() or 0 do
		local q = C_QuestLog.GetInfo(i)
		if q and not q.isHeader and q.questID then
			for _, o in ipairs(C_QuestLog.GetQuestObjectives(q.questID) or {}) do
				local name, counted = WC.ObjectiveName(o.type == "item" and o.text)
				if counted then wanted[name] = true end
			end
		end
	end
	return wanted
end

-- held for a quest you are on: it starts a quest in your log, or a quest in
-- your log asks for it. A quest item for a quest you are not on is not held.
function E.ForQuest(bag, slot, info)
	local q = C_Container.GetContainerItemQuestInfo(bag, slot)
	if not q then return false end
	if q.questID then return q.isActive end
	return q.isQuestItem and info.itemName and questWants()[info.itemName] or false
end

-- Only unmarked auction candidates carry their info through to pricing.
local function classify(bag, slot)
	local info = C_Container.GetContainerItemInfo(bag, slot)
	if secret(info) then return "keep", "item details unavailable" end
	if not info then return "empty" end
	if secret(info.itemID) or not info.itemID then return "keep", "item details unavailable" end
	local id = info.itemID
	if E.KEEP[id] then return "keep", "a tool or your hearthstone" end
	local mark = WowCompanionBagsDB and WowCompanionBagsDB.marks and WowCompanionBagsDB.marks[id]
	if mark == "keep" then return mark, "marked by you" end
	-- The controller also locks set pieces at a vendor. Keep their set name.
	local inSet, sets = C_Container.GetContainerItemEquipmentSetInfo(bag, slot)
	if inSet then return "sets", sets end
	if info.isLocked or SimpleControllerBags and SimpleControllerBags.Lock.ByGUID(bag, slot) then return "keep", "locked" end
	if E.ForQuest(bag, slot, info) then return "quest", "for a quest in your log" end
	local _, _, _, loc, _, class = C_Item.GetItemInfoInstant(id)
	if secret(class) or not class or secret(loc) then return "keep", "item details unavailable" end
	if class == 1 and loc == "INVTYPE_BAG" then
		local n = E.SlotsOf(bag, slot)
		if n and n <= smallestBag() then return "sell", "no bigger than the bags you wear" end
		return "keep", "a spare bag"
	end
	-- a quest item that is also gear (the Torch of Retribution, a two-hander) is
	-- the quest's, like the game's Quest type below: never weighed as gear or sold
	local q = C_Container.GetContainerItemQuestInfo(bag, slot)
	if q and q.isQuestItem then return "quest", "a quest item" end
	if class == 2 or class == 4 then
		local v, why = compare(info.hyperlink, loc)
		if not v then return "keep", "comparison unavailable" end
		if v == "sell" and mark then return mark, "marked by you" end
		return v, why, v == "sell" and info or nil
	end
	-- the game's own Quest type, before any price: kept for a quest not in the log
	-- yet (the Lost Pages), and one a quest uses without naming it as an item
	-- objective (the Eggscilloscope Prototype, "Test the ...") is never posted
	if class == 12 then return "quest", "a quest item" end
	if mark then return mark, "marked by you" end
	if not secret(info.quality) and info.quality == 0 then return "sell", "junk" end
	if class == 0 then return "use", "usable", info end
	if class == 7 or class == 9 then return "mats", "a profession good", info end
	return "other", "nothing sorts it", info
end

-- Bags price one stack. Posting prices the selected quantity after grouping.
local function stack(bag, slot)
	local v, why, info = classify(bag, slot)
	if info and worthAuction(info) then return "auction" end
	return v, why
end

local function checked(fn, bag, slot)
	local ok, v, why, info = pcall(fn, bag, slot)
	if not ok then return "keep", "item details unavailable" end
	return v, why, info
end
function E.Classify(bag, slot) return checked(classify, bag, slot) end
function E.Verdict(bag, slot) return checked(stack, bag, slot) end

function E.Eligible(v)
	return v == "sell" or v == "auction" or v == "other" or v == "mats" or v == "use"
end

E.Of = E.Verdict

-- in Simple Controller: Bags' window, when it is loaded: our verdicts as its sections,
-- and the reason on an item's tooltip there
if SimpleControllerBags then
	-- the reason on the item's tooltip in our bags: which section, and why (2026-11-30: the
	-- player could not tell why items were in Keep)
	TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Item, function(tooltip)
		if tooltip ~= GameTooltip then return end
		local owner = tooltip:GetOwner()
		local bagsFrame = SimpleControllerBags.Frame and SimpleControllerBags.Frame()
		if not (owner and bagsFrame and owner.GetBagID and owner:GetParent() and owner:IsVisible()) then return end
		local ok, bag, slot = pcall(function() return owner:GetBagID(), owner:GetID() end)
		if not ok or not bag or not slot then return end
		local v, why = E.Verdict(bag, slot)
		if not v or v == "empty" then return end
		local title = E.TITLE[v] or v
		if type(why) ~= "string" then why = nil end
		tooltip:AddLine(why and (title .. ": " .. why) or title, 0.75, 0.68, 0.5, true)
		tooltip:Show()
	end)

	-- Keep / Unmark Keep in the item menu (the player, 2026-12-02): their mark by item ID,
	-- every stack of it. Open, the bags keep each item in its cell (the cursor is on it,
	-- Look.lua), so it moves to Keep at the next opening; the coin and tooltip change now
	if SimpleControllerBags.MenuEntry then
		local function mark(bag, slot)
			local id = C_Container.GetContainerItemID(bag, slot)
			return id, id and WowCompanionBagsDB and WowCompanionBagsDB.marks and WowCompanionBagsDB.marks[id]
		end
		SimpleControllerBags.MenuEntry{
			label = function(bag, slot) return select(2, mark(bag, slot)) == "keep" and "Unmark Keep" or "Keep" end,
			when = function(bag, slot)
				local id = mark(bag, slot)
				return id and not E.KEEP[id]
			end,
			run = function(bag, slot)
				local id, was = mark(bag, slot)
				if not id then return end
				E.Mark(id, was ~= "keep" and "keep" or nil)
				if SimpleControllerBags.Paint then SimpleControllerBags.Paint() end
			end }
	end

	SimpleControllerBags.Sections{
		order = E.ORDER,
		title = E.TITLE,
		of = E.Of,
		coin = function(key)
			local c = E.COIN[key]
			if c then return c[1], c[2], c[3] end
		end,
	}
	if WC.Perf and WC.Perf.Context then
		WC.Perf.Context("bags", function()
			local b = SimpleControllerBags.Frame and SimpleControllerBags.Frame()
			return b and b:IsShown()
		end)
	end
end
