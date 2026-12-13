-- A recorder of the house's message traffic, to learn why a query of ours sometimes gets no answer
-- (a scan left on "Scan asked" until the house closed): whether the game says it dropped it. It only
-- records; nothing reads it in the game, and no send waits on it.
--
-- Every query and press of ours goes through WC.HouseLog.Wrap(C_AuctionHouse) (Market.lua's scan,
-- Trade.lua's models and cancel): each send in SENDS is recorded, then made as it was. While a house
-- is open its events are recorded too: the throttle's five, the answers our sends wait on, its errors.
--
-- WowCompanionMarketDB.houseLog: the last VISITS visits, oldest first, each
--   { at (time() as it opened), house, who (the character's first name), ended ("closed", or "logout":
--     a reload or logout with the house open), cut (lines past LINES, not kept),
--     lines: one line each, "<seconds since it opened> <what>", what being an event ("THROTTLED_SENT",
--       "COMMODITY_SEARCH_RESULTS_UPDATED 2589",
--       "OWNED_AUCTIONS_UPDATED 5 full": the listings it held, all sent or partial) or a send of ours (">SendSearchQuery 2589 busy": the
--       throttle not ready as it was made; "ready" when it was); a run of one event is one line, "x12",
--     sends: one line a send, "#n <seconds> Name detail ready|busy | throttle: <its events after it,
--       each +seconds, until the next send> | answer: EVENT +seconds" or "answer: none" }
-- Read on the PC with `python -I tools/guard.py tools/houselog.py`.

local VISITS = 20 -- visits kept (each two strings and a few fields: the save's constants stay few)
local LINES = 400 -- timeline lines a visit

-- each send of ours and the events that answer it: the first after it (a search's, of the item it asked)
local SEARCH = { item = true, "COMMODITY_SEARCH_RESULTS_UPDATED", "COMMODITY_SEARCH_RESULTS_ADDED", "ITEM_SEARCH_RESULTS_UPDATED", "ITEM_SEARCH_RESULTS_ADDED" }
local BROWSE = { "AUCTION_HOUSE_BROWSE_RESULTS_UPDATED", "AUCTION_HOUSE_BROWSE_RESULTS_ADDED", "AUCTION_HOUSE_BROWSE_FAILURE" }
local POST = { "AUCTION_HOUSE_AUCTION_CREATED", "AUCTION_HOUSE_POST_WARNING", "AUCTION_HOUSE_POST_ERROR", "AUCTION_HOUSE_SHOW_ERROR", "AUCTION_MULTISELL_START" }
local SENDS = {
	ReplicateItems = { "REPLICATE_ITEM_LIST_UPDATE" },
	SendSearchQuery = SEARCH, RequestMoreCommoditySearchResults = SEARCH, RequestMoreItemSearchResults = SEARCH,
	RefreshCommoditySearchResults = SEARCH, RefreshItemSearchResults = SEARCH,
	SendBrowseQuery = BROWSE, RequestMoreBrowseResults = BROWSE,
	QueryOwnedAuctions = { "OWNED_AUCTIONS_UPDATED" },
	QueryBids = { "BIDS_UPDATED" },
	PostItem = POST, PostCommodity = POST, ConfirmPostItem = POST, ConfirmPostCommodity = POST,
	StartCommoditiesPurchase = { "COMMODITY_PRICE_UPDATED", "COMMODITY_PRICE_UNAVAILABLE", "AUCTION_HOUSE_SHOW_ERROR" },
	ConfirmCommoditiesPurchase = { "COMMODITY_PURCHASE_SUCCEEDED", "COMMODITY_PURCHASE_FAILED", "AUCTION_HOUSE_SHOW_ERROR" },
	PlaceBid = { "AUCTION_HOUSE_PURCHASE_COMPLETED", "BID_ADDED", "AUCTION_HOUSE_SHOW_NOTIFICATION", "AUCTION_HOUSE_SHOW_ERROR" },
	CancelAuction = { "AUCTION_CANCELED", "AUCTION_HOUSE_SHOW_ERROR" },
}
local THROTTLE = {
	AUCTION_HOUSE_THROTTLED_MESSAGE_SENT = "THROTTLED_SENT",
	AUCTION_HOUSE_THROTTLED_MESSAGE_QUEUED = "THROTTLED_QUEUED",
	AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED = "THROTTLED_DROPPED",
	AUCTION_HOUSE_THROTTLED_MESSAGE_RESPONSE_RECEIVED = "THROTTLED_RESPONSE",
	AUCTION_HOUSE_THROTTLED_SYSTEM_READY = "THROTTLED_READY",
}
-- recorded while a house is open, beside the throttle's and every answer above
local OTHER = { "AUCTION_HOUSE_SHOW_ERROR", "AUCTION_HOUSE_DISABLED", "AUCTION_HOUSE_NEW_RESULTS_RECEIVED", "UI_ERROR_MESSAGE" }

local visit -- the visit open: { at, house, who, opened (GetTime), lines = { { t, text, n } }, cut, sends = { ... } }

-- the item a send or an answer names: an item ID, or an item key's
local function itemOf(v)
	if type(v) == "number" then return v end
	if type(v) == "table" and type(v.itemID) == "number" then return v.itemID end
end

local function line(text)
	local lines, t = visit.lines, GetTime() - visit.opened
	local last = lines[#lines]
	if last and last.text == text then last.n = last.n + 1 return end
	if #lines >= LINES then visit.cut = visit.cut + 1 return end
	lines[#lines + 1] = { t = t, text = text, n = 1 }
end

local function sent(name, a)
	if not visit then return end
	local item
	if name == "SendBrowseQuery" then item = type(a) == "table" and ("%q"):format(a.searchString or "") or nil
	else item = itemOf(a) end
	-- a send of the same kind still unanswered is retired, its answer none: what answers now is this
	-- one's (crediting it to the older one logged this one as dropped)
	local answers = SENDS[name]
	for _, o in ipairs(visit.sends) do
		if not o.answer and SENDS[o.name] == answers and (not answers.item or o.item == item) then o.retired = true end
	end
	local ready = C_AuctionHouse.IsThrottledMessageSystemReady() and "ready" or "busy"
	local s = { n = #visit.sends + 1, t = GetTime() - visit.opened, name = name, item = item, ready = ready, throttle = {} }
	visit.sends[#visit.sends + 1] = s
	visit.latest = s
	line((">%s%s %s"):format(name, item and (" " .. tostring(item)) or "", ready))
end

local function heard(event, a, b)
	local t = GetTime() - visit.opened
	local short = THROTTLE[event]
	if short then
		line(short)
		local s = visit.latest
		if s then s.throttle[#s.throttle + 1] = ("%s +%.2f"):format(short, t - s.t) end
		return
	end
	local item = itemOf(a)
	if event == "UI_ERROR_MESSAGE" or event == "AUCTION_HOUSE_SHOW_ERROR" then
		line(("%s %s%s"):format(event, tostring(a), b and (" " .. tostring(b)) or ""))
	elseif event == "OWNED_AUCTIONS_UPDATED" then
		-- how many it held, and whether the house had sent them all (Trade reads only a full one)
		line(("%s %d %s"):format(event, C_AuctionHouse.GetNumOwnedAuctions(),
			C_AuctionHouse.HasFullOwnedAuctionResults() and "full" or "partial"))
	else
		line(event .. (item and (" " .. item) or ""))
	end
	-- the send waiting on this event is answered (one of its kind at a time: an older one is retired as
	-- the next is made, and the house's closing ends the visit)
	for _, s in ipairs(visit.sends) do
		local answers = SENDS[s.name]
		if not (s.answer or s.retired) and (not answers.item or s.item == item) then
			for _, e in ipairs(answers) do
				if e == event then
					s.answer = ("%s%s +%.2f"):format(event, item and (" " .. item) or "", t - s.t)
					return
				end
			end
		end
	end
end

local function close(ended)
	local v = visit
	visit = nil
	local lines, sends = {}, {}
	for i, l in ipairs(v.lines) do
		lines[i] = ("%.2f %s%s"):format(l.t, l.text, l.n > 1 and (" x" .. l.n) or "")
	end
	for i, s in ipairs(v.sends) do
		sends[i] = ("#%d %.2f %s%s %s | throttle: %s | answer: %s"):format(s.n, s.t, s.name,
			s.item and (" " .. tostring(s.item)) or "", s.ready,
			#s.throttle > 0 and table.concat(s.throttle, ", ") or "none", s.answer or "none")
	end
	local db = WowCompanionMarketDB
	db.houseLog = db.houseLog or {}
	local log = db.houseLog
	log[#log + 1] = { at = v.at, house = v.house, who = v.who, ended = ended, cut = v.cut > 0 and v.cut or nil,
		lines = table.concat(lines, "\n"), sends = table.concat(sends, "\n") }
	while #log > VISITS do table.remove(log, 1) end
end

local events = { AUCTION_HOUSE_SHOW = true, AUCTION_HOUSE_CLOSED = true, PLAYER_LOGOUT = true }
for e in pairs(THROTTLE) do events[e] = true end
for _, e in ipairs(OTHER) do events[e] = true end
for _, answers in pairs(SENDS) do
	for _, e in ipairs(answers) do events[e] = true end
end
WC.KeptEvents("Market/HouseLog", events, function(_, event, a, b)
	if event == "AUCTION_HOUSE_SHOW" then
		if visit then close("closed") end
		visit = { at = time(), house = WC.House.Here(), who = (UnitName("player")), opened = GetTime(),
			lines = {}, cut = 0, sends = {} }
		line("SHOW")
	elseif not visit then
		return
	elseif event == "AUCTION_HOUSE_CLOSED" then
		line("CLOSED")
		close("closed")
	elseif event == "PLAYER_LOGOUT" then
		close("logout")
	else
		heard(event, a, b)
	end
end)

WC.HouseLog = {
	-- api with each send in SENDS recorded as it is made (the recording never stops the send)
	Wrap = function(api)
		local out = setmetatable({}, { __index = api })
		for name in pairs(SENDS) do
			local real = api[name]
			if real then
				out[name] = function(...)
					local ok, err = pcall(sent, name, ...)
					if not ok then geterrorhandler()(err) end
					return real(...)
				end
			end
		end
		return out
	end,
}
