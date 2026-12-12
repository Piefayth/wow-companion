-- Errands (design: docs/proposals/capabilities-errands.md): a to-do list the
-- player and every conversation share, per character, in WowCompanionErrandsDB; an
-- errand added with `everyone = true` is the account's, on every character's list
-- (its `done` is checked on whichever character is playing). Ids are account wide.
-- It uses capabilities, each optional: pins (where), nav (take me there, the nearest
-- service), itemSource (where a thing stands, who sells an item: the Compendium's), price
-- (what it is worth).
--
-- Every errand completes itself: Add refuses one without a `done` condition from
-- the kinds below, each checked here, and refuses one already true. Adding,
-- removing and editing happen only when the player asks, through agent code.
--   WC.Errands.Add{ text=, note=, place=, done={...},
--                   plan=, step=, after=, needs=, due=, everyone= } -> id | nil, why
--     due: { from = time(), to = time() }, a deadline: the tracker draws the
--     time left as a draining bar (not minutes, which read as travel time).
--     place: { npc = id }, that NPC (any of its places, from itemSource.npc), or
--     { object = id }, that object (a wanted poster; itemSource.object); { sells =
--     itemID }, any vendor of the player's faction or neutral that sells it (the
--     route picks the one on the way, Route.lua); a kind
--     of service, the nearest one from wherever the player is: { nearest = "auction" }
--     (nav.nearest's kinds; line = a trainer's skill line); or, from our own code
--     only, a point { map, x, y } (0-100).
--     The errand builds its press from its unfinished terms. Mail takes the items a have names,
--     collects auction mail, or prepares a sent order for review on the Counter's Send page.
--     The house's press an errand makes is the errand's (WC.Trade.By): what it buys or posts counts
--     toward it first, and when it fails the errand keeps why, `failed = { why, at }`, in the export
--     until it is pressed again or done (its state says it until the house is read again). plan and step: a
--     plan's errands show in step order, before the rest, as one plan.
--     after: the plan this one waits on (any of its steps may say so); plans show
--     in that order, each after the plans it waits on, else in the order made.
--     needs: an errand id, or a list of them, that must be done before this one
--     (a quest accepted before it is completed): Route keeps each step after them.
--   WC.Errands.Get(id) -> the errand with that id, done or not | nil
--   WC.Errands.Plan(name) -> all its errands, done ones too, in step order
--   WC.Errands.Where(errand) -> { map, x, y, name } | nil: the spot the route picked
--     (`e.at`), else the nearest of its spots (nil: none found yet)
--   WC.Errands.Spots(errand) -> every spot it can be done at
--   WC.Errands.Aim(errand) -> true | nil: the arrow on it; a plan's step makes the
--     arrow follow the plan, on to its next open step as each one completes
--   WC.Errands.Route(plan) -> true | nil, why: a plan's stops ordered fastest by
--     Polestar's travel times, each after what it needs, again after each step (Route.lua)
--   WC.Errands.Remove(idOrText) -> true | nil, why
--   WC.Errands.Edit(idOrText, { text=, note=, place=, due= }) -> true | nil, why  (done stays)
--   WC.Errands.List() -> open errands, newest first
--   WC.Errands.State(errand) -> its one state, the only one every view says: { need, words, tone, verb,
--     press, cant, wait, count } (the offers block below says each). It asks the house nothing.
--   WC.Errands.Select(errand) the errand a view shows selected: at the house, its listings read once
--     this visit (again on a new selection after one that had no answer); WC.Errands.Reread(errand)
--     after its buy landed or failed. Nothing else reads the house for an errand.
--   WC.Errands.Progress(errand) -> { kind ("bought" | "bid" | "posted" | "cancelled"), item (the one item, or a
--     list's next missing), got, of (never more than of), list (one of each of several) }, nil for other kinds
-- done: one or more of the kinds in KIND below, all given holding.
-- This file is the list and its conditions. What shows it: ErrandsTracker.lua
-- (under the board), ErrandsRoute.lua (the tab, and the press).
WC.Errands = WC.Errands or {}
local E = WC.Errands
local GOLD = { 1, 0.82, 0 }
WC.Saved("WowCompanion_Errands", "WowCompanionErrandsDB")

local function charKey()
	local name, realm = UnitFullName("player")
	return (name or "?") .. "-" .. (realm or GetNormalizedRealmName() or "?")
end
local function store()
	local k = charKey()
	WowCompanionErrandsDB[k] = WowCompanionErrandsDB[k] or { items = {} }
	return WowCompanionErrandsDB[k]
end
function E.TrackerHidden() return store().trackerHidden end

function E.MarkRouted(plan)
	local s = store()
	s.routed = s.routed or {}
	s.routed[plan] = true
end
function E.Routed(plan)
	local routed = store().routed
	return routed and routed[plan]
end
function E.SaveRoute(plan, route)
	local s = store()
	s.routes = s.routes or {}
	s.routes[plan] = route
end
function E.RouteRecord(plan)
	local routes = store().routes
	return routes and routes[plan]
end

-- the account's errands, on every character
local function account()
	WowCompanionErrandsDB.account = WowCompanionErrandsDB.account or { items = {} }
	return WowCompanionErrandsDB.account
end
-- this character's errands and the account's, as one list
local function all()
	local out = {}
	for _, list in ipairs({ store().items, account().items }) do
		for _, e in ipairs(list) do out[#out + 1] = e end
	end
	return out
end
-- the next id, one count for the account
local function nextId()
	local db = WowCompanionErrandsDB
	db.next = (db.next or 1) + 1
	return db.next - 1
end

-- the game's answers ---------------------------------------------------------
local function npcID(unit)
	local guid = UnitGUID(unit)
	if not guid then return nil end
	local kind, _, _, _, _, id = strsplit("-", guid)
	if kind == "Creature" or kind == "Vehicle" then return tonumber(id) end
end
local function skillRank(name)
	local want = name:lower()
	for _, index in ipairs({ GetProfessions() }) do
		if index then
			local pname, _, rank = GetProfessionInfo(index)
			if pname and pname:lower() == want then return rank end
		end
	end
end
-- every profession's skill line, named by the game: a skill errand may name
-- one not learned yet ("learn Leatherworking" is rank 1)
local PROFESSION_LINES = { 129, 164, 165, 171, 182, 185, 186, 197, 202, 333, 356, 393 }
local function professionLine(name)
	local want = name:lower()
	for _, line in ipairs(PROFESSION_LINES) do
		local ok, shown = pcall(C_TradeSkillUI.GetTradeSkillDisplayName, line)
		if ok and type(shown) == "string" and shown:lower() == want then return line end
	end
end
local function isProfession(name) return skillRank(name) ~= nil or professionLine(name) ~= nil end
local function questState(id)
	if C_QuestLog.IsQuestFlaggedCompleted(id) then return "turnedin" end
	if C_QuestLog.GetLogIndexForQuestID(id) then
		return C_QuestLog.IsComplete(id) and "complete" or "accepted"
	end
end
local function yardsBetween(c1, a1, b1, c2, a2, b2)
	if not (c1 and c2 and c1 == c2) then return nil end
	local da, db = a1 - a2, b1 - b2
	return math.sqrt(da * da + db * db)
end
-- yards from the player to a map point { map, x, y }, or nil off its continent
local function yardsTo(p)
	local nav = WC.Use("nav")
	if not (nav and nav.here and nav.world) then return end
	local hc, ha, hb = nav.here()
	local c, a, b = nav.world(p.map, p.x, p.y)
	return yardsBetween(hc, ha, hb, c, a, b)
end
-- the player is on that map, or on one inside it
local function inZone(zone)
	local map = C_Map.GetBestMapForUnit("player")
	while map and map ~= 0 do
		if map == zone then return true end
		local info = C_Map.GetMapInfo(map)
		map = info and info.parentMapID
	end
	return false
end
local function zoneName(zone)
	local info = C_Map.GetMapInfo(zone)
	return info and info.name or ("map " .. zone)
end

-- the done kinds, each one value: `usage` (the shape, said when refused), `check(c)`
-- (an error, or nil with the condition made ready), `holds(c)` (now; momentary ones
-- remember being seen), `on` (the game's events after which it may hold: true, or a
-- function marking it seen; TICK is every 2 s, its function true while it still
-- looks). All a `done` gives must hold.
local function num(v) return type(v) == "number" and v == v end
local function whole(v) return num(v) and v > 0 and v < math.huge and v == math.floor(v) end
local function noItem(kind, ids)
	for _, id in ipairs(ids) do
		if not (num(id) and C_Item.GetItemInfoInstant(id)) then return kind .. ": no item " .. tostring(id) end
	end
end
local KIND, KIND_ORDER = {}, {}
local function kind(name, def)
	KIND[name], KIND_ORDER[#KIND_ORDER + 1] = def, name
end
-- that many in the bags, or one of each of `items` (not the bank: carried)
kind("have", {
	usage = "have needs { item = id, count = n } or { items = { id, ... } }",
	check = function(c)
		if type(c) == "table" and c.mail ~= nil and c.mail ~= "items" and c.mail ~= "auction" then
			return "have: mail is items or auction"
		end
		if type(c) == "table" and c.items then
			if type(c.items) ~= "table" or #c.items == 0 then return "have needs { items = { id, ... } }" end
			return noItem("have", c.items)
		end
		if type(c) ~= "table" or not num(c.item) then return KIND.have.usage end
		c.count = c.count or 1
		if not (num(c.count) and c.count >= 1) then return "have: count must be 1 or more" end
		if not C_Item.GetItemInfoInstant(c.item) then return "have: no item " .. c.item end
	end,
	on = { BAG_UPDATE_DELAYED = true },
})
-- that many bought at the auction house since it was added (our AH_BOUGHT: done before
-- the mail comes), or one of each of `items` bought since or held; limit: copper a unit at most,
-- the mean of what one press buys (PurchaseModel: total <= limit * units); none, no cap
kind("bought", {
	usage = "bought needs { item = id, count = n } or { items = { id, ... } }, and limit = copper each when capped",
	check = function(c)
		if type(c) == "table" and c.limit ~= nil and not (num(c.limit) and c.limit >= 1) then
			return "bought: limit is copper each, 1 or more"
		end
		if type(c) == "table" and c.items then
			if type(c.items) ~= "table" or #c.items == 0 then return "bought needs { items = { id, ... } }" end
			local why = noItem("bought", c.items)
			if why then return why end
			c.got = {}
			return
		end
		if type(c) ~= "table" or not num(c.item) or not num(c.count) or c.count < 1 then return KIND.bought.usage end
		if not C_Item.GetItemInfoInstant(c.item) then return "bought: no item " .. c.item end
		c.got = 0
	end,
})
kind("bid", {
	usage = "bid needs { auction = auctionID, item = id, amount = copper }",
	check = function(c)
		if type(c) ~= "table" or not (whole(c.auction) and whole(c.item) and whole(c.amount)) then return KIND.bid.usage end
		c.got = nil
		return noItem("bid", { c.item })
	end,
})
-- that many posted at the auction house since it was added (our AUCTION_POSTED receipt on these terms), at
-- each (copper a unit) for length (1..3: 2 h, 8 h, 24 h), the terms its own press posts at; bid: a
-- starting bid, copper a unit, for an item that is not a commodity (the house takes bids from it)
kind("posted", {
	usage = "posted needs { item = id, count = n, each = copper, length = 1..3 }, and bid = copper when it takes bids",
	check = function(c)
		if type(c) ~= "table" or not num(c.item) or not num(c.count) or c.count < 1 then return KIND.posted.usage end
		if not (num(c.each) and c.each >= 1) then return "posted: each is copper a unit, 1 or more" end
		if not (c.length == 1 or c.length == 2 or c.length == 3) then return "posted: length is 1, 2 or 3 (2 h, 8 h, 24 h)" end
		if c.bid ~= nil and not (num(c.bid) and c.bid >= 1) then return "posted: bid is copper a unit, 1 or more" end
		if not C_Item.GetItemInfoInstant(c.item) then return "posted: no item " .. c.item end
		c.got = 0
	end,
})
-- those listings of the player's off the house, each as Trade ends it (WC.Trade.Gone; AH_GONE as it
-- happens): cancelled by our press, expired, or unlisted (a full list of the house's without it: sold
-- out, or cancelled in Blizzard's own window; the player, 2026-12-10: gone for any reason counts). auctions:
-- their auction IDs (one listing's until it is gone: a repost is a new one), all of one item. Its press is
-- its own (E.State): the next listing still up, cancelled for the house's fee
kind("cancelled", {
	usage = "cancelled needs { item = id, auctions = { auctionID, ... } }",
	check = function(c)
		if type(c) ~= "table" or not num(c.item) or type(c.auctions) ~= "table" or #c.auctions == 0 then return KIND.cancelled.usage end
		if not C_Item.GetItemInfoInstant(c.item) then return "cancelled: no item " .. c.item end
		-- a listing the house last listed as another item's is refused; those already gone are had
		local listed = {}
		for _, a in ipairs(WC.Trade.Listings()) do listed[a.auction] = a.id end
		c.got = {}
		for _, auction in ipairs(c.auctions) do
			if not num(auction) then return KIND.cancelled.usage end
			if listed[auction] and listed[auction] ~= c.item then
				return ("cancelled: auction %d is a listing of item %d"):format(auction, listed[auction])
			end
			if WC.Trade.Gone(auction) then c.got[auction] = true end
		end
	end,
})
-- The collector checked every page at an open mailbox and found no eligible auction mail left.
kind("collected", {
	usage = "collected needs { source = 'auction' }",
	check = function(c)
		if type(c) ~= "table" or c.source ~= "auction" then return KIND.collected.usage end
		c.seen = nil
	end,
	holds = function(c) return c.seen == true end,
})
-- mail sent to a name since it was added (Mail.lua's MAIL_SENT, a send of ours or from Blizzard's own
-- Send tab; the player, 2026-12-06: "generally useful"): every item in items as many as said, and money
-- copper, gone to that name (as the To field took it, any case); a send's units counted once, toward the
-- errands to that name in list order, as a purchase's are
kind("sent", {
	usage = 'sent needs { to = "First Last", items = { [itemID] = n, ... } } and/or money = copper',
	check = function(c)
		if type(c) ~= "table" or type(c.to) ~= "string" or c.to == "" then return KIND.sent.usage end
		if c.items ~= nil and type(c.items) ~= "table" then return KIND.sent.usage end
		for id, n in pairs(c.items or {}) do
			if not (whole(id) and whole(n)) then return KIND.sent.usage end
			if not C_Item.GetItemInfoInstant(id) then return "sent: no item " .. tostring(id) end
		end
		if c.keep ~= nil and type(c.keep) ~= "table" then return "sent: keep is a table of bag reserves" end
		for id, n in pairs(c.keep or {}) do
			if not (c.items and c.items[id] and (n == 0 or whole(n))) then return "sent: keep needs a reserve for an ordered item" end
		end
		if c.money ~= nil and not whole(c.money) then return "sent: money must be copper, 1 or more" end
		if (not c.items or next(c.items) == nil) and not c.money then return KIND.sent.usage end
		c.got, c.gotMoney = {}, 0
	end,
})
-- a window opened with that NPC: kind merchant, trainer, gossip, bank or any
local VISIT_EVENTS = { MERCHANT_SHOW = "merchant", TRAINER_SHOW = "trainer", GOSSIP_SHOW = "gossip", BANKFRAME_OPENED = "bank" }
local VISITS = { any = true }
for _, window in pairs(VISIT_EVENTS) do VISITS[window] = true end
local function visited(c, event)
	if npcID("npc") == c.npc and (c.kind == "any" or c.kind == VISIT_EVENTS[event]) then c.seen = true end
end
kind("visit", {
	usage = "visit needs { npc = id, kind = merchant|trainer|gossip|bank|any }",
	check = function(c)
		if type(c) ~= "table" or not num(c.npc) then return KIND.visit.usage end
		c.kind = c.kind or "any"
		if not VISITS[c.kind] then return "visit: kind is merchant, trainer, gossip, bank or any" end
		c.seen = nil
	end,
	holds = function(c) return c.seen == true end,
	on = { MERCHANT_SHOW = visited, TRAINER_SHOW = visited, GOSSIP_SHOW = visited, BANKFRAME_OPENED = visited },
})
-- on that map or one inside it, or within r yards of a point
local function zoneSeen(c)
	if c.zone and inZone(c.zone) then c.seen = true end
end
kind("reach", {
	usage = "reach needs { zone = uiMapID } or { map, x, y, r }",
	check = function(c)
		if type(c) ~= "table" then return KIND.reach.usage end
		if c.zone then
			if not (num(c.zone) and C_Map.GetMapInfo(c.zone)) then return "reach: zone must be a uiMapID" end
		else
			if not (num(c.map) and num(c.x) and num(c.y) and c.x >= 0 and c.x <= 100 and c.y >= 0 and c.y <= 100) then
				return "reach: map, x and y (0-100) needed"
			end
			if not C_Map.GetMapInfo(c.map) then return "reach: no map " .. c.map end
			c.r = c.r or 30
		end
		c.seen = nil
	end,
	holds = function(c)
		if c.seen then return true end
		if c.zone then return inZone(c.zone) end
		local d = yardsTo(c)
		return d ~= nil and d <= (c.r or 30)
	end,
	on = {
		ZONE_CHANGED = zoneSeen, ZONE_CHANGED_INDOORS = zoneSeen, ZONE_CHANGED_NEW_AREA = zoneSeen,
		-- a point not yet reached is looked at every two seconds
		TICK = function(c)
			if c.zone or c.seen then return end
			local d = yardsTo(c)
			if d and d <= c.r then c.seen = true end
			return true
		end,
	},
})
local ORDER = { accepted = 1, complete = 2, turnedin = 3 }
kind("quest", {
	usage = "quest needs { id = n, state = accepted|complete|turnedin }",
	check = function(c)
		if type(c) ~= "table" or not num(c.id) then return KIND.quest.usage end
		c.state = c.state or "turnedin"
		if not ORDER[c.state] then return "quest: state is accepted, complete or turnedin" end
	end,
	holds = function(c)
		local s = questState(c.id)
		return s ~= nil and ORDER[s] >= ORDER[c.state]
	end,
	on = { QUEST_ACCEPTED = true, QUEST_TURNED_IN = true, QUEST_LOG_UPDATE = true },
})
-- character level reached: `level = n`
kind("level", {
	usage = "level must be a number",
	check = function(c)
		if not (num(c) and c >= 2 and c <= 80) then return KIND.level.usage end
	end,
	holds = function(c) return UnitLevel("player") >= c end,
	on = { PLAYER_LEVEL_UP = true },
})
-- a profession or secondary skill's rank reached (1: learned)
kind("skill", {
	usage = "skill needs { name, rank }",
	check = function(c)
		if type(c) ~= "table" or type(c.name) ~= "string" or not num(c.rank) then return KIND.skill.usage end
		if not isProfession(c.name) then return "skill: " .. c.name .. " is not a profession" end
	end,
	holds = function(c) return (skillRank(c.name) or 0) >= c.rank end,
	on = { SKILL_LINES_CHANGED = true },
})
-- that spell or recipe known (a pattern learned: the item is gone)
kind("known", {
	usage = "known needs { spell = id }",
	check = function(c)
		if type(c) ~= "table" or not num(c.spell) or not C_Spell.GetSpellInfo(c.spell) then return KIND.known.usage end
	end,
	holds = function(c) return C_SpellBook.IsSpellKnown(c.spell, Enum.SpellBookSpellBank.Player) end,
})
-- a replicate scan of that house saved after that time, by any character (Market's scans)
kind("scanned", {
	usage = "scanned needs { house = \"Horde\"|\"Alliance\"|\"Neutral\", after = time() }",
	check = function(c)
		if type(c) ~= "table" or type(c.house) ~= "string" then return KIND.scanned.usage end
		c.after = c.after or time()
	end,
	holds = function(c)
		local s = WC.Market.Latest(c.house, true)
		return s ~= nil and s.taken > (c.after or 0)
	end,
})
-- that much held (Merchant's Favor, 3402, after a hand-in)
kind("currency", {
	usage = "currency needs { id = currencyID, count = n }",
	check = function(c)
		if type(c) ~= "table" or not num(c.id) or not num(c.count) or not C_CurrencyInfo.GetCurrencyInfo(c.id) then
			return KIND.currency.usage
		end
	end,
	holds = function(c)
		local ci = C_CurrencyInfo.GetCurrencyInfo(c.id)
		return ci ~= nil and (ci.quantity or 0) >= c.count
	end,
})

local function allHold(done)
	for name, c in pairs(done) do
		local k = KIND[name]
		if not (k and k.holds(c)) then return false end
	end
	return true
end
local function checkDone(done)
	if type(done) ~= "table" or next(done) == nil then
		return "no done condition: say what the game will report when it is finished (" .. table.concat(KIND_ORDER, ", ") .. ")"
	end
	for name, c in pairs(done) do
		if not KIND[name] then return "unknown done kind " .. tostring(name) end
		local why = KIND[name].check(c)
		if why then return why end
	end
	if allHold(done) then return "already done now: it would vanish at once" end
end
-- each open errand's conditions told of an event; true when a TICK still looks
local function tell(event)
	local looking = false
	for _, e in ipairs(E.List()) do
		for name, c in pairs(e.done) do
			local f = KIND[name] and KIND[name].on and KIND[name].on[event]
			if type(f) == "function" and f(c, event) then looking = true end
		end
	end
	return looking
end

-- where each errand can be done: a point is itself; an NPC or object at any of
-- its places; an item sold (`sells`) at any place of any seller of the player's
-- faction or neutral (every shop a read of ours or of other players' holds it: the
-- Compendium's); a nearest service the nearest one. The route picks among them
-- (`e.at`, Route.lua); until it has, an errand is at the nearest, looked up as the
-- player moves (at login, on entering a zone, while not found yet)
local found = {} -- errand id -> the nearest of its spots now
local function spawnsOf(kind, id, out)
	local src = WC.Use("itemSource")
	local rec = src and src[kind] and src[kind](id)
	for _, s in ipairs(rec and rec.spawns or {}) do out[#out + 1] = { map = s.map, x = s.x, y = s.y, name = rec.name } end
	return rec
end
-- every npc that sells the item that the player's faction may buy from
local function sellers(item)
	local src, ids, out = WC.Use("itemSource"), {}, {}
	for _, s in ipairs(src and src.sources and src.sources(item) or {}) do
		if s.type == "vendor" and s.npc then ids[s.npc] = true end
	end
	local mine = UnitFactionGroup("player") == "Horde" and "H" or "A"
	for npc in pairs(ids) do
		local rec = src and src.npc and src.npc(npc)
		if rec and (rec.faction == nil or rec.faction:find(mine)) then out[#out + 1] = npc end
	end
	table.sort(out)
	return out
end
-- -> every spot the errand can be done at: { { map, x, y, name }, ... }
function E.Spots(e)
	local p, out = e.place, {}
	if not p then return out end
	if p.npc or p.object then
		spawnsOf(p.npc and "npc" or "object", p.npc or p.object, out)
	elseif p.sells then
		for _, npc in ipairs(sellers(p.sells)) do spawnsOf("npc", npc, out) end
	elseif p.nearest then
		local nav = WC.Use("nav")
		local n = nav and nav.nearest and nav.nearest(p.nearest, p.line)
		if n then out[1] = n end
	else
		out[1] = p
	end
	return out
end
local function nearestOf(list)
	local best, bestYards
	for _, s in ipairs(list) do
		local y = yardsTo(s)
		if not best or (y and (not bestYards or y < bestYards)) then best, bestYards = s, y end
	end
	return best
end
local function resolve(e) found[e.id] = nearestOf(E.Spots(e)) or found[e.id] end
function E.Where(e)
	local p = e.place
	if not p then return nil end
	if e.at then return e.at end
	if p.nearest or p.npc or p.object or p.sells then return found[e.id] end
	return p
end

-- distance and travel time, to decide by: straight-line yards (nav.world/here), travel
-- time from nav.travel. Measured every few seconds; never part of the route itself.
local measured = {} -- errand id -> { yards, eta, etaAt }
local function measure(full)
	local nav = WC.Use("nav")
	if not (nav and nav.here and nav.world) then return end
	local hc, ha, hb = nav.here()
	for _, e in ipairs(E.List()) do
		if full and e.place and not e.at and not found[e.id] then resolve(e) end
		local p = E.Where(e)
		if p then
			local m = measured[e.id] or {}
			if m.p ~= p then m = { p = p } end -- another place: its time is asked anew
			measured[e.id] = m
			local c, a, b = nav.world(p.map, p.x, p.y)
			m.yards = c and yardsBetween(hc, ha, hb, c, a, b) or nil
			if full then
				-- Polestar plans the trip in the background and answers "busy" until
				-- it has: ask again in 3 s while there is no answer, every 20 s after
				local wait = m.eta and 20 or 3
				if nav.travel and not InCombatLockdown() and (not m.etaAt or GetTime() - m.etaAt > wait) then
					m.eta, m.etaAt = nav.travel(nil, nil, nil, p.map, p.x, p.y) or m.eta, GetTime()
				end
			end
		end
	end
end
function E.Measured(id) return measured[id] end
-- the views' words for a place and a time, each its own colour
E.C_PLACE, E.C_TIME = "|cff8fc8ff", "|cffffd27a"
function E.MinutesText(seconds) return ("%d min"):format(math.max(1, math.floor(seconds / 60 + 0.5))) end
E.SkillRank, E.ZoneName = skillRank, zoneName

-- a plan's errands first, in step order; plans each after the plans they wait on
-- (`after`), else in the order their first errand was made (ids, since plans added
-- in one second tie on time); then the rest newest first
function E.List()
	local out, planAt, waits = {}, {}, {}
	for _, e in ipairs(all()) do
		if e.plan and e.after then waits[e.plan] = e.after end
		if not e.doneAt then
			out[#out + 1] = e
			if e.plan then planAt[e.plan] = math.min(planAt[e.plan] or e.id, e.id) end
		end
	end
	-- a plan's place: after everything it waits on that is still open
	local rank = {}
	local function placeOf(plan, seen)
		if rank[plan] then return rank[plan] end
		local r, before = planAt[plan] or 0, waits[plan]
		if before and planAt[before] and not seen[before] then
			seen[before] = true
			r = math.max(r, placeOf(before, seen) + 0.5)
		end
		rank[plan] = r
		return r
	end
	for plan in pairs(planAt) do placeOf(plan, { [plan] = true }) end
	for plan, r in pairs(rank) do planAt[plan] = r end
	table.sort(out, function(a, b)
		if (a.plan ~= nil) ~= (b.plan ~= nil) then return a.plan ~= nil end
		if a.plan and b.plan then
			if a.plan ~= b.plan then return planAt[a.plan] < planAt[b.plan] end
			return (a.step or 0) < (b.step or 0)
		end
		return a.added > b.added
	end)
	return out
end
function E.Plan(name)
	local steps = {}
	for _, e in ipairs(all()) do
		if e.plan == name then steps[#steps + 1] = e end
	end
	table.sort(steps, function(a, b) return (a.step or 0) < (b.step or 0) end)
	return steps
end
-- "Step 3 of 11": where an errand stands in its plan
function E.StepText(e)
	local all = E.Plan(e.plan)
	for i, x in ipairs(all) do
		if x == e then return ("Step %d of %d"):format(i, #all) end
	end
end
local function drawPins()
	local pins = WC.Use("pins")
	if not (pins and pins.set) then return end
	local points = {}
	for _, e in ipairs(E.List()) do
		local p = E.Where(e)
		if p and e.pinned ~= false then
			points[#points + 1] = { map = p.map, x = p.x, y = p.y, label = e.text, color = GOLD }
		end
	end
	pins.set("errands", points)
end

-- Every change to the errands (added, removed, edited, done, their places found again, the plan
-- followed, the tracker shown or hidden) sends ERRANDS_CHANGED. Distance updates send ERRANDS_MEASURED.
function E.Changed()
	WC.Safely("errand pins", drawPins)
	WC.Send("ERRANDS_CHANGED")
end
-- the tracker hidden or shown again, per character, through reloads
function E.SetTracker(shown)
	store().trackerHidden = not shown or nil
	E.Changed()
end

-- the agent's calls ------------------------------------------------------------------
function E.Get(id)
	for _, e in ipairs(all()) do if e.id == id then return e end end
end
-- the list holding it, its index there, the errand
local function find(what)
	for _, list in ipairs({ store().items, account().items }) do
		for i, e in ipairs(list) do
			if e.id == what or (type(what) == "string" and e.text:lower():find(what:lower(), 1, true)) then return list, i, e end
		end
	end
end
local function checkPlan(e)
	if e.plan ~= nil and type(e.plan) ~= "string" then return "plan is its name" end
	if e.step ~= nil and not num(e.step) then return "step is a number" end
	if num(e.needs) then e.needs = { e.needs } end
	for _, id in ipairs(type(e.needs) == "table" and e.needs or {}) do
		if not E.Get(id) then return "needs: no errand " .. tostring(id) end
	end
	if e.needs ~= nil and (type(e.needs) ~= "table" or #e.needs == 0) then return "needs is an errand id or a list of them" end
end
local function checkPlace(place)
	if place == nil then return nil end
	if type(place) == "table" and place.nearest ~= nil then
		if type(place.nearest) ~= "string" or (place.line ~= nil and not num(place.line)) then
			return "place: nearest is a kind (auction, trainer...), line a skill line"
		end
		return nil
	end
	if type(place) == "table" and place.sells ~= nil then
		if not num(place.sells) then return "place: sells is an item id" end
		if #E.Spots({ place = place }) == 0 then return ("place: no seller of item %d known to your faction"):format(place.sells) end
		return nil
	end
	for _, kind in ipairs({ "npc", "object" }) do
		if type(place) == "table" and place[kind] ~= nil then
			if not num(place[kind]) then return ("place: %s is its id"):format(kind) end
			if #E.Spots({ place = place }) == 0 then return ("place: no spawn known for %s %d"):format(kind, place[kind]) end
			return nil
		end
	end
	if type(place) ~= "table" or not (num(place.map) and num(place.x) and num(place.y)) then
		return "place needs { npc = id }, { object = id }, { sells = itemID } or { nearest = kind }"
	end
	if not C_Map.GetMapInfo(place.map) then return "place: no map " .. place.map end
end
local function checkDue(due)
	if not due then return nil end -- false clears it (Edit)
	if type(due) ~= "table" or not (num(due.from) and num(due.to) and due.to > due.from) then
		return "due needs { from = time(), to = a later time() }"
	end
end
local function planChanged(e)
	if e.plan and WC.Aim.Holds("route", e.plan) then E.ResumeRoute(e.plan) end
	E.Changed()
end

function E.Add(e)
	if type(e) ~= "table" or type(e.text) ~= "string" or e.text == "" then return nil, "an errand needs text" end
	if e.press ~= nil then return nil, "an errand makes its own press; give its terms" end
	local why = checkPlace(e.place) or checkPlan(e) or checkDue(e.due) or checkDone(e.done)
	if why then return nil, why end
	-- a profession not learned yet is learned at its trainer, the nearest one,
	-- unless it was given a place
	local skill = e.done.skill
	local line = skill and not e.place and not skillRank(skill.name) and professionLine(skill.name)
	if line then e.place = { nearest = "trainer", line = line } end
	local list = e.everyone and account().items or store().items
	local item = { id = nextId(), added = time(), text = e.text, note = e.note, place = e.place,
		done = e.done,
		plan = e.plan, step = e.step, after = e.after, needs = e.needs, due = e.due,
		everyone = e.everyone and true or nil }
	list[#list + 1] = item
	resolve(item)
	planChanged(item)
	return item.id
end
function E.Remove(what)
	local list, i = find(what)
	if not list then return nil, "no errand like " .. tostring(what) end
	local e = table.remove(list, i)
	if WC.Aim.Holds("errands", e.id) then WC.Aim.Release("errands") end
	planChanged(e)
	return true
end
function E.Edit(what, fields)
	local _, _, e = find(what)
	if not e then return nil, "no errand like " .. tostring(what) end
	if type(fields) ~= "table" then return nil, "nothing to change" end
	local why = checkPlace(fields.place) or checkDue(fields.due)
	if why then return nil, why end
	if fields.text then e.text = fields.text end
	if fields.due ~= nil then e.due = fields.due or nil end
	if fields.note then e.note = fields.note end
	if fields.place then
		e.place, e.at, found[e.id] = fields.place, nil, nil
		resolve(e)
	end
	if WC.Aim.Holds("errands", e.id) then E.Aim(e, true) end
	planChanged(e)
	return true
end

-- the arrow ------------------------------------------------------------------------------
-- quiet: no chat line (the aim set again after a reload, which forgets the arrow's)
function E.Aim(e, quiet)
	if not (e and E.Get(e.id) == e and not e.doneAt and WC.Aim.Can()) then return end
	local p = E.Where(e)
	if not p then
		if WC.Aim.Holds("errands", e.id) then WC.Aim.Hold("errands", e.id) end
		return
	end
	WC.Aim.Set("errands", e.id, { { map = p.map, x = p.x, y = p.y, label = e.text } }, e.text)
	if not quiet then WC.Say("Arrow: " .. e.text) end
	return true
end
WC.Aim.RestoreWith("errands", function(id)
	local e = E.Get(id)
	if not e or e.doneAt then return WC.Aim.Release("errands") end
	resolve(e)
	E.Aim(e, true)
end)
WC.Aim.OnChange(function(owner, _, previous)
	if owner == "errands" or previous == "errands" or owner == "route" or previous == "route" then
		WC.Send("ERRANDS_CHANGED")
	end
end)

function E.Following()
	local id = WC.Aim.Key("errands")
	local e = id and E.Get(id)
	return e and e.plan or WC.Aim.Key("route")
end

-- the followed plan's next open step after the one just done, else its first open one
local function followOn(plan, after)
	local first, next
	for _, e in ipairs(E.Plan(plan)) do
		if not e.doneAt and E.Where(e) then
			first = first or e
			if not next and (e.step or 0) > after then next = e end
		end
	end
	local e = next or first
	if e then E.Aim(e) else WC.Aim.Release("errands") end
end
-- a plan's active open step: the aimed step if it is still open in this plan, else its first open step
-- withWhere: when true, require E.Where(e) (for arrow / navigation destinations)
function E.CurrentStep(plan, withWhere)
	local aimed = WC.Aim.Key("errands")
	local first
	for _, e in ipairs(E.Plan(plan)) do
		if not e.doneAt and (not withWhere or E.Where(e)) then
			if aimed and e.id == aimed then return e end
			first = first or e
		end
	end
	return first
end

-- completing ---------------------------------------------------------------------------
local function finish(e)
	e.doneAt, e.failed = time(), nil
	WC.Say("Errand done: " .. e.text)
end
local function sweep()
	local plan, aimed = E.Following(), WC.Aim.Key("errands")
	local changed, followed, aimedDone = false, nil, false
	for _, e in ipairs(all()) do
		if not e.doneAt and allHold(e.done) then
			finish(e)
			changed = true
			aimedDone = aimedDone or e.id == aimed
			if e.plan and e.plan == plan then followed = math.max(followed or 0, e.step or 0) end
		end
	end
	-- a routed plan is ordered again from here (Route.lua), which aims its first stop
	if followed then
		if E.Routed(plan) then E.ResumeRoute(plan) else followOn(plan, followed) end
	elseif aimedDone then
		WC.Aim.Release("errands")
	end
	return changed
end
-- A saved macro has no terms the errand can safely act on. Drop open orders in that shape.
local function dropMacroTerms()
	for _, list in ipairs({ store().items, account().items }) do
		for i = #list, 1, -1 do
			local e = list[i]
			local d = e.done or {}
			local stale = e.press
				or d.posted and not (num(d.posted.each) and num(d.posted.length))
			if stale and not e.doneAt then
				table.remove(list, i)
				WC.Say(("Errand dropped, its terms were a macro's (add it again): %s"):format(e.text))
			end
		end
	end
end
-- the kinds' events, the two after which places are looked up again, and the house's visits (E.Visit)
local events = { PLAYER_LOGIN = true, ZONE_CHANGED_NEW_AREA = true, AUCTION_HOUSE_SHOW = true, AUCTION_HOUSE_CLOSED = true }
for _, k in pairs(KIND) do
	for ev in pairs(k.on or {}) do
		if ev ~= "TICK" then events[ev] = true end
	end
end
WC.KeptEvents("Errands/Watch", events, function(_, event)
	if not WowCompanionErrandsDB then return end
	if event == "AUCTION_HOUSE_SHOW" or event == "AUCTION_HOUSE_CLOSED" then return E.Visit() end
	local ok = pcall(function()
		if event == "PLAYER_LOGIN" then dropMacroTerms() end
		tell(event)
		if event == "ZONE_CHANGED_NEW_AREA" or event == "PLAYER_LOGIN" then
			for _, e in ipairs(E.List()) do resolve(e) end
		end
		local changed = sweep()
		if changed or event == "PLAYER_LOGIN" or event == "BAG_UPDATE_DELAYED" or event:find("^ZONE_CHANGED") then
			if event == "PLAYER_LOGIN" then C_Timer.After(2, E.Changed) else E.Changed() end
		end
	end)
	if not ok then WC.Errands.lastError = event end
end)
-- the first full measure soon after login, then every 10 s (3 s while a time is
-- owed); a place to reach is looked at every two seconds, only while one is open
local since, measureAt, fullAt = 0, 2, 9
WC.KeptUpdate("Errands/Watch", function(_, dt)
	measureAt, fullAt = measureAt + dt, fullAt + dt
	if measureAt >= 3 and WowCompanionErrandsDB then
		local owed = false
		for _, m in pairs(measured) do if m.yards and not m.eta then owed = true end end
		local full = fullAt >= (owed and 3 or 10)
		measureAt = 0
		if full then fullAt = 0 end
		if pcall(measure, full) then WC.Send("ERRANDS_MEASURED") end
	end
	since = since + dt
	if since < 2 then return end
	since = 0
	if not WowCompanionErrandsDB then return end
	WC.Safely("errands reach", function()
		if tell("TICK") and sweep() then E.Changed() end
	end)
end)

-- a list carried: how many of its items are in the bags, and the first not
function E.HaveOf(c)
	local n, next = 0, nil
	for _, id in ipairs(c.items) do
		if (C_Item.GetItemCount(id) or 0) > 0 then n = n + 1 elseif not next then next = id end
	end
	return n, next
end

-- offers >>>
-- The remaining order: one of each missing list item, or the units outstanding on a single item.
local function wanted(c)
	local out = {}
	if c.items then
		for _, id in ipairs(c.items) do
			if not (c.got[id] or (C_Item.GetItemCount(id, true) or 0) > 0) then out[#out + 1] = { id = id, units = 1 } end
		end
	elseif c.count > (c.got or 0) then
		out[1] = { id = c.item, units = c.count - (c.got or 0) }
	end
	return out
end

-- The errands done at the auction house, each kind its own entry (filled below its state): verb (the
-- word of doing it), progress(c) -> { item, got, of, list }, terms(e) (its order's terms, each its own
-- fact: { { text, value }, ... }, what an errand's details list under its state), look(progress, request) (the listings its selection reads;
-- none: nothing read) and state(e, s, progress) at the house, its press built from its done's terms.
-- Progress, the reads and State ask them, one way for every kind (a scan's is the house's Scan
-- itself: none here).
local houseOf = {}
local HOUSE_KINDS = { "bought", "bid", "posted", "cancelled" }
local function fulfilled(k, c, p)
	return p.got >= p.of or k == "bought" and not c.items and c.partial and p.got > 0
end
function E.Progress(e)
	for _, k in ipairs(HOUSE_KINDS) do
		local c = e.done[k]
		if c then
			local p = houseOf[k].progress(c)
			if e.doneAt or not fulfilled(k, c, p) then
				p.kind = k
				return p
			end
		end
	end
end
local function postTerms(e)
	local c = e.done.posted
	return c.item, c.count - (c.got or 0), c.each, c.length, c.bid
end

-- The house's listings of what the errands buy or post, read this visit (the player, 2026-12-09: a
-- buy row turned Buy, Checking, Buy every minute with no input, each draw asking the house again). A
-- read is asked only for the errand selected, as it is selected (E.Select), and again after its buy
-- lands or fails (E.Reread); never by a draw or a clock: a read with no answer is asked again only by
-- a selection anew. A buy's read holds for the visit: a commodity's hold re-quotes and checks the cap
-- at the press, a listing's buyout is the one this visit's search read (WC.Trade.Listed). A post's
-- holds while it is fresh (its press posts against a look under 3 minutes old): a selection anew asks
-- again, and WC.Trade.PostLook asks nothing while one is. Its key: a buy's item ID (every version,
-- WC.Trade.LookItem), a post's "post:<item ID>" (its own version) -> { n (the order it was asked in),
-- reading, failed (no answer) }.
local reads, asked, failedAt = {}, 0, {}
-- seconds a buy's read stays good for a selection anew: older, moving onto the errand reads it again, so
-- its hold buys the total it shows (2026-12-11: reads kept for the visit were 1-2% off the house's quote,
-- and every first hold bought nothing). Only a selection asks: never a draw or a clock (12-09's flicker).
local FRESH = 60
-- the house opened or closed: a new visit, nothing read in it yet
function E.Visit() wipe(reads) end
-- ask(done) asks the house, done(failed) as it answers; false: nothing was asked
local function look(key, ask)
	asked = asked + 1
	local r = { n = asked, reading = true }
	reads[key] = r
	local sent = ask(function(failed)
		if reads[key] ~= r then return end
		r.reading, r.failed = nil, failed
		WC.Send("AH_LOOK", key)
	end)
	if sent == false then r.reading = nil end
	-- the pages showing it drawn again, its row glinting while it is read
	if r.reading then WC.Send("AH_LOOK", key) end
end
local function house() return WC.Market.Open() and not InCombatLockdown() end
-- A new selection retries an unanswered read or a book invalidated by a trade.
local function read(e, again, force)
	if not e or e.doneAt or not house() then return end
	local p = E.Progress(e)
	local h = p and houseOf[p.kind]
	if not (h and h.look) then return end
	h.look(p, function(key, ask, ages)
		local r = reads[key]
		if r and (r.reading or not (force or again and (r.failed or ages or not WC.Trade.FreshItem(key, FRESH)))) then return end
		look(key, ask)
	end)
end
local selected
function E.Select(e)
	local again = e ~= selected
	selected = e
	read(e, again)
end
function E.Reread(e) read(e, false, true) end
-- its last press failed (AH_PRESS_FAILED): why, kept on the errand for the agents' export; shown on
-- its row until a read asked after it answers
function E.Failed(e, why)
	e.failed = { why = why or "failed", at = time() }
	failedAt[e.id] = asked
end

-- One bag observation supplies the carry count, the next missing item and the mailbox action.
local function carryProgress(c)
	if not c then return end
	if c.items then
		local n, missing = E.HaveOf(c)
		return n, #c.items, missing
	end
	return math.min(C_Item.GetItemCount(c.item) or 0, c.count), c.count, c.item
end
local function count(e, p, have, of)
	local d = e.done
	if p then return ("%d/%d"):format(p.got, p.of) end
	if d.have and (d.have.items or of > 1) then return ("%d/%d"):format(have, of) end
	if d.level then return ("%d/%d"):format(UnitLevel("player"), d.level) end
	if d.skill then return ("%d/%d"):format(E.SkillRank(d.skill.name) or 0, d.skill.rank) end
end
local QUEST = { accepted = "Accept the quest", complete = "Complete the quest", turnedin = "Turn in the quest" }
-- what is left of an errand with no place and no press to do it by
local function objective(e, item)
	local d = e.done
	if d.have then return item and WC.ItemName(item) or "" end
	if d.level then return ("Level %d"):format(d.level) end
	if d.skill then return ("%s %d"):format(d.skill.name, d.skill.rank) end
	if d.quest then return QUEST[d.quest.state] end
	if d.reach then return d.reach.zone and ("Reach " .. E.ZoneName(d.reach.zone)) or "Reach the spot" end
	if d.visit then return "Talk to them" end
	if d.sent then return "Send to " .. d.sent.to end
	return ""
end
-- The most of `wanted` the listings (cheapest first) sell within `cap` a unit on average, and their total:
-- an order's cap is its limit, the mean (PurchaseModel: total <= limit * units), so a dearer unit
-- may come along with cheaper ones (2026-12-08: counted unit by unit, a cap of 2s95c on a mean of 2s94c
-- offered 4 of 200). Without a cap, every unit listed.
local function underCap(rows, wanted, cap)
	if not cap then
		local stock, cost = WC.ReadModel.CommodityOrder(rows, wanted)
		return stock, cost
	end
	local units, cost = 0, 0
	for _, r in ipairs(rows) do
		if units >= wanted then break end
		if not r.mine then
			local take = math.min(r.units, wanted - units)
			if r.each > cap then
				take = math.min(take, math.floor((cap * units - cost) / (r.each - cap)))
			end
			if take < 1 then break end
			units, cost = units + take, cost + take * r.each
			if take < r.units and units < wanted then break end
		end
	end
	return units, cost
end
-- the house's words for why a buy cannot go now, as one fixed word
local CANT = { ["Over limit"] = "None under cap" }

-- A held house action commits only the terms still offered for this errand at release.
local function housePress(e, words, token, act)
	local ready = WC.Trade.Ready
	return { words = words, expect = token, ready = ready, hold = WC.HOLD, secure = true, fn = function()
		local now = E.Get(e.id) == e and E.State(e).press
		if now and now.expect == token and ready() then
			E.Pressing(e)
			act()
		elseif E.Get(e.id) == e then
			-- never a hold that ends in nothing: why, and its read asked again for the next hold
			WC.Say(not ready() and "The auction house is busy: hold again in a moment."
				or "The listings changed while you held: reading them again, then hold again.")
			if ready() then E.Reread(e) end
		end
	end }
end

-- A buy at the house, from this visit's read of it (never a scan): Read while it is read, Do with the
-- press that buys exactly what it says, else Blocked by one word
local function buyState(e, w, s)
	local t, id, n, cap = WC.Trade, w.id, w.units, e.done.bought.limit
	local r = reads[id]
	if r and r.reading then return s("Read", "Reading listings", { wait = true }) end
	if e.failed and not (r and r.n > (failedAt[e.id] or 0)) then return s("Blocked", "Failed: " .. e.failed.why) end
	local l = r and not r.failed and t.FreshItem(id, math.huge)
	if r and (r.failed or l and l.partial) then return s("Blocked", "No answer") end
	local target
	if l and not l.commodity then
		for _, row in ipairs(l.rows) do
			if not row.mine and row.auctionID and row.each and row.each > 0 then target = row break end
		end
	end
	local check = target or (l and not l.commodity and l.rows[1])
	-- not read this visit: its order's terms, its press greyed until it is selected and read
	if not l or check and check.auctionID and not t.Listed(check.auctionID) then
		return s("Unread", "Not read", { cant = "Not read" })
	end
	local auction, total
	-- a purchase out (this one's, or another's the house is busy with): its answer awaited, the glint
	local pending = t.Pending()
	if pending and pending.state ~= "priced" then return s("Do", pending.by == e.id and "Buying" or "Busy", { wait = true }) end
	if l.commodity then
		local stock, cost = underCap(l.rows, n, cap)
		if stock < 1 then return s("Blocked", cap and "None under cap" or "None listed") end
		n = math.min(n, stock)
		total = t.Quote(id, n, e.id) or cost
	else
		if not target then return s("Blocked", "No buyout") end
		auction, total, n = target.auctionID, target.each, 1
	end
	local ok, why = t.CanBuy(id, n, total, cap, auction)
	-- the house's throttle (Busy) is the hold's to wait on (ready), never a state that blinks
	if not ok and why == "Loading" then return s("Read", "Reading listings", { wait = true }) end
	if not ok and why ~= "Busy" then return s("Blocked", CANT[why] or why) end
	local token = table.concat({ WC.Market.Open(), id, n, total, cap or "", auction or "" }, ":")
	local units = e.done.bought.items and (n .. " " .. WC.ItemName(id)) or n
	local terms = ("%s for %s"):format(units, WC.Style.Money(total))
	return s("Do", terms, { press = housePress(e, "Buy " .. terms, token, function()
		if auction then t.BuyListing(auction, total, id) else t.Buy(id, n, cap, nil, true, total) end
	end) })
end
-- A fixed post at the house: Do with its deposit, Read while the house's listings of it are read
-- (asked as it is selected; the post's own press reads them first when they are old), else Blocked
local function postState(e, s)
	local id, n, each, length, bid = postTerms(e)
	local have = C_Item.GetItemCount(id) or 0
	if have < 1 then return s("Blocked", "Not in bags") end
	n = math.min(n, have)
	local trade = WC.Trade
	local state, deposit, link = trade.PostQuote(id, n, each, length, bid)
	if state == "Reading" then return s("Read", "Reading listings", { wait = true }) end
	if not deposit then return s("Blocked", state) end
	-- a post that failed is posted again by its press: why, in amber, until it is
	local words = e.failed and ("Failed: " .. e.failed.why) or ("%d × %s"):format(n, WC.Style.Money(each))
	local token = table.concat({ WC.Market.Open(), id, n, each, length, bid or "", link, deposit, state }, ":")
	return s("Do", words, { tone = e.failed and "amber" or nil,
		press = housePress(e, ("%s %d for %s"):format(state == "House warns" and "Post anyway" or "Post", n, WC.Style.Money(n * each)), token, function()
			trade.Post(link, n, each, length, nil, bid)
		end) }, "Deposit", deposit)
end

-- A cancel at the house, from the player's listings as the house sent them this visit (asked as it opens
-- and after each post and cancel): Read until they are in, Do with the press that cancels its next
-- listing still up for the fee the house asks (GetCancelCost), else Blocked by one word
local function nextListing(c)
	for _, auction in ipairs(c.auctions) do
		if not c.got[auction] then return auction end
	end
end
local function cancelState(e, s)
	local t, c = WC.Trade, e.done.cancelled
	local out = t.Cancelling()
	if out then return s("Do", out.by == e.id and "Cancelling" or "Busy", { wait = true }) end
	local auction = nextListing(c)
	local ok, why, a, cost = t.CanCancel(auction)
	if why == "Reading" then return s("Read", "Reading listings", { wait = true }) end
	if why == "Busy" then return s("Do", "Busy", { wait = true }) end
	if not ok then return s("Blocked", why) end
	if a.id ~= c.item then return s("Blocked", "Other item") end
	local token = table.concat({ WC.Market.Open(), auction, a.id, a.units, a.each, cost }, ":")
	-- a cancel that failed is tried again by its press: why, in amber, until it is
	local words = e.failed and ("Failed: " .. e.failed.why) or ("%d × %s"):format(a.units, WC.Style.Money(a.each))
	return s("Do", words, { tone = e.failed and "amber" or nil,
		press = housePress(e, ("Cancel %d for %s"):format(a.units, WC.Style.Money(cost)), token, function() t.Cancel(auction) end) }, "Fee", cost)
end

local function lookItem(id, request)
	request(id, function(done)
		WC.Trade.LookItem(id, function() done(not WC.Trade.FreshItem(id, math.huge)) end)
	end)
end
houseOf.bid = { verb = "Bid",
	progress = function(c) return { item = c.item, got = c.got and 1 or 0, of = 1 } end,
	terms = function(e)
		local c = e.done.bid
		return { { text = "Auction", value = tostring(c.auction) }, { text = "Bid", value = WC.Style.Money(c.amount) } }
	end,
	look = function(p, request) lookItem(p.item, request) end,
	state = function(e, s)
		local c, t = e.done.bid, WC.Trade
		local r = reads[c.item]
		if not r then return s("Unread", "Not read", { cant = "Not read" }) end
		if r.reading then return s("Read", "Reading listings", { wait = true }) end
		if r.failed then return s("Blocked", "No answer") end
		local cost, buys, why = t.BidQuote(c.auction, c.amount, c.item)
		if why then return s("Blocked", why) end
		local words = (buys and "Buy for " or "Bid ") .. WC.Style.Money(cost)
		local token = table.concat({ WC.Market.Open(), c.item, c.auction, c.amount, buys and "buy" or "bid", cost }, ":")
		return s("Do", e.failed and ("Failed: " .. e.failed.why) or words, {
			tone = e.failed and "amber" or nil, press = housePress(e, words, token, function() t.Bid(c.auction, c.amount, c.item) end) })
	end,
}
houseOf.bought = { verb = "Buy",
	progress = function(c)
		local missing = wanted(c)
		if c.items then
			return { item = missing[1] and missing[1].id or c.items[1], got = #c.items - #missing,
				of = #c.items, list = true, wanted = missing }
		end
		return { item = c.item, got = math.min(c.got or 0, c.count), of = c.count, wanted = missing }
	end,
	terms = function(e)
		local limit = e.done.bought.limit
		return { limit and { text = "Cap", value = WC.Style.Money(limit) } or nil }
	end,
	look = function(p, request)
		for _, w in ipairs(p.wanted) do lookItem(w.id, request) end
	end,
	state = function(e, s, p)
		local waiting, first
		for _, w in ipairs(p.wanted) do
			local st = buyState(e, w, s)
			if st.press then return st end
			if st.wait and not waiting then waiting = st end
			first = first or st
		end
		return waiting or first
	end,
}
houseOf.posted = { verb = "Post",
	progress = function(c) return { item = c.item, got = math.min(c.got or 0, c.count), of = c.count } end,
	terms = function(e)
		local _, _, each, length, bid = postTerms(e)
		return { { text = "Each", value = WC.Style.Money(each) }, { text = "Length", value = WC.Trade.Lengths()[length] },
			bid and { text = "Bid", value = WC.Style.Money(bid) } }
	end,
	look = function(p, request)
		local id = p.item
		request("post:" .. id, function(done) return WC.Trade.PostLook(id, done) end, true)
	end,
	state = postState,
}
houseOf.cancelled = { verb = "Cancel",
	progress = function(c)
		local n = 0
		for _, auction in ipairs(c.auctions) do if c.got[auction] then n = n + 1 end end
		return { item = c.item, got = n, of = #c.auctions }
	end,
	terms = function() return {} end,
	state = cancelState,
}

local function sentHeld(c)
	for id, n in pairs(c.items or {}) do if (c.got[id] or 0) < n then return false end end
	return (c.gotMoney or 0) >= (c.money or 0)
end
local function collectAuction(e)
	WC.Mail.Collect(WC.Mail.House, function(why)
		local c = e.done.collected
		if c and not c.seen and not why and E.Get(e.id) == e then
			c.seen = true
			sweep()
			E.Changed()
		end
	end)
end
local function takeItems(e)
	local c, wanted = e.done.have, {}
	if c.items then
		for _, id in ipairs(c.items) do wanted[id] = 1 end
	else wanted[c.item] = c.count end
	local function missing(id) return wanted[id] and (C_Item.GetItemCount(id) or 0) < wanted[id] end
	WC.Mail.Collect(function(_, it) return it and missing(it.id) end, function(why)
		if why then return end
		local left = {}
		for id in pairs(wanted) do if missing(id) then left[#left + 1] = WC.ItemName(id) end end
		if #left > 0 then
			table.sort(left)
			WC.Say("Still needed: " .. table.concat(left, ", ") .. ".")
		end
	end, true)
end
local function compose(e)
	local c, items = e.done.sent, {}
	for id, n in pairs(c.items or {}) do items[id] = n - (c.got[id] or 0) end
	WC.Mail.Compose(c.to, items, (c.money or 0) - (c.gotMoney or 0), c.keep, e.id)
end
local function mailOrder(d, missing)
	local m = WC.Mail
	if d.collected and not d.collected.seen then return "Collect auction mail", m.CanCollect, collectAuction end
	if d.have and d.have.mail and missing then
		if d.have.mail == "items" then return "Take items", m.CanCollect, takeItems end
		return "Collect auction mail", m.CanCollect, collectAuction
	end
	if d.sent and not sentHeld(d.sent) then return "Prepare mail to " .. d.sent.to, m.CanCompose, compose end
end

-- An errand's one state, the only one every view of it says (the Errands tab's rows and details, the
-- tracker, the legend and the mouse's buttons): { need,
-- words (its caption, in tone: one value, never facts joined), facts (its order's terms, each its own
-- { text, value }, for its details: Cap, Each, a quoted Deposit or Fee), tone ("normal", "gold", "amber", "grey"), verb (the word of what doing it
-- is: Buy, Post, Bid, Cancel, or a mail action; nil when nothing does it), press (that verb when it acts now), cant
-- (the one word why it does not, its verb greyed with it), wait (an answer awaited: the row's glint),
-- count ("3/20": how far along, nil when it counts nothing) }. Needs, the first that holds:
--   Done     ticked, grey words
--   Wait     "After: <step>": an errand it needs is open (needs)
--   Go       not where it is done: the place; Guide me is the views' (square)
--   Unread   "Not read": at the house, its listings not read this visit (read as it is selected)
--   Read     "Reading listings"
--   Do       the terms its press acts on, in gold (a press that failed: "Failed: <why>"
--            in amber, its press live: pressing it again is how it is tried again)
--   Blocked  one fixed word in amber: None under cap, Gold, Not in bags, Fight, No buyout, No answer, Gone
--            (a listing to cancel not in this visit's list, and no list of the house's ever showed it up),
--            No cancel, Other item, Failed: <why> (until a read asked after it answers)
-- The errand itself is never greyed (the player, 2026-12-09: "the EXECUTION of errands should grey but the
-- ERRAND ITSELF should basically never"): only its verb is. It asks the house nothing (E.Select does).
local TONE = { Done = "grey", Wait = "grey", Go = "normal", Unread = "normal", Read = "normal", Do = "gold", Blocked = "amber" }
function E.State(e)
	local d = e.done
	local p = E.Progress(e)
	local h = p and houseOf[p.kind]
	local have, of, item = carryProgress(d.have)
	local verb, canMail, mail
	if h then verb = h.verb else verb, canMail, mail = mailOrder(d, have ~= of) end
	local n = count(e, p, have, of)
	local function s(need, words, more, quote, cost)
		local out = { need = need, words = words or "", tone = TONE[need], verb = verb, count = n, facts = h and h.terms(e) or {} }
		if quote then out.facts[#out.facts + 1] = { text = quote, value = WC.Style.Money(cost) } end
		for k, v in pairs(more or {}) do out[k] = v end
		if out.press then out.verb = out.press.words end
		if need == "Blocked" then out.cant = words end
		if not out.verb then out.cant = nil end
		return out
	end
	if e.doneAt then return { need = "Done", words = "Done", tone = "grey", count = n } end
	for _, id in ipairs(type(e.needs) == "table" and e.needs or {}) do
		local before = E.Get(id)
		if not (before and before.doneAt) then
			return s("Wait", before and ("After: " .. before.text) or ("Missing errand " .. id), { verb = false })
		end
	end
	local atHouse, atMail = h or not mail and d.scanned, mail or not h and e.place and e.place.nearest == "mailbox"
	if atHouse and not WC.Market.Open() then return s("Go", "Auction house", { cant = verb and "Not here" }) end
	if atMail and not WC.Mail.Open() then return s("Go", "Mailbox", { cant = verb and "Not here" }) end
	if not (verb or atHouse or atMail) then
		local w = E.Where(e)
		return s("Go", w and w.name or objective(e, item))
	end
	if InCombatLockdown() then return s("Blocked", "Fight") end
	if h then return h.state(e, s, p) end
	if mail then
		local ok, why = canMail()
		if not ok then return s("Blocked", why) end
		return s("Do", verb, { press = { words = verb, secure = true, fn = function()
			local now = E.Get(e.id) == e and E.State(e).press
			if now and now.words == verb and WC.Pressing() then mail(e) end
		end } })
	end
	local where = E.Where(e)
	return s("Go", where and where.name or objective(e, item))
end
-- <<< offers
KIND.have.holds = function(c)
	local have, of = carryProgress(c)
	return have == of
end
KIND.sent.holds = sentHeld
for _, k in ipairs(HOUSE_KINDS) do
	KIND[k].holds = function(c) return fulfilled(k, c, houseOf[k].progress(c)) end
end
-- Name the errand for its house receipt and clear its last failure before retrying.
function E.Pressing(e)
	WC.Trade.By(e.id)
	if e.failed then
		e.failed = nil
		E.Changed()
	end
end

-- an item bought by any of our buy presses, counted once: toward the errand whose
-- press bought it, the rest toward the others wanting it in list order (two plans'
-- steps for one item were both ticked by one purchase, 2026-11-26)
local Bought = WC.Module("ErrandsBought")
function Bought:Enable()
	self:On("AH_LISTING_TAKEN", function(receipt)
		if not WowCompanionErrandsDB then return end
		local changed
		for _, e in ipairs(E.List()) do
			local c = e.done.bid
			if c and not c.got and c.item == receipt.id and c.auction == receipt.auction and
				(receipt.total == c.amount or receipt.ev == "bought" and receipt.total <= c.amount) then
				c.got, changed = true, true
			end
		end
		if changed then sweep(); E.Changed() end
	end)
	self:On("AH_BOUGHT", function(id, n, by)
		if not WowCompanionErrandsDB then return end
		local list, first = {}, nil
		for _, e in ipairs(E.List()) do
			local b = e.done.bought
			if b and (b.item == id or (b.items and tContains(b.items, id))) then
				if e.id == by then first = e else list[#list + 1] = e end
			end
		end
		if first then table.insert(list, 1, first) end
		for _, e in ipairs(list) do
			if n <= 0 then break end
			local b = e.done.bought
			if b.items then
				if not b.got[id] then b.got[id] = true; n = n - 1 end
			else
				local take = math.min(n, b.count - (b.got or 0))
				if take > 0 then b.got = (b.got or 0) + take; n = n - take end
			end
		end
		sweep()
		-- what the house holds now, for the errand whose buy it was
		local e = by and E.Get(by)
		if e then E.Reread(e) end
		E.Changed()
	end)
	-- Credit a receipt once, to its presser first and then to orders on identical terms.
	self:On("AUCTION_POSTED", function(receipt)
		if not WowCompanionErrandsDB then return end
		local list, n = {}, receipt.units
		for _, e in ipairs(E.List()) do
			local c = e.done.posted
			if c and c.item == receipt.id and c.each == receipt.each and c.length == receipt.length and c.bid == receipt.bid then
				if e.id == receipt.by then table.insert(list, 1, e) else list[#list + 1] = e end
			end
		end
		for _, e in ipairs(list) do
			if n <= 0 then break end
			local c = e.done.posted
			local take = math.min(n, c.count - (c.got or 0))
			if take > 0 then c.got = (c.got or 0) + take; n = n - take end
		end
		sweep()
		E.Changed()
	end)
	-- a listing off the house (Trade's AH_GONE: cancelled, expired or unlisted): had by every open errand
	-- naming it
	self:On("AH_GONE", function(auction)
		if not WowCompanionErrandsDB then return end
		for _, e in ipairs(E.List()) do
			local c = e.done.cancelled
			if c and tContains(c.auctions, auction) then c.got[auction] = true end
		end
		sweep()
		E.Changed()
	end)
	-- an errand's press failed: why, kept on the errand, and the house read again for it
	self:On("AH_PRESS_FAILED", function(by, why)
		local e = WowCompanionErrandsDB and by and E.Get(by)
		if not e or e.doneAt then return end
		E.Failed(e, why)
		E.Reread(e)
		E.Changed()
	end)
	self:On("MARKET_SCAN", function()
		if not WowCompanionErrandsDB then return end
		sweep()
		E.Changed()
	end)
	-- a mail sent (Mail.lua): its units and money counted once, toward the open errands sending to that
	-- name in list order (one send never ticks two errands' same items, as one purchase never does)
	self:On("MAIL_SENT", function(s)
		if not WowCompanionErrandsDB or type(s) ~= "table" or not s.to then return end
		local to = s.to:lower()
		local left, money = {}, s.money or 0
		for id, n in pairs(s.items or {}) do left[id] = n end
		local list = E.List()
		for i, e in ipairs(list) do
			if e.id == s.by then table.remove(list, i); table.insert(list, 1, e); break end
		end
		for _, e in ipairs(list) do
			local c = e.done.sent
			if c and c.to:lower() == to then
				for id, want in pairs(c.items or {}) do
					local take = math.min(left[id] or 0, want - (c.got[id] or 0))
					if take > 0 then c.got[id], left[id] = (c.got[id] or 0) + take, left[id] - take end
				end
				local takeMoney = math.min(money, (c.money or 0) - (c.gotMoney or 0))
				if takeMoney > 0 then c.gotMoney, money = (c.gotMoney or 0) + takeMoney, money - takeMoney end
			end
		end
		sweep()
		E.Changed()
	end)
end

WC.Provide("errands", "Errands", {
	list = function() return E.List() end,
	get = function(id) return E.Get(id) end,
	plan = function(name) return E.Plan(name) end,
	state = function(e) return E.State(e) end,
	where = function(e) return E.Where(e) end,
	measured = function(id) return E.Measured(id) end,
	aim = function(e) return E.Aim(e) end,
	add = function(spec) return E.Add(spec) end,
	following = function() return E.Following() end,
	currentStep = function(plan, openOnly) return E.CurrentStep(plan, openOnly) end,
}, { rank = 10 })

-- the agents' view of the list, in the context export
WC.Export.Section("errands", function(line)
	line("-- the player's errands, newest first: WC.Errands.Add/Remove/Edit (rules)")
	local open = E.List()
	if #open == 0 then line("none") end
	for _, e in ipairs(open) do
		local kinds = {}
		for k in pairs(e.done or {}) do kinds[#kinds + 1] = k end
		table.sort(kinds)
		local p, at = E.Where(e), ""
		if e.place and e.place.nearest then at = " @nearest " .. e.place.nearest .. (e.place.line and (":" .. e.place.line) or "") end
		if p then at = at .. (" @%d %.1f,%.1f"):format(p.map, p.x, p.y) end
		local failed = e.failed and ("  FAILED %s: %s"):format(date("%H:%M", e.failed.at), e.failed.why) or ""
		local p = E.Progress(e)
		local got = p and (" %d/%d"):format(p.got, p.of) or ""
		line(("%d: %s%s  [done: %s%s]%s"):format(e.id, e.text, at, table.concat(kinds, ", "), got, failed))
	end
end)
