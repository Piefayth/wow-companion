-- Names and icons resolve independently. An English catalog search can read thousands of packed
-- names without a request. Only a consumer missing its icon asks for more data for a named item.
-- A version's link and a non-English name still need the game's own answer.
-- What waits on an item asks for it (WC.ItemAsk: a row's name, a tooltip shown, a scan's link), and
-- the answers are told on the bus once a frame, ITEM_ARRIVED(ids) with ids { [item ID] = ok } for every
-- asked item answered that frame, so whatever shows one draws once however many came (a scan's burst).
-- A failed ask can be retried after ANSWER seconds. Keep its subscribers
-- eligible for late success without starting a redraw/request loop.
--   WC.Item(item) -> name, quality, the level it needs   item an ID or a link (a version's name is its
--                    link's); nil while nothing knows it (asked meanwhile)
--   WC.ItemName(item) -> its name, or WC.ITEM_WAIT while it comes
--   WC.ItemIcon(id) -> icon file ID, or nil while unknown
--   WC.ItemAsk(item) -> false when the game said it cannot send it or left it unanswered; else the game
--                    asked (once, until it answers) and ITEM_ARRIVED tells when its data comes
-- A name the game hides (a secret value) is unknown: none returned, nothing asked.
WC.ITEM_WAIT = "..."

local secret = issecretvalue or function() return false end
-- seconds an ask waits with the game answering nothing before it is unanswered: a choice of how long a
-- page waits, not a measured drop (the player, 2026-12-09: "10 is fine, more a UX thing than an exact
-- second thing"; HouseLog may yet show whether the game drops these)
local ANSWER = 10
local ITEM_PREFIX_BYTE = string.byte("i")
local ITEM_PREFIX_AFTER = #"item:" + 1
-- item ID -> { at, items = { [item] = true } }: what of it was asked (its ID, a version's link) and is
-- not readable yet, and when; item ID -> time of failure or timeout
-- (every ask and answer below kept across this file's second run: WC.Kept)
local K = WC.Kept("ItemNames")
K.asked, K.failed = K.asked or {}, K.failed or {}
-- the asks in the order made ({ id, at }, due[head] to due[tail], the oldest first), when the game last
-- answered one, and the answers this frame (id -> ok)
K.due, K.head, K.tail, K.heard, K.told = K.due or {}, K.head or 1, K.tail or 0, K.heard or 0, K.told or {}
K.clock = K.clock or CreateFrame("Frame")
local function tick()
	local now = GetTime()
	while K.due[K.head] do
		local d = K.due[K.head]
		local of = K.asked[d.id]
		local out = of and of.at == d.at and not K.failed[d.id]
		if out and (now - d.at < ANSWER or now - K.heard < ANSWER) then break end
		K.due[K.head], K.head = nil, K.head + 1
		if out then
			K.failed[d.id] = now
			if K.told[d.id] == nil then K.told[d.id] = false end
		end
	end
	if next(K.told) then
		local ids = K.told
		K.told = {}
		WC.Send("ITEM_ARRIVED", ids)
	end
	if not K.due[K.head] then K.clock:SetScript("OnUpdate", nil) end
end
local function wake() K.clock:SetScript("OnUpdate", tick) end

local function idOf(item)
	if type(item) == "number" then return item end
	return tonumber(type(item) == "string" and item:match("item:(%d+)") or nil)
end
local function english()
	local locale = GetLocale()
	return locale == "enUS" or locale == "enGB"
end

function WC.ItemAsk(item)
	local id = idOf(item)
	if not id then return false, "unavailable" end
	if K.failed[id] then
		if GetTime() - K.failed[id] < ANSWER then return false, "unavailable" end
		K.failed[id], K.asked[id] = nil, nil
	end
	local of = K.asked[id]
	if not of then
		of = { at = GetTime(), items = {} }
		K.asked[id] = of
		K.tail = K.tail + 1
		K.due[K.tail] = { id = id, at = of.at }
		wake()
		C_Item.RequestLoadItemDataByID(id)
	end
	-- A bare item string and its ID request the same data. Keep variant links distinct.
	if type(item) == "string" and item:byte(1) == ITEM_PREFIX_BYTE and not item:find(":", ITEM_PREFIX_AFTER, true) and item == "item:" .. id then item = id end
	of.items[item] = true
	return true, "pending"
end

function WC.Item(item)
	local id = idOf(item)
	if not id then return nil end
	if C_Item.IsItemDataCachedByID(id) then
		local name, _, quality, _, level = C_Item.GetItemInfo(item)
		if secret(name) then return nil end
		if name then return name, quality, level end
	end
	local name, quality, level
	if WowCompanionItems then name, quality, level = WowCompanionItems.Get(id) end
	if not (name and english() and item == id) then WC.ItemAsk(item) end
	return name, quality, level
end

function WC.ItemName(item) return (WC.Item(item)) or WC.ITEM_WAIT end

function WC.ItemIcon(id)
	if not id then return nil end
	local icon = C_Item.GetItemIconByID(id)
	if secret(icon) then return nil end
	local cached = C_Item.IsItemDataCachedByID(id)
	if WowCompanionItems and (not cached or not icon or icon == 0) then
		icon = select(4, WowCompanionItems.Get(id)) or icon
	end
	if icon and icon ~= 0 then return icon end
	if not cached then WC.ItemAsk(id) end
	return nil
end

-- Sparse tooltip data (notably the other pieces of a set) can resolve after
-- the name. Batch just the visible instances with the regular item arrivals.
K.cards = K.cards or {}
function WC.TrackItemTip(box, lines)
	K.cards[box] = lines and lines.item and lines or nil
end

-- The game's answer to an ask: what was asked of the item readable now (hidden counts: it came), or the
-- game saying it cannot send it; what is not readable yet waits for its next answer
K.arrivals = K.arrivals or CreateFrame("Frame")
K.arrivals:RegisterEvent("ITEM_DATA_LOAD_RESULT")
K.arrivals:RegisterEvent("GET_ITEM_INFO_RECEIVED")
K.arrivals:RegisterEvent("TOOLTIP_DATA_UPDATE")
K.arrivals:SetScript("OnEvent", function(_, event, id, ok)
	if secret(id) then return end
	if event == "TOOLTIP_DATA_UPDATE" then
		for box, lines in pairs(K.cards) do
			if (not id or id == lines.instance) and box:IsVisible() then
				K.told[lines.item] = true
				wake()
			end
		end
		return
	end
	local of = K.asked[id]
	if not of then return end
	K.heard = GetTime()
	wake()
	if not ok then
		if not K.failed[id] then K.failed[id], K.told[id] = K.heard, false end
		return
	end
	if K.failed[id] then
		-- Notify subscribers once on recovery. They will read the newly loaded data.
		K.asked[id], K.failed[id], K.told[id] = nil, nil, true
		return
	end
	local came
	for item in pairs(of.items) do
		local name = C_Item.GetItemInfo(item)
		if secret(name) or name then of.items[item], came = nil, true end
	end
	if next(of.items) == nil then K.asked[id] = nil end
	if came then K.failed[id], K.told[id] = nil, true end
end)
