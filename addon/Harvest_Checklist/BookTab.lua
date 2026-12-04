-- The Compendium tab in the Companion window: what Harvest saw, browsed by what a player comes
-- with (Book.lua's rules; docs/proposals/compendium.md, stages 1 and 2; the player, 2026-12-04: "nearby
-- vendors, their ranges, what they sell, etc", "just needs to be nice and browsable", "the map
-- should go to what you're looking at", "organized like a database not organized around how a user
-- would actually use it"). Doors along the top (the d-pad's left and right from the list, a click):
-- Find, the search (FX, below its row rules: the box, its matches, quick picks for needs); Nearby
-- (the door opened first), everything seen here in one list, each row saying what it is, filtered by kind from
-- triangle's menu (Everything, or Vendors, Trainers, Quest givers, Services, Creatures, Objects:
-- B.KINDS, the old views as a filter); To do, every item a visit, a kill or a walk would answer
-- (Book's B.Todo: quests to hand in and to take, what a visit would read, creatures never killed,
-- creatures known only to an area), a row per thing and section, filtered by section from
-- triangle's menu; Zones, a row a zone (the player's first, then by name, and last "Place not
-- recorded": what an older recorder read with no map), each saying how many of Nearby's filter
-- were seen there and how many to hand in, to take, to visit, with their marks: cross goes into a
-- zone (Style.Levels: the list its things, by name, Nearby's filter still on, the head naming the
-- zone) and circle comes back to it (the player, 2026-12-04: a group is never a row that opens in
-- place). One list down the left (WC.Style.ListPage): Nearby and To do hold what was seen on the
-- player's map, nearest first; Quest givers and To do's everything in labelled runs (list:Label,
-- never a stop) by what there is to do: to hand in, to take, none now, not read; To do's sections
-- in B.TODO's order. With nothing here, the details say so. A row says what the thing is, not only its name, clause by clause while
-- it fits the row's width (measured in its font): a creature's title as the game gives it first
-- ("Stable Master": Questions.lua's C.NpcTitle), a vendor's wares and whether it repairs, a
-- trainer's lessons, a giver's quests as they stand for this character (the game's own yellow "!"
-- for one it offers this character, "?" for one ready to hand in there; "quests not read" exactly
-- when its dot says so), the service an NPC or a mailbox gives, a creature's levels and kills, a
-- node or a container named by what it gave most; the game's own unread dot when a visit would read
-- something its records leave unread (Book's gaps: an unread or partly read shop, lessons read
-- with a filter on, quests never read, a place never recorded, a friendly titled NPC never spoken to).
-- The order is taken when the tab shows, the list (a door, a filter) or the player's map changes, once the journal is
-- read and the places of the rows here are found (asked of the places, never of a count kept
-- beside them), and, while nobody's thumb is on the list (the window without the controller's
-- focus, the pointer off it), at every draw; never because a record came or a place was solved
-- again. A record of a listed creature marks its place stale; a row of the list shown solves it
-- again in the background, at most once a draw: the old place answers until the new one replaces
-- it, so a live record never blanks the list or moves its rows (the critique's second round,
-- 2026-12-04). A thing new to the list goes after the held order; when rows move under the cursor
-- (a new one above it), the cursor follows its entry. The rows' words follow the player: the list
-- is drawn again whenever a row's words (or the head's) would change with the player's place.
-- The chosen entry's details beside it as a ledger (Style.Ledger): its name, what it is and where
-- (a spot's yards, an area's near and far edges, where it roams), a map at the head's right, then
-- what it sells (its prices in coin, currencies and items), teaches, offers and takes, the
-- services it gave, its drops (WoW Companion: Loot's tallies, when loaded), what an object gave,
-- what the journal holds of a creature (levels, kills, where it is known, first and last seen),
-- the zones it was seen in; the list's own section first (Nearby's everything: the thing's own
-- kind's), then what a visit would still tell ("Still to learn": what the row's dot means); opened
-- from To do, its every item to do first ("To do"). The ledger
-- scrolls, and the controller's cursor goes into it: cross on an entry puts Blizzard's cursor on
-- its first row, each row a stop with its item's, spell's or quest's tooltip, the ledger scrolling
-- a row at a time as the cursor reaches its edge; circle or the d-pad's left is back to the entry
-- (pad.circle while the cursor is in the details, as Explore's circle is back to its map); cross
-- on a row does that row's job where it has one ("Seen in" a zone: that zone on the map; a gap:
-- aim at the thing); the foot says what cross and circle do where the cursor is (pad.prompts:
-- "Details" only where the page drew a row).
-- Left and right change doors only from the list.
-- The map goes to what the cursor is on: the chosen thing's place and the player (never enlarged
-- past the art's own pixels), the other rows' spots dim pins and those known only to an area faint
-- discs where they fall, the chosen one lit with where it may stand (an area apart from its spots
-- a gold disc, where it roams in blue), and the player's arrow; a thing of another zone shows that
-- zone whole; from one framing to the next on the same map it eases (E, below: about a quarter of
-- a second, nothing running at rest), the arrow drawn each frame where the player stands. Whether
-- a page has a map is laid by the page as it draws (lay), none on a narrow pane, an empty list or a
-- thing with no place on record.
-- A zone's page is its overview: its map at the head's right, every thing there a pin, and the
-- names of what it holds. A quick pick's page is its answers on the player's map.
-- Square (the page's button) aims the one aim (WC.Aim, shared with Explore and Loot) at the chosen
-- thing's nearest place as its words say: its spots, or an area's (or a roaming patch's) nearest
-- edge point (a place it may stand, never an area's middle); the aim lets go when the player
-- reaches it (a window of it, a kill, a loot; within a window's reach of an aimed spot; inside an
-- aimed area) or the area becomes a spot. Only Harvest's records and what the game says of a
-- creature (its title): nothing of a database (the player: "leave db out in first pass"); a
-- creature stands where T.Places puts it with no database spawn, an object where its openings'
-- reaches overlap (B.ObjectSpots: one mailbox opened from 22 points is one pin). The order and the
-- words say one distance (B.Distance, B.Place's: the nearest of its places). Drawn only while
-- shown; a record redraws the list only when a row of the list shown says something else for it.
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
local ROW_ROOM = 36     -- a row's second line: the list's width less its inset (14), its right pad (8) and the dot's room
local PIN, DIM_PIN, ARROW = 16, C.MapArt.LOOK.dimSize, C.MapArt.LOOK.arrow -- the maps' one palette (MapArt.lua)
local NO_ICON, COIN_ICON = 134400, 133784
-- a trainer's kind (Book's trainer.type: C_Trainer.GetTrainerType, Enum.TrainerType)
local TRAINER = { general = 0, profession = 2, pet = 3 }
local ART = {
	quest = [[Interface\GossipFrame\AvailableQuestIcon]], -- the game's yellow "!": a quest to take
	ready = [[Interface\GossipFrame\ActiveQuestIcon]],    -- its yellow "?": one to hand in
	mark = "communities-icon-notification", -- the game's own unread dot (the Communities list's): a visit would read more
	lit = [[Interface\QuestFrame\UI-QuestTitleHighlight]], -- a detail row under the cursor, as a hovered row
}
local DISC = C.MapArt.DISC
local AREA = C.MapArt.LOOK.area -- where a creature may stand: Explore's colours
local ROAM = C.MapArt.LOOK.roam -- where it roams
local FAINT = C.MapArt.LOOK.faint -- the list's other things known only to an area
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
-- The lists. The doors along the top (L.doors): what a player comes with (docs/proposals/compendium.md;
-- the player, 2026-12-04: "organized like a database not organized around how a user would actually
-- use it"): Find (the search, FX below), Nearby (the player's map's things), To do, Zones (a list of
-- zones: cross goes into one, its things, circle back; the player, 2026-12-04: a group is never a
-- row that opens in place). Nearby's filter (L.filters, triangle's menu; the Zones door's too):
-- everything, or one kind (B.KINDS: the old views as a filter); To do's (L.todo: everything, or one
-- of B.TODO). What fills an empty list (L.fill). The door open and the filters, kept for the
-- session; Nearby first.
local L = { door = 2, filter = "all", todo = "all",
	doors = { { key = "find", name = "Find" }, { key = "nearby", name = "Nearby" }, { key = "todo", name = "To do" },
		{ key = "zones", name = "Zones" } },
	filters = { { key = "all", name = "Everything" } },
	fill = { all = "What you see, talk to or open appears here.", vendor = "Open a vendor's shop and it appears here.",
		trainer = "Open a trainer's lessons and it appears here.", giver = "Talk to a quest giver and it appears here.",
		service = "Use a banker, flight master, innkeeper or mailbox and it appears here.",
		creature = "Creatures you see appear here.", object = "Herbs, ore and containers you open appear here.",
		todo = "Every thing seen here is read whole: nothing a visit would add.",
		zones = "Each zone you see something in appears here.",
		find = "What you see, talk to or open appears here." } }
for _, k in ipairs(B.KINDS) do L.filters[#L.filters + 1] = { key = k.key, name = k.name } end
-- the records that say the player reached a thing: the aim at it lets go
local REACHED = { dialog = true, vendor = true, trainer = true, offer = true, handin = true, kill = true, loot = true }
local hidden = issecretvalue or function() return false end

local book = B.Facts()
local changed = {}          -- entry key -> true: changed since the details were drawn
local listDirty = true      -- a record of the list shown came since it was drawn
local function keyOf(e) return (e.npc and "npc:" .. e.npc) or "object:" .. e.object end
-- the list's levels (Style.Levels): the Zones door's zone entered, Find's quick pick
local lev = S.Levels()
-- the list shown: "find", "todo", "zones" (the zones), or Nearby's filter ("all" or a kind's key),
-- which a zone entered shows too
local function listKey()
	local d = L.doors[L.door].key
	if d == "zones" then return lev:Top() and L.filter or "zones" end
	return (d == "find" or d == "todo") and d or L.filter
end
-- the kind the list shown may hold (B.Holds'): Find's and To do's any entry
function L.holds()
	local lk = listKey()
	return (lk == "find" or lk == "todo") and "all" or lk == "zones" and L.filter or lk
end
-- Find: the search's index (Find.lua), kept in the background from login, and the door's state
-- (its functions are below the row rules)
local FX = { ix = C.Find.New(), dirty = {}, q = {}, qh = 1, qt = 0, built = false, waitItem = {}, waitQuest = {}, unnamed = {},
	query = "", hits = {}, n = 0 }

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
-- A record written while the game gave a continent (or the world) as the player's map is put on
-- the zone the game puts at its point (C_Map.GetMapInfoAtPosition, its place on it by the zone's
-- rectangle on the continent, GetMapRectOnMap): no continent is a zone something was seen in (the
-- critique's sixth round: 48 entries had "Kalimdor" as a second zone, 2 a heading of it). One the
-- game names no zone at stays on its continent.
local WIDE = { [Enum.UIMapType.Cosmic] = true, [Enum.UIMapType.World] = true, [Enum.UIMapType.Continent] = true }
local zoneAt = {} -- continent -> { "x y" -> { map, x, y } or false }
local function onZone(rec)
	local info = rec.map and rec.map > 0 and rec.x and C_Map.GetMapInfo(rec.map)
	if not (info and WIDE[info.mapType]) then return rec end
	local key = math.floor(rec.x) .. " " .. math.floor(rec.y)
	local at = zoneAt[rec.map] or {}
	zoneAt[rec.map] = at
	if at[key] == nil then
		at[key] = false
		local z = C_Map.GetMapInfoAtPosition(rec.map, rec.x / 1000, rec.y / 1000)
		if z and z.mapID ~= rec.map and not WIDE[z.mapType] then
			local x0, x1, y0, y1 = C_Map.GetMapRectOnMap(z.mapID, rec.map)
			if x0 and x1 > x0 and y1 > y0 then at[key] = { map = z.mapID, x0 = x0, x1 = x1, y0 = y0, y1 = y1 } end
		end
	end
	local z = at[key]
	if not z then return rec end
	return setmetatable({ map = z.map, x = (rec.x / 1000 - z.x0) / (z.x1 - z.x0) * 1000, y = (rec.y / 1000 - z.y0) / (z.y1 - z.y0) * 1000 },
		{ __index = rec })
end
C.OnRecord(function(rec, time, character)
	rec = onZone(rec)
	local side, id = B.Add(book, rec, time, character)
	if not side then return end
	local key = side .. ":" .. id
	changed[key] = true
	local e = side == "npc" and book.npcs[id] or book.objects[id]
	if e then
		-- the search's index again for it, in the background
		FX.mark(e)
		if C.BookWarm and C.Ready() then C.BookWarm:Show() end
	end
	-- a record redraws the list when a row shown says something else for it; Find's results are
	-- held (what matches is asked when the query changes), so a thing not among them draws nothing
	if e and B.Holds(e, L.holds()) then
		local said = rowSaid[key]
		if listKey() == "find" then
			if said ~= nil and said ~= rowSaying(e) then listDirty = true end
		elseif said == nil or said ~= rowSaying(e) then
			listDirty = true
		end
	end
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
-- of the list shown asked for, a slice each draw (resolve: never each frame, since in a crowd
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
-- jobs from nextItem() (nil: none left) until the slice is spent; true when one of the player's
-- map finished new or different (the list's: drawn again); one of another map sets mapStale (a
-- zone's overview: its map alone drawn again, never the list, the critique's sixth round: the
-- cursor passing 27 zones drew the list 7 times)
local drawnMap -- the player's map the list was last drawn at
local mapStale = false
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
				if store(job.q, p) then
					if job.q.map == drawnMap then any = true else mapStale = true end
				end
				job = nil
			end
		end
	end
	return any
end
-- the stale places rows of the list shown asked for (restale, above), the old place answering meanwhile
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
-- The wait (the player, 2026-12-04: "the loading process providing no feedback hurts"): what a list
-- waits on, said with a bar of how far it is, never a sentence alone: the journal (its bytes read
-- of the whole, Checklist's reader), Find's index (entries indexed of those queued), or the places
-- of a fresh look's things (L.W.awaited: each place it waits on, found and current or not). A wait's
-- reason, start and length go to C.LoadLog.waits (the last 20), for a look through the strip.
L.W = { awaited = {} }
function L.W.state()
	if not C.Ready() then
		local d, t = C.ReadProgress()
		return "Reading your journal", d, t, ("%d%%"):format(t > 0 and math.floor(d / t * 100) or 0)
	end
	if listKey() == "find" and not FX.built then
		return "Building the search", FX.qh - 1, FX.qt, ("%d of %d"):format(FX.qh - 1, FX.qt)
	end
	local n, d = 0, 0
	for k in pairs(L.W.awaited) do
		n = n + 1
		if places[k] ~= nil and not stale[k] then d = d + 1 end
	end
	return "Finding where things stand", d, n, ("%d of %d"):format(d, n)
end
C.BookWait = L.W.state
C.LoadLog.waits = C.LoadLog.waits or {}
function L.W.log(on)
	if on and not L.W.began then
		L.W.began = { reason = (L.W.state()), list = listKey(), began = GetTime() }
	elseif not on and L.W.began then
		local w = L.W.began
		w.ended, L.W.began, L.W.awaited = GetTime(), nil, {}
		local log = C.LoadLog.waits
		log[#log + 1] = w
		if #log > 20 then table.remove(log, 1) end
	end
end
-- whether a place asked for is still unknown: the journal still being read, the job in hand on
-- one never solved, or a queued one unsolved
function C.BookFinding()
	if not C.Ready() then return true end
	-- Find waits on its index too
	if listKey() == "find" and not FX.built then return true end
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
function C.BookFacts() return book end
-- the list shown ("todo", or Nearby's filter), and whether it may hold entry e: the tests walk
-- every list (C.BookModes, each { door, filter }; C.BookMode(i) opens one, as a step and the menu do)
function C.BookList() return listKey() end
function C.BookHolds(e) return B.Holds(e, L.holds()) end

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
		-- named by its first quest, said to be a thing and not an NPC (as a herb says "(herb)")
		for _, q in ipairs(questsOf(e)) do
			local title = questTitle(q)
			if title then return ("%s (object)"):format(title) end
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
-- the list's name (its header's: a door's, a filter's), and what an empty one says of zone
function L.name()
	local lk = listKey()
	if lk == "todo" or lk == "find" or lk == "zones" or (lk == "all" and not lev:Top()) then return L.doors[L.door].name end
	if lk == "all" then return "Everything" end
	for _, f in ipairs(L.filters) do
		if f.key == lk then return f.name end
	end
end
function L.none(lk, zone)
	if lk == "zones" then return "Nothing seen yet." end
	if lk == "find" then
		local top = lev:Top()
		return top and ("No %s seen yet."):format(top.head:lower()) or "Nothing matches."
	end
	if lk == "todo" then return ("Nothing to do in %s."):format(zone) end
	if lk == "all" then return ("Nothing seen in %s yet."):format(zone) end
	return ("No %s seen in %s yet."):format(L.name():lower(), zone)
end

-- whether map is a continent, the world or the cosmos (no zone a thing is seen in: onZone)
local function isWide(map)
	local info = C_Map.GetMapInfo(map)
	return info ~= nil and WIDE[info.mapType] == true
end
-- the map the entry was last recorded on: a zone before a continent (onZone's leftovers)
local function lastMap(e)
	local at, when, atWide
	for map, t in pairs(e.maps) do
		local w = isWide(map)
		if not at or (atWide and not w) or (w == atWide and t > when) then at, when, atWide = map, t, w end
	end
	return at
end
local headWhere, headMapped -- the head's words of where its thing stands, and whether it had a map beside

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
	-- the kind most of them are, when more than half are ("30 wares, most Consumable"); a class's
	-- name is no noun to count by ("12 Weapon", the critique's sixth round)
	if #order2 == 0 or kinds[order2[1]] * 2 <= n then return head end
	return ("%s, most %s"):format(head, order2[1])
end
-- a creature's title as the game gives it (Questions.lua's C.NpcTitle): nil for an object or none
local function titleOf(e) return e.npc and C.NpcTitle(e.npc) or nil end
local function gapsOf(e) return B.Gaps(e, titleOf(e)) end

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
local ICONS = { offered = ART.quest, ready = ART.ready } -- by a quest's state; none for the rest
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
	if mine then return join({ ("none to take as of %s"):format(day(mine)), done }, ", ") end
	-- read by another character, or in a session that named none ("?": no claim of whose)
	local last
	for _, t in pairs(e.read) do if not last or t > last then last = t end end
	return join({ (e.read["?"] and "quests read %s" or "quests read by an alt %s"):format(day(last)), done }, ", ")
end

-- what the row's second line says of the thing itself, by the list: a creature's title first, the
-- game's own word for what it is
local function says(e, k)
	local title = titleOf(e)
	if k == "vendor" then return join({ title, e.vendor and e.vendor.repair and "repairs" or nil, wares(e) }, ", ") end
	if k == "trainer" then return join({ title, e.trainer and plural(#e.trainer.rows, "lesson", "lessons") or "lessons not read" }, ", ") end
	if k == "giver" then return join({ title, quests(e) }, ", ") end
	if k == "creature" then
		return join({ title, CLASS[e.class or ""], levels(e), e.kills > 0 and ("%d killed"):format(e.kills) or nil }, ", ")
	end
	if k == "object" then
		-- its name says what it gave most: the line, how many more kinds and how often it was opened
		local others = -1
		for _ in pairs(e.gave) do others = others + 1 end
		return join({ others > 0 and plural(others, "more item", "more items") or nil,
			e.opened == 1 and "opened once" or ("opened %d times"):format(e.opened) }, ", ")
	end
	if k == "service" then
		-- the services it gave, in words (an object's name is its service already)
		local words = {}
		for _, what in ipairs(B.Services(e)) do words[#words + 1] = SERVICE[what] end
		return join({ title, e.npc and table.concat(words, ", ") or nil }, ", ")
	end
	return ""
end

-- The rows of the list. Each { key, e?, name, line, map, what? (a service row's), todo? (a To do
-- row's section), mark, placed, pending, dist }; the Zones door's rows { key, zone (its map) or none,
-- name, line, list }. A service is a row per service a thing gave.
-- Whether text fits a row's second line: measured in the line's own font against the room the row
-- gives it (the list's width less the inset, the right pad and the dot's room), never a count of
-- letters (the critique's sixth round: 36 letters stood in for a width in a proportional font)
local measure, rowRoom
local function fits(text, room)
	if not measure then return true end
	measure:SetText(text)
	local w = measure.GetUnboundedStringWidth and measure:GetUnboundedStringWidth() or measure:GetStringWidth()
	return w <= (room or rowRoom())
end
-- what a line holds (a row's, else room's: the head's grey line, the same font): first, then the
-- clauses each only while it fits ("30 wares, most Consumable" keeps "30 wares"), never one cut;
-- the first said whatever its length
local function fitted(first, clauses, room)
	local said = ""
	for clause in (clauses .. ", "):gmatch("(.-), ") do
		local try = said == "" and clause or (said .. ", " .. clause)
		if clause ~= "" and (fits(join({ first, try }), room) or join({ first, said }) == "") then said = try end
	end
	return join({ first, said })
end
-- To do's items of e (Book's B.Todo), with this character's quests at it and its place here
local function todosOf(e, placed)
	return B.Todo(e, titleOf(e), placed, B.QuestsAt(e) and questCounts(e) or nil)
end
-- the rows of entry e in list lk (listKey's: "todo", "all" or a kind's key) on map, here: the
-- player's map (its place asked, and where it stands from the player at px, py)
local function rowsOf(lk, e, map, here, px, py)
	local placed, pending, old
	if here then placed, pending, old = placeOf(e, map) end
	local where = here and (pending and "" or whereWords(placed, px, py)) or nil
	local mark = #gapsOf(e) > 0
	if lk == "service" then
		local out = {}
		for _, what in ipairs(B.Services(e)) do
			out[#out + 1] = { key = keyOf(e) .. ":" .. what, e = e, what = what, name = SERVICE[what] or what, map = map, mark = mark,
				line = fitted(where, e.npc and nameOf(e) or ""), where = where, placed = placed, pending = pending, old = old }
		end
		return out
	end
	if lk == "todo" then
		-- a row for each section the entry has items in: its first item's few words (the section's
		-- label says what to do), and how many more
		local by, order2 = {}, {}
		for _, t in ipairs(todosOf(e, placed)) do
			if not by[t.key] then
				by[t.key] = { t }
				order2[#order2 + 1] = t.key
			else
				table.insert(by[t.key], t)
			end
		end
		local out = {}
		for _, sec in ipairs(order2) do
			local items = by[sec]
			local more = #items > 1 and ("%d more"):format(#items - 1) or nil
			out[#out + 1] = { key = keyOf(e) .. ":" .. sec, e = e, todo = sec, name = nameOf(e), map = map, mark = mark,
				line = fitted(where, join({ items[1].short, more }, ", ")), where = where, placed = placed, pending = pending, old = old,
				ready = sec == "handin", offered = sec == "take" }
		end
		return out
	end
	local q = B.QuestsAt(e) and questCounts(e) or nil
	return { { key = keyOf(e), e = e, name = nameOf(e), map = map, mark = mark, line = fitted(where, says(e, lk == "all" and B.KindOf(e) or lk)),
		where = where, placed = placed, pending = pending, old = old, offered = q and q.offered > 0, ready = q and q.ready > 0 } }
end

-- A zone's row (and a quick pick's) says what is in it in its things' own terms and carries their
-- marks (the critique's sixth round: 5 of 101 dots and 8 of 25 "!" were visible, the rest out of
-- sight): its count, how many a visit would read more of (the dot), and for quest givers how many
-- have a quest to hand in or to take (the "?" and "!"). items: rows (a pick's) or entries (a zone's).
local function headed(h, count, items)
	local visit, take, ready = 0, 0, 0
	for _, it in ipairs(items) do
		local m, o, r
		if it.e or it.line then m, o, r = it.mark, it.offered, it.ready
		else
			m = #gapsOf(it) > 0
			if B.QuestsAt(it) then
				local n = questCounts(it)
				o, r = n.offered > 0, n.ready > 0
			end
		end
		if m then visit = visit + 1 end
		if o then take = take + 1 end
		if r then ready = ready + 1 end
	end
	h.mark, h.offered, h.ready = visit > 0, take > 0, ready > 0
	h.line = fitted(count, join({ ready > 0 and ("%d to hand in"):format(ready) or nil, take > 0 and ("%d to take"):format(take) or nil,
		visit > 0 and ("%d to visit"):format(visit) or nil }, ", "))
	return h
end

local order                  -- { list, map, rank = { key -> n } }: the order held
local fresh = true           -- the order is to be taken anew: the tab shown, the list changed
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
local drawnX, drawnY, drawnW, drawnH -- what the list was drawn at (drawnMap, above): the player's place, the details' size
-- what an entry's rows say, as one text (rowSaid's): the zones it was seen in, its mark, and each
-- row's name, line and marks; rs nil where the list shows no row of it (the Zones door's zones)
local function sig(e, rs)
	local maps = {}
	for map in pairs(e.maps) do maps[#maps + 1] = map end
	table.sort(maps)
	-- its mark too: a zone's row carries it (headed, above)
	local parts = { table.concat(maps, ","), tostring(#gapsOf(e) > 0) }
	for _, r in ipairs(rs or {}) do
		parts[#parts + 1] = ("%s|%s|%s|%s|%s"):format(r.name or "", r.line or "", tostring(r.mark), tostring(r.offered), tostring(r.ready))
	end
	return table.concat(parts, "\n")
end
-- an entry's rows' words in the list shown, at the map and place the list was last drawn at, as
-- entries() makes them
rowSaying = function(e)
	local lk, map = listKey(), lev:Top() and lev:Top().zone or drawnMap
	if lk == "find" then return sig(e, FX.rowsFor(e)) end
	if lk == "zones" then return sig(e, nil) end
	local top = lev:Top()
	if top and top.none then return sig(e, next(e.maps) == nil and rowsOf(lk, e, nil, false) or nil) end
	if map and e.maps[map] then
		if map == player() then return sig(e, rowsOf(lk, e, map, true, drawnX, drawnY)) end
		return sig(e, rowsOf(lk, e, map, false))
	end
	return sig(e, nil)
end

-- Find (docs/proposals/compendium.md, section 3). The index (Find.lua) holds every entry by the
-- words of its fields: its name, its title, the services it gave or offers (and what it is: vendor,
-- trainer, quest giver, whether it repairs), the wares it sells, the lessons it teaches, what it
-- drops (Loot's tallies, when loaded), what an object gave, the quests it gives or takes, the zones
-- it was seen in, each as the game names them. It is built in the background once the journal is
-- read (the places' slice of a frame, shared: FX.work, from the page's tick or the warm frame
-- while hidden), and kept: a record indexes again only the entry it touched (FX.mark), a name the
-- game sends late (an item's, a quest's: FX.arrived) the entries holding it, a creature the game
-- had not named yet every few seconds. The door shows one "Reading your journal" state until it is
-- built. Its list: the box first (cross types: through Simple Controller: Keyboard with the
-- controller, the keys with the mouse; without either, the quick picks alone, and the box says
-- why); with no words, the quick picks, each a set cross enters (its list the things that answer
-- a need, nearest first; circle back) (repair, mailbox, bank, flight master, innkeeper, auctioneer, stable
-- master, trainers by the kind the game gave: class and weapon, profession, pet, and those read
-- before a kind was recorded); with words, every thing they match (Find.lua's exact rule), ranked
-- (Find.lua's F.Before: best field, whole words, the exact text, then distance, then zone), each
-- row saying why it matched ("sells Linen Cloth", "Stable Master", "drops Light Leather, 3 of 9
-- kills"). What matches is asked when the words change, never because a record came (held); the
-- order is taken then, and as Nearby's when the player moves with no thumb on the list.

-- an entry by its key ("npc:ID", "object:ID")
function FX.entryOf(key)
	local side, id = key:match("^(%a+):(%d+)$")
	id = tonumber(id)
	if side == "npc" then return book.npcs[id] end
	if side == "object" then return book.objects[id] end
end

-- entry e to be indexed again, in the background
function FX.mark(e)
	local key = keyOf(e)
	if FX.dirty[key] then return end
	FX.dirty[key] = e
	FX.qt = FX.qt + 1
	FX.q[FX.qt] = key
end
-- a name arrived (an item's or a quest's: t is FX.waitItem or FX.waitQuest): its holders again
function FX.arrived(t, id)
	local holders = t[id]
	if not holders then return end
	t[id] = nil
	for _, e in pairs(holders) do FX.mark(e) end
	if C.BookWarm and C.Ready() then C.BookWarm:Show() end
end

-- what a thing is, in words a player searches by (the service field's besides its services)
FX.KIND_WORDS = { vendor = "Vendor", trainer = "Trainer", giver = "Quest giver" }
-- entry e's fields as the game names them now; a name it has not sent is asked for, and the entry
-- waits for it (FX.waitItem, FX.waitQuest), a creature it has not named tried again (FX.unnamed)
function FX.fields(e)
	local key = keyOf(e)
	local f = { name = {}, title = {}, service = {}, ware = {}, lesson = {}, drop = {}, gave = {}, quest = {}, zone = {} }
	local function item(id, into)
		local name = C_Item.GetItemNameByID(id)
		if name then into[#into + 1] = name return end
		FX.waitItem[id] = FX.waitItem[id] or {}
		FX.waitItem[id][key] = e
		if not askedItems[id] then
			askedItems[id] = true
			C_Item.RequestLoadItemDataByID(id)
		end
	end
	if e.npc then
		if C.NpcNamed(e.npc) then f.name[1] = C.NpcName(e.npc) else FX.unnamed[key] = e end
		f.title[1] = C.NpcTitle(e.npc)
	else
		f.name[1] = nameOf(e)
	end
	for _, what in ipairs(B.Services(e)) do f.service[#f.service + 1] = SERVICE[what] end
	for kind, word in pairs(FX.KIND_WORDS) do
		if B.Holds(e, kind) then f.service[#f.service + 1] = word end
	end
	if e.vendor and e.vendor.repair then f.service[#f.service + 1] = "Repairs" end
	for _, w in ipairs(e.vendor and e.vendor.rows or {}) do item(w.item, f.ware) end
	for _, w in ipairs(e.trainer and e.trainer.rows or {}) do
		if w.item then item(w.item, f.lesson)
		elseif w.spell then
			local name = C_Spell.GetSpellName(w.spell)
			if name then f.lesson[#f.lesson + 1] = name end
		end
	end
	local D = e.npc and WC.LootData
	local mob = D and D.Mob and D.Mob(e.npc)
	local s = mob and mob.sections and mob.sections[1]
	for _, d in ipairs(s and s.drops or {}) do item(d.id, f.drop) end
	for id in pairs(e.gave or {}) do item(id, f.gave) end
	for _, q in ipairs(questsOf(e)) do
		local title = C_QuestLog.GetTitleForQuestID(q)
		if title then f.quest[#f.quest + 1] = title
		else
			FX.waitQuest[q] = FX.waitQuest[q] or {}
			FX.waitQuest[q][key] = e
			if not askedQuests[q] then
				askedQuests[q] = true
				if C_QuestLog.RequestLoadQuestByID then C_QuestLog.RequestLoadQuestByID(q) end
			end
		end
	end
	for m in pairs(e.maps) do
		if not isWide(m) then f.zone[#f.zone + 1] = zoneName(m) end
	end
	return f
end

-- The index's share of the frame's slice (after the places'): the entries marked, one at a time,
-- until the slice is spent. Built once every entry was indexed after the journal was read.
function FX.work()
	if not C.Ready() then return end
	if not FX.seeded then
		FX.seeded = true
		for _, t in ipairs({ book.npcs, book.objects }) do
			for _, e in pairs(t) do FX.mark(e) end
		end
	end
	-- creatures the game had not named: asked again at its own pace (C.NpcName's, a few seconds)
	local now = GetServerTime()
	if next(FX.unnamed) and now >= (FX.retry or 0) then
		FX.retry = now + 5
		for key, e in pairs(FX.unnamed) do
			FX.unnamed[key] = nil
			FX.mark(e)
		end
	end
	if sliceFrame ~= frameNo then sliceFrame, sliceStart = frameNo, debugprofilestop() end
	while FX.qh <= FX.qt and debugprofilestop() - sliceStart < BUDGET do
		local key = FX.q[FX.qh]
		FX.q[FX.qh] = nil
		FX.qh = FX.qh + 1
		local e = FX.dirty[key]
		FX.dirty[key] = nil
		-- only what some list holds (an object never opened, a fishing bobber: none)
		if e and B.KindOf(e) then C.Find.Set(FX.ix, key, FX.fields(e)) elseif e then C.Find.Remove(FX.ix, key) end
	end
	if FX.qh > FX.qt then
		FX.q, FX.qh, FX.qt = {}, 1, 0
		FX.built = true
	end
end

-- the words the search holds: what matches them asked of the index now (held until they change)
function FX.search(text)
	text = (text or ""):match("^%s*(.-)%s*$")
	if text == FX.query then return end
	FX.query, FX.hits, FX.n = text, {}, 0
	for _, h in ipairs(C.Find.Query(FX.ix, text)) do
		if FX.entryOf(h.key) then
			FX.hits[h.key] = h
			FX.n = FX.n + 1
		end
	end
	listDirty = true
end

-- whether typing is possible now: the keys with the mouse, the controller's keyboard addon with the pad
function FX.canType() return WC.Mouse() or SimpleControllerKeyboard ~= nil end
function FX.help()
	local how = FX.canType() and "Cross types (with the mouse, a click and the keys)."
		or "Typing needs Simple Controller: Keyboard; the needs below need none."
	return ("Searches what Harvest saw: names, titles, services, what is sold, taught or dropped, what an object gave, quests and zones, by the start of each word. %s"):format(how)
end
function FX.header()
	if FX.query == "" then return "Find" end
	return ("Find: %s"):format(plural(FX.n, "match", "matches"))
end

-- The quick picks: a need, and what answers it (a service, a vendor that repairs, a trainer of a
-- kind the game gave: C_Trainer.GetTrainerType, 0 general (class trainers, weapon masters), 2 a
-- profession's, 3 a pet trainer's; riding unmeasured)
FX.PICKS = {
	{ key = "repair", name = "Repair", of = function(e) return e.vendor ~= nil and e.vendor.repair == true end },
	{ key = "mailbox", name = "Mailbox", services = { mailInfo = true } },
	{ key = "bank", name = "Bank", services = { banker = true, characterBanker = true, accountBanker = true } },
	{ key = "flight", name = "Flight master", services = { taxiNode = true } },
	{ key = "inn", name = "Innkeeper", services = { binder = true } },
	{ key = "auction", name = "Auctioneer", services = { auctioneer = true } },
	{ key = "stable", name = "Stable master", services = { stableMaster = true } },
	{ key = "class", name = "Class and weapon trainers", trainer = TRAINER.general },
	{ key = "profession", name = "Profession trainers", trainer = TRAINER.profession },
	{ key = "pet", name = "Pet trainers", trainer = TRAINER.pet },
	{ key = "unkind", name = "Trainers of no recorded kind", trainer = false },
}
function FX.answers(e, p)
	if p.of then return p.of(e) end
	if p.services then
		for _, w in ipairs(B.Services(e)) do
			if p.services[w] then return true end
		end
		return false
	end
	if not B.Holds(e, "trainer") then return false end
	local t = e.trainer and e.trainer.type
	if p.trainer == false then return t == nil end
	return t == p.trainer
end

-- why a match matched, in a row's words: what it is for its name; its title or service as the
-- game names it; else the field's verb and the text ("sells Linen Cloth"), a drop with its tally
FX.WHY = { ware = "sells", lesson = "teaches", drop = "drops", gave = "gave", quest = "quest", zone = "seen in" }
function FX.why(e, hit)
	if hit.field == "name" then return says(e, B.KindOf(e) or "creature") end
	if hit.field == "title" or hit.field == "service" then return hit.why end
	local words = ("%s %s"):format(FX.WHY[hit.field], hit.why)
	if hit.field == "drop" then
		local D = WC.LootData
		local mob = D and D.Mob and D.Mob(e.npc)
		local s = mob and mob.sections and mob.sections[1]
		for _, d in ipairs(s and s.drops or {}) do
			if C_Item.GetItemNameByID(d.id) == hit.why then return ("%s, %d of %d kills"):format(words, d.n, s.times) end
		end
	end
	return words
end

-- entry e's row in Find's list: a match's (hit) or a pick's (pick, its key); here: on the player's
-- map, its place asked and where it stands from the player at px, py; elsewhere its zone
function FX.row(e, map, px, py, hit, pick)
	local r = { key = keyOf(e) .. (pick and (":" .. pick) or ""), e = e, name = nameOf(e), mark = #gapsOf(e) > 0 }
	if B.QuestsAt(e) then
		local q = questCounts(e)
		r.offered, r.ready = q.offered > 0, q.ready > 0
	end
	local why = hit and FX.why(e, hit) or says(e, B.KindOf(e) or "creature")
	if map and e.maps[map] then
		r.map = map
		r.placed, r.pending, r.old = placeOf(e, map)
		r.where = r.pending and "" or whereWords(r.placed, px, py)
		r.dist = B.Distance(r.placed, px, py)
		-- one whose place is still being found ranks after those placed here, among this zone's
		if r.dist == nil then r.away = zoneName(map) end
		r.line = fitted(r.where, why)
	else
		local at = lastMap(e)
		r.map, r.away = at, at and zoneName(at) or nil
		r.line = fitted(at and ("in " .. zoneName(at)) or "place not recorded", why)
	end
	r.best, r.whole, r.exact = hit and hit.best or 0, hit and hit.whole or 0, hit and hit.exact or false
	return r
end
-- the quick pick of key k (FX.PICKS')
function FX.pick(k)
	for _, p in ipairs(FX.PICKS) do
		if p.key == k then return p end
	end
end
-- the rows of entry e in Find's list as drawn: its match's, or its row among a pick's answers
-- entered; with no words at the first level, the picks it answers (their rows count it)
function FX.rowsFor(e)
	local top = lev:Top()
	if top and top.pick then
		return FX.answers(e, FX.pick(top.pick)) and { FX.row(e, drawnMap, drawnX, drawnY, nil, top.pick) } or {}
	end
	if FX.query ~= "" then
		local hit = FX.hits[keyOf(e)]
		return hit and { FX.row(e, drawnMap, drawnX, drawnY, hit) } or {}
	end
	local out = {}
	for _, p in ipairs(FX.PICKS) do
		if FX.answers(e, p) then out[#out + 1] = { name = p.key } end
	end
	return out
end

-- Find's list: returns rows, the player's map, whether it waits (no rows: the journal being read,
-- the index being built, or a fresh look's places being found), and whether an order was taken
-- anew for a fresh look. With no words, its first level is the box and the quick picks, each a set
-- entered with cross (Style.Levels: the list its answers, nearest first, the head naming it,
-- circle back; the player, 2026-12-04: no group is a row that opens in place); with words, the box
-- and the matches.
function FX.entries()
	local map, px, py = player()
	if not (C.Ready() and FX.built) then return {}, map, true, false end
	local top = lev:Top()
	local pick = top and top.pick
	local box = { key = "find:box", box = true, name = FX.query ~= "" and ("Search: " .. FX.query) or "Search",
		line = FX.canType() and (FX.query ~= "" and "cross to change the words" or "a name, a ware, a quest, a zone")
			or "typing needs Simple Controller: Keyboard" }
	if FX.query == "" and not pick then
		-- the picks: each says how many answer it here and in all (a pick none answers says why)
		local out = { box }
		local heads = {}
		for _, p in ipairs(FX.PICKS) do heads[p.key] = { key = "pick:" .. p.key, pick = p.key, name = p.name, map = map, list = {}, here = 0, n = 0, unknown = 0 } end
		for _, t in ipairs({ book.npcs, book.objects }) do
			for _, e in pairs(t) do
				rowSaid[keyOf(e)] = sig(e, FX.rowsFor(e))
				for _, p in ipairs(FX.PICKS) do
					local h = heads[p.key]
					if FX.answers(e, p) then
						h.n = h.n + 1
						if map and e.maps[map] then
							h.here = h.here + 1
							h.list[#h.list + 1] = e
						end
					elseif p.key == "repair" and e.vendor and e.vendor.repair == nil then
						h.unknown = h.unknown + 1
					end
				end
			end
		end
		for _, p in ipairs(FX.PICKS) do
			local h = heads[p.key]
			if h.n > 0 then
				h.line = join({ ("%d here"):format(h.here), h.n > h.here and ("%d elsewhere"):format(h.n - h.here) or nil }, ", ")
			elseif p.key == "repair" and h.unknown > 0 then
				h.line = "fills as shops are reopened"
			else
				h.line = "none seen yet"
			end
			-- the trainers read before a kind was recorded: a pick only while there are some
			if p.key ~= "unkind" or h.n > 0 then out[#out + 1] = headed(h, h.line, h.list) end
		end
		local taken = fresh
		fresh = false
		return out, map, false, taken
	end
	-- the rows to rank: the matches', or the pick's answers
	local all = {}
	if pick then
		local p = FX.pick(pick)
		for _, t in ipairs({ book.npcs, book.objects }) do
			for _, e in pairs(t) do
				if FX.answers(e, p) then all[#all + 1] = FX.row(e, map, px, py, nil, pick) end
			end
		end
	else
		for key, hit in pairs(FX.hits) do
			local e = FX.entryOf(key)
			if e then all[#all + 1] = FX.row(e, map, px, py, hit) end
		end
	end
	-- the order: taken anew for a fresh look, other words, another pick, another map, and as
	-- Nearby's when the player moved with no thumb on the list; a fresh look waits for its places, a
	-- query never (its rows still being placed rank after the placed, until the next order)
	local new = fresh or not order or order.list ~= "find" or order.map ~= map or order.query ~= FX.query or order.pick ~= pick
	local moved = order and px and (px ~= order.x or py ~= order.y)
	local retake = new or not held() or (moved and not inDetails)
	local pending, old = false, false
	for _, r in ipairs(all) do
		pending = pending or r.pending
		old = old or r.old
	end
	local behind = pending or (retake and old)
	local taken = false
	if fresh and behind then return {}, map, true, false end
	if retake and (new or not behind) then
		table.sort(all, C.Find.Before)
		local rank = {}
		for i, r in ipairs(all) do rank[r.key] = i end
		taken = new and fresh
		order = { list = "find", map = map, rank = rank, x = px, y = py, query = FX.query, pick = pick }
		fresh = false
	end
	table.sort(all, byRank(order.rank))
	local out = pick and {} or { box }
	for _, r in ipairs(all) do
		out[#out + 1] = r
		rowSaid[keyOf(r.e)] = sig(r.e, { r })
	end
	return out, map, false, taken
end

-- The Zones door's first level: a row a zone (the player, 2026-12-04: a group is never a row that
-- opens in place; cross goes into a zone, circle comes back): how many of Nearby's filter were seen
-- there, and the marks of what is there. Every zone a
-- thing was seen in holds it (a continent only for one seen on nothing narrower); what the journal
-- holds with no map on record is the last row, "Place not recorded". The player's zone first, then
-- by name.
local function zonesList(pmap)
	if not C.Ready() then return {}, pmap, true, false end
	local fk = L.filter
	local zones, none = {}, { list = {}, n = 0 }
	for _, t in ipairs({ book.npcs, book.objects }) do
		for _, e in pairs(t) do
			if B.Holds(e, fk) then
				rowSaid[keyOf(e)] = sig(e, nil)
				local count = fk == "service" and #B.Services(e) or 1
				local narrow, any = false, false
				for map in pairs(e.maps) do
					any = true
					if not isWide(map) then narrow = true end
				end
				for map in pairs(e.maps) do
					if not narrow or not isWide(map) then
						local z = zones[map] or { map = map, list = {}, n = 0 }
						zones[map] = z
						z.list[#z.list + 1] = e
						z.n = z.n + count
					end
				end
				if not any then
					none.list[#none.list + 1] = e
					none.n = none.n + count
				end
			end
		end
	end
	local zs = {}
	for _, z in pairs(zones) do
		z.name = zoneName(z.map)
		zs[#zs + 1] = z
	end
	table.sort(zs, function(a, b)
		if (a.map == pmap) ~= (b.map == pmap) then return a.map == pmap end
		if a.name ~= b.name then return a.name < b.name end
		return a.map < b.map
	end)
	local out = {}
	for _, z in ipairs(zs) do
		out[#out + 1] = headed({ key = "zone:" .. z.map, zone = z.map, name = z.name, list = z.list, map = z.map },
			plural(z.n, "seen there", "seen there"), z.list)
	end
	if none.n > 0 then
		out[#out + 1] = headed({ key = "none", none = true, name = "Place not recorded", list = none.list },
			plural(none.n, "listed", "listed"), none.list)
	end
	local taken = fresh
	fresh = false
	return out, pmap, false, taken
end

-- The labelled runs of a list here: quest givers by what there is to do there (the critique's
-- sixth round: to hand in, to take, none to take now, quests not read), To do's everything by
-- what to do (B.TODO); each label is no stop (list:Label) and counts its run. nil: no runs.
local RUNS = {
	giver = { groups = { { key = "handin", name = "To hand in" }, { key = "take", name = "To take" },
		{ key = "nothing", name = "None to take now" }, { key = "notread", name = "Quests not read" } },
		of = function(r) return (r.ready and "handin") or (r.offered and "take") or (r.e.read and "nothing") or "notread" end },
	todo = { groups = B.TODO, of = function(r) return r.todo end },
}
local runLabels = {} -- row index -> its label, as the last list made them

-- The list: returns rows, its map, whether its places are being found (no order yet), and whether
-- an order was taken anew for a fresh look (the cursor then goes to the first). A list of things is
-- the player's map's (Nearby, To do), or a zone's (the Zones door's second level: the player's own
-- zone is a list here); here, the order is by distance, elsewhere by name.
local function entries()
	local lk = listKey()
	runLabels = {}
	if lk == "find" then return FX.entries() end
	local pmap, px, py = player()
	if lk == "zones" then return zonesList(pmap) end
	local top = lev:Top()
	local map = top and top.zone or (not top and pmap) or nil
	local here = map ~= nil and map == pmap
	local id = lk .. (top and (":" .. tostring(top.zone or "none")) or "")
	-- the entries the list may hold: To do's are every listed one's (each asked for its items)
	local cands = {}
	for _, t in ipairs({ book.npcs, book.objects }) do
		for _, e in pairs(t) do
			local at = (map and e.maps[map]) or (top and top.none and next(e.maps) == nil)
			if at and B.Holds(e, lk == "todo" and "all" or lk) then cands[#cands + 1] = e end
		end
	end
	if not here then
		-- another zone's things, or those with no place on record: by name, nothing to wait for but
		-- the journal
		if not C.Ready() then return {}, map, true, false end
		local out = {}
		for _, e in ipairs(cands) do
			local rs = rowsOf(lk, e, map, false)
			rowSaid[keyOf(e)] = sig(e, rs)
			for _, r in ipairs(rs) do out[#out + 1] = r end
		end
		table.sort(out, function(a, b) if a.name ~= b.name then return a.name < b.name end return a.key < b.key end)
		local taken = fresh
		fresh = false
		return out, map, false, taken
	end
	local rows0 = {}
	local pending, old = not C.Ready(), false
	for _, e in ipairs(cands) do
		-- its place asked before its rows: a To do row may wait on it (a creature known only to an
		-- area), and the list waits for it rather than grow a row when it comes
		local _, pend = placeOf(e, map)
		pending = pending or pend
		local rs = rowsOf(lk, e, map, true, px, py)
		rowSaid[keyOf(e)] = sig(e, rs)
		for _, r in ipairs(rs) do
			if lk ~= "todo" or L.todo == "all" or r.todo == L.todo then
				r.dist = B.Distance(r.placed, px, py)
				pending = pending or r.pending
				old = old or r.old
				rows0[#rows0 + 1] = r
			end
		end
	end
	-- the order, a function of where the player stands: taken anew for a fresh look or another list
	-- or map, at a draw after the player moved (never while the cursor is in the details: the
	-- cursor stays on its entry as rows move, drawn below; a draw comes when a row's words would
	-- change, the tick's), and at every draw while no thumb is on the list; records and places
	-- solved again never move rows under a thumb (the critique's fifth round: held for a whole
	-- look, 43 of 95 rows out of the order their words said after a 400 yd walk). Taken once the
	-- journal is read and the places of the rows here are found and current (pending, old: asked
	-- of the places, the one truth)
	local new = fresh or not order or order.list ~= id or order.map ~= map
	local moved = order and px and (px ~= order.x or py ~= order.y)
	local retake = new or not held() or (moved and not inDetails)
	local behind = pending or (retake and old)
	local waiting = new and behind
	if waiting then
		-- what the wait is for, counted by its bar (W): every place of the list not found or not current
		for _, e in ipairs(cands) do
			if e.npc then
				local k = e.npc .. ":" .. map
				if places[k] == nil or stale[k] then L.W.awaited[k] = true end
			end
		end
	end
	local taken = false
	if retake and not behind then
		table.sort(rows0, byDistance)
		local rank = {}
		for i, r in ipairs(rows0) do rank[r.key] = i end
		taken = new and fresh
		order = { list = id, map = map, rank = rank, x = px, y = py }
		fresh = false
	end
	-- while waiting, no rows at all: one calm state replaced once by the whole list (the player,
	-- 2026-12-04: "like you weren't even looking at the same screen")
	if waiting or not order then return {}, map, waiting, false end
	table.sort(rows0, byRank(order.rank))
	local runs = RUNS[lk]
	if lk == "todo" and L.todo ~= "all" then runs = nil end
	if not runs then return rows0, map, false, taken end
	local out = {}
	for _, g in ipairs(runs.groups) do
		local start = #out + 1
		for _, r in ipairs(rows0) do
			if runs.of(r) == g.key then out[#out + 1] = r end
		end
		if #out >= start then runLabels[start] = ("%s  %s%d|r"):format(g.name, S.GREY, #out - start + 1) end
	end
	return out, map, false, taken
end

local page, list, content, detail, rows, ledger, views, empty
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
	local pmap, ppx, ppy = player()
	if not (on and pmap == on.map and ppx) then
		return arrow:Hide()
	end
	arrow:ClearAllPoints()
	arrow:SetPoint("CENTER", canvas, "TOPLEFT", ppx / on.m.w * on.CW, -ppy / on.m.h * on.CH)
	local facing = GetPlayerFacing()
	arrow:SetRotation(facing and not hidden(facing) and facing or 0)
	arrow:Show()
end

local framed -- { map, box, VW, VH } as last laid (one state with shownOn: cleared together)
-- The framing eases (the player, 2026-12-04: the map "jerks / steps discretely"): cur, the framing
-- shown, approaches target, the one laid last, each frame by 1 - e^(-dt / EASE) of the way (frame
-- rate independent; 0.5 px is reached in about 0.25 s), the centre in yards and the scale in its
-- logarithm, so each approaches its own target without overshoot; a new target mid-move
-- continues from where cur is. Another map, or another size, is shown at once. Only while it
-- moves does a frame run (the ease's frame's OnUpdate, removed at rest); the art, the marks and the
-- arrow are placed at cur each frame of it. A framing: { map, m, layer, VW, VH, cx, cy, px } (px: the
-- view's units a yard).
-- E: EASE, cur, target, frame (the ease's), marks (those drawMap laid, in yards: { x, y, r?,
-- colour? (a disc), atlas?, lit? (a pin) }), apply, step
local E = { EASE = 0.04, frame = CreateFrame("Frame"), marks = {} }
local function noMap()
	mini:Hide()
	shownOn, framed, E.cur, E.target, E.scale = nil, nil, nil, nil, nil
	E.frame:SetScript("OnUpdate", nil)
	E.marks = {}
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

-- the canvas, the art and shownOn at framing s; true when its scale changed (the marks, laid on
-- the canvas at its scale, are then placed again; a move alone carries them with it)
function E.apply(s)
	local m, layer, VW, VH = s.m, s.layer, s.VW, s.VH
	local scale = s.px * m.w / layer.layerWidth
	local CW, CH = layer.layerWidth * scale, layer.layerHeight * scale
	local rescaled = scale ~= E.scale
	if rescaled then
		E.scale = scale
		canvas:SetSize(CW, CH)
		art:Layout(scale)
	end
	local ox, oy = VW / 2 - s.cx / m.w * CW, VH / 2 - s.cy / m.h * CH
	ox = CW <= VW and (VW - CW) / 2 or math.max(VW - CW, math.min(0, ox))
	oy = CH <= VH and (VH - CH) / 2 or math.max(VH - CH, math.min(0, oy))
	canvas:ClearAllPoints()
	canvas:SetPoint("TOPLEFT", view, "TOPLEFT", ox, -oy)
	art:Cull(-ox / CW, -oy / CH, (VW - ox) / CW, (VH - oy) / CH)
	shownOn = { map = s.map, m = m, CW = CW, CH = CH }
	return rescaled
end
local placeMarks
-- one frame of the ease: cur a step toward target, the map drawn at it; at rest the frame stops
function E.step(_, dt)
	if not (E.cur and E.target) then return E.frame:SetScript("OnUpdate", nil) end
	local k = 1 - math.exp(-math.max(dt, 0) / E.EASE)
	E.cur.cx = E.cur.cx + (E.target.cx - E.cur.cx) * k
	E.cur.cy = E.cur.cy + (E.target.cy - E.cur.cy) * k
	E.cur.px = E.cur.px * (E.target.px / E.cur.px) ^ k
	if math.abs(E.target.cx - E.cur.cx) * E.cur.px < 0.5 and math.abs(E.target.cy - E.cur.cy) * E.cur.px < 0.5
		and math.abs(E.target.px / E.cur.px - 1) * math.max(E.cur.VW, E.cur.VH) < 0.5 then
		E.cur.cx, E.cur.cy, E.cur.px = E.target.cx, E.target.cy, E.target.px
		E.frame:SetScript("OnUpdate", nil)
	end
	if E.apply(E.cur) then
		placeMarks()
		drawArrow()
	end
end
C.BookEase = { frame = E.frame, framing = function() return E.cur, E.target end } -- the window test steps it

-- the view of map that holds box (yards: x0, y0, x1, y1, or nil for the whole map), laid once:
-- eased to from the framing shown on the same map and size, else shown at once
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
	-- art drawn anew is laid at no scale yet
	if not f or f.map ~= map then E.scale = nil end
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
	E.target = { map = map, m = m, layer = layer, VW = VW, VH = VH, cx = cx, cy = cy, px = math.max(whole, VW / span) }
	framed = { map = map, box = box, VW = VW, VH = VH }
	if E.cur and E.cur.map == map and E.cur.VW == VW and E.cur.VH == VH and E.cur.layer == layer then
		-- a change of scale under a pixel at the view's edge is taken at once: only the centre eases
		-- (a walk changes the box a little at every draw; each step of scale lays every mark again)
		if math.abs(E.target.px / E.cur.px - 1) * math.max(VW, VH) < 1 then E.cur.px = E.target.px end
		E.frame:SetScript("OnUpdate", E.step)
	else
		E.cur = { map = map, m = m, layer = layer, VW = VW, VH = VH, cx = cx, cy = cy, px = E.target.px }
		E.frame:SetScript("OnUpdate", nil)
	end
	E.apply(E.cur)
	return shownOn
end

-- the marks drawMap laid, at the framing shown
placeMarks = function()
	local f = shownOn
	if not f then return end
	local m = f.m
	local nd, np = 0, 0
	for _, k in ipairs(E.marks) do
		local x, y = k.x / m.w * f.CW, k.y / m.h * f.CH
		if k.colour then
			nd = nd + 1
			local t = texture(discs, nd, "BORDER")
			t:SetTexture(DISC)
			t:SetVertexColor(unpack(k.colour))
			local r = math.max(k.r / m.w * f.CW, 2)
			t:SetSize(2 * r, 2 * r)
			t:ClearAllPoints()
			t:SetPoint("CENTER", canvas, "TOPLEFT", x, -y)
		else
			np = np + 1
			local t = texture(pins, np, k.lit and "OVERLAY" or "ARTWORK")
			if WC.HasAtlas(k.atlas) then t:SetAtlas(k.atlas) else t:SetColorTexture(S.BRONZE_LIT[1], S.BRONZE_LIT[2], S.BRONZE_LIT[3], 0.95) end
			local size = k.lit and PIN or DIM_PIN
			t:SetSize(size, size)
			t:SetAlpha(k.lit and 1 or C.MapArt.LOOK.dimAlpha)
			t:ClearAllPoints()
			t:SetPoint("CENTER", canvas, "TOPLEFT", x, -y)
		end
	end
	hideFrom(discs, nd)
	hideFrom(pins, np)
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
			-- an area holding a spot adds nothing to where it stands (B.Apart)
			for _, p in ipairs(B.Apart(r.placed)) do take(p.x, p.y, p.r) end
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
	-- a zone's things on it, a quick pick's answers on the player's map
	local map = h.zone or (h.pick and h.map)
	for _, e in ipairs(h.list or {}) do out[#out + 1] = { e = e, map = map, placed = map and placeOf(e, map) or nil } end
	return out
end
-- the map for the rows drawn and the chosen one: the player's zone round them, else the chosen's
-- zone; for a zone's row, its overview: the zone whole, its things dim; for a quick pick's, the
-- player's zone round its answers
local function drawMap(found)
	if not laid then return noMap() end
	local pmap = player()
	local heading = found and (found.zone or found.none or found.pick)
	local items = heading and headingItems(found) or shownRows
	local map = showZone or (found and found.map) or pmap
	local box
	if heading then box = found.pick and boxOf(map, items) or nil
	elseif map == pmap and not showZone then box = boxOf(map, found and found.e and { found } or {}) end
	local f = map and frame(map, box)
	if not f then return noMap() end
	mini:Show()
	-- the marks in yards, placed at the framing shown (placeMarks, again each frame of an ease)
	E.marks = {}
	local function at(x, y) return x, y end
	local function disc(p, colour) E.marks[#E.marks + 1] = { x = p.x, y = p.y, r = p.r, colour = colour } end
	local function pin(x, y, atlas, lit) E.marks[#E.marks + 1] = { x = x, y = y, atlas = atlas, lit = lit } end
	local function atlasOf(r) return (r.e.gather and NODES[r.e.gather]) or ATLAS[B.KindOf(r.e) or "creature"] end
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
		for _, p in ipairs(B.Apart(placed)) do disc(p, AREA) end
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
	placeMarks()
	mapNote:SetText(showZone and S.GREY .. zoneName(showZone) .. "|r" or found and found.e and not placed and found.map == map and S.GREY .. "Its spot is not known yet|r"
		or heading and S.GREY .. zoneName(map) .. "|r" or "")
	drawArrow()
end

-- Where square aims for row r: the nearest of its places, as its words say (B.Place): its spots,
-- nearest first, with the spots to let go at; else (an area apart from its spots nearer, or none
-- but areas, or where it roams) the nearest point of the nearest one's edge from the player, a
-- place it may stand (never the middle), with the area to let go in; nil when there is nothing to
-- aim at (no place, the player off its map or already inside its area)
local function aimOf(r)
	local placed = r and r.e and r.map and (r.placed or placeOf(r.e, r.map))
	local m = r and r.map and C.Map(r.map)
	if not (placed and m) then return nil end
	local pmap, px, py = player()
	local name = (r.name:gsub("^%s+", ""))
	local here = pmap == r.map and px
	if #placed.spots > 0 and (not here or B.Place(placed, px, py) == "spot") then
		local pts = {}
		for _, p in ipairs(placed.spots) do
			pts[#pts + 1] = { map = r.map, x = p.x / m.w * 100, y = p.y / m.h * 100,
				d = here and (p.x - px) ^ 2 + (p.y - py) ^ 2 or 0 }
		end
		table.sort(pts, function(a, b) return a.d < b.d end)
		return pts, nil, placed.spots
	end
	if not here then return nil end
	local nearest, edge
	for _, l in ipairs({ B.Apart(placed), placed.patches or {} }) do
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
-- what is aimed at, to let go on arrival: { key, e, map, area = { x, y, r } (let go once the player
-- is inside it, or its thing has a spot) or spots = { { x, y }, ... } (let go once the player stands
-- within a window's reach of one, T.WINDOW: the reach that made it a spot) }
local aimed
local function aimAt(r)
	if not (r and r.e) then return end
	local pts, area, spots = aimOf(r)
	if not pts then return end
	WC.Aim.Set("compendium", keyOf(r.e), pts, (r.name:gsub("^%s+", "")))
	aimed = { key = keyOf(r.e), e = r.e, map = r.map, area = area, spots = spots }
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

-- the cursor in the details or out: circle is back to the entry while it is in, else back out of a
-- level (Style.Levels: a zone entered), else the window's own
local back, popLevel
local function setInDetails(on)
	inDetails = on
	if page and page.pad then page.pad.circle = on and back or lev:Circle(popLevel) end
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
	b.lit:SetTexture(ART.lit)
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
			-- a pet trainer's cost is training points, every other's copper (Trainers.lua)
			local cost = (w.cost or 0) > 0 and (e.trainer.type == TRAINER.pet and plural(w.cost, "training point", "training points") or money(w.cost)) or ""
			if w.item then
				-- a lesson that is an item (schema 17: the service's tooltip an item's)
				out[#out + 1] = { texture = C_Item.GetItemIconByID(w.item) or NO_ICON, quality = C_Item.GetItemQualityByID(w.item),
					name = itemName(w.item) or "An item the game has not sent yet", count = need, worth = cost, link = { item = w.item } }
			else
				out[#out + 1] = { texture = C_Spell.GetSpellTexture(w.spell) or NO_ICON, name = C_Spell.GetSpellName(w.spell) or "A spell the game has not sent yet",
					count = need, worth = cost, link = { spell = w.spell } }
			end
		end
		if #out == 0 then out[1] = { name = S.GREY .. "Teaches nothing|r", count = "", worth = "" } end
		if not e.trainer.whole then
			-- what the read says: a filter off, lessons the game hid, or (a read before schema 5,
			-- whose filter word counted the used filter too) not known; a list read with a filter on
			-- is what its reader could learn then: whose it was, on a row of its own (the plate's right
			-- holds only its prices: there it was cut)
			local why = (e.trainer.filtered and "A filter hid some lessons") or (e.trainer.hid and "Some lessons were hidden")
				or "Whether a filter hid some is not known"
			local whose = (e.trainer.by == me() and "Read by you") or (e.trainer.by and e.trainer.by ~= "?" and "Read by an alt") or nil
			if whose then table.insert(out, 1, { name = S.GREY .. whose .. "|r", count = "", worth = "" }) end
			table.insert(out, 1, { name = S.GREY .. why .. "|r", count = "", worth = "" })
		end
		section("Teaches", priced(e.trainer), out)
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
		-- a window opened: since when; else what its gossip options offer
		if SERVICE[what] then out[#out + 1] = { name = SERVICE[what], count = e.windows[what] and "used since" or "offered", worth = day(e.windows[what]) } end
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
	for m, t in pairs(e.maps) do
		if not isWide(m) then out[#out + 1] = { name = zoneName(m), count = "", worth = day(t), t = t, job = { zone = m } } end
	end
	table.sort(out, function(a, b) return a.t > b.t end)
	if #out > 1 then section("Seen in", nil, out) end
	-- where it stands: never solved here (a place not known yet is queued; the page says so and
	-- is drawn again when it comes)
	local placed, finding = r.placed, r.pending
	if r.map and not placed then placed, finding = placeOf(e, r.map) end
	-- what the journal holds of a creature besides (the critique's sixth round: 782 of 869 creature
	-- pages were a head over empty stone): its levels, kills, when first and last seen, how many
	-- places it is known at here, whether it could be fought
	if e.npc then
		out = {}
		if levels(e) then out[#out + 1] = { name = "Levels read", count = "", worth = levels(e):gsub("^level ", "") } end
		if e.kills > 0 then out[#out + 1] = { name = "Killed", count = "", worth = plural(e.kills, "time", "times") } end
		-- its corpses' loot windows, and how many held nothing (an empty window tied to its corpse)
		if e.corpses > 0 then
			out[#out + 1] = { name = "Corpses opened", count = "", worth = join({ tostring(e.corpses), e.empty > 0 and ("%d empty"):format(e.empty) or nil }, ", ") }
		end
		if placed then
			local spots, areas = #placed.spots, #B.Apart(placed)
			if placed.patches then out[#out + 1] = { name = "Roams", count = "", worth = plural(#placed.patches, "patch seen", "patches seen") }
			elseif spots + areas > 0 then
				out[#out + 1] = { name = "Known at", count = "", worth = join({ spots > 0 and plural(spots, "spot", "spots") or nil,
					areas > 0 and plural(areas, "area", "areas") or nil }, ", ") }
			end
		end
		if e.attack then out[#out + 1] = { name = "Could be fought", count = "", worth = "" } end
		if e.first then out[#out + 1] = { name = "First seen", count = "", worth = day(e.first) } end
		if e.last and day(e.last) ~= day(e.first) then out[#out + 1] = { name = "Last seen", count = "", worth = day(e.last) } end
		section("Seen", nil, out)
	end
	-- what a visit would still tell (Nearby's: what the row's dot means), or, opened from To do,
	-- everything to do about it (B.Todo: its quests, its gaps, a first kill, its spot), each aiming at it
	out = {}
	local lk = listKey()
	local aims = aimOf(r) and { aim = true } or nil
	if lk == "todo" then
		for _, t in ipairs(todosOf(e, r.map and r.map == player() and placed or nil)) do
			out[#out + 1] = { name = t.words, count = "", worth = "", job = aims }
		end
		section("To do", nil, out)
	else
		for _, g in ipairs(gapsOf(e)) do out[#out + 1] = { name = g.words, count = "", worth = "", job = aims } end
		section("Still to learn", nil, out)
	end

	-- the page leads with why it was opened: To do's items, else the list's own section (for
	-- Nearby's every kind, the thing's own kind's), then what a visit would still tell, then the rest
	local FIRST = { vendor = "Sells", trainer = "Teaches", giver = "Quests", service = "Services" }
	local lead = lk == "todo" and "To do" or FIRST[(lk == "all" or lk == "find") and B.KindOf(e) or lk]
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
	-- the head's words of where it stands, as the tick compares them (wordsMoved)
	headWhere, headMapped = (r.map == pmap and not finding) and where or nil, W0 >= NARROW
	local about
	if e.npc then
		-- the game's own title first: what it is
		local reaction = REACTION[e.reaction or 0]
		about = join({ titleOf(e), e.vendor and e.vendor.repair and "repairs" or nil, levels(e), CLASS[e.class or ""], reaction,
			e.attack and reaction ~= "hostile" and reaction ~= "hated" and "can be fought" or nil }, ", ")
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
	-- a thing with no place on record has no map (the critique's sixth round: it showed the
	-- player's surroundings, implying it was near): its words take the width
	local aside = (narrow or not r.map) and 0 or math.min(MAP_W, math.floor(W * ASIDE))
	if aside == 0 then lay(nil) end
	-- the grey line holds what fits its width (Style.Ledger's: left of the map, else the pane's), the
	-- title first, never cut
	about = fitted(nil, about, aside > 0 and W - aside - 10 or W - 4)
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
-- the wait said: its words in the list's head, how far on its bar (L.W.bar, Style.Progress, at the
-- list's top while it waits), each frame while waiting
function L.W.paint()
	if not waiting then return L.W.bar:Hide() end
	local words, d, t, said = L.W.state()
	list.header:SetText(S.GREY .. words .. "|r")
	L.W.bar:Set(d, t, said)
	L.W.bar:Show()
end
drawChosen = function(r)
	if not (found and r and found.key == r.key) then showZone = nil end
	found = r
	detailStart = 1
	if detail:GetWidth() < 10 or detail:GetHeight() < 10 then return end
	if r and r.e then return redrawDetails() end
	ledger:Clear()
	for i = 1, #stops do stops[i]:Hide() end
	empty:SetWidth(detail:GetWidth() - 4)
	if r and (r.zone or r.none) then
		-- a zone's page (the Zones door's rows): its map, every thing there a pin, and the names of
		-- what it holds, read without a press (the grouped-lists review, 2026-12-04); what the journal
		-- holds with no map on record has no map, the why first
		local W, H = detail:GetWidth(), detail:GetHeight()
		local names = {}
		if r.none then names[1] = { name = S.GREY .. "Read before places were recorded|r", count = "", worth = "" } end
		local sorted = {}
		for _, e in ipairs(r.list) do sorted[#sorted + 1] = { name = nameOf(e), count = says(e, B.KindOf(e) or "creature"), worth = "" } end
		table.sort(sorted, function(a, b) return a.name < b.name end)
		for _, n in ipairs(sorted) do names[#names + 1] = n end
		local aside = (W < NARROW or r.none) and 0 or math.min(MAP_W, math.floor(W * ASIDE))
		if aside == 0 then lay(nil) end
		framed = nil
		ledger:Draw({ title = r.name, sub = r.line, head = H < LOW and HEAD_LOW or aside > 0 and HEAD_H or HEAD_TALL, aside = aside,
			twoLine = W < NARROW, gap = H < LOW and 0 or nil,
			place = aside > 0 and function(x, top, w, h) lay({ x = x, top = top, w = w, h = h }) end or nil,
			sections = { { label = r.none and "Listed" or "Seen there", right = "", rows = names } } })
		if aside > 0 then drawMap(r) end
		return
	end
	empty:ClearAllPoints()
	empty:SetPoint("TOPLEFT", 2, -4)
	if r and r.box then
		-- the search box's page: what a search reads, and how to type
		lay(nil)
		ledger:Draw({ title = "Search", sub = FX.query ~= "" and FX.query or nil, head = HEAD_LOW, sections = {} })
		empty:SetText(S.GREY .. FX.help() .. "|r")
		empty:SetWidth(detail:GetWidth() - 4)
		empty:ClearAllPoints()
		empty:SetPoint("TOPLEFT", 2, -(HEAD_LOW + 6))
		empty:Show()
		return
	end
	if r and r.pick then
		-- a quick pick's page: its overview, the map across the pane under its name and count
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
	local lk = listKey()
	local top = lev:Top()
	local zone = top and (top.none and "no recorded place" or zoneName(top.zone)) or zoneName(player())
	local words = waiting and "" or ("%s %s"):format(L.none(lk, zone), L.fill[lk])
	empty:SetText(S.GREY .. words .. "|r")
	empty:Show()
end

local rowMarks = {} -- row button -> its mark
local function chosenOf()
	for _, r in ipairs(shownRows) do
		if r.key == chosen then return r end
	end
end

-- the doors' row, the open one lit
local function paintViews() views:Paint(L.door) end

-- Ready before the first look (the player, 2026-12-04): once the journal is read, the places of
-- the creatures seen on the player's map are solved while the page is hidden, the page's own slice
-- a frame (BUDGET), out of a fight, and again for a map the player comes to; shown, the page's
-- OnUpdate solves instead (never two slices in one frame). It sleeps while nothing is left.
do
	local warm = CreateFrame("Frame")
	C.BookWarm = warm
	local warmedMap
	warm:SetScript("OnUpdate", function(self)
		if InCombatLockdown() or not C.Ready() then return end
		if page and page:IsVisible() then return self:Hide() end
		local map = player()
		if map and map ~= warmedMap then
			warmedMap = map
			local n = 0
			for _, e in pairs(book.npcs) do
				if e.maps[map] then
					local _, pend = placeOf(e, map)
					if pend then n = n + 1 end
				end
			end
			-- what a map's places cost to find in the background (C.LoadLog, for a look through the strip)
			C.LoadLog.warm = { map = map, began = GetTime(), places = n, frames = 0 }
		end
		frameNo = frameNo + 1
		solve()
		FX.work()
		local log = C.LoadLog.warm
		if log and not log.ended then log.frames = log.frames + 1 end
		if not job and qHead > qTail and FX.qh > FX.qt then
			if log and not log.ended then log.ended = GetTime() end
			self:Hide()
		end
	end)
	warm:RegisterEvent("PLAYER_ENTERING_WORLD")
	warm:RegisterEvent("ZONE_CHANGED_NEW_AREA")
	warm:RegisterEvent("ZONE_CHANGED")
	warm:RegisterEvent("ZONE_CHANGED_INDOORS")
	warm:SetScript("OnEvent", function(self) self:Show() end)
	C.OnSeen(function() if C.Ready() then warm:Show() end end)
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
	local zone = map and zoneName(map) or "this place"
	local lk, top = listKey(), lev:Top()
	local head = lk == "find" and lev:Head(FX.header()) or lk == "zones" and L.name()
		or (top and top.none and ("%s, place not recorded"):format(L.name())) or ("%s in %s"):format(L.name(), zone)
	L.W.log(waiting)
	L.W.paint()
	if not waiting then list.header:SetText(head) end
	-- the lit row: the chosen, else the first (none when the list is empty: the details then say so)
	local r0 = chosenOf() or shownRows[1]
	local was = chosenRow
	chosenRow = nil
	for i, r in ipairs(shownRows) do
		local b = rows:Row(i)
		b.entry = r
		b:SetLines(r.name, S.GREY .. (r.line ~= "" and r.line or " ") .. "|r")
		b:SetChosen(r0 ~= nil and r.key == r0.key)
		-- the row's marks: the game's own unread dot at the right of its second line when a visit
		-- would read more (what it would read: its page's "Still to learn", next after the list's
		-- own section), the game's "!" and "?" for a giver's quests
		local mark = rowMarks[b]
		if not mark then
			mark = { dot = b.face:CreateTexture(nil, "OVERLAY"), take = b.face:CreateTexture(nil, "OVERLAY"),
				ready = b.face:CreateTexture(nil, "OVERLAY") }
			if WC.HasAtlas(ART.mark) then mark.dot:SetAtlas(ART.mark) end
			mark.dot:SetSize(11, 11)
			mark.dot:SetPoint("BOTTOMRIGHT", -8, 6)
			mark.take:SetTexture(ART.quest)
			mark.take:SetSize(14, 14)
			mark.ready:SetTexture(ART.ready)
			mark.ready:SetSize(14, 14)
			rowMarks[b] = mark
		end
		mark.dot:SetShown(r.mark and WC.HasAtlas(ART.mark) and true or false)
		mark.ready:ClearAllPoints()
		mark.ready:SetPoint("TOPRIGHT", -8, -6)
		mark.ready:SetShown(r.ready and true or false)
		mark.take:ClearAllPoints()
		mark.take:SetPoint("TOPRIGHT", r.ready and mark.ready or b.face, r.ready and "TOPLEFT" or "TOPRIGHT", r.ready and -2 or -8, r.ready and 0 or -6)
		mark.take:SetShown(r.offered and true or false)
		if r0 and r.key == r0.key then chosenRow = b end
		if runLabels[i] then rows:Label(i, runLabels[i]) end
	end
	content:SetHeight(math.max(1, -rows:Lay(#shownRows, 0, 2)))
	-- the details again only when what they show changed: another entry, its records, the player's place
	local px = select(2, player())
	local W, H = detail:GetWidth(), detail:GetHeight()
	local pmap = player()
	local again = not found or not r0 or found.key ~= r0.key or (r0.e and changed[keyOf(r0.e)]) or drawnMap ~= pmap or drawnX ~= px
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
	drawnMap, drawnW, drawnH = pmap, W, H
	drawnX, drawnY = select(2, player())
	if taken and not inDetails then WC.Window.AimPage()
	elseif was and chosenRow and was ~= chosenRow and not inDetails and not WC.Mouse() and held() then
		-- rows moved under the cursor (a thing new to the list above it): the cursor follows its entry
		WC.AimCursor(window(), chosenRow)
	end
end
draw = WC.Perf.Wrap("Compendium list", draw)

-- Find's box: a box of ours over the search row (as Rename.lua's over a tab: UIParent's, made at
-- load and anchored to the protected window, so the controller's keyboard writes into no box inside
-- a protected frame; Simple Controller: Keyboard names it safe). With the controller the keyboard
-- opens on it (SimpleControllerKeyboard.Edit), closing it keeps the words; with the keys, Enter
-- keeps them, Escape clears them, a click elsewhere keeps them. Each change of the words searches
-- again (FX.search) and draws the list, the cursor staying on the box.
FX.box = CreateFrame("EditBox", "WowCompanionFindBox", UIParent, "InputBoxTemplate")
FX.box:SetAutoFocus(false)
FX.box:SetMaxLetters(60)
FX.box:Hide()
function FX.done(keep)
	if not FX.typing then return end
	FX.typing = false
	local text = FX.box:GetText()
	FX.box:ClearFocus()
	FX.box:Hide()
	FX.search(keep and text or "")
	if page and page:IsVisible() then draw() end
end
FX.box:SetScript("OnTextChanged", function(self)
	if not FX.typing then return end
	FX.search(self:GetText())
	draw()
end)
FX.box:SetScript("OnEnterPressed", function() FX.done(true) end)
FX.box:SetScript("OnEscapePressed", function() FX.done(false) end)
FX.box:HookScript("OnEditFocusLost", function() FX.done(true) end)
-- cross (a click) on the search row b: the box over it, typing
function FX.type(b)
	if not FX.canType() or FX.typing then return end
	local w = window()
	local box = FX.box
	if w then
		box:SetScale(w:GetEffectiveScale() / UIParent:GetEffectiveScale())
		box:SetFrameStrata(w:GetFrameStrata())
		box:SetFrameLevel(w:GetFrameLevel() + 40)
	end
	box:ClearAllPoints()
	box:SetPoint("LEFT", b, "LEFT", 10, 0)
	box:SetPoint("RIGHT", b, "RIGHT", -10, 0)
	box:SetHeight(22)
	FX.typing = true
	box:SetText(FX.query)
	box:Show()
	box:SetFocus()
	box:SetCursorPosition(#FX.query)
	-- after the press has let the pad go
	if not WC.Mouse() then
		C_Timer.After(0, function()
			if FX.typing and SimpleControllerKeyboard then SimpleControllerKeyboard.Edit(box, function() FX.done(true) end) end
		end)
	end
end

-- on the cursor only the lit row, the details and the map's lit pin change
local function hover(r, b)
	if not WC.Mouse() then setInDetails(false) end
	if chosen == r.key and found and found.key == r.key then return end
	if chosenRow and chosenRow ~= b then chosenRow:SetChosen(false) end
	chosen, chosenRow = r.key, b
	b:SetChosen(true)
	drawChosen(r)
end
-- into a set (the Zones door's zone, Find's quick pick: row r): the list its things, its head
-- naming it, circle back to it
local function enter(r)
	lev:Push({ zone = r.zone, none = r.none, pick = r.pick, head = r.name }, r.key)
	chosen, found, fresh = nil, nil, true
	setInDetails(false)
	draw()
	if page:IsVisible() then WC.Window.AimPage() end
end
-- back out of a level: the cursor on the row it was entered from
popLevel = function(from)
	chosen, found = from, nil
	setInDetails(false)
	draw()
	if page:IsVisible() then WC.Window.AimPage() end
end
-- a press: a set is entered; with the controller, an entry's details take the cursor
local function press(r, b)
	if r.box then
		-- the cursor is on it: it stays lit while the words change the rows under it
		chosen = r.key
		return FX.type(b)
	end
	if r.zone or r.none or r.pick then return enter(r) end
	if WC.Mouse() then return end
	hover(r, b)
	local first = detailRows and detailRows[detailStart]
	if first then WC.AimCursor(window(), first.stop) end
end

-- the door i open (one step past the last comes round, its levels left), or a filter: Nearby's
-- (and the Zones door's) f, To do's t
local function setView(i, f, t)
	FX.done(true)
	wipe(rowSaid)
	local door = (i - 1) % #L.doors + 1
	if door ~= L.door then lev:Reset() end
	L.door = door
	L.filter = f or L.filter
	L.todo = t or L.todo
	chosen, found, fresh = nil, nil, true
	setInDetails(false)
	draw()
	if page:IsVisible() then WC.Window.AimPage() end
end

C.BookModes = {}
for _, f in ipairs(L.filters) do C.BookModes[#C.BookModes + 1] = { door = 2, filter = f.key } end
C.BookModes[#C.BookModes + 1] = { door = 3, todo = "all" }
for _, t in ipairs(B.TODO) do C.BookModes[#C.BookModes + 1] = { door = 3, todo = t.key } end
C.BookModes[#C.BookModes + 1] = { door = 4, filter = "all" }
C.BookModes[#C.BookModes + 1] = { door = 1 }
C.BookFind = FX -- the tests type into the search
C.BookLevel = function() return lev:Depth() end
C.BookTodoFilter = function() return L.todo end
function C.BookMode(i)
	local m = C.BookModes[i]
	setView(m.door, m.filter, m.todo)
end

local function build(p)
	page = p
	local names = {}
	for i, d in ipairs(L.doors) do names[i] = d.name end
	views = WC.Window.Views(p, names, setView)
	local parts = S.ListPage(views.body, LIST, HEAD, function() listDirty = true draw() end)
	list, content, detail = parts.list, parts.content, parts.detail
	ledger = S.Ledger(detail)
	rows = S.List(content, hover, press)
	L.W.bar = S.Progress(content)
	L.W.bar:SetPoint("TOPLEFT", 8, -10)
	L.W.bar:SetPoint("TOPRIGHT", -8, -10)
	L.W.bar:Hide()
	-- a hidden line in a row's second line's font (Style.List's GameFontHighlightSmall), to measure by
	measure = content:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	measure:SetWordWrap(false)
	measure:Hide()
	-- the rows' width is the scroll's (content takes it at its size change, after the first layout)
	rowRoom = function() return math.max(40, parts.scroll:GetWidth() - ROW_ROOM) end
	C.BookRowRoom, C.BookScroll = rowRoom, parts.scroll -- the window test sizes the scroll as the game lays it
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

-- the game sent a name the page asked for: the page again, soon. The quest log changed while quests
-- are shown (several a second in a fight): the list again only when a row's words changed with it,
-- as a record's (the critique's sixth round: every QUEST_LOG_UPDATE drew Quest givers), the
-- details when they show a giver's quests
do
	local soonWaiting, soonNames
	local function soon(names)
		if not (page and page:IsVisible()) then return end
		soonNames = soonNames or names
		if soonWaiting then return end
		soonWaiting = true
		C_Timer.After(0.2, function()
			soonWaiting = false
			if found and found.e then changed[keyOf(found.e)] = true end
			if soonNames then
				listDirty = true
			else
				for _, r in ipairs(shownRows) do
					if r.e and rowSaid[keyOf(r.e)] ~= rowSaying(r.e) then listDirty = true break end
				end
			end
			soonNames = false
			draw()
		end)
	end
	local names = CreateFrame("Frame")
	names:RegisterEvent("ITEM_DATA_LOAD_RESULT")
	names:RegisterEvent("QUEST_DATA_LOAD_RESULT")
	names:RegisterEvent("QUEST_LOG_UPDATE")
	names:SetScript("OnEvent", function(_, event, id)
		if event == "ITEM_DATA_LOAD_RESULT" then
			FX.arrived(FX.waitItem, id)
			if askedItems[id] then soon(true) end
		elseif event == "QUEST_DATA_LOAD_RESULT" then
			FX.arrived(FX.waitQuest, id)
			if askedQuests[id] then soon(true) end
		elseif listKey() ~= "creature" and listKey() ~= "object" or (found and found.e and B.QuestsAt(found.e)) then
			soon()
		end
	end)
end
WC.Aim.OnChange(function() if page and page:IsVisible() and not inDetails then WC.Window.AimPage() end end)

-- an aim let go on arrival: at an area once the player is inside it, or once its thing has a spot;
-- at a spot once the player stands within a window's reach of it (the critique's sixth round: a
-- pin's aim held on its spot until square was pressed again)
local function letGo()
	local a = aimed
	if not a then return end
	if not WC.Aim.Holds("compendium", a.key) then aimed = nil return end
	local pmap, px, py = player()
	local there = pmap == a.map and px
	local reached = false
	if a.area then
		local placed = placeOf(a.e, a.map)
		reached = (placed and #placed.spots > 0) or (there and (px - a.area.x) ^ 2 + (py - a.area.y) ^ 2 <= a.area.r ^ 2)
	elseif there then
		for _, s in ipairs(a.spots or {}) do
			if (px - s.x) ^ 2 + (py - s.y) ^ 2 <= T.WINDOW ^ 2 then reached = true end
		end
	end
	if reached then
		WC.Aim.Release("compendium")
		aimed = nil
	end
end
C.BookLetGo = letGo -- the window test stands the player on an aimed spot and lets the tick run

WC.Companion.AddTab("Compendium", function(p)
	build(p) -- while hidden, where making frames costs the cursor nothing
	p.pad = {
		-- left and right the doors from the list; in the details, left is back to the entry
		step = function(dir)
			if inDetails then
				if dir < 0 then back() end
				return
			end
			setView(L.door + dir)
		end,
		-- triangle (a right click): Nearby's filter, the one shown lit
		menu = function()
			if L.doors[L.door].key == "find" then
				if FX.query == "" then return {} end
				return { { "Clear the search", function() FX.search("") draw() end } }
			end
			local out = {}
			local function lit(on, name) return on and ("|cffffd100%s|r"):format(name) or name end
			if L.doors[L.door].key == "todo" then
				out[1] = { lit(L.todo == "all", "Everything"), function() setView(L.door, nil, "all") end }
				for _, t in ipairs(B.TODO) do out[#out + 1] = { lit(L.todo == t.key, t.name), function() setView(L.door, nil, t.key) end } end
				return out
			end
			for _, f in ipairs(L.filters) do
				out[#out + 1] = { lit(f.key == L.filter, f.name), function() setView(L.door, f.key) end }
			end
			return out
		end,
		spot = detail,
		spotCentre = true, -- the button centred on the foot plate
		square = function()
			local r = found
			if not (r and r.e) then return end
			if WC.Aim.Holds("compendium", keyOf(r.e)) then
				WC.Aim.Release("compendium")
				aimed = nil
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
		-- the chosen row, never a hidden one (an empty list's first button still holds the last
		-- list's entry): with none, the window aims at the tab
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
			if r and r.box then return FX.canType() and { { "PAD1", "Type" } } or {} end
			local out = {}
			if r and (r.zone or r.none) then out[1] = { "PAD1", "Open" }
			elseif r and r.pick then out[1] = { "PAD1", "Open" }
			-- "Details" only where the page drew a row for cross to go to (the critique's sixth round:
			-- 99 of 111 creature rows offered it and cross did nothing)
			elseif r and r.e and detailTotal > 0 then out[1] = { "PAD1", "Details" } end
			if lev:Depth() > 0 then out[#out + 1] = { "PAD2", "Back" } end
			return out
		end,
	}
	-- a row's words would change with the player's place (only what B.Place says, at the place the
	-- list was drawn at): the tick draws then, and only then, for a move (the critique's sixth round:
	-- a 10 yd step left a row saying "7 yd" beside a head saying "0 yd away")
	local function wordsMoved(map, x, y)
		if not x or (x == drawnX and y == drawnY) then return false end
		if found and found.e and found.map == map and headWhere ~= nil and headWhere ~= whereWords(found.placed, x, y, true, headMapped) then
			return true
		end
		for _, r in ipairs(shownRows) do
			if r.e and r.where and r.map == map and not r.pending and r.where ~= whereWords(r.placed, x, y) then return true end
		end
		return false
	end
	-- while shown: the arrow as the player moves and turns; the list again when a record of its list
	-- came, the player's map changed, a row's words would change with the player's place, places of
	-- the player's map were found, or the window was sized (a place of another zone found, for a
	-- zone's overview: its map alone); and each frame its slice of solving (shared with a draw's
	-- stale places, never two slices in one frame)
	local since = 0
	local solved = false
	p:SetScript("OnUpdate", function(_, elapsed)
		frameNo = frameNo + 1
		drawArrow()
		solved = solve() or solved
		-- while a fresh look waits on places solved before an answer came again, they are solved
		-- each frame (a slice), not each tick's: in a crowd records keep making places stale
		if waiting then solved = resolve() or solved end
		FX.work()
		if waiting then L.W.paint() end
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
		if listDirty or map ~= drawnMap or solved or waiting or detail:GetWidth() ~= drawnW or detail:GetHeight() ~= drawnH
			or wordsMoved(map, x, y) then
			solved = false
			mapStale = false
			draw()
		elseif mapStale then
			mapStale = false
			if found and not found.e then drawMap(found) end
		end
	end)
	p:HookScript("OnHide", function()
		FX.done(true)
		C.BookWarm:Show()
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
