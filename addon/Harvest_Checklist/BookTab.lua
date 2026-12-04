-- The Compendium tab in the Companion window: what Harvest saw, browsed as lists (Book.lua's
-- rules; the player, 2026-12-04: "nearby vendors, their ranges, what they sell, etc", "just
-- needs to be nice and browsable", "the map should go to what you're looking at"). A row of
-- views along the top, one per list (Vendors, Trainers, Quest givers, Services, Creatures,
-- Objects: B.KINDS; a view with nothing in it dimmed), each one list down the left
-- (WC.Style.ListPage): what was seen on the player's map, nearest first (Creatures in sections
-- that open and close by the reaction last read: hostile, neutral, friendly, the game's own three
-- in its colours, and those none was read of), then, under
-- "Other zones", every other zone where some was seen as a heading that opens and closes (cross,
-- a click), as the Loot tab's zones do, and last "Place not recorded" (what an older recorder read
-- with no map: every entry the journal holds is in its list). A row says what the thing is, not
-- only its name, clause by clause while it fits a row: a vendor's wares by kind, a trainer's
-- lessons, a giver's quests as they stand for this character (the game's own yellow "!" for one it
-- offers this character, "?" for one ready to hand in there; "quests not read" exactly when its
-- dot says so), the service an NPC or a mailbox gives, a creature's levels and kills, a node or a
-- container named by what it gave most; the game's own unread dot when a visit would read
-- something its records leave unread (Book's gaps: an unread or partly read shop, lessons read
-- with a filter on, quests never read, a place never recorded).
-- The order is taken when the tab shows, the view or the player's map changes, once the journal is
-- read and the places of the rows here are found (asked of the places, never of a count kept
-- beside them), and, while nobody's thumb is on the list (the window without the controller's
-- focus, the pointer off it), at every draw; never because a record came or a place was solved
-- again. A record of a listed creature marks its place stale; a row of the view shown solves it
-- again in the background, at most once a draw: the old place answers until the new one replaces
-- it, so a live record never blanks the list or moves its rows (the critique's second round,
-- 2026-12-04). A thing new to the list goes after the held order; when rows move under the cursor
-- (a new one above it), the cursor follows its entry.
-- The chosen entry's details beside it as a ledger (Style.Ledger): its name, what it is and where
-- (a spot's yards, an area's near and far edges, where it roams), a map at the head's right, then
-- what it sells (its prices in coin, currencies and items), teaches, offers and takes, the
-- services it gave, its drops (WoW Companion: Loot's tallies, when loaded), what an object gave,
-- the zones it was seen in; the view's own section first, then what a visit would still tell
-- ("Still to learn": what the row's dot means). The ledger
-- scrolls, and the controller's cursor goes into it: cross on an entry puts Blizzard's cursor on
-- its first row, each row a stop with its item's, spell's or quest's tooltip, the ledger scrolling
-- a row at a time as the cursor reaches its edge; circle or the d-pad's left is back to the entry
-- (pad.circle while the cursor is in the details, as Explore's circle is back to its map); cross
-- on a row does that row's job where it has one ("Seen in" a zone: that zone on the map; a gap:
-- aim at the thing); the foot says what cross and circle do where the cursor is (pad.prompts).
-- Left and right change views only from the list.
-- The map goes to what the cursor is on: the chosen thing's place and the player (never enlarged
-- past the art's own pixels), the other rows' spots dim pins and those known only to an area faint
-- discs where they fall, the chosen one lit with where it may stand (an area's gold disc, where it
-- roams in blue), and the player's arrow; a thing of another zone shows that zone whole. Whether
-- a page has a map is laid by the page as it draws (lay), none on a narrow pane or an empty view.
-- A heading's page is its overview: its zone (or, for a section, the player's) across the pane,
-- every thing under it a pin, and how many. A fresh look lights the first thing, never a heading.
-- Square (the page's button) aims the one aim (WC.Aim, shared with Explore and Loot) at the chosen
-- thing's nearest spot, or, known only to an area, at the nearest point of the area's edge (a
-- place it may stand, never an area's middle); the aim lets go when the player reaches it (a window
-- of it, a kill, a loot; inside an aimed area) or the area becomes a spot. Only Harvest's records:
-- nothing of a database (the player: "leave db out in first pass"); a creature stands where
-- T.Places puts it with no database spawn, an object where its openings' reaches overlap
-- (B.ObjectSpots: one mailbox opened from 22 points is one pin). The order and the words say one
-- distance (B.Distance, B.Place's). Drawn only while shown; a record redraws the list only when it
-- is of the view shown.
if not (WC.Companion and WC.Companion.AddTab) then return end

local C = HarvestChecklist
local B, T = C.Book, C.QuestionRules
local S = WC.Style
local LIST, HEAD = 250, 30
local HEAD_H, HEAD_TALL, HEAD_LOW = 118, 72, 46 -- the details' head: name, what, where, the map beside; with
                        -- no map, the three lines alone; on a low pane, the name over where it stands
local LOW = 300         -- a details pane lower than this is low: its head is HEAD_LOW, so two rows fit under it
local NARROW = 400      -- a details pane narrower than this has no map in its head: its words take the width
local MAP_W = 230       -- the head's map at most this wide (and at most ASIDE of the details')
local ASIDE = 0.45
local MARGIN = 40       -- yards round the player and the list's things that the map shows
local ROW_LINE = 36     -- letters a row's second line holds at the list's width
local PIN, DIM_PIN, ARROW = 16, 10, 18
local NO_ICON, COIN_ICON = 134400, 133784
local QUEST_ICON = [[Interface\GossipFrame\AvailableQuestIcon]] -- the game's yellow "!": a quest to take
local READY_ICON = [[Interface\GossipFrame\ActiveQuestIcon]]    -- its yellow "?": one to hand in
local MARK = "communities-icon-notification" -- the game's own unread dot (the Communities list's): a visit would read more
local LIT_ROW = [[Interface\QuestFrame\UI-QuestTitleHighlight]] -- a detail row under the cursor, as a hovered row
local DISC = [[Interface\CharacterFrame\TempPortraitAlphaMask]] -- a white disc (Blizzard's portrait mask)
local AREA = { 0.95, 0.8, 0.45, 0.22 } -- where a creature may stand: Explore's colours
local ROAM = { 0.55, 0.75, 1, 0.16 } -- where it roams
local FAINT = { 0.95, 0.8, 0.45, 0.07 } -- the list's other things known only to an area
-- each list's pin, the map's own icons (Explore's PINS)
local ATLAS = { vendor = "crosshair_buy_32", trainer = "crosshair_trainer_32", giver = "questnormal",
	service = "chatballon", creature = "vignettekill", object = "vignetteloot" }
local NODES = { [182] = "professions_tracking_herb", [186] = "professions_tracking_ore" }
local NODE_WORDS = { [182] = "Herb", [186] = "Ore" }
local REACTION = { "hated", "hostile", "unfriendly", "neutral", "friendly", "honored", "revered", "exalted" }
local CLASS = { elite = "elite", rare = "rare", rareelite = "rare elite", worldboss = "boss", minus = "weak" }
-- the game's interaction windows by the name Harvest writes (Units.lua), in words
local SERVICE = { banker = "Banker", taxiNode = "Flight master", binder = "Innkeeper", mailInfo = "Mailbox",
	auctioneer = "Auctioneer", stableMaster = "Stable master", battleMaster = "Battlemaster", guildBanker = "Guild bank",
	registrar = "Guild registrar", petitionVendor = "Charters", guildTabardVendor = "Guild tabards",
	talentMaster = "Talents", spiritHealer = "Spirit healer", areaSpiritHealer = "Spirit healer",
	transmogrifier = "Transmogrifier", characterBanker = "Banker", accountBanker = "Warband bank" }
-- what fills an empty list, by its key
local FILL = { vendor = "Open a vendor's shop and it appears here.", trainer = "Open a trainer's lessons and it appears here.",
	giver = "Talk to a quest giver and it appears here.", service = "Use a banker, flight master, innkeeper or mailbox and it appears here.",
	creature = "Creatures you see appear here.", object = "Herbs, ore and containers you open appear here." }
-- Creatures' sections, by the reaction last read (Book's B.Standing), named in the game's colours
local GROUPS = { { key = "hostile", name = "|cffff2020Hostile|r" }, { key = "neutral", name = "|cffffff00Neutral|r" },
	{ key = "friendly", name = "|cff20ff20Friendly|r" }, { key = "unread", name = "Reaction not read" } }
-- the records that say the player reached a thing: the aim at it lets go
local REACHED = { dialog = true, vendor = true, trainer = true, offer = true, handin = true, kill = true, loot = true }
local hidden = issecretvalue or function() return false end

local book = B.Facts()
local version = 0           -- counts every change of what Harvest saw
local changed = {}          -- entry key -> true: changed since the details were drawn
local listDirty = true      -- a record of the view shown came since the list was drawn
local function keyOf(e) return (e.npc and "npc:" .. e.npc) or "object:" .. e.object end
local kind = 1               -- the view shown (B.KINDS')

-- Where entry e stands on map: T.Places' answer for a creature, its spots (B.ObjectSpots) for an
-- object; nil when it has none there. A creature's is solved once, kept, and solved again when a
-- record of it comes and a row asks, a few milliseconds a draw (stale until then: the old place
-- answers). One never solved is queued and solved a few milliseconds a frame (BUDGET: the first
-- solves of a crowded map's creatures took 420 ms in Lua 5.1 on Orgrimmar's journal, 2026-12-04;
-- once solved, 6 ms), never at once on the cursor's path: placeOf(e, map) queues it and says it is
-- pending (nil, true). Whether something is being found is asked of places, the one truth (a
-- count kept beside them leaked when a place was solved outside the queue: five views said
-- "finding" for the rest of the session, the critique's fourth round).
local BUDGET = 4 -- milliseconds a frame
local MOVED = 10             -- yards the player walks before the distances are drawn again (and the order retaken)
local places, stale, placeKeys = {}, {}, {} -- npc:map -> T.Places' answer (false: none); -> true: stale; npc -> { key, ... }
-- The queue: two counters, head and tail (never a length asked of a table with holes: Lua 5.1's
-- # of one emptied from its head can be 0, which dropped what was left, the critique's third
-- round). queued[key] is cleared in the one place an entry leaves it.
local queue, qHead, qTail, queued = {}, 1, 0, {}
local function enqueue(e, map, key)
	if queued[key] then return end
	queued[key] = true
	qTail = qTail + 1
	queue[qTail] = { e = e, map = map, key = key }
end

-- A record redraws the list only when what a row of it would say changed (the critique's fifth
-- round: 9,980 of 10,434 unit records of a listed creature changed nothing its row says, and each
-- drew the whole list): rowSaid holds each entry's rows' words as last drawn, and a record of an
-- entry is asked for its rows' words again (rowSaying, below the row rules); a place of it shown
-- goes stale and is solved again at the next tick, and draws only when it came out different.
local rowSaid = {}           -- entry key -> its rows' words as last drawn
local rowSaying              -- fn(e): its rows' words now (set below the row rules)
local restale = {}           -- npc:map key -> { e, map, key }: a stale place a row shown asks for
C.OnRecord(function(rec, time, character)
	local side, id = B.Add(book, rec, time, character)
	if not side then return end
	version = version + 1
	local key = side .. ":" .. id
	changed[key] = true
	local e = side == "npc" and book.npcs[id] or book.objects[id]
	if e and B.KINDS[kind].of(e) and (rowSaid[key] == nil or rowSaid[key] ~= rowSaying(e)) then listDirty = true end
	if side == "npc" then
		for _, pk in ipairs(placeKeys[id] or {}) do
			stale[pk] = true
			if rowSaid[key] then restale[pk] = { e = e, map = tonumber(pk:match(":(%-?%d+)$")), key = pk } end
		end
	end
	if REACHED[rec.kind] and WC.Aim.Holds("compendium", key) then WC.Aim.Release("compendium") end
end)

-- The solver: one creature's place at a time (a job), T.Places run in a coroutine that yields
-- after any life or sighting once the slice's BUDGET is spent, so no first solve takes more than
-- a slice of a frame however much of a creature the journal holds (the guards' took 100 ms at once
-- on Orgrimmar's journal, the critique's fourth round). The job in hand finishes first, whoever
-- resumes it: the queue of places never solved, a slice each frame (solve), or the stale ones rows
-- of the view shown asked for, a slice each draw (resolve: never each frame, since in a crowd
-- records keep coming). Both share one slice a frame (the page's OnUpdate counts the frames). A
-- place's staleness is taken as its job starts, so a record during the job marks it stale again.
local job          -- { q = { e, map, key }, co }
local sliceStart, sliceFrame, frameNo = 0, -1, 0
local function pace()
	if debugprofilestop() - sliceStart >= BUDGET then coroutine.yield() end
end
-- two of T.Places' answers the same: the same spots, areas and patches, in order
local function circles(a, b)
	if (a == nil) ~= (b == nil) then return false end
	if not a then return true end
	if #a ~= #b then return false end
	for i, p in ipairs(a) do
		local o = b[i]
		if p.x ~= o.x or p.y ~= o.y or p.r ~= o.r then return false end
	end
	return true
end
local function same(a, b)
	if not a or not b then return a == b end
	return circles(a.spots, b.spots) and circles(a.areas, b.areas) and circles(a.patches, b.patches) and a.moved == b.moved
end
-- a place solved: true when it is new or came out different (a row's words may change with it)
local function store(q, p)
	if #p.spots == 0 and #p.areas == 0 and not p.patches then p = false end
	C.BookSolves = C.BookSolves + 1
	local was = places[q.key]
	if was == nil then
		local ks = placeKeys[q.e.npc] or {}
		placeKeys[q.e.npc] = ks
		ks[#ks + 1] = q.key
	elseif same(was, p) then
		return false
	end
	places[q.key] = p
	changed[keyOf(q.e)] = true -- its details again, with where it stands
	return true
end
-- jobs from nextItem() (nil: none left) until the slice is spent; true when one finished
local function work(nextItem)
	if sliceFrame ~= frameNo then sliceFrame, sliceStart = frameNo, debugprofilestop() end
	local any = false
	while debugprofilestop() - sliceStart < BUDGET do
		if not job then
			local q = nextItem()
			if not q then return any end
			local m = C.Map(q.map)
			if m then
				stale[q.key] = nil
				job = { q = q, co = coroutine.create(function() return T.Places(C.Facts(), q.map, m, q.e.npc, nil, pace) end) }
			elseif places[q.key] == nil then
				places[q.key] = false
			end
		end
		if job then
			local ok, p = coroutine.resume(job.co)
			if not ok then
				job = nil
				geterrorhandler()(p)
			elseif coroutine.status(job.co) == "dead" then
				any = store(job.q, p) or any
				job = nil
			end
		end
	end
	return any
end
-- the stale places rows of the view shown asked for (restale, above), the old place answering meanwhile
-- an object's spots on a map, made again only when its points there grew
local objectSpots = {} -- object:map -> { n, place }
local function placeOf(e, map)
	local m = map and C.Map(map)
	if not m then return nil end
	if e.object then
		local pts = e.points[map]
		if not pts then return nil end
		local key = e.object .. ":" .. map
		local was = objectSpots[key]
		if was and was.n == #pts then return was.place end
		local yd = {}
		for i, p in ipairs(pts) do yd[i] = { x = p.x / 1000 * m.w, y = p.y / 1000 * m.h } end
		local place = { spots = B.ObjectSpots(yd, T.WINDOW, C.Grid.Region), areas = {} }
		objectSpots[key] = { n = #pts, place = place }
		return place
	end
	local key = e.npc .. ":" .. map
	local p = places[key]
	if p == nil then
		enqueue(e, map, key)
		return nil, true
	elseif stale[key] then
		restale[key] = { e = e, map = map, key = key }
		return p or nil, false, true
	end
	return p or nil
end
-- the stale places asked for, a slice of solving (once a draw); true when one finished
local function resolve()
	return work(function()
		for key, q in pairs(restale) do
			restale[key] = nil
			if stale[key] then return q end
		end
		return nil
	end)
end
-- the queue of places never solved, a slice of solving a frame; true when one finished
local function solve()
	return work(function()
		while qHead <= qTail do
			local q = queue[qHead]
			queue[qHead] = nil
			qHead = qHead + 1
			queued[q.key] = nil
			if places[q.key] == nil then return q end
		end
		queue, qHead, qTail = {}, 1, 0
		return nil
	end)
end
C.BookSolves = 0 -- places solved in all (the window test counts them while records churn)
-- whether a place asked for is still unknown: the journal still being read, the job in hand on
-- one never solved, or a queued one unsolved
function C.BookFinding()
	if not C.Ready() then return true end
	if job and places[job.q.key] == nil then return true end
	for i = qHead, qTail do
		if places[queue[i].key] == nil then return true end
	end
	-- a place a row shown asked for again, its record newer than its answer
	for key in pairs(restale) do
		if stale[key] then return true end
	end
	return false
end
function C.BookView() return kind end
function C.BookFacts() return book end

-- the names the page asked the game for: an answer for one of them redraws the page
local askedItems, askedQuests = {}, {}
-- an item's name in its quality's colour; nil while the game has not sent it (asked for, once)
local function itemName(id)
	local name = C_Item.GetItemNameByID(id)
	if not name then
		if not askedItems[id] then
			askedItems[id] = true
			C_Item.RequestLoadItemDataByID(id)
		end
		return nil
	end
	local colour = ITEM_QUALITY_COLORS[C_Item.GetItemQualityByID(id) or 1]
	return colour and (colour.hex .. name .. "|r") or name
end
local function questTitle(q)
	local title = C_QuestLog.GetTitleForQuestID(q)
	if title then return title end
	if not askedQuests[q] then
		askedQuests[q] = true
		if C_QuestLog.RequestLoadQuestByID then C_QuestLog.RequestLoadQuestByID(q) end
	end
	return nil
end

local function me() return HarvestCharacterDB and HarvestCharacterDB.id or "?" end

-- the quests a giver's records name, in order
local function questsOf(e)
	local qs, out = {}, {}
	for q in pairs(e.offers) do qs[q] = true end
	for q in pairs(e.handins) do qs[q] = true end
	for q in pairs(qs) do out[#out + 1] = q end
	table.sort(out)
	return out
end

-- an object by what its records say it is (the game names no object by its ID, and Harvest
-- journals IDs and numbers only): a service, a giver by its first quest's title, a gathering node
-- or a container by what it gave most (its kind beside it), else the kind of window it opened
local function best(e)
	local item, most
	for i, n in pairs(e.gave) do
		if not most or n > most or (n == most and i < item) then item, most = i, n end
	end
	return item
end
local function nameOf(e, what)
	if e.npc then return C.NpcName(e.npc) end
	if what and SERVICE[what] then return SERVICE[what] end
	local services = B.Services(e)
	if services[1] then return SERVICE[services[1]] or "Service" end
	if next(e.offers) or next(e.handins) then
		for _, q in ipairs(questsOf(e)) do
			local title = questTitle(q)
			if title then return title end
		end
		return "Something with a quest"
	end
	if e.gather or next(e.gave) then
		local item = best(e)
		local name = item and C_Item.GetItemNameByID(item)
		if not name and item then itemName(item) end
		local what = e.gather and NODE_WORDS[e.gather] or "Container"
		return name and ("%s (%s)"):format(name, what:lower()) or what
	end
	if e.windows.text then return "Something to read" end
	return "Object"
end

local function zoneName(map)
	local info = map and C_Map.GetMapInfo(map)
	return info and info.name or "Unknown place"
end

-- the map the entry was last recorded on
local function lastMap(e)
	local at, when
	for map, t in pairs(e.maps) do
		if not when or t > when then at, when = map, t end
	end
	return at
end

-- the player's map and place on it in yards (nil while the game hides it)
local function player()
	local map = C_Map.GetBestMapForUnit("player")
	if not map or hidden(map) then return nil end
	local m = C.Map(map)
	local pos = m and C_Map.GetPlayerMapPosition(map, "player")
	if not pos or hidden(pos.x) or hidden(pos.y) then return map end
	return map, pos.x * m.w, pos.y * m.h
end

local function yards(d) return ("%d yd"):format(math.floor(d + 0.5)) end
local function day(t)
	if not (t and t > 0) then return "" end
	return date("%b ", t) .. tonumber(date("%d", t))
end
local function money(copper) return C_CurrencyInfo.GetCoinTextureString(math.floor(copper + 0.5)) end
local function pct(x) return x >= 0.1 and ("%.0f%%"):format(100 * x) or ("%.1f%%"):format(100 * x) end
local function join(parts, sep)
	local out = {}
	for _, p in pairs(parts) do if p and p ~= "" then out[#out + 1] = p end end
	return table.concat(out, sep or " · ")
end
local function plural(n, one, many) return n == 1 and ("1 " .. one) or ("%d %s"):format(n, many) end

local function levels(e)
	if not e.level then return nil end
	return e.level.lo == e.level.hi and ("level %d"):format(e.level.lo) or ("level %d-%d"):format(e.level.lo, e.level.hi)
end

-- where it stands from the player, short (a row) or whole (the head); mapped: the head has the map
-- beside it, so its gold circle and blue patches may be named (a narrow pane has none)
local function whereWords(placed, x, y, whole, mapped)
	local k, near, far = B.Place(placed, x, y)
	if k == "spot" then
		if not near then return whole and "Its spot is known" or "spot known" end
		return whole and ("%s away"):format(yards(near)) or yards(near)
	elseif k == "area" then
		if not near then return whole and (mapped and "Somewhere in the gold circle" or "Somewhere in an area seen") or "somewhere near" end
		if near < 0.5 then
			return whole and ((mapped and "Inside the gold circle, within %d yd" or "Inside its area, within %d yd")):format(math.floor(far + 0.5))
				or ("within %s"):format(yards(far))
		end
		return whole and ("%d-%d yd away%s"):format(math.floor(near + 0.5), math.floor(far + 0.5), mapped and ", in the gold circle" or "")
			or ("%d-%d yd"):format(math.floor(near + 0.5), math.floor(far + 0.5))
	elseif k == "roams" then
		if not near then return whole and (mapped and "Roams the blue patches" or "Roams") or "roams" end
		return whole and (mapped and ("Roams the blue patches, %s away") or ("Roams, the nearest seen %s away")):format(yards(near))
			or ("roams, %s"):format(yards(near))
	end
	return whole and "Its spot is not known yet" or "spot not known"
end

-- a vendor's wares in a few words: how many, and the kind most of them are (the item class)
local function wares(e)
	if not e.vendor then return "wares not read" end
	local n, kinds, order2 = #e.vendor.rows, {}, {}
	if n == 0 then return e.vendor.whole and "sells nothing" or "wares not read" end
	for _, r in ipairs(e.vendor.rows) do
		local _, class = C_Item.GetItemInfoInstant(r.item)
		if class then
			if not kinds[class] then order2[#order2 + 1] = class end
			kinds[class] = (kinds[class] or 0) + 1
		end
	end
	table.sort(order2, function(a, b) if kinds[a] ~= kinds[b] then return kinds[a] > kinds[b] end return a < b end)
	local head = plural(n, "ware", "wares")
	if #order2 == 0 then return head end
	-- the commonest kind with its own count: "30 wares, 12 Consumable", never "30 wares: Consumable"
	return ("%s, %d %s"):format(head, kinds[order2[1]], order2[1])
end

-- A quest at giver e as it stands for this character, from the game's live log and the records:
-- "done" (turned in); "ready" (complete in the log, and this giver takes it: B.Takes); "log" (in the log,
-- or complete but for another giver); "offered" (this character's own list of e offered it);
-- "theirs" (another of the player's characters' list did); "takes" (e takes it, nothing else known)
local function questState(e, q)
	if C_QuestLog.IsQuestFlaggedCompleted(q) then return "done" end
	if C_QuestLog.ReadyForTurnIn and C_QuestLog.ReadyForTurnIn(q) then return B.Takes(e, q) and "ready" or "log" end
	if C_QuestLog.IsOnQuest and C_QuestLog.IsOnQuest(q) then return "log" end
	if B.OfferedTo(e, q, me()) then return "offered" end
	for _, state in pairs(e.offers[q] or {}) do
		if state == "offer" then return "theirs" end
	end
	return "takes"
end
local ICONS = { offered = QUEST_ICON, ready = READY_ICON } -- by a quest's state; none for the rest
local QUEST_WORDS = { done = "turned in", ready = "ready to hand in", log = "in your log", offered = "offered to you",
	theirs = "offered to an alt", takes = "hand-in here" }
-- a giver's page leads with what to do there: hand in, then take, then the rest; turned in last,
-- the newest first
local QUEST_ORDER = { ready = 1, offered = 2, log = 3, theirs = 4, takes = 5, done = 6 }
-- what a giver holds for this character: how many it offers, are ready there, were turned in
local function questCounts(e)
	local n = { offered = 0, ready = 0, done = 0 }
	for _, q in ipairs(questsOf(e)) do
		local s = questState(e, q)
		if n[s] then n[s] = n[s] + 1 end
	end
	return n
end
-- a giver's row's words: what the icons do not say (they say what to take and to hand in), asked
-- of the same fact as its gap (e.read: a list of its quests read), so a row never denies its mark;
-- "none to take" is of the day this character's list was read, never of now (quests open with
-- level and with other quests); what the icons show, the words count
local function quests(e)
	local n = questCounts(e)
	local done = n.done > 0 and ("%d turned in"):format(n.done) or nil
	if not e.read then return join({ "quests not read", done }, ", ") end
	-- the icons say there is something; the words say how much
	if n.offered > 0 or n.ready > 0 then
		return join({ n.ready > 0 and ("%d to hand in"):format(n.ready) or nil, n.offered > 0 and ("%d to take"):format(n.offered) or nil,
			done }, ", ")
	end
	local mine = e.read[me()]
	if mine then return join({ ("none to take %s"):format(day(mine)), done }, ", ") end
	-- read by another character, or in a session that named none ("?": no claim of whose)
	local last
	for _, t in pairs(e.read) do if not last or t > last then last = t end end
	return join({ (e.read["?"] and "read %s" or "alt read %s"):format(day(last)), done }, ", ")
end

-- what the row's second line says of the thing itself, by the list
local function says(e, k)
	if k == "vendor" then return wares(e) end
	if k == "trainer" then return plural(#e.trainer.rows, "lesson", "lessons") end
	if k == "giver" then return quests(e) end
	if k == "creature" then
		return join({ CLASS[e.class or ""], levels(e), e.kills > 0 and ("%d killed"):format(e.kills) or nil }, ", ")
	end
	if k == "object" then
		-- its name says what it gave most: the line, how many more kinds and how often it was opened
		local others = -1
		for _ in pairs(e.gave) do others = others + 1 end
		return join({ others > 0 and plural(others, "more item", "more items") or nil,
			e.opened == 1 and "opened once" or ("opened %d times"):format(e.opened) }, ", ")
	end
	return ""
end

-- The rows of the list. Each { key, e?, name, line, map, what? (a service row's), group? (a
-- creature's section), mark, placed, pending, dist }, a heading { key, zone (its map) or section (a group's key),
-- name, line, n }. A service is a row per service a thing gave.
local function rowsOf(k, e, map, here, px, py)
	local placed, pending, old
	if here then placed, pending, old = placeOf(e, map) end
	local where = here and (pending and "" or whereWords(placed, px, py)) or nil
	local mark = #B.Gaps(e) > 0
	if k.key == "service" then
		local out = {}
		for _, what in ipairs(B.Services(e)) do
			out[#out + 1] = { key = keyOf(e) .. ":" .. what, e = e, what = what, name = SERVICE[what] or what, map = map, mark = mark,
				line = join({ e.npc and nameOf(e) or nil, where }), placed = placed, pending = pending, old = old }
		end
		return out
	end
	local q = k.key == "giver" and questCounts(e) or nil
	-- what a row holds (ROW_LINE letters): where it stands, then what it is clause by clause, each
	-- only while it fits ("30 wares, 12 Consumable" keeps "30 wares"), never one cut
	local said = ""
	for clause in (says(e, k.key) .. ", "):gmatch("(.-), ") do
		local try = said == "" and clause or (said .. ", " .. clause)
		local whole = join({ where, try })
		if clause ~= "" and (#whole:gsub("[\128-\191]", "") <= ROW_LINE or join({ where, said }) == "") then said = try end
	end
	local line = join({ where, said })
	return { { key = keyOf(e), e = e, name = nameOf(e), map = map, mark = mark, line = line, placed = placed,
		pending = pending, old = old, offered = q and q.offered > 0, ready = q and q.ready > 0 } }
end

local opened = {}            -- uiMapID -> true: another zone's heading opened
local closed = {}            -- a section's key -> true: closed
local order                  -- { kind, map, rank = { key -> n } }: the order held
local fresh = true           -- the order is to be taken anew: the tab shown, the view changed
local inDetails = false      -- the controller's cursor is in the details

local function window() return WC.Companion.window and WC.Companion.window() end
-- whether a thumb is on the list: the window has the controller's focus, or the pointer is over it
local function held()
	local w = window()
	if not w then return false end
	if WC.Mouse() then return w.IsMouseOver ~= nil and w:IsMouseOver() end
	return WC.IsFocused(w)
end

local function byRank(rank)
	return function(a, b)
		local ra, rb = rank[a.key], rank[b.key]
		if (ra ~= nil) ~= (rb ~= nil) then return ra ~= nil end
		if ra and ra ~= rb then return ra < rb end
		if a.name ~= b.name then return a.name < b.name end
		return a.key < b.key
	end
end
local function byDistance(a, b)
	if (a.dist ~= nil) ~= (b.dist ~= nil) then return a.dist ~= nil end
	if a.dist and a.dist ~= b.dist then return a.dist < b.dist end
	if a.name ~= b.name then return a.name < b.name end
	return a.key < b.key
end

-- The list: returns rows, the player's map, whether its places are being found (no order yet),
-- and whether an order was taken anew for a fresh look (the cursor then goes to the nearest)
local drawnMap, drawnX, drawnY, drawnW, drawnH -- what the list was drawn at: the player's map and place, the details' size
-- what an entry's rows say, as one text (rowSaid's): its section, the zone it falls under, and
-- each row's name, line and marks; rs nil for an entry under a closed zone's heading
local function sig(e, rs)
	local parts = { B.Standing(e) or "", tostring(lastMap(e)) }
	for _, r in ipairs(rs or {}) do
		parts[#parts + 1] = ("%s|%s|%s|%s|%s"):format(r.name or "", r.line or "", tostring(r.mark), tostring(r.offered), tostring(r.ready))
	end
	return table.concat(parts, "\n")
end
-- an entry's rows' words in the view shown, at the map and place the list was last drawn at, as
-- entries() makes them
rowSaying = function(e)
	local k, map = B.KINDS[kind], drawnMap
	if map and e.maps[map] then return sig(e, rowsOf(k, e, map, true, drawnX, drawnY)) end
	local at = lastMap(e)
	return sig(e, at and opened[at] and rowsOf(k, e, at, false) or nil)
end

local function entries()
	local k = B.KINDS[kind]
	local map, px, py = player()
	local here, zones, unplaced = {}, {}, { list = {}, n = 0 }
	local pending, old = not C.Ready(), false
	for _, e in ipairs(B.List(book, k.key)) do
		if map and e.maps[map] then
			local rs = rowsOf(k, e, map, true, px, py)
			rowSaid[keyOf(e)] = sig(e, rs)
			for _, r in ipairs(rs) do
				r.dist = B.Distance(r.placed, px, py)
				pending = pending or r.pending
				old = old or r.old
				here[#here + 1] = r
			end
		else
			rowSaid[keyOf(e)] = sig(e, nil)
			-- elsewhere: under its zone's heading; with no map on record (an older recorder's list), under
			-- "Place not recorded", so every entry the journal holds is in its list
			local at = lastMap(e)
			local z = at and (zones[at] or { map = at, list = {}, n = 0 }) or unplaced
			if at then zones[at] = z end
			z.list[#z.list + 1] = e
			z.n = z.n + (k.key == "service" and #B.Services(e) or 1)
		end
	end
	-- the order, a function of where the player stands: taken anew for a fresh look or another view
	-- or map, when the player has walked MOVED yards from where it was taken (never while the
	-- cursor is in the details: the cursor stays on its entry as rows move, drawn below), and at
	-- every draw while no thumb is on the list; records and places solved again never move rows
	-- under a thumb (the critique's fifth round: held for a whole look, 43 of 95 rows out of the
	-- order their words said after a 400 yd walk). Taken once the journal is read and the places of
	-- the rows here are found and current (pending, old: asked of the places, the one truth)
	local new = fresh or not order or order.kind ~= kind or order.map ~= map
	local walked = order and px and order.x and math.sqrt((px - order.x) ^ 2 + (py - order.y) ^ 2) >= MOVED
	local retake = new or not held() or (walked and not inDetails)
	local behind = pending or (retake and old)
	local waiting = new and behind
	local taken = false
	if retake and not behind then
		table.sort(here, byDistance)
		local rank = {}
		for i, r in ipairs(here) do rank[r.key] = i end
		taken = new and fresh
		order = { kind = kind, map = map, rank = rank, x = px, y = py }
		fresh = false
	end
	local out = {}
	if not waiting and order then
		table.sort(here, byRank(order.rank))
		if k.key == "creature" then
			for _, g in ipairs(GROUPS) do
				local rs = {}
				for _, r in ipairs(here) do
					if (B.Standing(r.e) or "unread") == g.key then rs[#rs + 1] = r end
				end
				if #rs > 0 then
					local key = "group:" .. g.key
					out[#out + 1] = { key = key, section = g.key, name = (closed[key] and "+ " or "- ") .. g.name,
						line = plural(#rs, "seen here", "seen here"), rows = rs, map = map }
					if not closed[key] then
						for _, r in ipairs(rs) do
							r.group = g.key
							out[#out + 1] = r
						end
					end
				end
			end
		else
			for _, r in ipairs(here) do out[#out + 1] = r end
		end
	end
	local zs = {}
	for _, z in pairs(zones) do
		z.name = zoneName(z.map)
		zs[#zs + 1] = z
	end
	table.sort(zs, function(a, b) if a.name ~= b.name then return a.name < b.name end return a.map < b.map end)
	for i, z in ipairs(zs) do
		out[#out + 1] = { key = "zone:" .. z.map, zone = z.map, name = (opened[z.map] and "- " or "+ ") .. z.name,
			line = plural(z.n, "seen there", "seen there"), first = i == 1, list = z.list, map = z.map }
		if opened[z.map] then
			local rs = {}
			for _, e in ipairs(z.list) do
				local ers = rowsOf(k, e, z.map, false)
				rowSaid[keyOf(e)] = sig(e, ers)
				for _, r in ipairs(ers) do rs[#rs + 1] = r end
			end
			table.sort(rs, function(a, b) if a.name ~= b.name then return a.name < b.name end return a.key < b.key end)
			for _, r in ipairs(rs) do
				r.name = "  " .. r.name
				out[#out + 1] = r
			end
		end
	end
	if unplaced.n > 0 then
		out[#out + 1] = { key = "none", none = true, name = (opened.none and "- " or "+ ") .. "Place not recorded",
			line = plural(unplaced.n, "listed", "listed"), list = unplaced.list }
		if opened.none then
			local rs = {}
			for _, e in ipairs(unplaced.list) do
				for _, r in ipairs(rowsOf(k, e, nil, false)) do rs[#rs + 1] = r end
			end
			table.sort(rs, function(a, b) if a.name ~= b.name then return a.name < b.name end return a.key < b.key end)
			for _, r in ipairs(rs) do
				r.name = "  " .. r.name
				out[#out + 1] = r
			end
		end
	end
	return out, map, waiting, taken
end

local page, list, content, detail, rows, ledger, views, empty, othersLabel
local mini, view, canvas, art, marks, mapNote -- the head's map: its frame, the view clipped, the canvas moved under it
local pins, discs = {}, {}
local arrow
local chosen, chosenRow      -- the chosen row's key and button
local shownRows = {}         -- the rows as drawn
local shownOn                -- the map as drawn: { map, m, CW, CH }
local showZone               -- a zone cross on a "Seen in" row put on the map, until the entry changes
local draw, drawChosen

-- The head's map: the zone round the player and the list's things, held still; every row's spot a
-- dim pin, every row known only to an area a faint disc, the chosen one lit
local function texture(pool, i, layer)
	local t = pool[i]
	if not t then
		t = marks:CreateTexture(nil, layer or "ARTWORK")
		pool[i] = t
	end
	t:Show()
	return t
end
local function hideFrom(pool, n) for i = n + 1, #pool do pool[i]:Hide() end end

local function drawArrow()
	local on = shownOn
	if not on then return arrow:Hide() end
	local pmap, ppx, ppy = player()
	if not (pmap == on.map and ppx) then return arrow:Hide() end
	arrow:ClearAllPoints()
	arrow:SetPoint("CENTER", canvas, "TOPLEFT", ppx / on.m.w * on.CW, -ppy / on.m.h * on.CH)
	local facing = GetPlayerFacing()
	arrow:SetRotation(facing and not hidden(facing) and facing or 0)
	arrow:Show()
end

local framed -- { map, box, VW, VH } as last laid (one state with shownOn: cleared together)
local function noMap()
	mini:Hide()
	shownOn, framed = nil, nil
	hideFrom(discs, 0)
	hideFrom(pins, 0)
	arrow:Hide()
end
-- Whether the page shown has a map, and where: { x, top, w, h } in the details, or nil for none.
-- One owner (the critique's fifth round: an empty view and the smallest window showed the last
-- page's map, as each caller decided again): each page lays it as it draws, and drawMap draws only
-- into what is laid
local laid
local function lay(box)
	laid = box
	if not box then return noMap() end
	mini:ClearAllPoints()
	mini:SetPoint("TOPLEFT", detail, "TOPLEFT", box.x, box.top)
	mini:SetSize(math.max(1, box.w), math.max(1, box.h))
end

-- the view of map that holds box (yards: x0, y0, x1, y1, or nil for the whole map), laid once
local function frame(map, box)
	local m = C.Map(map)
	local VW, VH = mini:GetWidth(), mini:GetHeight()
	if not m or VW < 10 or VH < 10 then return nil end
	local f = framed
	if f and f.map == map and f.VW == VW and f.VH == VH and ((not box and not f.box) or (box and f.box and box[1] == f.box[1]
		and box[2] == f.box[2] and box[3] == f.box[3] and box[4] == f.box[4])) then
		return shownOn
	end
	local layer = (not f or f.map ~= map) and art:Draw(map) or art.layer
	if not layer then return nil end
	local cx, cy, span
	-- never enlarged past the art's own pixels: at least the span the view shows at one art pixel a pixel
	local least = VW * m.w / layer.layerWidth
	if box then
		cx, cy = (box[1] + box[3]) / 2, (box[2] + box[4]) / 2
		span = math.max(least, box[3] - box[1], (box[4] - box[2]) * VW / VH)
	else
		cx, cy, span = m.w / 2, m.h / 2, m.w
	end
	local whole = math.min(VW / m.w, VH / m.h)
	local px = math.max(whole, VW / span)
	local scale = px * m.w / layer.layerWidth
	local CW, CH = layer.layerWidth * scale, layer.layerHeight * scale
	canvas:SetSize(CW, CH)
	art:Layout(scale)
	local ox, oy = VW / 2 - cx / m.w * CW, VH / 2 - cy / m.h * CH
	ox = CW <= VW and (VW - CW) / 2 or math.max(VW - CW, math.min(0, ox))
	oy = CH <= VH and (VH - CH) / 2 or math.max(VH - CH, math.min(0, oy))
	canvas:ClearAllPoints()
	canvas:SetPoint("TOPLEFT", view, "TOPLEFT", ox, -oy)
	art:Cull(-ox / CW, -oy / CH, (VW - ox) / CW, (VH - oy) / CH)
	framed = { map = map, box = box, VW = VW, VH = VH }
	shownOn = { map = map, m = m, CW = CW, CH = CH }
	return shownOn
end

-- the box of the player and the whole places of items on map (their spots and areas), whole
-- yards: for an entry, itself (the map goes to what the player looks at, the critique's fifth
-- round: the box of every row spanned 2,700 to 4,300 yd, a place 6 to 9 px across); for a
-- section's overview, all of its rows
local function boxOf(map, items)
	local pmap, px, py = player()
	local x0, y0, x1, y1
	local function take(x, y, r)
		x0, y0 = math.min(x0 or x - r, x - r), math.min(y0 or y - r, y - r)
		x1, y1 = math.max(x1 or x + r, x + r), math.max(y1 or y + r, y + r)
	end
	if pmap == map and px then take(px, py, MARGIN) end
	for _, r in ipairs(items) do
		if r.e and r.map == map and r.placed then
			for _, p in ipairs(r.placed.spots) do take(p.x, p.y, MARGIN) end
			for _, p in ipairs(r.placed.areas) do take(p.x, p.y, p.r) end
			for _, p in ipairs(r.placed.patches or {}) do take(p.x, p.y, p.r) end
		end
	end
	if not x0 then return nil end
	return { math.floor(x0), math.floor(y0), math.ceil(x1), math.ceil(y1) }
end

-- a heading's things on its map: { e, map, placed } (a zone's solved in the background, as rows)
local function headingItems(h)
	if h.rows then return h.rows end
	local out = {}
	for _, e in ipairs(h.list or {}) do out[#out + 1] = { e = e, map = h.zone, placed = h.zone and placeOf(e, h.zone) or nil } end
	return out
end
-- the map for the rows drawn and the chosen one: the player's zone round them, else the chosen's
-- zone; for a heading, its overview: its zone whole (a section: the player's, round its rows), its
-- things dim
local function drawMap(found)
	if not laid then return noMap() end
	local pmap = player()
	local heading = found and (found.zone or found.section or found.none)
	local items = heading and headingItems(found) or shownRows
	local map = showZone or (found and found.map) or pmap
	local box
	if heading then box = found.section and boxOf(map, items) or nil
	elseif map == pmap and not showZone then box = boxOf(map, found and found.e and { found } or {}) end
	local f = map and frame(map, box)
	if not f then return noMap() end
	mini:Show()
	local m = f.m
	local function at(x, y) return x / m.w * f.CW, y / m.h * f.CH end
	local nd, np = 0, 0
	local function disc(p, colour)
		nd = nd + 1
		local t = texture(discs, nd, "BORDER")
		t:SetTexture(DISC)
		t:SetVertexColor(unpack(colour))
		local x, y = at(p.x, p.y)
		local r = math.max(p.r / m.w * f.CW, 2)
		t:SetSize(2 * r, 2 * r)
		t:ClearAllPoints()
		t:SetPoint("CENTER", canvas, "TOPLEFT", x, -y)
	end
	local function pin(x, y, atlas, lit)
		np = np + 1
		local t = texture(pins, np, lit and "OVERLAY" or "ARTWORK")
		if WC.HasAtlas(atlas) then t:SetAtlas(atlas) else t:SetColorTexture(S.BRONZE_LIT[1], S.BRONZE_LIT[2], S.BRONZE_LIT[3], 0.95) end
		local size = lit and PIN or DIM_PIN
		t:SetSize(size, size)
		t:SetAlpha(lit and 1 or 0.55)
		t:ClearAllPoints()
		t:SetPoint("CENTER", canvas, "TOPLEFT", x, -y)
	end
	local function atlasOf(r) return (r.e.gather and NODES[r.e.gather]) or ATLAS[B.KINDS[kind].key] end
	-- the list's things on this map, dim, the chosen one apart
	for _, r in ipairs(items) do
		if r.e and r.map == map and r.placed and not (found and r.e == found.e) then
			for _, p in ipairs(r.placed.spots) do
				local x, y = at(p.x, p.y)
				pin(x, y, atlasOf(r), false)
			end
			if #r.placed.spots == 0 then
				for _, p in ipairs(r.placed.areas) do disc(p, FAINT) end
			end
		end
	end
	local placed = found and found.e and map and (found.map == map) and (found.placed or placeOf(found.e, map))
	if placed then
		for _, p in ipairs(placed.areas) do disc(p, AREA) end
		for _, p in ipairs(placed.patches or {}) do disc(p, ROAM) end
		for _, p in ipairs(placed.spots) do
			local x, y = at(p.x, p.y)
			pin(x, y, atlasOf(found), true)
		end
		if placed.patches then
			local p = placed.patches[1]
			local x, y = at(p.x, p.y - p.r)
			pin(x, y, atlasOf(found), true)
		end
	end
	hideFrom(discs, nd)
	hideFrom(pins, np)
	mapNote:SetText(showZone and S.GREY .. zoneName(showZone) .. "|r" or found and found.e and not placed and found.map == map and S.GREY .. "Its spot is not known yet|r"
		or heading and S.GREY .. zoneName(map) .. "|r" or "")
	drawArrow()
end

-- Where square aims for row r: its spots, nearest first; known only to an area (or where it roams),
-- the nearest point of the nearest one's edge from the player, a place it may stand (never the
-- middle), with the area to let go in; nil when there is nothing to aim at (no place, the player
-- off its map or already inside its area)
local function aimOf(r)
	local placed = r and r.e and r.map and (r.placed or placeOf(r.e, r.map))
	local m = r and r.map and C.Map(r.map)
	if not (placed and m) then return nil end
	local pmap, px, py = player()
	local name = (r.name:gsub("^%s+", ""))
	if #placed.spots > 0 then
		local pts = {}
		for _, p in ipairs(placed.spots) do
			pts[#pts + 1] = { map = r.map, x = p.x / m.w * 100, y = p.y / m.h * 100,
				d = (pmap == r.map and px) and (p.x - px) ^ 2 + (p.y - py) ^ 2 or 0 }
		end
		table.sort(pts, function(a, b) return a.d < b.d end)
		return pts
	end
	if pmap ~= r.map or not px then return nil end
	local nearest, edge
	for _, l in ipairs({ placed.areas, placed.patches or {} }) do
		for _, p in ipairs(l) do
			local d = math.sqrt((p.x - px) ^ 2 + (p.y - py) ^ 2) - p.r
			if not edge or d < edge then nearest, edge = p, d end
		end
	end
	if not nearest or edge <= 0 then return nil end
	local d = edge + nearest.r
	local x, y = nearest.x + (px - nearest.x) * nearest.r / d, nearest.y + (py - nearest.y) * nearest.r / d
	return { { map = r.map, x = x / m.w * 100, y = y / m.h * 100, label = ("%s: the edge of where it may stand"):format(name) } },
		{ map = r.map, x = nearest.x, y = nearest.y, r = nearest.r }
end
local aimedArea -- { key, map, x, y, r }: an area aimed at, let go once the player is inside it or it is a spot
local function aimAt(r)
	if not (r and r.e) then return end
	local pts, area = aimOf(r)
	if not pts then return end
	WC.Aim.Set("compendium", keyOf(r.e), pts, (r.name:gsub("^%s+", "")))
	aimedArea = area and { key = keyOf(r.e), e = r.e, map = area.map, x = area.x, y = area.y, r = area.r } or nil
end

-- The details: a ledger whose rows are the cursor's stops
local stops = {}   -- the buttons over the ledger's rows, reused
local nStops = 0
local detailStart = 1
local detailRows -- the rows drawn: index -> { stop, row }
local detailLast, detailTotal = 0, 0
local found      -- the chosen row as drawn (the lit one: the cursor's, else the first)
local cursorRow  -- the detail row under the controller's cursor

local function tooltip(stop)
	local r = stop.row
	if not (r and r.link) then return GameTooltip:Hide() end
	GameTooltip:SetOwner(stop, "ANCHOR_RIGHT")
	local l = r.link
	if l.item then GameTooltip:SetItemByID(l.item)
	elseif l.spell then GameTooltip:SetSpellByID(l.spell)
	elseif l.quest then GameTooltip:SetHyperlink(("quest:%d"):format(l.quest)) end
	GameTooltip:Show()
end

-- the stop holding row index i, after a draw
local function stopOf(i)
	local d = detailRows and detailRows[i]
	return d and d.stop
end

-- the cursor in the details or out: circle is back to the entry while it is in
local back
local function setInDetails(on)
	inDetails = on
	if page and page.pad then page.pad.circle = on and back or nil end
	if not on then cursorRow = nil end
end
back = function()
	if not chosenRow then return end
	setInDetails(false)
	WC.AimCursor(window(), chosenRow)
end

local redrawDetails
local moving -- the page moving the cursor itself: no scroll is asked of that
-- the cursor on row index i of the details: the ledger moved a row when i is at its edge
local function onStop(stop)
	local i = stop.index
	stop.lit:Show()
	if not WC.Mouse() then
		setInDetails(true)
		cursorRow = stop.row
		-- at the edge, the ledger moves a row at a time until row i is off it (a section's plate
		-- coming into view takes a row's room, so one row's move may not bring the next row in)
		local was = detailStart
		if not moving then
			while i >= detailLast and detailLast < detailTotal and detailStart < detailTotal do
				detailStart = detailStart + 1
				redrawDetails()
			end
			while i <= detailStart and detailStart > 1 and was == detailStart do
				detailStart = detailStart - 1
				redrawDetails()
			end
		end
		if detailStart ~= was then
			local s = stopOf(i) or stopOf(i > detailStart and detailLast or detailStart)
			if s and s ~= stop then
				stop.lit:Hide()
				moving = true
				WC.AimCursor(window(), s)
				moving = false
			end
			return
		end
	end
	tooltip(stop)
end

local function makeStop(n)
	local b = WC.ChildFrame("Button", detail, true)
	b.lit = b:CreateTexture(nil, "BACKGROUND")
	b.lit:SetAllPoints()
	b.lit:SetTexture(LIT_ROW)
	b.lit:SetBlendMode("ADD")
	b.lit:SetAlpha(0.5)
	b.lit:Hide()
	b:RegisterForClicks("LeftButtonUp")
	b:SetScript("OnEnter", onStop)
	b:SetScript("OnLeave", function(s)
		s.lit:Hide()
		GameTooltip:Hide()
	end)
	-- cross (or a click) on a row: its job, where it has one
	b:SetScript("OnClick", function(s)
		local j = s.row and s.row.job
		if not j then return end
		if j.zone then
			showZone = j.zone ~= (found and found.map) and j.zone or nil
			drawMap(found)
		elseif j.aim then
			aimAt(found)
		end
	end)
	WC.MarkFocusable(b)
	stops[n] = b
	return b
end

-- what a ware costs: coin, then each currency and item it takes (live, a table of ID -> count;
-- read back, Harvest's "id*n+id*n" text)
local function costsOf(v)
	local out = {}
	if type(v) == "table" then
		for id, n in pairs(v) do out[#out + 1] = { id, n } end
	elseif type(v) == "string" then
		for id, n in v:gmatch("(%d+)%*(%d+)") do out[#out + 1] = { tonumber(id), tonumber(n) } end
	end
	table.sort(out, function(a, b) return a[1] < b[1] end)
	return out
end
local function price(w)
	local parts = {}
	if (w.price or 0) > 0 then parts[1] = money(w.price) end
	for _, c in ipairs(costsOf(w.currencies)) do
		local info = C_CurrencyInfo.GetCurrencyInfo and C_CurrencyInfo.GetCurrencyInfo(c[1])
		parts[#parts + 1] = ("%d |T%s:0|t"):format(c[2], info and info.iconFileID or NO_ICON)
	end
	for _, c in ipairs(costsOf(w.items)) do
		parts[#parts + 1] = ("%d |T%s:0|t"):format(c[2], C_Item.GetItemIconByID(c[1]) or NO_ICON)
	end
	return table.concat(parts, " ")
end

-- the entry's details as a ledger's doc
local function docOf(r)
	local e = r.e
	local sections = {}
	local function section(label, right, out)
		if #out > 0 then sections[#sections + 1] = { label = label, right = right or "", rows = out } end
	end
	local wide = detail:GetWidth() >= NARROW
	local function priced(l) return join({ REACTION[l.reaction or 0] and ("%s prices"):format(REACTION[l.reaction]) or nil, wide and day(l.time) or nil }) end
	if e.vendor then
		local out = {}
		for _, w in ipairs(e.vendor.rows) do
			-- stock is what was left at the read: said with its day
			local count = join({ w.stack and w.stack > 1 and ("x%d"):format(w.stack) or nil,
				(w.stock and w.stock >= 0) and ("%d left %s"):format(w.stock, day(e.vendor.time)) or nil }, ", ")
			out[#out + 1] = { texture = C_Item.GetItemIconByID(w.item) or NO_ICON, quality = C_Item.GetItemQualityByID(w.item),
				name = itemName(w.item) or "An item the game has not sent yet", count = count, worth = price(w), link = { item = w.item } }
		end
		if #out == 0 then
			out[1] = { name = S.GREY .. (e.vendor.whole and "Sells nothing|r" or "Its wares went unread|r"), count = "", worth = "" }
		elseif not e.vendor.whole then
			table.insert(out, 1, { name = S.GREY .. "Some wares went unread|r", count = "", worth = "" })
		end
		section("Sells", priced(e.vendor), out)
	end
	if e.trainer then
		local out = {}
		for _, w in ipairs(e.trainer.rows) do
			-- what a lesson needs: the skill rank (a profession's), else the level
			local need = (w.rank and w.rank > 0 and ("rank %d"):format(w.rank)) or (w.level and w.level > 0 and ("level %d"):format(w.level)) or ""
			out[#out + 1] = { texture = C_Spell.GetSpellTexture(w.spell) or NO_ICON, name = C_Spell.GetSpellName(w.spell) or "A spell the game has not sent yet",
				count = need, worth = (w.cost or 0) > 0 and money(w.cost) or "", link = { spell = w.spell } }
		end
		if #out == 0 then out[1] = { name = S.GREY .. "Teaches nothing|r", count = "", worth = "" } end
		if not e.trainer.whole then
			-- what the read says: a filter off, lessons the game hid, or (a read before schema 5,
			-- whose filter word counted the used filter too) not known
			local why = (e.trainer.filtered and "A filter hid some lessons") or (e.trainer.hid and "Some lessons were hidden")
				or "Whether a filter hid some is not known"
			table.insert(out, 1, { name = S.GREY .. why .. "|r", count = "", worth = "" })
		end
		-- a list read with a filter on is what its reader could learn then: whose it was
		local whose = (e.trainer.by == me() and "as read by you") or (e.trainer.by and e.trainer.by ~= "?" and "as read by an alt") or nil
		section("Teaches", join({ priced(e.trainer), not e.trainer.whole and whose or nil }), out)
	end
	do
		local out, mine = {}, me()
		local qs, state = questsOf(e), {}
		for _, q in ipairs(qs) do state[q] = questState(e, q) end
		local function turned(q) local by = e.handins[q] return by and by[mine] or 0 end
		table.sort(qs, function(a, b)
			local sa, sb = QUEST_ORDER[state[a]], QUEST_ORDER[state[b]]
			if sa ~= sb then return sa < sb end
			if state[a] == "done" and turned(a) ~= turned(b) then return turned(a) > turned(b) end
			return a < b
		end)
		local n = { ready = 0, offered = 0, done = 0 }
		for _, q in ipairs(qs) do
			local s = state[q]
			if n[s] then n[s] = n[s] + 1 end
			local by = e.handins[q]
			-- the game's icons only where they mean what the game means: "!" to take, "?" to hand in, a
			-- grey "?" in the log; none for the rest. Turned in is said once, with its day
			local done = s == "done" and by and by[mine]
			out[#out + 1] = { texture = ICONS[s], name = questTitle(q) or "A quest the game has not sent yet",
				count = done and ("turned in %s"):format(day(done)) or QUEST_WORDS[s],
				worth = not done and by and by[mine] and ("handed in %s"):format(day(by[mine])) or "", link = { quest = q } }
		end
		-- the counts beside the heading where the pane is wide enough for them (the rows say it too)
		section("Quests", wide and join({ n.ready > 0 and ("%d to hand in"):format(n.ready) or nil,
			n.offered > 0 and ("%d to take"):format(n.offered) or nil, n.done > 0 and ("%d turned in"):format(n.done) or nil }, ", ") or nil, out)
	end
	local out = {}
	for _, what in ipairs(B.Services(e)) do
		if SERVICE[what] then out[#out + 1] = { name = SERVICE[what], count = "first used", worth = day(e.windows[what]) } end
	end
	section("Services", nil, out)
	if e.npc then
		local D = WC.LootData
		local mob = D and D.Mob and D.Mob(e.npc)
		local s = mob and mob.sections and mob.sections[1]
		if s then
			out = {}
			if s.coin and s.coin > 0 then out[1] = { texture = COIN_ICON, name = "Coin", count = "", worth = money(s.coin) } end
			for _, d in ipairs(s.drops or {}) do
				out[#out + 1] = { texture = C_Item.GetItemIconByID(d.id) or NO_ICON, quality = C_Item.GetItemQualityByID(d.id),
					name = itemName(d.id) or "An item the game has not sent yet",
					count = ("%s, %d of %d"):format(pct(d.n / math.max(1, s.times)), d.n, s.times), worth = "", link = { item = d.id } }
			end
			section("Drops", s.times == 1 and "from 1 kill" or ("from %d kills"):format(s.times), out)
		end
	elseif next(e.gave) then
		out = {}
		local gave = {}
		for item in pairs(e.gave) do gave[#gave + 1] = item end
		table.sort(gave, function(a, b) return e.gave[a] > e.gave[b] or (e.gave[a] == e.gave[b] and a < b) end)
		for _, item in ipairs(gave) do
			out[#out + 1] = { texture = C_Item.GetItemIconByID(item) or NO_ICON, quality = C_Item.GetItemQualityByID(item),
				name = itemName(item) or "An item the game has not sent yet", count = ("%d in all"):format(e.gave[item]), worth = "",
				link = { item = item } }
		end
		section("Gave", e.opened == 1 and "opened once" or ("opened %d times"):format(e.opened), out)
	end
	-- the zones it was seen in, only where there is more than one: each row's cross shows that
	-- zone on the map (one zone is the head's own, a row cross would do nothing on: the critique's
	-- fifth round, 996 of 1,058 pages); the day it was last seen is the head's
	out = {}
	for m, t in pairs(e.maps) do out[#out + 1] = { name = zoneName(m), count = "", worth = day(t), t = t, job = { zone = m } } end
	table.sort(out, function(a, b) return a.t > b.t end)
	if #out > 1 then section("Seen in", nil, out) end
	-- where it stands: never solved here (a place not known yet is queued; the page says so and
	-- is drawn again when it comes)
	local placed, finding = r.placed, r.pending
	if r.map and not placed then placed, finding = placeOf(e, r.map) end
	out = {}
	for _, g in ipairs(B.Gaps(e)) do out[#out + 1] = { name = g.words, count = "", worth = "", job = aimOf(r) and { aim = true } or nil } end
	section("Still to learn", nil, out)

	-- the page leads with why it was opened, the view's own section, then what a visit would
	-- still tell (what the row's dot means), then the rest
	local FIRST = { vendor = "Sells", trainer = "Teaches", giver = "Quests", service = "Services" }
	local lead = FIRST[B.KINDS[kind].key]
	for _, label in ipairs({ "Still to learn", lead }) do
		for i, s in ipairs(sections) do
			if s.label == label and i > 1 then
				table.remove(sections, i)
				table.insert(sections, 1, s)
				break
			end
		end
	end
	local W0 = detail:GetWidth()
	local pmap, px, py = player()
	local where
	if not r.map then where = "Its place was never recorded"
	elseif r.map ~= pmap then where = ("Last seen in %s, %s"):format(zoneName(r.map), day(e.maps[r.map]))
	elseif finding then where = "Finding where it stands"
	else where = whereWords(placed, px, py, true, W0 >= NARROW) end
	local about
	if e.npc then
		local reaction = REACTION[e.reaction or 0]
		about = join({ levels(e), CLASS[e.class or ""], reaction, e.attack and reaction ~= "hostile" and reaction ~= "hated" and "can be fought" or nil }, ", ")
	else
		about = says(e, "object")
	end
	-- the day it was last seen here (another zone's is in where it stands)
	if r.map and r.map == pmap and e.maps[r.map] then about = join({ about, ("seen %s"):format(day(e.maps[r.map])) }, ", ") end
	-- a service row's page is the NPC's: its name the title, the service in the grey line
	local title = r.name:gsub("^%s+", "")
	if r.what and e.npc then
		title = nameOf(e)
		about = join({ SERVICE[r.what], about }, ", ")
	end
	-- the pane's shape: a narrow one has no map in its head and its rows on two lines; a low one's
	-- head is the name over where it stands, its section plates no taller than a row's, so two rows
	-- always fit under it (the cursor needs a next row to move to)
	local W, H = detail:GetWidth(), detail:GetHeight()
	local low, narrow = H < LOW, W < NARROW
	local aside = narrow and 0 or math.min(MAP_W, math.floor(W * ASIDE))
	if aside == 0 then lay(nil) end
	local sub, big = about ~= "" and about or nil, where
	if low then sub, big = where, nil end
	return { title = title, sub = sub, big = big, bigLine = true, twoLine = narrow, gap = low and 0 or nil,
		head = low and HEAD_LOW or aside > 0 and HEAD_H or HEAD_TALL, aside = aside,
		place = aside > 0 and function(x, top, w, h) lay({ x = x, top = top, w = w, h = h }) end or nil,
		sections = sections, start = detailStart,
		onRow = function(i, y, h, row)
			nStops = nStops + 1
			local b = stops[nStops] or makeStop(nStops)
			b.index, b.row = i, row
			b:ClearAllPoints()
			b:SetPoint("TOPLEFT", detail, "TOPLEFT", 0, y)
			b:SetSize(W, h)
			b:Show()
			detailRows[i] = { stop = b, row = row }
		end }
end

redrawDetails = function()
	ledger:Clear()
	empty:Hide()
	nStops = 0
	detailRows = {}
	local made = #stops
	if found and found.e then
		local doc = docOf(found)
		detailLast, detailTotal = ledger:Draw(doc)
		if doc.aside > 0 then drawMap(found) end
	end
	for i = nStops + 1, #stops do
		stops[i]:Hide()
		stops[i].row = nil
	end
	if #stops > made then WC.RereadCursor(detail) end
end

local waiting -- the list is finding where its things stand (no order yet)
drawChosen = function(r)
	if not (found and r and found.key == r.key) then showZone = nil end
	found = r
	detailStart = 1
	if detail:GetWidth() < 10 or detail:GetHeight() < 10 then return end
	if r and r.e then return redrawDetails() end
	ledger:Clear()
	for i = 1, #stops do stops[i]:Hide() end
	empty:SetWidth(detail:GetWidth() - 4)
	if r and r.none then
		-- what the journal holds with no map on record: no map to show, the why in its words
		lay(nil)
		ledger:Draw({ title = r.name:gsub("^[-+] ", ""), sub = r.line, head = HEAD_LOW, sections = {} })
		empty:SetText(S.GREY .. "Read by an older recorder, which kept no place. Seeing one records its place.|r")
		empty:ClearAllPoints()
		empty:SetPoint("TOPLEFT", 2, -(HEAD_LOW + 6))
		empty:Show()
		return
	end
	empty:ClearAllPoints()
	empty:SetPoint("TOPLEFT", 2, -4)
	if r and (r.zone or r.section) then
		-- a heading's page: its overview, the map across the pane under its name and count
		local W, H = detail:GetWidth(), detail:GetHeight()
		local name = r.name:gsub("^[-+] ", "")
		empty:Hide()
		ledger:Draw({ title = name, sub = r.line, head = HEAD_LOW, sections = {} })
		lay({ x = 4, top = -(HEAD_LOW + 6), w = W - 8, h = H - HEAD_LOW - 50 })
		framed = nil
		drawMap(r)
		return
	end
	-- an empty view: its words, no map
	lay(nil)
	local k = B.KINDS[kind]
	local map = player()
	local words = not C.Ready() and "Reading your journal" or waiting and "Finding where things stand"
		or ("No %s seen in %s yet. %s"):format(k.name:lower(), zoneName(map), FILL[k.key])
	empty:SetText(S.GREY .. words .. "|r")
	empty:Show()
end

local rowMarks = {} -- row button -> its mark
local function chosenOf()
	for _, r in ipairs(shownRows) do
		if r.key == chosen then return r end
	end
end

-- the views' row, a view with nothing in it dimmed: again only when what Harvest saw changed
local dimAt
local function paintViews()
	if dimAt == version then return views:Paint(kind, views.dimmed) end
	local dim = {}
	for i, k in ipairs(B.KINDS) do dim[i] = not B.Has(book, k.key) end
	views.dimmed, dimAt = dim, version
	views:Paint(kind, dim)
end

C.BookDraws = 0 -- the list's draws in all (book_replay counts them while records come)
draw = function()
	if not page:IsVisible() then return end
	C.BookDraws = C.BookDraws + 1
	-- the stale places rows asked for, before an order is taken of them (one slice a frame, shared
	-- with the tick's)
	resolve()
	paintViews()
	local map, taken
	shownRows, map, waiting, taken = entries()
	listDirty = false
	-- an order taken for a fresh look: the nearest is the one lit, and the cursor goes to it
	if taken and not inDetails then chosen = nil end
	local k = B.KINDS[kind]
	local zone = map and zoneName(map) or "this place"
	list.header:SetText(waiting and S.GREY .. (C.Ready() and "Finding where things stand" or "Reading your journal") .. "|r"
		or ("%s in %s"):format(k.name, zone))
	local r0 = chosenOf()
	if not r0 then
		for _, r in ipairs(shownRows) do
			if r.e then r0 = r break end
		end
		r0 = r0 or shownRows[1]
	end
	local was = chosenRow
	chosenRow = nil
	local room, others = {}, nil
	for i, r in ipairs(shownRows) do
		local b = rows:Row(i)
		b.entry = r
		b:SetLines(r.name, S.GREY .. (r.line ~= "" and r.line or " ") .. "|r")
		b:SetChosen(r0 ~= nil and r.key == r0.key)
		-- the row's marks: the game's own unread dot at the right of its second line when a visit
		-- would read more (what it would read: its page's "Still to learn", next after the view's
		-- own section), the game's "!" and "?" for a giver's quests
		local mark = rowMarks[b]
		if not mark then
			mark = { dot = b.face:CreateTexture(nil, "OVERLAY"), take = b.face:CreateTexture(nil, "OVERLAY"),
				ready = b.face:CreateTexture(nil, "OVERLAY") }
			if WC.HasAtlas(MARK) then mark.dot:SetAtlas(MARK) end
			mark.dot:SetSize(11, 11)
			mark.dot:SetPoint("BOTTOMRIGHT", -8, 6)
			mark.take:SetTexture(QUEST_ICON)
			mark.take:SetSize(14, 14)
			mark.ready:SetTexture(READY_ICON)
			mark.ready:SetSize(14, 14)
			rowMarks[b] = mark
		end
		mark.dot:SetShown(r.mark and WC.HasAtlas(MARK) and true or false)
		mark.ready:ClearAllPoints()
		mark.ready:SetPoint("TOPRIGHT", -8, -6)
		mark.ready:SetShown(r.ready and true or false)
		mark.take:ClearAllPoints()
		mark.take:SetPoint("TOPRIGHT", r.ready and mark.ready or b.face, r.ready and "TOPLEFT" or "TOPRIGHT", r.ready and -2 or -8, r.ready and 0 or -6)
		mark.take:SetShown(r.offered and true or false)
		if r0 and r.key == r0.key then chosenRow = b end
		-- the break before the other zones: room for its words
		if r.first then
			room[i] = i > 1 and 26 or 20
			others = b
		end
	end
	content:SetHeight(math.max(1, -rows:Lay(#shownRows, 0, 2, room)))
	othersLabel:ClearAllPoints()
	if others then
		othersLabel:SetPoint("BOTTOMLEFT", others, "TOPLEFT", 10, 4)
		othersLabel:Show()
	else
		othersLabel:Hide()
	end
	-- the details again only when what they show changed: another entry, its records, the player's place
	local px = select(2, player())
	local W, H = detail:GetWidth(), detail:GetHeight()
	local again = not found or not r0 or found.key ~= r0.key or (r0.e and changed[keyOf(r0.e)]) or drawnMap ~= map or drawnX ~= px
		or drawnW ~= W or drawnH ~= H
	if again then
		local keep = found and r0 and found.key == r0.key and detailStart or 1
		drawChosen(r0)
		if keep > 1 and r0 and r0.e then
			detailStart = keep
			redrawDetails()
		end
	elseif found then
		found = r0
		drawMap(found)
	end
	changed = {}
	drawnMap, drawnW, drawnH = map, W, H
	drawnX, drawnY = select(2, player())
	if taken and not inDetails then WC.Window.AimPage()
	elseif was and chosenRow and was ~= chosenRow and not inDetails and not WC.Mouse() and held() then
		-- rows moved under the cursor (a thing new to the list above it): the cursor follows its entry
		WC.AimCursor(window(), chosenRow)
	end
end
draw = WC.Perf.Wrap("Compendium list", draw)

-- on the cursor only the lit row, the details and the map's lit pin change
local function hover(r, b)
	if not WC.Mouse() then setInDetails(false) end
	if chosen == r.key and found and found.key == r.key then return end
	if chosenRow and chosenRow ~= b then chosenRow:SetChosen(false) end
	chosen, chosenRow = r.key, b
	b:SetChosen(true)
	drawChosen(r)
end
-- a press: a heading opens or closes; with the controller, an entry's details take the cursor
local function press(r, b)
	if r.zone or r.section or r.none then
		if r.zone then opened[r.zone] = not opened[r.zone] or nil
		elseif r.none then opened.none = not opened.none or nil
		else closed[r.key] = not closed[r.key] or nil end
		chosen = r.key
		draw()
		return
	end
	if WC.Mouse() then return end
	hover(r, b)
	local first = detailRows and detailRows[detailStart]
	if first then WC.AimCursor(window(), first.stop) end
end

local function setView(i)
	kind = (i - 1) % #B.KINDS + 1
	chosen, found, fresh = nil, nil, true
	setInDetails(false)
	draw()
	if page:IsVisible() then WC.Window.AimPage() end
end

local function build(p)
	page = p
	local names = {}
	for i, k in ipairs(B.KINDS) do names[i] = k.name end
	views = WC.Window.Views(p, names, setView)
	local parts = S.ListPage(views.body, LIST, HEAD, function() listDirty = true draw() end)
	list, content, detail = parts.list, parts.content, parts.detail
	ledger = S.Ledger(detail)
	rows = S.List(content, hover, press)
	othersLabel = content:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
	othersLabel:SetText("Other zones")
	othersLabel:SetTextColor(unpack(S.HEAD))
	othersLabel:Hide()
	-- what the details say when no entry is chosen, wrapped to their width
	empty = detail:CreateFontString(nil, "OVERLAY", "GameFontNormal")
	empty:SetPoint("TOPLEFT", 2, -4)
	empty:SetJustifyH("LEFT")
	empty:SetJustifyV("TOP")
	empty:SetWordWrap(true)
	empty:Hide()
	-- the details scroll with the mouse's wheel
	detail:EnableMouseWheel(true)
	detail:SetScript("OnMouseWheel", function(_, delta)
		if not (found and found.e) then return end
		local was = detailStart
		detailStart = math.max(1, math.min(math.max(1, detailTotal - 2), detailStart - delta * 3))
		if detailStart ~= was then redrawDetails() end
	end)
	-- the head's map, in a bark rim as Explore's
	mini = CreateFrame("Frame", nil, detail)
	mini:SetFrameLevel(detail:GetFrameLevel() + 5)
	mini:Hide()
	view = CreateFrame("Frame", nil, mini)
	view:SetAllPoints()
	view:SetClipsChildren(true)
	canvas = CreateFrame("Frame", nil, view)
	canvas:SetSize(1, 1)
	local artFrame = CreateFrame("Frame", nil, canvas)
	artFrame:SetAllPoints()
	art = C.MapArt.New(artFrame)
	marks = CreateFrame("Frame", nil, canvas)
	marks:SetAllPoints()
	marks:SetFrameLevel(artFrame:GetFrameLevel() + 1)
	arrow = marks:CreateTexture(nil, "OVERLAY")
	if C_Texture.GetAtlasInfo("UI-WorldMapArrow") then arrow:SetAtlas("UI-WorldMapArrow") else arrow:SetTexture([[Interface\Minimap\MinimapArrow]]) end
	arrow:SetSize(ARROW, ARROW)
	local rim = CreateFrame("Frame", nil, mini)
	rim:SetAllPoints()
	rim:SetFrameLevel(mini:GetFrameLevel() + 10)
	S.BarkRim(rim, -3, -3, -3, -3)
	mapNote = rim:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	mapNote:SetPoint("BOTTOM", 0, 6)
	WC.MarkIgnored(mini)
	mini:SetScript("OnSizeChanged", function() if found and found.e then drawMap(found) end end)
end

-- the game sent a name the page asked for (or the quest log changed while quests are shown): the
-- page again, soon
local soonWaiting
local function soon()
	if soonWaiting or not (page and page:IsVisible()) then return end
	soonWaiting = true
	C_Timer.After(0.2, function()
		soonWaiting = false
		if found and found.e then changed[keyOf(found.e)] = true end
		listDirty = true
		draw()
	end)
end
local names = CreateFrame("Frame")
names:RegisterEvent("ITEM_DATA_LOAD_RESULT")
names:RegisterEvent("QUEST_DATA_LOAD_RESULT")
names:RegisterEvent("QUEST_LOG_UPDATE")
names:SetScript("OnEvent", function(_, event, id)
	if event == "ITEM_DATA_LOAD_RESULT" then
		if askedItems[id] then soon() end
	elseif event == "QUEST_DATA_LOAD_RESULT" then
		if askedQuests[id] then soon() end
	elseif B.KINDS[kind].key == "giver" or (found and found.e and (next(found.e.offers) or next(found.e.handins))) then
		soon()
	end
end)
WC.Aim.OnChange(function() if page and page:IsVisible() and not inDetails then WC.Window.AimPage() end end)

-- an aimed area let go once the player is inside it, or once its thing has a spot
local function letGo()
	local a = aimedArea
	if not a then return end
	if not WC.Aim.Holds("compendium", a.key) then aimedArea = nil return end
	local pmap, px, py = player()
	local placed = placeOf(a.e, a.map)
	if (placed and #placed.spots > 0) or (pmap == a.map and px and (px - a.x) ^ 2 + (py - a.y) ^ 2 <= a.r * a.r) then
		WC.Aim.Release("compendium")
		aimedArea = nil
	end
end

WC.Companion.AddTab("Compendium", function(p)
	build(p) -- while hidden, where making frames costs the cursor nothing
	p.pad = {
		-- left and right the views from the list; in the details, left is back to the entry
		step = function(dir)
			if inDetails then
				if dir < 0 then back() end
				return
			end
			setView(kind + dir)
		end,
		spot = detail,
		spotCentre = true, -- the button centred on the foot plate
		square = function()
			local r = found
			if not (r and r.e) then return end
			if WC.Aim.Holds("compendium", keyOf(r.e)) then
				WC.Aim.Release("compendium")
				aimedArea = nil
			else
				aimAt(r)
			end
		end,
		squareLabel = function()
			local r = found
			if not (r and r.e and WC.Aim.Can()) then return nil end
			if WC.Aim.Holds("compendium", keyOf(r.e)) then return WC.Aim.Words(true) end
			return aimOf(r) and WC.Aim.Words(false) or nil
		end,
		-- the chosen row, never a hidden one (an empty view's first button still holds the last
		-- view's entry): with none, the window aims at the tab
		first = function() return chosenRow end,
		-- the foot's words for cross and circle where the cursor is
		prompts = function()
			if WC.Mouse() then return {} end
			if inDetails then
				local out = {}
				local j = cursorRow and cursorRow.job
				if j then out[1] = { "PAD1", j.zone and "Show on the map" or WC.Aim.Words(false) } end
				out[#out + 1] = { "PAD2", "Back" }
				return out
			end
			local r = found
			if r and (r.zone or r.section or r.none) then
				local open = (r.zone and opened[r.zone]) or (r.none and opened.none) or (r.section and not closed[r.key])
				return { { "PAD1", open and "Close" or "Open" } }
			end
			if r and r.e then return { { "PAD1", "Details" } } end
			return {}
		end,
	}
	-- while shown: the arrow as the player moves and turns; the list again when a record of its view
	-- came, the player's map changed, the player walked MOVED yards, places were found, or the window
	-- was sized; and each frame its slice of solving (shared with a draw's stale places, never two
	-- slices in one frame)
	local since = 0
	local solved = false
	p:SetScript("OnUpdate", function(_, elapsed)
		frameNo = frameNo + 1
		drawArrow()
		solved = solve() or solved
		since = since + elapsed
		-- a list finding where its things stand is drawn in the frame the last of them is found (the
		-- critique's fifth round: rows came at the next half second, 31 frames after)
		if waiting and not C.BookFinding() then since = 0.5 end
		if since < 0.5 then return end
		since = 0
		letGo()
		-- the stale places rows shown asked for: a slice of solving at each tick, drawn only when one
		-- came out different
		solved = resolve() or solved
		local map, x, y = player()
		local walked = x and drawnX and math.sqrt((x - drawnX) ^ 2 + (y - drawnY) ^ 2) >= MOVED
		if listDirty or map ~= drawnMap or walked or solved or waiting or detail:GetWidth() ~= drawnW or detail:GetHeight() ~= drawnH then
			solved = false
			draw()
		elseif dimAt ~= version then
			paintViews()
		end
	end)
	p:HookScript("OnShow", function()
		C.Read()
		-- a fresh look: the order taken again, the nearest first
		chosen, found, fresh = nil, nil, true
		setInDetails(false)
		listDirty = true
		draw()
	end)
end)
