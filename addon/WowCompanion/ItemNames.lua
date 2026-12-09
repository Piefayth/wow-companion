-- An item's name, the one source every page of ours asks: the game's answer when it holds the item
-- (nothing sent to the server), else WowCompanion_Items' packed one, else the game asked for it, once.
-- The packed table is the game's own answer in English: on a client in English it is an item's answer,
-- and nothing is asked; in another language it names the item at once and the game is asked for its
-- own; for a version's link it is the plain item's name, said while the game is asked for the link's.
-- An item asked for that arrives is one notice on the bus, ITEM_ARRIVED(id, ok), so whatever shows it
-- draws again; ok false: the game said it cannot send it, and it is not asked again this session (a
-- page drawn again at each notice would ask, fail and draw every frame).
--   WC.Item(item) -> name, quality, the level it needs   item an ID or a link (a version's name is its
--                    link's); nil while nothing knows it (asked meanwhile)
--   WC.ItemName(item) -> its name, or WC.ITEM_WAIT while it comes
--   WC.ItemAsk(item) -> false when the game has said it cannot send it; else the game asked (once, until
--                    it answers) and ITEM_ARRIVED tells when its data comes
-- A name the game hides (a secret value) is unknown: none returned, nothing asked.
WC.ITEM_WAIT = "..."

local secret = issecretvalue or function() return false end
-- item ID -> { [item] = true }: what of it was asked (its ID, a version's link) and is not readable yet;
-- item ID -> true: the game said it cannot send it
local asked, failed = {}, {}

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
	if not id or failed[id] then return false end
	local of = asked[id]
	if not of then
		of = {}
		asked[id] = of
		C_Item.RequestLoadItemDataByID(id)
	end
	of[item] = true
	return true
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

-- the game's answer to an ask: what was asked of the item readable now (hidden counts: it came), or the
-- game saying it cannot send it; what is not readable yet waits for its next answer
local arrivals = CreateFrame("Frame")
arrivals:RegisterEvent("ITEM_DATA_LOAD_RESULT")
arrivals:RegisterEvent("GET_ITEM_INFO_RECEIVED")
arrivals:SetScript("OnEvent", function(_, _, id, ok)
	local of = asked[id]
	if not of then return end
	if not ok then
		asked[id], failed[id] = nil, true
		return WC.Send("ITEM_ARRIVED", id, false)
	end
	local came
	for item in pairs(of) do
		local name = C_Item.GetItemInfo(item)
		if secret(name) or name then of[item], came = nil, true end
	end
	if next(of) == nil then asked[id] = nil end
	if came then WC.Send("ITEM_ARRIVED", id, true) end
end)
