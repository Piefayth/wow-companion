-- The Compendium tab in the Companion window: what Harvest saw, browsed as places one at a time
-- (player/research/compendium-navigation-design-2026-12-04.md, made without reading this code on
-- purpose; the player, 2026-12-04: "there is no notion of depth in these nested menus", "organized
-- like a database not organized around how a user would actually use it", "the map should go to
-- what you're looking at", "nice and browsable"; the player chose it to be built, "as long as we can
-- revert if big miss": the tag pre-compendium-nav is the state before it).
-- One place fills the page at a time, and the places are a stack (Nav.lua): Home at the bottom;
-- cross on a row pushes the place it names, circle pops one; nothing else changes depth. Four kinds
-- of place: Home (the search, the doors to Nearby, To do and Zones with their counts, and tiles for
-- the commonest needs with the nearest one's distance; while words are typed, what they match in
-- their place, under the search, circle clearing them); a List (a set of things, one a row:
-- Nearby, this map's things nearest first; To do; Zones; a zone's things; a need's answers; all of
-- one section of a thing, "All 23 wares"); a Thing (one thing's page: what
-- it does for you, what it gives, what it takes, what is still unknown; an NPC or object Harvest saw,
-- an item, a quest); and the Map. The stack is the one truth: the trail along the top is its names
-- (the middle folded into "..." when it does not fit), the foot names where circle goes ("Nearby",
-- never "Back"), and each entry keeps its filter, the thing its cursor was on (by identity, never a
-- row number) and its scroll, so a pop puts the page back as it was left.
-- A list holds two things only: headings (small gold capitals over a line, never a stop, never
-- pressed, always open) and rows (one thing each, its icon first, a chevron when it goes deeper);
-- pressing a row never changes the list it is in. A section too long to show whole shows its first
-- rows and a last row, "All 23 wares", a door to a List of them.
-- With room for a preview, the rows are on the left and beside them is
-- the preview of the row under the cursor: a map over a few lines of what it is, where it stands and
-- what is still unknown about it ("?"), so walking a list shows each thing without going in. The
-- preview's map shows the nearest thing with a place reading outward from the cursor: the row's
-- thing, else the page's thing, else the page's zone; it eases from one framing to the next (a
-- target and a current, the current moved only by the easing, frame-rate independent), each new
-- selection only moving the target. Pins have no plate behind them: the art is drawn dimmer and a
-- little greyer under them, each icon its own soft shadow, and only the chosen one is larger with a
-- gold ring.
-- The controller: the page is one stop for Blizzard's cursor and walks its own, one meaning an
-- axis: up and down along the page's rows, left and right sideways (a List's filter chips, Home's
-- tiles), cross in (or the row's one action), circle out a level (at Home the window's own), square
-- Guide me (the one aim, WC.Aim, at the thing under the cursor), triangle the Map of what the page
-- holds. Mouse rows preview under the pointer, open on click, and expose a known location's
-- actions on right-click. The trail, search, chart, and map own their mouse controls.
-- Lists that depend on where the player stands are sorted when entered and when popped back to;
-- while looked at, distances tick in place and rows never move under the cursor: a thing new to
-- the list goes after the rows held. Loading never blocks: Home's status line (a line of its own
-- under the search, there whether or not anything is read) holds a bar saying how far the journal is
-- read, a list shows what has arrived with a last line saying how far, and its order is put right
-- once when everything has arrived, the cursor staying on its thing.
-- Only Harvest's records and what the game says of a thing (a creature's title, an item's name):
-- nothing of a database (the player: "leave db out in first pass").
if not (WC.Companion and WC.Companion.AddTab) then return end

local C = HarvestChecklist
local B, T = C.Book, C.Places
local S = WC.Style
local ROW_H, HEAD_H = 32, 36 -- a row, a heading (16 over its words, 8 under): the window's spacing (Style.lua's lists)
local PAD = S.HEAD_PAD -- the trail's words from the header band's left end
-- Home's tiles: a tile's height, its least width, the gap between tiles (as many across as fit, up
-- to five: their width the page's, UI.tileW). A tile reads down its middle: the icon on the stone,
-- the need's name (two lines' room, never cut: a word too long for its tile has a short name, p.short),
-- the nearest's distance at its foot (none while the journal is read: the status line says so)
local TILE = { h = 108, min = 92, gap = 8, most = 5, icon = 36 } -- its picture large enough for the bark rim (Style.Icon)
local STATUS_H = 26 -- Home's status line under the search: the journal's bar while it is read, then what is known
local SHOW = 5          -- a thing's section shows this many rows, then "All n"
local NEAR = 100        -- Nearby's first heading: within this many yards
local MARGIN = 0.2      -- the preview's map frames its thing and the player with a fifth of margin
local PIN, DIM_PIN, ARROW = 16, C.MapArt.LOOK.dimSize, C.MapArt.LOOK.arrow -- the maps' one palette (MapArt.lua)
local NO_ICON, COIN_ICON = 134400, 133784
-- a trainer's kind (Book's fact trainerType: C_Trainer.GetTrainerType, Enum.TrainerType)
local TRAINER = { general = 0, profession = 2, pet = 3 }
local ART = {
	-- a quest's marks, the game's own atlases, as every kind's mark is (never an icon file: one
	-- treatment for marks, Style.IconKind): to take, to hand in, under way, done
	quest = "QuestNormal", ready = "QuestTurnin", log = "Quest-In-Progress-Icon-yellow", done = "common-icon-checkmark",
	mark = "communities-icon-notification", -- the game's own unread dot (the Communities list's): a visit would read more
}
local LOOK = C.MapArt.LOOK -- the maps' one palette: a place's inside and edge, the heat map
local G = C.Grid
-- each kind's pin, the map's own icons (Blizzard's atlases)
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
	transmogrifier = "Transmogrifier", characterBanker = "Banker", accountBanker = "Warband bank",
	blackMarketAuctioneer = "Black market" }
-- the records that say the player reached a thing: the aim at it lets go
local REACHED = { dialog = true, vendor = true, trainer = true, offer = true, handin = true, kill = true, loot = true }
local R = C.Game -- every read of the game's (Game.lua)

local book = B.Facts()
local changed = {}          -- entry key -> true: changed since the details were drawn
local listDirty = true      -- the list shown holds other things than drawn (a thing new to it, or gone)
-- entry key -> true: a record or a place of it since the page was drawn, while the things it holds
-- stayed: the rows of it are made again in place (UI.patch), never the whole page (a crowd's live
-- records drew the whole list every half second, 40 ms a draw in the game, 2026-12-04)
local touched = {}
local function keyOf(e) return (e.npc and "npc:" .. e.npc) or "object:" .. e.object end
-- Find: the search's index (Find.lua), kept in the background from login, and the door's state
-- (its functions are below the row rules)
local FX = { ix = C.Find.New(), dirty = {}, q = {}, qh = 1, qt = 0, built = false, waitItem = {}, waitQuest = {},
	query = "", hits = {}, n = 0, want = "", top = {} }
-- Where entry e stands on map: T.Places' answer for a creature, its spots (B.ObjectSpots) for an
-- object; nil when it has none there. A creature's is solved once, kept, and solved again when a
-- record of it comes and a row asks, a few milliseconds a draw (stale until then: the old place
-- answers). One never solved is queued and solved a few milliseconds a frame (the slice: the first
-- solves of a crowded map's creatures took 420 ms in Lua 5.1 on Orgrimmar's journal, 2026-12-04;
-- once solved, 6 ms), never at once on the cursor's path: placeOf(e, map) queues it and says it is
-- pending (nil, true). Whether something is being found is asked of places, the one truth (a
-- count kept beside them leaked when a place was solved outside the queue: five views said
-- "finding" for the rest of the session, the critique's fourth round).
local places, stale = {}, {} -- npc:map -> prepared answer (false: none); dirty answers
local heats = {} -- npc:map -> T.Occupancy's answer as last made (false: none), shown while it is made again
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
local zoneAt = {} -- continent -> { [whole x * 100000 + whole y] -> { map, x, y } or false }
-- Only complete map answers are reusable. nil type, ownership or rectangle means
-- pending; false means WoW actually returned this map (or another wide map).
FX.wideMap = {}
function FX.wide(map)
	local w = FX.wideMap[map]
	if w == nil then
		local info = R.MapInfo(map)
		if not (info and info.mapType) then return nil end
		w = WIDE[info.mapType] == true
		FX.wideMap[map] = w
	end
	return w
end
function FX.zoneOf(map, x, y, cache)
	if not (map and map > 0 and x and y) then return nil end
	local wide = FX.wide(map)
	if not wide then return nil, wide == nil end
	local key = x * 100000 + y
	cache = cache or zoneAt
	local at = cache[map] or {}
	cache[map] = at
	if at[key] == nil then
		local z = R.MapAt(map, x / 1000, y / 1000)
		if not (z and z.mapID and z.mapType) then return nil, true end
		if z.mapID == map or WIDE[z.mapType] then at[key] = false
		else
			local x0, x1, y0, y1 = R.MapRect(z.mapID, map)
			if not (x0 and x1 and y0 and y1 and x1 > x0 and y1 > y0) then return nil, true end
			at[key] = { map = z.mapID, x0 = x0, x1 = x1, y0 = y0, y1 = y1 }
		end
	end
	return at[key] or nil
end
local function onZone(rec)
	return B.OnZone(rec, FX.zoneOf(rec.map, rec.x, rec.y))
end
C.ZoneOfRecord = FX.zoneOf
-- The solver: one creature's place at a time (a job), T.Places run in a coroutine that yields
-- after any life or sighting once the slice is spent, so no first solve takes more than
-- a slice of a frame however much of a creature the journal holds (the guards' took 100 ms at once
-- on Orgrimmar's journal, the critique's fourth round). The job in hand finishes first, whoever
-- resumes it: the queue of places never solved, a slice each frame (solve), or the stale ones rows
-- of the list shown asked for, a slice each draw (resolve: never each frame, since in a crowd
-- records keep coming). Both share the one slice a frame of background work (WC.Background: every
-- slicer's turn within one budget; the Compendium's own budget beside the journal reader's and
-- WC.Background's made frames of 10.8 ms, tools/load_all.py, 2026-12-05): sliceEnd is its stop,
-- set as the Compendium's job begins (UI.work, below). A place's staleness is taken as its job
-- starts, so a record during the job marks it stale again.
local job          -- { q = { e, map, key }, co }
local sliceEnd, frameNo = 0, 0 -- the slice's stop; the Compendium job's turns, counted
local function spent() return debugprofilestop() >= sliceEnd end
local function pace()
	if spent() then coroutine.yield() end
end
-- two of T.Places' answers the same: the same spots, areas and tiers' sizes, in order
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
	return circles(a.spots, b.spots) and circles(a.areas, b.areas) and #(a.movers or {}) == #(b.movers or {})
		and a.moved == b.moved
end
-- a place solved: true when it is new or came out different (a row's words may change with it)
local function store(q, p)
	if #p.spots == 0 and #p.areas == 0 and not p.moved then p = false end
	C.BookSolves = C.BookSolves + 1
	local was = places[q.key]
	if same(was, p) then
		places[q.key] = p -- same row, potentially different geometry
		return false
	end
	places[q.key] = p
	changed[keyOf(q.e)] = true -- its details again, with where it stands
	touched[keyOf(q.e)] = true
	return true
end
-- what a place is drawn as (B.Drawn), made in the solver's slice with the place (never on the
-- cursor's path: a roaming guard's edge took 9 ms at its first look), and the edges of its areas
-- and of where it roams
local function prepare(p, paced)
	B.Drawn(p, paced)
	if p.apart then G.Fill(p.apart, paced) end

	return p
end
C.BookPrepare = prepare
-- jobs from nextItem() (nil: none left) until the slice is spent; true when one finished new or
-- different (the page is drawn again)
local function work(nextItem)
	local any = false
	while not spent() do
		if not job then
			local q = nextItem()
			if not q then return any end
			local m = C.Map(q.map)
			if m then
				stale[q.key] = nil
				job = { q = q, co = coroutine.create(function() return prepare(T.Places(C.Facts(), q.map, m, q.e.npc, pace), pace) end) }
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
					any = true
				end
				job = nil
			end
		end
	end
	return any
end
-- The heat map of a creature on a map (T.Occupancy: how often it was there when each square was
-- looked at), asked of the chosen thing whenever its map is shown (its open edge, UI.openEdge, is
-- drawn with the heat map off too), made a slice a frame in what is left of the frame's slice after
-- the page's tick (heatWork; the first look at a map's path takes several); made again when its edges or the path grew, the last one shown meanwhile (the
-- live updates: never a blank between): nil until first made
local heatJob -- { key, co, open (the job makes an open edge, kept on its occupancy) }
local function heatOf(hk)
	local key = hk.npc .. ":" .. hk.map
	local kept, fresh = T.OccupancyKept(C.Facts(), hk.map, hk.npc)
	if fresh then
		heats[key] = kept or false
		return kept
	end
	-- the shown creature's tiers first (UI.tiersFor), the heat map after them
	if heatJob and heatJob.tiers then return heats[key] or nil end
	if not (heatJob and heatJob.key == key) then
		local m = C.Map(hk.map)
		if not m then return nil end
		heatJob = { key = key, co = coroutine.create(function() return T.Occupancy(C.Facts(), hk.map, m, hk.npc, pace) end) }
	end
	return heats[key] or nil
end
-- a slice of the heat map in hand (or the tiers, open edge or view it makes), none once the frame's
-- slice is spent; true when it finished
local function heatWork()
	if not heatJob then return false end
	if spent() then return false end
	local hk, t0 = heatJob.key, debugprofilestop()
	local ok, h = coroutine.resume(heatJob.co)
	HW = HW or {}
	HW[hk] = (HW[hk] or 0) + debugprofilestop() - t0
	if not ok then
		heatJob = nil
		geterrorhandler()(h)
		return false
	end
	if coroutine.status(heatJob.co) ~= "dead" then return false end
	if not (heatJob.open or heatJob.tiers or heatJob.view) then heats[heatJob.key] = h or false end
	heatJob = nil
	return true
end
-- the stale places rows of the list shown asked for (restale, above), the old place answering meanwhile
-- an object's spots on a map, made again only when its points there grew
local objectSpots = {} -- object:map -> { n, place }
-- An unseen thing's place (Claims.lua: what other players recorded), made once a map and marked
-- claimed (drawn subtly, said as theirs): where they stood at its window, each within a window's
-- reach of it (its spots, joined as an object's points are, B.ObjectSpots), else where they walked
-- up to it (an object's), else where it died: within FX.DIED yards of where EG Link's players stood
-- as it died (a spell reads in range up to 2.3 yd past its 40, measured,
-- player/research/plate-triangulation-results.md) and the cells of Drop Tables' grid its kills were
-- counted in (the cell is what that claim says, no reach added), one area, their union. Never a
-- place of ours. A seen thing's claimed place is its window points' alone, and answers only where
-- Harvest's records give it no spot on the map (none there, or only ground round it): the player's
-- word, 2026-12-06 (a creature glimpsed once lost the exact point others opened its window at).
-- Harvest's spot wins wherever there is one (placeOf).
FX.DIED = 42.3
FX.SHOWN = 100 -- a search's rows made, in its order (findRows)
-- NPC labels validate on demand after a general tooltip update; other indexed names are static here.
function FX.nameIn(key)
	local id=tonumber(key:match("^npc:(%d+)$"))
	if id and FX.ix.entries[key] then return C.NpcLabel(id,book.npcs[id] and book.npcs[id].claims) end
	local ent = FX.ix.entries[key]
	for _, tx in ipairs(ent and ent.texts or {}) do
		if tx.field == "name" then return tx.text end
	end
end
-- Build a view, never rewrite a source claim. Most lists already belong to zones
-- and can be shared unchanged. Only wide maps need per-coordinate classification.
do
	local function copy(t)
		local out = {}
		for k,v in pairs(t) do out[k] = v end
		return out
	end
	local function projected(raw, wide, zone, pause)
		local view = raw
		local function put(field, v)
			if view == raw then view = copy(raw) end
			view[field] = v
		end
		local function anyWide(t)
			for m in pairs(t or {}) do if wide(m) then return true end end
		end
		local function group(src, isCell)
			local out = {}
			for map,list in pairs(src) do
				local w = wide(map)
				for _,p in ipairs(list) do
					if pause then pause() end
					local to, row = map, p
					local z = w and zone(map, isCell and (p.x0+p.x1)/2 or p.x, isCell and (p.y0+p.y1)/2 or p.y)
					if z then
						to = z.map
						local function x(v) return (v/1000-z.x0)/(z.x1-z.x0)*1000 end
						local function y(v) return (v/1000-z.y0)/(z.y1-z.y0)*1000 end
						if isCell then
							row = {x0=x(p.x0), x1=x(p.x1), y0=y(p.y0), y1=y(p.y1), kills=p.kills}
						else row = {x=x(p.x), y=y(p.y)} end
					end
					local l = out[to] or {}
					out[to] = l
					l[#l+1] = row
				end
			end
			return out
		end
		for _,k in ipairs({"points","died","near"}) do
			if anyWide(raw[k]) then put(k, group(raw[k])) end
		end
		local d = raw.drops
		-- A projected cell locates its own kills, not the source's whole map total.
		if d and anyWide(d.cells) then
			local v = copy(d)
			v.cells = group(d.cells, true)
			put("drops", v)
		end
		return view
	end

	-- A single sleeping retry batch; one probe per unavailable map type or
	-- point, even if thousands of entries use it. No settled-entry scan.
	local blocked, waiting, subscriptions = {}, {}, {}
	local timer, running
	C.LoadLog.pendingClaimZones = 0
	local function arm()
		if timer or running or not next(waiting) then return end
		timer = true
		C_Timer.After(5, function() timer = nil; FX.retryZones() end)
	end
	function FX.applyClaim(kind, id, raw, previous, pause)
		local deps
		local function need(key, m, x, y)
			deps = deps or {}
			deps[key] = blocked[key] or deps[key] or {map=m, x=x, y=y, users={}}
		end
		local function wide(map)
			if not (blocked[map] or deps and deps[map]) then
				local w = FX.wide(map)
				if w ~= nil then return w end
			end
			need(map,map)
		end
		local function zone(map,x,y)
			local key = map..":"..x..":"..y
			if not (blocked[key] or deps and deps[key]) then
				local z, missing = FX.zoneOf(map,x,y)
				if not missing then return z end
			end
			need(key,map,x,y)
		end
		local view = projected(raw,wide,zone,pause)
		if previous and subscriptions[previous.entry] ~= previous then return end
		local existing = (kind == "npc" and book.npcs or book.objects)[id]
		local e = B.Claim(book,kind,id,view)
		local old = subscriptions[e]
		if old then
			for key,d in pairs(old.deps) do
				d.users[e] = nil
				if not (deps and deps[key]) and not next(d.users) and blocked[key] == d then
					waiting[key], blocked[key] = nil, nil
				end
			end
		end
		local sub
		if deps then
			sub = {entry=e, kind=kind, id=id, raw=raw, deps=deps}
			for key,d in pairs(deps) do
				if blocked[key] then d = blocked[key]; deps[key] = d
				else blocked[key], waiting[key] = d, d end
				d.users[e] = sub
			end
		end
		if old and not sub then C.LoadLog.pendingClaimZones = C.LoadLog.pendingClaimZones - 1
		elseif sub and not old then C.LoadLog.pendingClaimZones = C.LoadLog.pendingClaimZones + 1 end
		subscriptions[e] = sub
		local searchable = not e.unseen or FX.searchable(e)
		if existing then
			local key = keyOf(e)
			FX.others[e] = nil
			for _, kept in pairs(FX.claimPlaces) do kept[key], kept[key..":seen"] = nil, nil end
			changed[key], listDirty = true, true
			-- An unseen ordinary creature has neither a search row nor a quick pick.
			-- Remove an old membership too if a replacement is no longer searchable.
			searchable = searchable or FX.ix.entries[key] or FX.ans[e] ~= nil
			if searchable then FX.refreshQuery, FX.built, FX.job = true, false, nil end
		end
		if searchable then FX.mark(e) end
		arm()
		return e
	end
	function FX.retryZones()
		if running or not next(waiting) then return end
		local batch, refresh = waiting, {}
		waiting, running = {}, true
		local stop, published
		local function pause() if debugprofilestop() >= stop then coroutine.yield() end end
		local job = coroutine.create(function()
			for k,d in pairs(batch) do
				if blocked[k] == d then
					local missing
					if d.x then missing = select(2, FX.zoneOf(d.map,d.x,d.y))
					else missing = FX.wide(d.map) == nil end
					if missing then waiting[k] = d
					else
						blocked[k] = nil
						for e,sub in pairs(d.users) do refresh[e] = sub; pause() end
					end
				end
				pause()
			end
			for e,sub in pairs(refresh) do
				if subscriptions[e] == sub and FX.applyClaim(sub.kind,sub.id,sub.raw,sub,pause) then published = true end
				pause()
			end
		end)
		WC.Background(function(deadline)
			stop = deadline
			local ok, err = coroutine.resume(job)
			if not ok then running=nil; error(err) end
			if coroutine.status(job) ~= "dead" then return false end
			running=nil; arm()
			if published then C.BookWork() end
			return true
		end)
	end
end
-- where other players' records put entry e on map (where they stood at it, walked up to it, or saw
-- it die), in yards, one a square of FX.OTHERS_YD (their points are thousandths of the map, 1 to 4
-- yd; a guard's hundreds of kills in one street one mark each made every frame of the map's ease
-- lay them all); made once an entry and map. For a thing we saw: hints beside its places, faint
FX.others = {}
FX.OTHERS_YD = 4
function FX.othersAt(e, map)
	local kept = FX.others[e] or {}
	local was = kept[map]
	if was then return was end
	local out, seen = {}, {}
	local c, m = e.claims, C.Map(map)
	if c and m then
		local pts = {}
		for _, field in ipairs({ "points", "near", "died" }) do
			for _, p in ipairs(c[field] and c[field][map] or {}) do pts[#pts + 1] = p end
		end
		for _, cell in ipairs(c.drops and c.drops.cells[map] or {}) do pts[#pts + 1] = FX.cellMiddle(cell) end
		for _, p in ipairs(pts) do
			local x, y = p.x / 1000 * m.w, p.y / 1000 * m.h
			local sq = math.floor(x / FX.OTHERS_YD) .. ":" .. math.floor(y / FX.OTHERS_YD)
			if not seen[sq] then
				seen[sq] = true
				out[#out + 1] = { x = x, y = y }
			end
		end
	end
	if m then FX.others[e], kept[map] = kept, out end
	return out
end
-- a cell of Drop Tables' grid's middle, thousandths of the map
function FX.cellMiddle(cell) return { x = (cell.x0 + cell.x1) / 2, y = (cell.y0 + cell.y1) / 2 } end
-- the places worked out, by map: those of the last few maps asked about (where the player is, the
-- zone shown, the one left), the rest let go (made again when asked: every map browsed kept its
-- every unseen creature's, 33 MB once the replay had pushed every zone, 2026-12-05)
FX.claimPlaces, FX.claimMaps, FX.CLAIM_MAPS = {}, {}, 4
function FX.claimPlace(e, map, m)
	local maps = FX.claimMaps
	if maps[1] ~= map then
		for i = #maps, 1, -1 do
			if maps[i] == map then table.remove(maps, i) end
		end
		table.insert(maps, 1, map)
		while #maps > FX.CLAIM_MAPS do FX.claimPlaces[table.remove(maps)] = nil end
	end
	local kept = FX.claimPlaces[map] or {}
	FX.claimPlaces[map] = kept
	local key = keyOf(e) .. (e.unseen and "" or ":seen")
	local was = kept[key]
	if was ~= nil then return was or nil end
	local c = e.claims
	local function yd(pts)
		local out = {}
		for i, p in ipairs(pts) do out[i] = { x = p.x / 1000 * m.w, y = p.y / 1000 * m.h } end
		return out
	end
	-- the killers' points as two arrays (a table a point was most of what a place kept)
	local function flat(pts)
		local x, y = {}, {}
		for i, p in ipairs(pts) do x[i], y[i] = p.x, p.y end
		return { x = x, y = y }
	end
	local place = false
	local at = c and ((c.points and c.points[map]) or (c.near and c.near[map]))
	local died = c and c.died and c.died[map]
	local cells = c and c.drops and c.drops.cells[map]
	if at then
		place = { spots = B.ObjectSpots(yd(at), T.WINDOW), areas = {}, claimed = true }
	elseif e.unseen and (died or cells) then
		local pts = yd(died or {})
		local shapes = { G.Discs(pts, FX.DIED) }
		for _, cell in ipairs(cells or {}) do
			shapes[#shapes + 1] = G.BoxShape(cell.x0 / 1000 * m.w, cell.y0 / 1000 * m.h, cell.x1 / 1000 * m.w, cell.y1 / 1000 * m.h)
			local mid = FX.cellMiddle(cell)
			pts[#pts + 1] = { x = mid.x / 1000 * m.w, y = mid.y / 1000 * m.h }
		end
		local u = #shapes > 1 and G.Union(shapes) or shapes[1]
		-- its ground is drawn as where its killers stood and its cells' middles (faint dots: their
		-- records' facts), never a shape traced round the discs (an edge and an inside of a hundred
		-- discs made each frame of the map's ease 15 ms on the real journal, 3 ms without); the shape
		-- answers how far and whether inside (apart and drawn false: nothing traced)
		if u then
			place = { spots = {}, areas = { { shape = u, x = pts[1].x, y = pts[1].y, r = FX.DIED } }, claimed = true,
				killed = flat(pts), apart = false, drawn = false }
		end
	end
	kept[key] = place
	return place or nil
end
-- a seen thing's place p on map, else where others opened its window there (FX.claimPlace) when p
-- holds no spot
function FX.orClaimed(e, map, m, p)
	if p and #p.spots > 0 then return p end
	return FX.claimPlace(e, map, m) or p
end
local function placeOf(e, map)
	local m = map and C.Map(map)
	if not m then return nil end
	if e.unseen then return FX.claimPlace(e, map, m) end
	if e.object then
		local pts = e.points[map]
		if not pts then return FX.claimPlace(e, map, m) end
		local key = e.object .. ":" .. map
		local was = objectSpots[key]
		if was and was.n == #pts then return was.place end
		local yd = {}
		for i, p in ipairs(pts) do yd[i] = { x = p.x / 1000 * m.w, y = p.y / 1000 * m.h } end
		local place = { spots = B.ObjectSpots(yd, T.WINDOW), areas = {} }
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
		return FX.orClaimed(e, map, m, p or nil), false, true
	elseif job and job.q.key == key then
		-- being solved again (its staleness taken as the job began): the old place answers, not current
		return FX.orClaimed(e, map, m, p or nil), false, true
	end
	return FX.orClaimed(e, map, m, p or nil)
end
-- the stale places asked for, a slice of solving (once a draw: resolveWanted, which the background's
-- next turn takes); true when one finished
local resolveWanted = false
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

-- The places (Nav.lua's stack holds them): { id, kind = "home" | "list" | "thing" | "map", ... }. A
-- list's set: "nearby" (the player's map's things), "todo", "zones", "zone" (arg: its map, or
-- "none": what the journal holds with no map on record), "pick" (arg: a need's key, FX.PICKS),
-- "section" (arg: a thing's key and a section's label, "npc:7|Sells"). A
-- thing's key: "npc:ID", "object:ID" (an entry of Book's), "item:ID", "quest:ID". The Map: the set
-- of the place it was opened from (from: that entry).
local P = {}
function P.home() return { id = "home", kind = "home" } end
function P.list(set, arg, name) return { id = "list:" .. set .. ":" .. tostring(arg or ""), kind = "list", set = set, arg = arg, name = name } end
function P.thing(key) return { id = "thing:" .. key, kind = "thing", key = key } end
function P.map(from) return { id = "map:" .. from.place.id, kind = "map", from = from } end
-- a tool's place beneath a page it linked to (the window design, section 1: "Links between tabs"):
-- from = { key, tab (the tool's tab), trail (its crumbs: { "Counter", "Sell" }), back (puts the
-- tool's tab back as it was) }. Never drawn: the stack's top is never it; popping to it hands the
-- player back to the tool's tab and leaves the Compendium at Home.
function P.tool(from) return { id = "tool:" .. from.key, kind = "tool", from = from } end
-- an item's prices over time, given the whole page (the window design, 2.2)
function P.chart(id, house) return { id = "chart:" .. id, kind = "chart", item = id, house = house } end
local nav = WC.Nav.New(P.home())
C.BookNav = nav -- the window test walks the stack


-- A record of a thing: its rows say something else, or a list shown may hold it anew, or its page is
-- shown: the page drawn again (at the next tick); its place stale (solved again when a row asks);
-- the search's index again for it; an aim at it let go when a record made since the aim says the player
-- reached it
C.OnRecord(function(rec, time, character)
	rec = onZone(rec)
	local side, id = B.Add(book, rec, time, character)
	if not side then return end
	-- what a map showed of itself: its zone's list, when shown, made again
	if side == "map" then
		local place = nav:Top().place
		if place.set == "zone" and place.arg == id then listDirty = true end
		return
	end
	local key = side .. ":" .. id
	changed[key] = true
	local e = side == "npc" and book.npcs[id] or side == "object" and book.objects[id] or nil -- a quest's: its page alone
	if e then
		FX.mark(e)
		-- a hit's row made ahead says what it said then: made again at the draw
		for _, l in ipairs(FX.top or {}) do if l.e == e then l.base = nil end end
		if C.Ready() then C.BookWork() end
		-- a row shown says something else for it, or a list shown may hold it now (rowSaying: what its
		-- row would say in the place shown, nil where that place holds no row of it)
		local said, saying = rowSaid[key], rowSaying(e)
		if said ~= saying then
			-- a row of it says something else: that row made again in place; a thing new to the list
			-- shown, or gone from it: the list made again
			if said ~= nil and saying ~= nil then touched[key] = true else listDirty = true end
		end
	end
	-- only a record made since the guide began: the journal's read hands on old records too (a trainer's
	-- window from days ago ended a guide to Lumak 400 yd away as the read reached it, 2026-12-06)
	local g = C.BookGuide and C.BookGuide.cur
	if REACHED[rec.kind] and g and g.key == key and time and time >= g.since then C.BookGuide.found() end
end, B.RECORD_KINDS)

-- The wait (the player, 2026-12-04: "the loading process providing no feedback hurts"; then "why
-- is there both 'reading the marketplace' and 'finding where things stand'?"): one owner of what is
-- still arriving. Every background reader the page can wait on is registered here once (L.reader:
-- its words, whether the place shown waits on it, how far it is), and the page says ONE status from
-- them: the words of every reader it waits on, in this order, over one bar of how far the first of
-- them is (its own share, never going back while it leads). Never blocking: a list
-- shows what has arrived, the status its last line; a list with nothing yet, the bar alone. The
-- readers: the journal (its bytes read of the whole, Checklist's reader), the search's index
-- (entries indexed of those queued, while the search is shown), the places (found of those the
-- list shown asked for: L.W.awaited), the market (MK's, below). C.LoadLog.waits keeps the last 20
-- waits (what, when, how long), for a look through the strip.
local L = { W = { awaited = {} }, R = {} }
function L.reader(r) L.R[#L.R + 1] = r end
L.reader({ words = "Reading your journal", pending = function() return not C.Ready() end,
	progress = function() return C.ReadProgress() end })
-- our own navigation's client tables (WowCompanion_Travel, load on demand): a zone's dungeon entrances
-- and flight nodes' names wait on them; loaded as background work, out of a fight, never in a draw
L.reader({ words = "Reading the travel tables",
	pending = function(ent) return (ent.place.set == "zone" or ent.place.kind == "thing") and C.Sources.TravelWaits() end,
	progress = function() return 0, 1 end,
	work = function()
		local place = nav:Top().place
		return (place.set == "zone" or place.kind == "thing") and C.Sources.LoadTravel()
	end })
L.reader({ index = true, words = "Building the search", pending = function(ent) return C.Ready() and ent.place.kind == "home" and FX.asked() and not FX.built end,
	progress = function() return FX.qh - 1, FX.qt end, work = function() FX.work() end })
L.reader({ words = "Finding where things stand", places = true,
	-- a place being solved, first or again: one asked for and never found, or asked for again and
	-- not yet current
	pending = function()
		if not C.Ready() then return false end
		if job then return true end
		for i = qHead, qTail do
			if places[queue[i].key] == nil then return true end
		end
		for key in pairs(restale) do
			if stale[key] then return true end
		end
		return false
	end,
	-- how far: of every place this wait has held (the list's asked-for places, the queue's, the stale
	-- ones asked again, the job in hand), those solved and current. The work counted is the work
	-- pending is true for: counting only the list's places held the bar still while the queue's were
	-- solved (97% for seconds, the player: "progress bars freeze", 2026-12-05)
	held = {},
	reset = function(self) self.held = {} end,
	progress = function(self)
		local held = self.held
		for k in pairs(L.W.awaited) do held[k] = true end
		for i = qHead, qTail do
			local q = queue[i]
			if q and places[q.key] == nil then held[q.key] = true end
		end
		for k in pairs(restale) do if stale[k] then held[k] = true end end
		if job then held[job.q.key] = true end
		local n, d = 0, 0
		for k in pairs(held) do
			n = n + 1
			if places[k] ~= nil and not stale[k] and not (job and job.q.key == k) then d = d + 1 end
		end
		return d, n
	end,
	work = function()
		local got = solve()
		if C.BookFinding() then got = resolve() or got end
		return got
	end })
-- a wait ends: nothing left arriving, or the page hidden (a wait is the page's: reopened, it starts
-- anew from what is true then, never held at the last wait's share)
function L.W.reset()
	L.W.shown, L.W.lead = nil, nil
	for _, r in ipairs(L.R) do if r.reset then r:reset() end end
end
-- the status: its words, how far (0 to 1000 of 1000), and that as words; nil with nothing arriving
function L.W.state()
	local ent = nav:Top()
	local words, lead = {}, nil
	for _, r in ipairs(L.R) do
		if r.pending(ent) then
			words[#words + 1] = #words == 0 and r.words or (r.words:sub(1, 1):lower() .. r.words:sub(2))
			lead = lead or r
		end
	end
	if #words == 0 then
		L.W.reset()
		return nil
	end
	-- the bar is the first reader's, the one its words name first: its own share, never back while it
	-- leads; a new leader starts from its own share. (The readers' shares averaged held the bar
	-- still: a reader done left the average, the rest's share fell under what was shown, and "never
	-- back" froze the bar until they caught up, the player's "progress bars freeze", 2026-12-05.)
	local d, t = lead.progress(lead)
	local f = (d and t and t > 0) and math.max(0, math.min(1, d / t)) or 0
	if L.W.lead == lead then f = math.max(f, L.W.shown or 0) end
	L.W.lead, L.W.shown = lead, f
	return table.concat(words, ", "), math.floor(f * 1000), 1000, ("%d%%"):format(math.floor(f * 100))
end
C.BookWait = L.W.state
C.BookReaders = L.R -- the window test holds readers back to finish them in every order
C.LoadLog.waits = C.LoadLog.waits or {}
function L.W.log(on)
	if on and not L.W.began then
		L.W.began = { reason = (L.W.state()), list = nav:Top().place.id, began = GetTime() }
	elseif not on and L.W.began then
		local w = L.W.began
		w.ended, L.W.began, L.W.awaited = GetTime(), nil, {}
		local log = C.LoadLog.waits
		log[#log + 1] = w
		if #log > 20 then table.remove(log, 1) end
	end
end
-- whether something the page shows is still arriving: any reader the place shown waits on
function C.BookFinding()
	local ent = nav:Top()
	for _, r in ipairs(L.R) do
		if r.pending(ent) then return true end
	end
	return false
end
function C.BookFacts() return book end
-- the names the page asked the game for: an answer for one of them redraws the page. An item is
-- asked for once by whoever wants it first (a row, the index, the item's page): true while the game
-- may still send it, "failed" once the game has said it cannot (ITEM_DATA_LOAD_RESULT, false), which
-- ends the wait for every asker: nothing asks for it again and nothing is drawn or indexed again for
-- it (cleared at its answer, the index's waiting entry asked for it again and was answered again,
-- the window shut too)
local askedItems, askedQuests = {}, {}
-- an item's name in its quality's colour; nil while the game has not sent it (asked for, once)
local function itemName(id)
	local name = R.ItemName(id)
	if not name then
		if not askedItems[id] then
			askedItems[id] = true
			R.LoadItem(id)
		end
		return nil
	end
	local colour = ITEM_QUALITY_COLORS[R.ItemQuality(id) or 1]
	return colour and (colour.hex .. name .. "|r") or name
end
local function questTitle(q)
	local title = R.QuestTitle(q)
	if title then return title end
	if not askedQuests[q] then
		askedQuests[q] = true
		R.LoadQuest(q)
	end
	-- while the game has not sent it: the title other players' games were sent (EG Link's)
	local c = C.Claims.Quest(q)
	return c and c.title or nil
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
	if e.npc then
		return C.NpcLabel(e.npc,e.claims) or "Creature "..e.npc
	end
	if what and SERVICE[what] then return SERVICE[what] end
	-- the object's own name as other players' games gave it (EG Link's object cache): the game's word
	if e.claims and e.claims.name then return e.claims.name end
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
		local name = item and R.ItemName(item)
		if not name and item then itemName(item) end
		local what = e.gather and NODE_WORDS[e.gather] or "Container"
		return name and ("%s (%s)"):format(name, what:lower()) or what
	end
	if e.windows.text then return "Something to read" end
	return "Object"
end

local function zoneName(map)
	local info = map and R.MapInfo(map)
	return info and info.name or "Unknown place"
end
-- whether map is a continent, the world or the cosmos (no zone a thing is seen in: onZone)
local function isWide(map) return FX.wide(map) == true end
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
	local map = R.PlayerMap()
	if not map then return nil end
	local m = C.Map(map)
	local x, y
	if m then x, y = R.PlayerPlace(map) end
	if not x then return map end
	return map, x * m.w, y * m.h
end

local yards = WC.Style.Yards -- the one distance format of our pages
local function day(t)
	if not (t and t > 0) then return "" end
	return date("%b ", t) .. tonumber(date("%d", t))
end
local function money(copper) return R.Coins(math.floor(copper + 0.5)) or "" end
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
-- beside it, so its shaded area may be named (a narrow pane has none)
local function whereWords(placed, x, y, whole, mapped)
	local k, near, far = B.Place(placed, x, y)
	if k == "spot" then
		if not near then return whole and "Its spot is known" or "spot known" end
		return whole and ("%s away"):format(yards(near)) or yards(near)
	elseif k == "area" then
		if not near then return whole and (mapped and "Somewhere in the shaded area" or "Somewhere in an area seen") or "somewhere near" end
		if near < 0.5 then
			return whole and ((mapped and "Inside the shaded area, within %d yd" or "Inside its area, within %d yd")):format(math.floor(far + 0.5))
				or ("within %s"):format(yards(far))
		end
		return whole and ("%d-%d yd away%s"):format(math.floor(near + 0.5), math.floor(far + 0.5), mapped and ", in the shaded area" or "")
			or ("%d-%d yd"):format(math.floor(near + 0.5), math.floor(far + 0.5))
	elseif k == "roams" then
		if not near then return whole and "Roams" or "roams" end
		return whole and ("Roams   %s"):format(yards(near)) or ("roams, %s"):format(yards(near))
	end
	return whole and "Its spot is not known yet" or "spot not known"
end

-- a vendor's wares in a few words: how many, and the kind most of them are (the item class)
local function wares(e)
	if not e.vendor then return "wares not read" end
	local n, kinds, order2 = #e.vendor.rows, {}, {}
	if n == 0 then return e.vendor.whole and "sells nothing" or "wares not read" end
	for _, r in ipairs(e.vendor.rows) do
		local class = R.ItemType(r.item)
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
-- a creature's title as the game gives it (Creatures.lua's C.NpcTitle): nil for an object or none
local function titleOf(e) return e.npc and (C.NpcTitle(e.npc) or (e.claims and e.claims.title)) or nil end
local function gapsOf(e) return B.Gaps(e, titleOf(e)) end

-- A quest at giver e as it stands for this character, from the game's live log and the records:
-- "done" (turned in); "ready" (complete in the log, and this giver takes it: B.Takes); "log" (in the log,
-- or complete but for another giver); "offered" (this character's own list of e offered it);
-- "theirs" (another of the player's characters' list did); "takes" (e takes it, nothing else known)
local function questState(e, q)
	if R.QuestDone(q) then return "done" end
	if R.QuestReady(q) then return B.Takes(e, q) and "ready" or "log" end
	if R.OnQuest(q) then return "log" end
	if B.OfferedTo(e, q, me()) then return "offered" end
	for _, state in pairs(e.offers[q] or {}) do
		if state == "offer" then return "theirs" end
	end
	return "takes"
end
-- a quest's mark by its state; one offered or handed in here by its side of the quest
local ICONS = { offered = ART.quest, ready = ART.ready, takes = ART.ready, log = ART.log, done = ART.done, theirs = ART.quest }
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
	if mine then return join({ ("Quests: none (%s)"):format(day(mine)), done }, ", ") end
	-- read by another character, or in a session that named none ("?": no claim of whose)
	local last
	for _, t in pairs(e.read) do if not last or t > last then last = t end end
	return join({ (e.read["?"] and "quests read %s" or "quests read by an alt %s"):format(day(last)), done }, ", ")
end

-- what the row's second line says of the thing itself, by the list: a creature's title first, the
-- game's own word for what it is
-- When a thing was seen (Places' T.When: the player, 2026-12-04, "we should carry when"): the names
-- of the holidays it was only ever seen during ("Children's Week"; "a holiday" while the calendar
-- holds no day of it), and whether one of them is on now (as Harvest last recorded the holidays on);
-- nil for a thing seen outside them, or whose times are unknown
function FX.during(e)
	local set = T.When(C.Facts(), keyOf(e))
	if not set then return nil end
	local names, on, now = {}, false, C.EventsNow()
	for id in pairs(set) do
		names[#names + 1] = R.HolidayName(id) or "a holiday"
		if now and now[id] then on = true end
	end
	table.sort(names)
	return table.concat(names, " or "), on
end

local function says(e, k)
	local title = titleOf(e)
	local when = FX.during(e)
	if when then title = join({ title, "during " .. when }, ", ") end
	if k == "vendor" then return join({ title, B.Fact(e, "repair") and "repairs" or nil, wares(e) }, ", ") end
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
			e.opened == 1 and "opened once" or e.opened > 1 and ("opened %d times"):format(e.opened) or nil }, ", ")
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
-- To do's items of e (Book's B.Todo), with this character's quests at it and its place here
local function todosOf(e, placed)
	return B.Todo(e, titleOf(e), placed, B.QuestsAt(e) and questCounts(e) or nil)
end
-- Find (docs/proposals/compendium.md, section 3). The index (Find.lua) holds every entry by the
-- words of its fields: its name, its title, the services it gave or offers (and what it is: vendor,
-- trainer, quest giver, whether it repairs), the wares it sells, the lessons it teaches, what it
-- drops (Loot's tallies, when loaded), what an object gave, the quests it gives or takes, the zones
-- it was seen in, each as the game names them. It is built in the background once the journal is
-- read (the places' slice of a frame, shared: FX.work, from the page's tick or the warm frame
-- while hidden), and kept: a record indexes again only the entry it touched (FX.mark), a name the
-- game sends late (an item's, a quest's: FX.arrived) the entries holding it, a creature the game
-- had not named yet every few seconds. Home's search row is where words are typed (cross makes it
-- a box in place: the keyboard addon's own key with the controller, the keys with the mouse); with
-- words, Home's rows under it are every thing they match (Find.lua's exact rule), ranked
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

-- entry e to be indexed again, in the background (and its answers to the needs asked again)
function FX.mark(e)
	FX.nearestMemo = nil
	FX.ans[e] = false -- a stale membership is refreshed before any read
	local key = keyOf(e)
	if FX.dirty[key] then return end
	FX.dirty[key] = e
	FX.qt = FX.qt + 1
	FX.q[FX.qt] = key
end
-- Publish provenance changes too: an identical spelling can newly be targetable.
function C.NpcChanged(id)
	local e=book.npcs[id]
	if not e then return end
	changed[keyOf(e)],listDirty=true,true
	if FX.searchable(e) or FX.ans[e]~=nil then
		FX.mark(e)
		FX.refreshQuery,FX.built,FX.job=true,false,nil
		C.BookWork()
	end
end
-- Restored answers point at the very same lives as the fold. Only a mutation to
-- this creature on this map can invalidate its stationary geometry.
function C.RestoreBook(b, prepared, zones)
	book, places, zoneAt = b, prepared, zones
	FX.ans, FX.nearestMemo = {}, nil
	for _, set in ipairs({book.npcs, book.objects}) do for _, e in pairs(set) do FX.mark(e) end end
end
function T.PlaceDirty(id, map)
	local key = id .. ":" .. map
	if job and job.q.key == key then
		local q = job.q
		job = nil
		if places[key] == nil then enqueue(q.e, map, key) end
	end
	if places[key] ~= nil then
		stale[key] = true
		local e = book.npcs[id]
		if e then restale[key] = { e = e, map = map, key = key } end
	end
end

-- a name arrived (an item's or a quest's: t is FX.waitItem or FX.waitQuest): its holders again
function FX.arrived(t, id)
	local holders = t[id]
	if not holders then return end
	t[id] = nil
	for _, e in pairs(holders) do FX.mark(e) end
	if C.Ready() then C.BookWork() end
end

-- what a thing is, in words a player searches by (the service field's besides its services)
FX.KIND_WORDS = { vendor = "Vendor", trainer = "Trainer", giver = "Quest giver" }
-- entry e's fields as the game names them now; a name it has not sent is asked for, and the entry
-- waits for it (FX.waitItem, FX.waitQuest); Creatures publishes NPC changes by ID.
function FX.fields(e)
	local key = keyOf(e)
	local f = { name = {}, title = {}, service = {}, ware = {}, lesson = {}, drop = {}, gave = {}, quest = {}, zone = {} }
	local function item(id, into)
		local name = R.ItemName(id)
		if name then into[#into + 1] = name return end
		FX.waitItem[id] = FX.waitItem[id] or {}
		FX.waitItem[id][key] = e
		if not askedItems[id] then
			askedItems[id] = true
			R.LoadItem(id)
		end
	end
	if e.npc then
		f.name[1], f.title[1] = C.NpcFields(e.npc,e.claims)
	else
		f.name[1] = nameOf(e)
	end
	for _, what in ipairs(B.Services(e)) do f.service[#f.service + 1] = SERVICE[what] end
	for kind, word in pairs(FX.KIND_WORDS) do
		if B.Holds(e, kind) then f.service[#f.service + 1] = word end
	end
	if B.Fact(e, "repair") then f.service[#f.service + 1] = "Repairs" end
	for line in pairs(FX.professionsOf(e)) do
		local name = R.SkillLineName(line)
		if name then f.service[#f.service + 1] = name .. " trainer" end
	end
	for _, w in ipairs(e.vendor and e.vendor.rows or {}) do item(w.item, f.ware) end
	for _, w in ipairs(e.trainer and e.trainer.rows or {}) do
		if w.item then item(w.item, f.lesson)
		elseif w.spell then
			local name = R.SpellName(w.spell)
			if name then f.lesson[#f.lesson + 1] = name end
		end
	end
	local D = e.npc and WC.LootData
	local corpses = D and D.Corpses and D.Corpses(e.npc)
	for id in pairs(corpses and corpses.items or {}) do item(id, f.drop) end
	for id in pairs(e.gave or {}) do item(id, f.gave) end
	for _, q in ipairs(questsOf(e)) do
		local title = R.QuestTitle(q)
		if title then f.quest[#f.quest + 1] = title
		else
			FX.waitQuest[q] = FX.waitQuest[q] or {}
			FX.waitQuest[q][key] = e
			if not askedQuests[q] then
				askedQuests[q] = true
				R.LoadQuest(q)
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
function FX.searchable(e)
	local k = B.KindOf(e)
	return k and not (e.unseen and (k == "creature" or k == "object"))
end
FX.CLAIM_KINDS = { "npc", "object" }
function FX.work()
	if not C.Ready() then return end
	-- other players' claims (Claims.lua) beside the book's entries, a slice a frame: every creature
	-- and object a source knows, an entry made unseen for one Harvest never recorded, each marked for
	-- the index (every entry a record made was marked by its record), a kind's IDs listed in a frame
	-- of their own (both kinds' at once as pairs, with every entry marked again after, were frames of
	-- 9 and 18 ms as the journal read ended, tools/load_all.py, 2026-12-05)
	if not FX.claimsDone then
		local start = debugprofilestop()
		local kinds = FX.CLAIM_KINDS
		FX.claimKind = FX.claimKind or 1
		local kind = kinds[FX.claimKind]
		if not FX.claimIds then
			FX.claimIds, FX.claimAt = C.Claims.Ids(kind), 1
			C.LoadLog.claimsMS = (C.LoadLog.claimsMS or 0) + debugprofilestop() - start
			return
		end
		local ids = FX.claimIds
		while FX.claimAt <= #ids and not spent() do
			local id = ids[FX.claimAt]
			FX.claimAt = FX.claimAt + 1
			local claim = kind == "npc" and C.Claims.Npc or C.Claims.Object
			local c = claim(id)
			if c then FX.applyClaim(kind,id,c) end
		end
		C.LoadLog.claimsMS = (C.LoadLog.claimsMS or 0) + debugprofilestop() - start
		if FX.claimAt <= #ids then return end
		FX.claimIds = nil
		FX.claimKind = FX.claimKind + 1
		if FX.claimKind <= #kinds then return end
		FX.claimsDone = true
		listDirty = true
	end
	if not FX.claimsMarked and C.LoadLog.pendingClaimZones == 0 then
		FX.claimsMarked = true
		if WC.StartupMark then WC.StartupMark("Pack claims ready") end
	end
	if not FX.namesDone then
		FX.namesJob = FX.namesJob or coroutine.wrap(function()
			return C.Find.Catalogue(C.Claims.ItemIds(pace), C.Recipes, C.Sources.ItemNames(), pace)
		end)
		local start = debugprofilestop()
		local ix = FX.namesJob()
		C.LoadLog.namesMS = (C.LoadLog.namesMS or 0) + debugprofilestop() - start
		if not ix then return end
		FX.ix, FX.namesDone, FX.namesJob = ix, true, nil
		if WC.StartupMark then WC.StartupMark("Item and recipe index ready") end
	end
	local start = not FX.built and debugprofilestop()
	while FX.qh <= FX.qt and not spent() do
		local key = FX.q[FX.qh]
		FX.q[FX.qh] = nil
		FX.qh = FX.qh + 1
		local e = FX.dirty[key]
		FX.dirty[key] = nil
		-- only what some list holds (an object never opened, a fishing bobber: none)
		-- (a creature or an object only other players saw is no hit: thousands of them, each letter's
		-- list 52 ms on the real journal; found by its zone's list instead)
		if e and FX.searchable(e) then C.Find.Set(FX.ix, key, FX.fields(e))
		elseif e then C.Find.Remove(FX.ix, key) end
		if e then FX.answersOf(e) end
	end
	if start then C.LoadLog.entriesMS = (C.LoadLog.entriesMS or 0) + debugprofilestop() - start end
	if FX.qh > FX.qt then
		FX.q, FX.qh, FX.qt = {}, 1, 0
		FX.built = true
		if FX.refreshQuery then
			FX.refreshQuery = nil
			local text = FX.want or FX.query
			if text and text ~= "" then FX.want=nil; FX.search(text); if FX.job then FX.job.rerank=true end end
		end
	end
end

-- The words typed: what matches them scored a slice a frame (FX.job; the reader "Finding matches"
-- names it), the words and rows shown until then the last ones whole (a list never empties or
-- reshuffles while it is scored: a first letter matched 1,232 things on the real journal, 41 ms in
-- one frame); then the hits, their count, and the first FX.SHOWN in the search's order (F.Before),
-- kept in a bounded heap as they are scored so no sort of them all is ever made. Asked again only
-- when the words change, or the order is taken anew (FX.rerank: the player moved, the page shown).
function FX.search(text)
	text = (text or ""):match("^%s*(.-)%s*$")
	if text == FX.want then return end
	FX.want = text
	if #C.Find.Words(text) == 0 then
		FX.job, FX.query, FX.hits, FX.n, FX.top = nil, text, {}, 0, {}
	else
		-- what the words match is asked in the job's first slice, never in the keypress
		FX.job = { text = text, i = 1, hits = {}, n = 0, heap = {} }
	end
	listDirty = true
end
function FX.rerank()
	if FX.query == "" or FX.job then return end
	FX.want = nil
	FX.search(FX.query)
	FX.job.rerank = true
end
-- the bounded heap: its root the worst kept (F.Before's last), at most FX.SHOWN
function FX.heapUp(h, i)
	local before = C.Find.Before
	while i > 1 do
		local p = math.floor(i / 2)
		if not before(h[p], h[i]) then break end
		h[p], h[i] = h[i], h[p]
		i = p
	end
end
function FX.heapDown(h, i)
	local before, n = C.Find.Before, #h
	while true do
		local l, r, w = 2 * i, 2 * i + 1, i
		if l <= n and before(h[w], h[l]) then w = l end
		if r <= n and before(h[w], h[r]) then w = r end
		if w == i then return end
		h[w], h[i] = h[i], h[w]
		i = w
	end
end
function FX.keep(h, it)
	if #h < FX.SHOWN then
		h[#h + 1] = it
		FX.heapUp(h, #h)
	elseif C.Find.Before(it, h[1]) then
		h[1] = it
		FX.heapDown(h, 1)
	end
end
-- Search focuses a native EditBox. The optional keyboard is one way to type into it.
function FX.canType() return not InCombatLockdown() end
-- whether words are asked: Home then shows what they match under its search row, in its own place
function FX.asked() return (FX.want or FX.query or "") ~= "" or FX.job ~= nil end

-- The quick picks: a need, and what answers it: a service, or a fact of a kind of thing (Book's
-- B.FACTS: a vendor that repairs; a trainer of a kind the game gave, C_Trainer.GetTrainerType, 0
-- general (class trainers, weapon masters), 2 a profession's, 3 a pet trainer's; riding
-- unmeasured). A need on a fact older records lack is never a dead end: a thing of that kind whose
-- fact is not known is "unchecked", listed under its own heading with what would check it.
FX.PICKS = {
	{ key = "repair", icon = [[Interface\Icons\Trade_BlackSmithing]], name = "Repair", atlas = "crosshair_repairnpc_32", of = "vendor", fact = "repair", want = true },
	{ key = "mailbox", icon = [[Interface\Icons\INV_Letter_15]], name = "Mailbox", atlas = "Mailbox", services = { mailInfo = true } },
	{ key = "bank", icon = [[Interface\Icons\INV_Misc_Bag_10]], name = "Bank", atlas = "Banker", services = { banker = true, characterBanker = true, accountBanker = true } },
	{ key = "flight", icon = [[Interface\Icons\Ability_Mount_Wyvern_01]], name = "Flight master", atlas = "FlightMaster", services = { taxiNode = true } },
	{ key = "inn", icon = [[Interface\Icons\INV_Misc_Rune_01]], name = "Innkeeper", atlas = "Innkeeper", services = { binder = true } },
	{ key = "auction", icon = [[Interface\Icons\INV_Misc_Coin_02]], name = "Auctioneer", short = "Auction", atlas = "Auctioneer", services = { auctioneer = true } },
	{ key = "stable", icon = [[Interface\Icons\Ability_Hunter_BeastCall]], name = "Stable master", atlas = "StableMaster", services = { stableMaster = true } },
	{ key = "class", icon = [[Interface\Icons\INV_Misc_Book_09]], name = "Class and weapon trainers", short = "Class trainers", atlas = "crosshair_trainer_32", of = "trainer", fact = "trainerType", want = TRAINER.general },
	{ key = "profession", icon = [[Interface\Icons\Trade_Engineering]], name = "Profession trainers", atlas = "Profession", of = "trainer", fact = "trainerType", want = TRAINER.profession },
	{ key = "pet", icon = [[Interface\Icons\Ability_Hunter_BeastTaming]], name = "Pet trainers", atlas = "crosshair_trainer_32", of = "trainer", fact = "trainerType", want = TRAINER.pet },
}
-- whether e answers need p: "yes", "no", or "unchecked" (a thing of the need's kind whose fact no
-- record has said)
function FX.answers(e, p)
	if p.services then
		for w in pairs(p.services) do
			if B.Offers(e, w) then return "yes" end
		end
		return "no"
	end
	if not B.Holds(e, p.of) then return "no" end
	local v = B.Fact(e, p.fact)
	if v == nil then v = B.Claimed(e, p.fact) end -- other players' word, its row said as theirs
	if v == nil then return "unchecked" end
	return v == p.want and "yes" or "no"
end
-- Sparse membership: true answers and unknowns only. A changed entry is marked
-- false until recomputed; a definitive nonmember occupies no slot.
FX.ans = {}
function FX.answersOf(e)
	local a = FX.ans[e]
	if a then return a end
	a = {}
	for _, p in ipairs(FX.PICKS) do
		local r = FX.answers(e, p)
		if r ~= "no" then a[p.key] = r end
	end
	FX.ans[e] = next(a) and a or nil
	return a
end
-- what would check need p's fact on a thing ("Open its shop"); nil for a need on services
function FX.check(p)
	local f = p.fact and B.FACTS[p.fact]
	return f and f.check
end

-- why a match matched, in a row's words: what it is for its name; its title or service as the
-- game names it; else the field's verb and the text ("sells Linen Cloth"), a drop with its tally
FX.WHY = { ware = "sells", lesson = "teaches", drop = "drops", gave = "gave", quest = "quest", zone = "seen in" }
function FX.why(e, hit)
	if hit.field == "name" then return says(e, B.Word(e)) end
	if hit.field == "title" or hit.field == "service" then return hit.why end
	local words = ("%s %s"):format(FX.WHY[hit.field], hit.why)
	if hit.field == "drop" then
		local D = WC.LootData
		local corpses = D and D.Corpses and D.Corpses(e.npc)
		for id, d in pairs(corpses and corpses.items or {}) do
			if R.ItemName(id) == hit.why then return ("%s, %d of %d kills"):format(words, d.n, corpses.times) end
		end
	end
	return words
end

-- the quick pick of key k (FX.PICKS')
function FX.pick(k)
	for _, p in ipairs(FX.PICKS) do
		if p.key == k then return p end
	end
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
		parts[#parts + 1] = ("%d |T%s:0|t"):format(c[2], R.CurrencyIcon(c[1]) or NO_ICON)
	end
	for _, c in ipairs(costsOf(w.items)) do
		parts[#parts + 1] = ("%d |T%s:0|t"):format(c[2], R.ItemIcon(c[1]) or NO_ICON)
	end
	local s = table.concat(parts, " ")
	-- a ware sold several at once: its price is for the stack ("10c for 5")
	if s ~= "" and (w.stack or 1) > 1 then s = s .. (" for %d"):format(w.stack) end
	return s
end

-- Places' models: what each place holds, as items. A row: { key (its identity: the cursor is kept
-- on it by this), name, right (its words at the right: a distance, a price), icon (a file or
-- texture ID) or atlas, colour (the name's), go (the place cross pushes) or act (cross's one
-- action, actWords its words), e (an entry: the preview shows it), map, placed, pending, link (an
-- item, spell or quest: its tooltip), mark (a visit would read more of it: the game's unread dot),
-- dim }. A heading: { heading = words, right = words }. A note: { note = words } (no stop: what is
-- still arriving). M.of(entry) -> { items, chips (a List's filter: { { key, name } }), chip (the
-- one on), waiting (nothing to show yet: the bar alone), count }.
local M = { askedItems = askedItems }

-- this character's standing with creature npc: its reaction to them as their newest record of it read
-- it (Book's B.ReactionOf); nil when none of theirs did (never another's, nor other players')
function M.standingWith(npc)
	local e = npc and book.npcs[npc]
	return e and B.ReactionOf(e, me()) or nil
end
-- what others' ware w costs: its coin at each standing (M.prices) and what it costs besides coin, each
-- by its count and its name ("2 Alterac Valley Mark of Honor": the game's, else the packs'), never a
-- bare icon or number ("unnamed" while no source names it)
function M.wareCost(w, own, one)
	local parts = { (one and M.priceAt or M.prices)(w.cost, own, w.stack) }
	for _, c in ipairs(w.costs or {}) do
		local name = c.item and (R.ItemName(c.item) or C.Claims.ItemName(c.item))
			or c.currency and R.CurrencyName(c.currency)
		parts[#parts + 1] = ("%d %s"):format(c.n, name or "unnamed")
	end
	return join(parts, "  ")
end
-- a limited ware: the most any of them read in stock ("limited, at most 5": stockMax over every read,
-- never the stock at one moment)
function M.wareStock(w)
	if not w.limited then return nil end
	return w.stockMax and ("limited, at most %d"):format(w.stockMax) or "limited"
end
-- one price of a ware, lesson or flight (cost as M.prices'), for a row with a name beside it: the price
-- at this character's standing, else, their standing not known or unpriced, the lowest to the highest
-- recorded ("25c to 30c for 5"); nil when none was recorded
function M.priceAt(cost, own, stack)
	if own and (cost[own] or 0) > 0 then return M.forStack(cost[own], stack) end
	local lo, hi
	for st = 4, 8 do
		local c = cost[st] or 0
		if c > 0 then lo, hi = math.min(lo or c, c), math.max(hi or c, c) end
	end
	if not lo then return nil end
	return lo == hi and M.forStack(lo, stack) or (money(lo) .. " to " .. M.forStack(hi, stack))
end
-- copper as a price of stack (a ware sold several at once: "10c for 5")
function M.forStack(copper, stack)
	return money(copper) .. ((stack or 1) > 1 and (" for %d"):format(stack) or "")
end
-- what a ware, lesson or flight costs at each standing other players recorded (cost: { [standing
-- 4..8] = copper }, each for stack): the price at this character's own standing first, plain, then
-- every other one by its standing's name ("27c  Neutral 30c  Honored 25c"); with no price at their
-- standing, or their standing not known, each by its name. nil when none was recorded above nothing
function M.prices(cost, own, stack)
	local parts = {}
	if own and (cost[own] or 0) > 0 then parts[1] = M.forStack(cost[own], stack) end
	for st = 4, 8 do
		if st ~= own and (cost[st] or 0) > 0 then
			parts[#parts + 1] = (R.StandingName(st) or ("Standing %d"):format(st)) .. " " .. M.forStack(cost[st], stack)
		end
	end
	return #parts > 0 and table.concat(parts, "  ") or nil
end

-- an entry's own icon, on a row and a pin alike: a node by its kind, a vendor that repairs (our read, else
-- others' when ours never said) the game's repair cursor, else its kind's
local REPAIR_ATLAS = "crosshair_repairnpc_32"
local function entryAtlas(e)
	if e.gather and NODES[e.gather] then return NODES[e.gather] end
	local kind = B.Word(e)
	local repairs = B.Fact(e, "repair")
	if repairs == nil then repairs = B.Claimed(e, "repair") end
	if kind == "vendor" and repairs then return REPAIR_ATLAS end
	return ATLAS[kind]
end
-- a row's icon: the game's "?" or "!" for a giver with a quest to hand in or to take, else its own
local function rowIcon(e, item)
	if item.ready then return ART.ready end
	if item.offered then return ART.quest end
	return entryAtlas(e)
end

-- what a thing's row says wherever the player stands: its name, icon and marks (made ahead, a slice
-- at a time, for a search's hits: FX.searchWork, with the zone it was last seen in, `at`)
function M.thingBase(e)
	local base = { name = nameOf(e), mark = #gapsOf(e) > 0, unseen = e.unseen }
	if B.QuestsAt(e) then
		local q = questCounts(e)
		base.offered, base.ready = q.offered > 0, q.ready > 0
	end
	base.atlas, base.icon = rowIcon(e, base)
	return base
end
-- the zone a thing was last seen in, and its words
function M.lastSeen(e)
	local at = lastMap(e)
	return at, at and zoneName(at) or "no place"
end
-- a thing seen on map as a row (here: on the player's map, its place asked and the distance said);
-- base: its M.thingBase when made ahead
function M.thingRow(e, map, here, px, py, keySuffix, base)
	base = base or M.thingBase(e)
	local item = { key = keyOf(e) .. (keySuffix or ""), e = e, name = base.name, go = P.thing(keyOf(e)), map = map,
		mark = base.mark, unseen = base.unseen, offered = base.offered, ready = base.ready, atlas = base.atlas, icon = base.icon }
	if map and e.maps[map] then
		local placed, pending, old = placeOf(e, map)
		item.placed, item.pending, item.old = placed, pending, old
		if here then
			item.dist = not pending and B.Distance(placed, px, py) or nil
			item.right = pending and "finding" or whereWords(placed, px, py)
		else
			item.right = pending and "finding" or (placed and "" or "spot ?")
		end
	elseif base.atWords then
		item.map, item.right = base.at, base.atWords
	else
		item.map, item.right = M.lastSeen(e)
	end
	return item
end

-- The held order of a list (the design, section 5: sorted when entered and when popped back to;
-- while looked at, rows never move under the cursor; a thing new to the list goes after those
-- held; put right once when what it waits on has arrived, the cursor staying on its thing): ent's
-- order, taken anew when it has none, when it was popped back to (ent.reorder), or when it was taken
-- before everything arrived and now it has (settled). groupOf(item) -> the item's heading's key,
-- fixed when the order is taken. Returns the items in order, each under its group.
function M.order(ent, items, before, groupOf, settled)
	local o = ent.order
	if not o or ent.reorder or (not o.settled and settled) or o.sig ~= ent.filter then
		table.sort(items, before)
		o = { rank = {}, group = {}, n = #items, held = #items, settled = settled, sig = ent.filter }
		for i, it in ipairs(items) do
			o.rank[it.key] = i
			o.group[it.key] = groupOf(it)
		end
		ent.order, ent.reorder = o, nil
		ent.taken = true -- the cursor goes to the thing it was on (or the first)
	else
		local fresh = {}
		for _, it in ipairs(items) do
			if not o.rank[it.key] then fresh[#fresh + 1] = it end
		end
		table.sort(fresh, before)
		for _, it in ipairs(fresh) do
			o.n = o.n + 1
			o.rank[it.key] = o.n
			o.group[it.key] = groupOf(it)
		end
		table.sort(items, function(a, b) return o.rank[a.key] < o.rank[b.key] end)
	end
	return o
end
local function byDistance(a, b)
	if (a.dist ~= nil) ~= (b.dist ~= nil) then return a.dist ~= nil end
	if a.dist and a.dist ~= b.dist then return a.dist < b.dist end
	if a.name ~= b.name then return a.name < b.name end
	return a.key < b.key
end
local function byName(a, b)
	if a.name ~= b.name then return a.name < b.name end
	return a.key < b.key
end
M.byDistance, M.byName = byDistance, byName

-- items under their headings: groups { { key, name } } in order (a group none holds: no heading;
-- a group's name nil: its rows with no heading)
function M.grouped(items, o, groups)
	local out = {}
	for _, g in ipairs(groups) do
		local start = #out
		for _, it in ipairs(items) do
			if o.group[it.key] == g.key then
				if #out == start and g.name then out[#out + 1] = { heading = g.name, key = "head:" .. g.key } end
				out[#out + 1] = it
			end
		end
		if g.name and #out > start then out[start + 1].right = tostring(#out - start - 1) end
	end
	return out
end


-- A list of the things of one map: the player's (Nearby: nearest first, under "Within 100 yd",
-- "Farther", "Spot not known") or another's (by name, a heading a part of the zone the game names
-- at each thing's place, "Not placed" last); filter: a kind (Book's B.KINDS) or "all"
local function onMap(ent, map, filter)
	local pmap, px, py = player()
	local here = map ~= nil and map == pmap
	local items = {}
	for _, t in ipairs({ book.npcs, book.objects }) do
		for _, e in pairs(t) do
			if e.maps[map] and B.Holds(e, filter) then items[#items + 1] = M.thingRow(e, map, here, px, py) end
		end
	end
	local pending = not C.Ready()
	for _, it in ipairs(items) do pending = pending or it.pending or it.old end
	-- none: said, never a blank well (Nearby in a battleground was an empty page)
	if #items == 0 and not pending then return { { note = "None seen", key = "note" } }, false end
	if here then
		local o = M.order(ent, items, byDistance, function(it)
			if it.dist == nil then return "none" end
			return it.dist <= NEAR and "near" or "far"
		end, not pending)
		return M.grouped(items, o, { { key = "near", name = ("Within %d yd"):format(NEAR) }, { key = "far", name = "Farther" },
			{ key = "none", name = "Spot not known" } }), pending
	end
	-- another map: a part of it the game names at the thing's place, else the zone's own
	local o = M.order(ent, items, byName, function(it)
		local p = B.Middle(it.placed)
		local m = C.Map(map)
		if not (p and m) then return "none" end
		local at = R.MapAt(map, p.x / m.w, p.y / m.h)
		return at and at.mapID ~= map and at.name or zoneName(map)
	end, not pending)
	local seen, groups = {}, {}
	for _, it in ipairs(items) do
		local g = o.group[it.key]
		if g ~= "none" and not seen[g] then
			seen[g] = true
			groups[#groups + 1] = { key = g, name = g }
		end
	end
	groups[#groups + 1] = { key = "none", name = "Not placed" }
	return M.grouped(items, o, groups), pending
end

-- The Haul (the window design, 2.5): what play gave, this session or all time (Loot's tallies,
-- WC.LootData.Haul), a run a way it came (kills, gathering, fishing, containers), an item a row,
-- what each line was worth first; the trail's right the whole's worth, a row's facts its share and
-- the hour's rate. A zone's page ends with what kills and fishing gave there (D.HaulHere).
local HAUL_CHIPS = { { key = "all", name = "This session" }, { key = "ever", name = "All time" } }
local RUN_NAME = { kill = "From kills", gather = "Gathered", fish = "Fished", open = "Opened" }
local RUN_COUNT = { kill = { "corpse", "corpses" }, gather = { "node", "nodes" }, fish = { "catch", "catches" }, open = { "container", "containers" } }
local function haulRows(t, scope, hours)
	local D = WC.LootData
	local rows, worth = {}, (t.c or 0)
	local ids = {}
	for id, r in pairs(t.i) do ids[#ids + 1] = { id = id, q = r.q, worth = r.q * D.Price(id) } end
	table.sort(ids, function(a, b)
		if a.worth ~= b.worth then return a.worth > b.worth end
		return a.id < b.id
	end)
	for _, x in ipairs(ids) do
		worth = worth + x.worth
		rows[#rows + 1] = M.itemRow(x.id, join({ ("x%d"):format(x.q), x.worth > 0 and money(x.worth) or nil }, "  "), { whyLines = {
			("%d %s"):format(x.q, scope == "session" and "this session" or "in all"),
			D.Price(x.id) > 0 and ("Each %s now"):format(money(D.Price(x.id))) or "No price known",
			hours and x.worth > 0 and ("%s an hour"):format(money(x.worth / hours)) or nil } })
	end
	if (t.c or 0) > 0 then table.insert(rows, 1, { key = "coin", name = "Coin", icon = COIN_ICON, right = money(t.c) }) end
	return rows, worth
end
local function haulList(ent)
	local D = WC.LootData
	if not (D and D.Haul) then return { { note = "Tallies not loaded", key = "note" } }, false, "" end
	local scope = (ent.filter or "all") == "all" and "session" or "all"
	local h = D.Haul(scope)
	local hours = scope == "session" and h.at and math.max(1 / 60, (time() - h.at) / 3600) or nil
	local out, total = {}, 0
	for _, r in ipairs(h.runs) do
		local rows, worth = haulRows(r, scope, hours)
		if #rows > 0 then
			total = total + worth
			local n = RUN_COUNT[r.key]
			out[#out + 1] = { heading = RUN_NAME[r.key], right = plural(r.n, n[1], n[2]), key = "head:" .. r.key }
			for _, row in ipairs(rows) do
				row.key = r.key .. ":" .. row.key
				out[#out + 1] = row
			end
		end
	end
	if #out == 0 then out[1] = { note = scope == "session" and "Nothing yet this session." or "Nothing on record yet.", key = "note" } end
	return out, false, money(total)
end
M.haulList = haulList
-- what kills and fishing gave on map: { heading, rows } or nil with nothing
local function haulHere(map)
	local D = WC.LootData
	local t = D and D.HaulHere and D.HaulHere(map)
	if not t or not next(t.i) then return nil end
	local rows, worth = haulRows(t, "all", nil)
	return { heading = "Your haul here", right = money(worth), key = "head:haul" }, rows
end
local function haulHereList(ent)
	local head, rows = haulHere(ent.place.arg)
	if not head then return { { note = "Gone", key = "note" } }, false end
	local out = { head }
	for _, r in ipairs(rows) do out[#out + 1] = r end
	return out, false
end

-- The market (the window design, 2.1 to 2.3): what Market's reads say of an item at a house
-- (WowCompanion_Market, when loaded). An item's facts: the cheapest each and how many are up in the
-- newest read, its usual band (the middle half of its cheapest prices read over the last MK.USUAL_DAYS:
-- the reads' 25th to 75th, a fact with a definition, never a verdict), how many leave a day
-- (Market's estimate), the reads for the chart. The Market list: Yours (what the bags hold, the
-- player's auctions up), then the house's every item ordered by a stated
-- measure; every item's facts made a few milliseconds a frame (MK.work) once asked.
local MK = { summary = {}, qi = 1, made = {} }
M.market = MK
MK.USUAL_DAYS = 14
MK.CHIPS = { { key = "all", name = "Yours" }, { key = "sold", name = "Most sold" }, { key = "under", name = "Under usual" },
	{ key = "over", name = "Over usual" }, { key = "every", name = "All" } }
function MK.house() return WC.Market and WC.Market.Home() end
-- The visit keeps a dated observation, not a current price. Only its own answer may publish.
function MK.priceVisit(ent, refresh)
	local p, t = ent.place, WC.Trade
	local id = p.kind == "thing" and tonumber(p.key:match("^item:(%d+)$")) or p.kind == "chart" and p.item
	local house = id and t and t.LookItem and WC.Market and WC.Market.Open and WC.Market.Open()
	if p.kind == "chart" and not p.house then p.house = house or MK.house() end
	local q = MK.visit
	if not house or (p.house and p.house ~= house) then MK.visit = nil; return end
	if q and q.ent == ent and q.house == house and q.id == id and (not refresh or q.wait) then return end
	q = { ent = ent, house = house, id = id, wait = true }
	MK.visit, listDirty = q, true
	t.LookItem(id, function(l, why)
		if MK.visit ~= q or nav:Top() ~= ent or WC.Market.Open() ~= house then return end
		q.wait = false
		if not why and l and l.at and l.id == id and l.house == house and not l.partial then q.look = l end
		listDirty = true
	end)
end
function MK.quoteLabel(q)
	return q.look and date("Checked %b %d, %H:%M:%S", q.look.at) or "Listings"
end
function MK.quoteWords(q)
	if q.wait then return "Reading listings" end
	local l = q.look
	if not l then return "No current quote" end
	local r = l.rows[1]
	if r then return money(r.each) .. " each" end
	if l.full and l.total ~= nil then return l.total == 0 and "None listed" or "No buyout" end
	return "No buyout seen"
end
function MK.houses()
	if not WC.Market then return {} end
	return { WC.Market.Home(), WC.Market.Neutral() }
end
function MK.latest(house, id)
	local Mk = WC.Market
	local f = { up = 0, house = house }
	local latest = Mk.Latest(house)
	if latest then
		f.read = latest.taken
		for count, buyout in (latest.items[id] or ""):gmatch(Mk.LISTING) do
			count, buyout = tonumber(count), tonumber(buyout)
			if count and buyout and count > 0 and buyout > 0 then
				local each = math.floor(buyout / count)
				f.up = f.up + count
				if not f.cheapest or each < f.cheapest then f.cheapest = each end
			end
		end
	end
	return f
end
function MK.facts(house, id, withReads)
	local Mk, f = WC.Market, MK.latest(house, id)
	local lows, from = {}, (f.read or time()) - MK.USUAL_DAYS * 86400
	local reads = withReads and {} or nil
	local series = Mk.Series(house, id)
	for _, r in ipairs(series) do
		if reads then reads[#reads + 1] = { t = r.taken, low = r.low > 0 and r.low or nil, gone = r.gone } end
		if r.taken >= from and r.low > 0 then lows[#lows + 1] = r.low end
	end
	f.reads, f.count = reads, #series
	table.sort(lows)
	if #lows > 0 then
		f.usualLo = lows[math.floor((#lows - 1) * 0.25) + 1]
		f.usualHi = lows[math.floor((#lows - 1) * 0.75) + 1]
	end
	local ev = Mk.Evidence(house, id)
	f.perDay = ev and ev.perDay
	return f
end
-- a read's age, as every page says one
MK.ago = S.Ago
-- an item's price facts as the preview's rows, a label and its value each (UI.factRows). They are
-- the preview's own, made from the item's facts when it is drawn, never a row's words as well (a
-- Market row carried them too and the preview said them twice, the player's photo, 2026-12-05).
function MK.priceRows(f, checking)
	local out = {}
	if f.cheapest then out[#out + 1] = { checking and "Last scan" or "Cheapest", ("%s   %d up"):format(money(f.cheapest), f.up) }
	elseif f.read then out[#out + 1] = { checking and "Last scan" or "Cheapest", "No buyout seen" } end
	if f.usualLo then out[#out + 1] = { "Usual", ("%s to %s"):format(money(f.usualLo), money(f.usualHi)) } end
	if f.perDay then out[#out + 1] = { "Leaves", f.perDay >= 1 and ("%d a day"):format(math.floor(f.perDay + 0.5)) or "under 1 a day" } end
	if f.read then out[#out + 1] = { "Read", ("%s   %s"):format(f.house, MK.ago(f.read)) } end
	return out
end
-- every item of the house's history made into facts, a few milliseconds a frame; true once all are
function MK.work()
	if not MK.queue or MK.qi > #MK.queue then return false end
	if not (nav:Top().place.set == "market") then return false end
	local house = MK.house()
	while MK.qi <= #MK.queue and not spent() do
		local id = MK.queue[MK.qi]
		MK.summary[id] = MK.facts(house, id)
		MK.qi = MK.qi + 1
	end
	return MK.qi > #MK.queue
end
-- the market's reader (the page's one status, L): a Market list other than Yours waits on every
-- item's facts
L.reader({ words = "Reading the market",
	pending = function(ent)
		return ent.place.set == "market" and (ent.filter or "all") ~= "all" and WC.Market ~= nil and MK.queue ~= nil and MK.qi <= #MK.queue
	end,
	progress = function() return MK.qi - 1, MK.queue and #MK.queue or 0 end, work = function() return MK.work() end })
-- the reads changed (a new scan or snapshot): every item's facts made again when next asked
function MK.fresh()
	local latest = WC.Market and WC.Market.Latest(MK.house())
	local at = latest and latest.taken
	if MK.at ~= at then MK.at, MK.summary, MK.queue, MK.qi, MK.made = at, {}, nil, 1, {} end
	return latest
end
-- an item's row, its words made when it is first painted (MK.fill): the house reads thousands of
-- items, and a row's name, icon and price words for each of them at every draw cost a frame and
-- asked the server for every unnamed item at once (2026-12-04, 7,597 items)
function MK.row(id, f)
	return { key = "item:" .. id, item = id, name = "", right = "", link = { item = id }, go = P.thing("item:" .. id),
		facts = f, fill = MK.fill }
end
function MK.fill(it)
	local f = it.facts
	local full = M.itemRow(it.item, f.cheapest and money(f.cheapest) or "none up", { item = it.item })
	it.name, it.icon, it.right = full.name, full.icon, full.right
end
-- the player's own of items the house has read, by where they are (R.ItemHeld, as the item page's Yours
-- says them): in the bags, in the bank; what is equipped never (the player's photo, 2026-12-06:
-- a pack and a quiver in bag slots, a bow in hand were listed); their auctions up
-- the bank's age as its counts are said: nil while it is open (read as it is) or never opened in
-- Harvest's records; else how long since this character last opened it
function MK.bankAge()
	local banked = book.banked and book.banked[me()]
	if R.BankOpen() or not banked then return nil end
	return MK.ago(banked)
end
function MK.yours()
	local out = { bags = {}, bank = {}, up = {} }
	for _, id in ipairs(MK.queue or {}) do
		local held = R.ItemHeld(id)
		if held and held.bags > 0 then out.bags[#out.bags + 1] = { id = id, n = held.bags } end
		if held and (held.bank or 0) > 0 then out.bank[#out.bank + 1] = { id = id, n = held.bank } end
	end
	local T = WC.Trade
	for _, a in pairs(T and T.Listings and T.Listings() or {}) do
		local id = type(a) == "table" and a.status == "active" and a.id
		if id then out.up[id] = (out.up[id] or 0) + (a.units or 1) end
	end
	return out
end
function MK.list(ent)
	if not WC.Market then return { { note = "Prices not loaded", key = "note" } }, false end
	local latest = MK.fresh()
	if not latest then return { { note = "Never read", key = "note" } }, false end
	if not MK.queue then MK.queue, MK.qi = WC.Market.Items(MK.house()), 1 end
	local filter = ent.filter or "all"
	local out = {}
	local function factsOf(id)
		local f = MK.summary[id]
		if not f then
			f = MK.facts(MK.house(), id)
			MK.summary[id] = f
		end
		return f
	end
	if filter == "all" then
		local y = MK.yours()
		-- each place a run, its worth first; the bank's as last read, its age said while it is shut
		local age = MK.bankAge()
		for _, run in ipairs({ { "bags", "In your bags", tostring(#y.bags) },
			{ "bank", "In your bank", age and ("%d   %s"):format(#y.bank, age) or tostring(#y.bank) } }) do
			local held = y[run[1]]
			table.sort(held, function(a, b) return (factsOf(a.id).cheapest or 0) * a.n > (factsOf(b.id).cheapest or 0) * b.n end)
			if #held > 0 then
				out[#out + 1] = { heading = run[2], right = run[3], key = "head:" .. run[1] }
				for _, b in ipairs(held) do
					local r = MK.row(b.id, factsOf(b.id))
					MK.fill(r)
					r.fill = nil
					r.key, r.name = run[1] .. ":" .. r.key, ("%s x%d"):format(r.name, b.n)
					out[#out + 1] = r
				end
			end
		end
		local up = {}
		for id, n in pairs(y.up) do up[#up + 1] = { id = id, n = n } end
		table.sort(up, function(a, b) return a.id < b.id end)
		if #up > 0 then
			out[#out + 1] = { heading = "On the house", right = tostring(#up), key = "head:up" }
			for _, a in ipairs(up) do
				local r = MK.row(a.id, factsOf(a.id))
				MK.fill(r)
				r.fill = nil
				r.key, r.name = "up:" .. r.key, ("%s x%d"):format(r.name, a.n)
				out[#out + 1] = r
			end
		end
		if #out == 0 then out[1] = { note = "None of yours read", key = "note" } end
		return out, false, ("%s   %s"):format(MK.house(), MK.ago(latest.taken))
	end
	-- every item's facts not made yet: nothing shown but the page's one status (the market's reader)
	if MK.qi <= #MK.queue then return {}, true end
	-- made once for this read of the house and this filter: a draw shows the same rows again
	local right = ("%s   %s"):format(MK.house(), MK.ago(latest.taken))
	if MK.made[filter] then return MK.made[filter].rows, false, right end
	local ids = {}
	for id, f in pairs(MK.summary) do
		local keep = filter == "every"
			or (filter == "sold" and f.perDay and f.perDay > 0)
			or (filter == "under" and f.cheapest and f.usualLo and f.cheapest < f.usualLo)
			or (filter == "over" and f.cheapest and f.usualHi and f.cheapest > f.usualHi)
		if keep then ids[#ids + 1] = id end
	end
	local S_ = MK.summary
	local function by(a, b, ka, kb)
		if ka ~= kb then return ka > kb end
		return a < b
	end
	if filter == "sold" then
		table.sort(ids, function(a, b) return by(a, b, S_[a].perDay, S_[b].perDay) end)
	elseif filter == "under" then
		table.sort(ids, function(a, b) return by(a, b, 1 - S_[a].cheapest / S_[a].usualLo, 1 - S_[b].cheapest / S_[b].usualLo) end)
	elseif filter == "over" then
		table.sort(ids, function(a, b) return by(a, b, S_[a].cheapest / S_[a].usualHi, S_[b].cheapest / S_[b].usualHi) end)
	else
		-- by name: the names the game has, each asked once (a row asks for its own as it is
		-- painted), those it has not sent after, by ID
		local named = {}
		for _, id in ipairs(ids) do named[id] = R.ItemName(id) or "\255" end
		table.sort(ids, function(a, b)
			local na, nb = named[a], named[b]
			if na ~= nb then return na < nb end
			return a < b
		end)
	end
	local byId = {}
	for _, id in ipairs(ids) do
		out[#out + 1] = MK.row(id, S_[id])
		byId[id] = out[#out]
	end
	if #out == 0 then out[1] = { note = "None", key = "note" } end
	MK.made[filter] = { rows = out, byId = byId }
	return out, false, right
end
-- the game sent an item's data: its rows in the lists made say it when next painted
function MK.arrived(id)
	for _, made in pairs(MK.made) do
		local r = made.byId[id]
		if r then r.fill = MK.fill end
	end
end

-- the chips of Nearby and a zone (B.KINDS), To do's (B.TODO)
local KIND_CHIPS = { { key = "all", name = "All" } }
for _, k in ipairs(B.KINDS) do KIND_CHIPS[#KIND_CHIPS + 1] = { key = k.key, name = k.name } end
local TODO_CHIPS = { { key = "all", name = "All" } }
for _, t in ipairs(B.TODO) do TODO_CHIPS[#TODO_CHIPS + 1] = { key = t.key, name = t.name } end

-- To do: every item a visit, a kill or a walk would answer on the player's map, a row a thing and
-- section, under its section's heading, nearest first in each
local function todoList(ent)
	local pmap, px, py = player()
	local filter = ent.filter or "all"
	local items = {}
	for _, t in ipairs({ book.npcs, book.objects }) do
		for _, e in pairs(t) do
			if pmap and e.maps[pmap] and B.Holds(e, "all") then
				local base = M.thingRow(e, pmap, true, px, py)
				local by, secs = {}, {}
				for _, td in ipairs(todosOf(e, base.placed)) do
					if not by[td.key] then
						by[td.key] = { td }
						secs[#secs + 1] = td.key
					else
						table.insert(by[td.key], td)
					end
				end
				-- a thing only seen during a holiday not on now: its items say so (and the guide waits)
				local when, on = FX.during(e)
				for _, sec in ipairs(secs) do
					if filter == "all" or filter == sec then
						local it = M.thingRow(e, pmap, true, px, py, ":" .. sec)
						it.todo, it.todoWords = sec, by[sec]
						if when and not on then
							it.right = "only during " .. when
							it.away = true
						end
						items[#items + 1] = it
					end
				end
			end
		end
	end
	local pending = not C.Ready()
	for _, it in ipairs(items) do pending = pending or it.pending or it.old end
	local o = M.order(ent, items, byDistance, function(it) return it.todo end, not pending)
	local groups = {}
	for _, t in ipairs(B.TODO) do groups[#groups + 1] = { key = t.key, name = filter == "all" and t.name or nil } end
	return M.grouped(items, o, groups), pending
end

-- the continent a map is on (the first map up its parents that is one), for the Zones list's headings
local function continentOf(map)
	for _ = 1, 8 do
		local info = R.MapInfo(map)
		if not info then return nil end
		if info.mapType == Enum.UIMapType.Continent then return info.mapID, info.name end
		if not info.parentMapID or info.parentMapID == 0 then return nil end
		map = info.parentMapID
	end
end

-- Zones: a row a zone a thing was seen in (a continent only for a thing seen on nothing narrower),
-- under its continent's heading, the player's zone first; what the journal holds with no map on
-- record last, under "Not recorded"
local function zonesList(ent)
	local pmap = player()
	local zones, none = {}, 0
	for _, t in ipairs({ book.npcs, book.objects }) do
		for _, e in pairs(t) do
			if B.Holds(e, "all") then
				local narrow, any = false, false
				for map in pairs(e.maps) do
					any = true
					if not isWide(map) then narrow = true end
				end
				for map in pairs(e.maps) do
					if not narrow or not isWide(map) then
						local z = zones[map] or { map = map, n = 0, marks = 0 }
						zones[map] = z
						z.n = z.n + 1
						if #gapsOf(e) > 0 then z.marks = z.marks + 1 end
					end
				end
				if not any then none = none + 1 end
			end
		end
	end
	local items = {}
	for map, z in pairs(zones) do
		local cid, cname = continentOf(map)
		items[#items + 1] = { key = "zone:" .. map, zone = map, name = zoneName(map), right = tostring(z.n), go = P.list("zone", map, zoneName(map)),
			map = map, mark = z.marks > 0, continent = cname or "Elsewhere", cid = cid or 0, n = z.n, here = map == pmap, atlas = "poi-town" }
	end
	if none > 0 then
		items[#items + 1] = { key = "zone:none", none = true, name = "Place not recorded", right = tostring(none), go = P.list("zone", "none", "Place not recorded"),
			continent = "Not recorded", cid = -1, n = none }
	end
	local o = M.order(ent, items, function(a, b)
		if a.here ~= b.here then return a.here == true end
		if a.cid ~= b.cid then return a.cid > b.cid end
		return byName(a, b)
	end, function(it) return it.here and "here" or it.continent end, C.Ready())
	local groups, seen = { { key = "here", name = "You are here" } }, {}
	for _, it in ipairs(items) do
		local g = o.group[it.key]
		if g ~= "here" and not seen[g] then
			seen[g] = true
			groups[#groups + 1] = { key = g, name = g }
		end
	end
	return M.grouped(items, o, groups), not C.Ready()
end

-- e's row in need p's list, nil when it neither answers nor is unchecked: an unchecked one's row
-- leads with what would check it ("open its shop", its lead: kept before the distance as the
-- player walks) and its preview says what that would tell
function M.pickRow(e, p, pmap, px, py)
	local a = FX.answers(e, p)
	if a == "no" then return nil end
	local here = pmap and e.maps[pmap]
	local it = M.thingRow(e, here and pmap or nil, here and true or false, px, py)
	it.elsewhere = not here
	if a == "unchecked" then
		local f = B.FACTS[p.fact]
		it.unchecked, it.lead = true, f.check:lower()
		it.right = M.led(it, it.right)
		it.why = ("? %s"):format(f.check)
	end
	return it
end
-- a row's words with its lead (M.pickRow's) before them
function M.led(it, words)
	if not it.lead then return words end
	if it.tile then return it.lead .. " " .. words end
	return (words and words ~= "") and (it.lead .. ", " .. words) or it.lead
end

-- A need's answers (FX.PICKS): here nearest first, then in other zones by zone and name; then, for
-- a need on a fact older records lack, the things of its kind no record has checked, nearest
-- first, each saying what would check it (never an empty list while some could answer)
local PICK_GROUPS = { { key = "here", name = "Here" }, { key = "away", name = "In other zones" },
	{ key = "unchecked", name = "Not checked yet" }, { key = "uncheckedAway", name = "Not checked yet, in other zones" } }
local function pickGroup(it)
	if it.unchecked then return it.elsewhere and "uncheckedAway" or "unchecked" end
	return it.elsewhere and "away" or "here"
end
local PICK_RANK = { here = 1, away = 2, unchecked = 3, uncheckedAway = 4 }
local function pickList(ent, p)
	local pmap, px, py = player()
	local items = {}
	for _, t in ipairs({ book.npcs, book.objects }) do
		for _, e in pairs(t) do
			items[#items + 1] = M.pickRow(e, p, pmap, px, py)
		end
	end
	local pending = not C.Ready()
	for _, it in ipairs(items) do pending = pending or (not it.elsewhere and (it.pending or it.old)) end
	local o = M.order(ent, items, function(a, b)
		local ga, gb = PICK_RANK[pickGroup(a)], PICK_RANK[pickGroup(b)]
		if ga ~= gb then return ga < gb end
		if a.elsewhere and a.right ~= b.right then return a.right < b.right end
		return byDistance(a, b)
	end, pickGroup, not pending)
	return M.grouped(items, o, PICK_GROUPS), pending
end

-- A trainer's kind (C_Trainer.GetTrainerType: 2 a profession trainer's): ours as a record said it,
-- else others'; nil when neither says
function FX.trainerKind(e)
	local k = B.Fact(e, "trainerType")
	if k == nil then k = B.Claimed(e, "trainerType") end
	return k
end
-- The professions a profession trainer teaches, by skill line: { [line] = "ours" | "theirs" }, ours
-- the lines of its lessons' spells (ProfessionSpells.lua: each profession spell's line, from the
-- client's SkillLineAbility; an ID, never a name, so every trainer ever read says it), theirs the skill
-- line other players' lessons of it need (Claims' Trainer, the pack's lines). Only a trainer whose kind
-- is a profession trainer's teaches professions: a class trainer's Poisons or Cooking lessons are none
-- the profession lines a trainer's lessons (ours) are spells of, whatever its kind
function FX.lessonLines(e)
	local out, spells = {}, C.ProfessionSpells or {}
	for _, w in ipairs(e.trainer and e.trainer.rows or {}) do
		local line = w.spell and spells[w.spell]
		if line then out[line] = "ours" end
	end
	return out
end
function FX.professionsOf(e)
	if FX.trainerKind(e) ~= TRAINER.profession then return {} end
	local out = FX.lessonLines(e)
	local t = e.npc and C.Claims.Trainer(e.npc)
	for _, w in ipairs(t and t.rows or {}) do
		if w.skill and not out[w.skill] then out[w.skill] = "theirs" end
	end
	return out
end
-- Home's Profession trainers, a level (the player, 2026-12-05: a trainer of fishing was found by
-- nothing): each profession some profession trainer teaches, by the game's name of its line (read
-- now: a line the game does not name has no row), a door to its trainers; then the trainers whose
-- kind no record said, profession trainers whose lessons none of us read, and trainers of another kind
-- one of whose lessons is a profession's spell (a kind misread never hides a real trainer: Slagg,
-- kind 0, teaching Cooking), nearest first, each saying what would tell
function M.professionLevel(ent)
	local pmap, px, py = player()
	local count, unchecked = {}, {}
	for _, e in pairs(book.npcs) do
		if B.Holds(e, "trainer") then
			local kind, any = FX.trainerKind(e), false
			for line in pairs(FX.professionsOf(e)) do
				count[line], any = (count[line] or 0) + 1, true
			end
			if not any and (kind == nil or kind == TRAINER.profession or next(FX.lessonLines(e))) then
				local here = pmap and e.maps[pmap]
				local it = M.thingRow(e, here and pmap or nil, here and true or false, px, py)
				it.elsewhere, it.unchecked, it.lead = not here, true, "open its lessons"
				it.right = M.led(it, it.right)
				unchecked[#unchecked + 1] = it
			end
		end
	end
	local out = {}
	for line, n in pairs(count) do
		local name = R.SkillLineName(line)
		if name then
			out[#out + 1] = { key = "prof:" .. line, name = name, right = plural(n, "trainer", "trainers"), atlas = "Profession",
				go = P.list("profession", line, ("%s trainers"):format(name)) }
		end
	end
	table.sort(out, function(x, y) return x.name < y.name or (x.name == y.name and x.key < y.key) end)
	if #unchecked > 0 then
		local o = M.order(ent, unchecked, byDistance, function(it) return it.elsewhere and "uncheckedAway" or "unchecked" end, C.Ready())
		for _, it in ipairs(M.grouped(unchecked, o, PICK_GROUPS)) do out[#out + 1] = it end
	end
	return out, not C.Ready()
end
-- A profession's trainers (its skill line's; theirs saying so): here nearest first, then by zone
function M.professionTrainers(ent, line)
	local pmap, px, py = player()
	local items = {}
	for _, e in pairs(book.npcs) do
		local whose = FX.professionsOf(e)[line]
		if whose then
			local here = pmap and e.maps[pmap]
			local it = M.thingRow(e, here and pmap or nil, here and true or false, px, py)
			it.elsewhere = not here
			if whose == "theirs" and not e.unseen then it.right = join({ it.right, "others" }, ", ") end
			items[#items + 1] = it
		end
	end
	local o = M.order(ent, items, function(x, y)
		if x.elsewhere ~= y.elsewhere then return not x.elsewhere end
		if x.elsewhere and x.right ~= y.right then return x.right < y.right end
		return byDistance(x, y)
	end, function(it) return it.elsewhere and "away" or "here" end, C.Ready())
	return M.grouped(items, o, PICK_GROUPS), not C.Ready()
end


-- every need's answers in one pass over the book, kept for one draw or patch (each clears it) at
-- the player's place: Home asks each need's tile, Find each need's row, and each asked alone walked
-- every entry (ten needs, ten passes, a list per entry per pass: Home's model took 7.5 ms on average
-- in the game, 2026-12-04)
FX.nearestMemo = nil
function M.nearestAll()
	local pmap, px, py = player()
	local memo = FX.nearestMemo
	if memo and memo.map == pmap and memo.x == px and memo.y == py then return memo.by end
	local by = {}
	for _, p in ipairs(FX.PICKS) do by[p.key] = { here = 0, all = 0, unchecked = 0 } end
	FX.nearestMemo = { map = pmap, x = px, y = py, by = by }
	for e, membership in pairs(FX.ans) do
		local here = pmap and e.maps[pmap]
		local placed, d, solved
		for key, a in pairs(membership or FX.answersOf(e)) do
			local r = by[key]
			if a == "yes" then r.all = r.all + 1 else r.unchecked = r.unchecked + 1 end
			if here then
				if a == "yes" then r.here = r.here + 1 end
				if not solved then
					solved = true
					placed = placeOf(e, pmap)
					d = B.Distance(placed, px, py)
				end
				local was = a == "yes" and r.best or r.near
				if d and (not was or d < was.dist) then
					local it = { e = e, dist = d, placed = placed, map = pmap }
					if a == "yes" then r.best = it else r.near = it end
				end
			end
		end
	end
	return by
end
-- need p here: its nearest answer { e, dist, placed, map } or nil, how many answer it here and in
-- all, its nearest unchecked thing here (the same shape) or nil, and how many are unchecked in all
function M.nearest(p)
	local r = M.nearestAll()[p.key]
	return r.best, r.here, r.all, r.near, r.unchecked
end

-- The search's scoring, a slice a frame (FX.search's job): each key scored (Find.lua's F.Score),
-- its distance here or its zone elsewhere, kept if among the first FX.SHOWN; done, the hits shown.
-- Never score an incomplete index: an empty match would survive its replacement.
function FX.searchWork()
	local job = FX.job
	if not job or not FX.built or not C.NpcIndexReady() then return false end
	local F = C.Find
	if not job.m then
		if spent() then return false end
		job.m = F.Match(FX.ix, job.text)
		return false
	end
	local pmap, px, py = player()
	local keys = job.m.keys
	while job.i <= #keys and not spent() do
		local key = keys[job.i]
		job.i = job.i + 1
		local e = FX.entryOf(key)
		local item = not e and tonumber(key:match("^item:(%d+)$"))
		local recipe = not e and tonumber(key:match("^recipe:(%d+)$"))
		if (item or recipe) and FX.ix.entries[key] then
			-- An item or recipe matched by name has no place of its own.
			local hit = F.Score(FX.ix, job.m, key)
			job.hits[key], job.n = hit, job.n + 1
			FX.keep(job.heap, { key = key, item = item, recipe = recipe, hit = hit, best = hit.best or 0, whole = hit.whole or 0, exact = hit.exact or false,
				name = FX.nameIn(key) })
		elseif e and FX.ix.entries[key] then
			local hit = F.Score(FX.ix, job.m, key)
			job.hits[key], job.n = hit, job.n + 1
			local here = pmap and e.maps[pmap]
			local placed = here and placeOf(e, pmap)
			local at = not here and lastMap(e)
			FX.keep(job.heap, { key = key, e = e, hit = hit, here = here, best = hit.best or 0, whole = hit.whole or 0,
				exact = hit.exact or false, dist = placed and B.Distance(placed, px, py) or nil,
				away = (not here) and (at and zoneName(at) or "no place") or nil, name = FX.nameIn(key) or nameOf(e) })
		end
	end
	if job.i <= #keys then return false end
	-- the hits' rows made a slice at a time, what they say wherever the player stands (M.thingBase,
	-- the reason each matched): made at the draw that showed them, 100 rows were most of a 6 ms frame
	-- (book_replay, 2026-12-05)
	local top = job.heap
	if not job.r then
		table.sort(top, F.Before)
		job.r = 1
	end
	while job.r <= #top and not spent() do
		local l = top[job.r]
		job.r = job.r + 1
		if l.e then
			l.base, l.why = M.thingBase(l.e), FX.why(l.e, l.hit)
			if not l.here then l.base.at, l.base.atWords = M.lastSeen(l.e) end
		end
	end
	if job.r <= #top then return false end
	-- the hits shown, and the page drawn for them, in a frame of their own: after a last slice of
	-- scoring the same frame ran over the room (8.7 ms at "g" on the real journal, 2026-12-05)
	if not job.scored then
		job.scored = true
		return false
	end
	FX.job, FX.query, FX.hits, FX.n, FX.top = nil, job.text, job.hits, job.n, top
	if WC.StartupMark and FX.built and FX.n > 0 then WC.StartupMark("Search answered", FX.n) end
	-- asked again for a new order: taken anew from these (the cursor kept on its thing), never
	-- by the reorder flag, which would ask again
	if job.rerank and nav:Top().place.kind == "home" then nav:Top().order = nil end
	return true
end
-- first of the readers: the words the player typed are what the page waits on most, and the places'
-- share would otherwise take the whole slice while a list's places are solved
table.insert(L.R, 1, { words = "Finding matches", pending = function(ent) return FX.job ~= nil and ent.place.kind == "home" end,
	progress = function() return FX.job and FX.job.i - 1 or 0, FX.job and FX.job.m and #FX.job.m.keys or 0 end, work = function() return FX.searchWork() end })

-- The search's matches, under Home's search row while words are asked: what they match ranked
-- (Find.lua's exact rule and order), each row saying why at its right
local function findRows(ent, out)
	local pmap, px, py = player()
	if not (C.Ready() and FX.built) then return out, true end
	if FX.query == "" then return out, FX.job ~= nil end
	-- the first FX.SHOWN hits in the search's order (FX.searchWork kept them as they were scored),
	-- each a row: a first letter matched 1,232 things on the real journal; the rest are said in a
	-- line, more letters narrowing them. The order taken anew asks the search again (FX.rerank).
	if ent.reorder and ent.order and ent.query == FX.query then FX.rerank() end
	local items = {}
	for _, l in ipairs(FX.top) do
		local it
		if l.recipe then
			it = M.recipeRow(l.recipe)
			it.why = "recipe"
		elseif l.item then
			-- the packs' name of it (the client's), the game's with its icon once the row is painted
			-- (fill: never a hundred items asked of the server at once)
			it = { key = l.key, item = l.item, name = l.name or "An item", right = "item", link = { item = l.item },
				go = P.thing(l.key), dim = true, fill = M.itemHitFill, why = "item" }
		else
			it = M.thingRow(l.e, l.here and pmap or nil, l.here and true or false, px, py, nil, l.base)
			it.why = l.why or FX.why(l.e, l.hit)
		end
		it.best, it.whole, it.exact, it.away = l.best, l.whole, l.exact, l.away
		items[#items + 1] = it
	end
	if ent.query ~= FX.query then
		ent.query, ent.order = FX.query, nil
	end
	local o = M.order(ent, items, C.Find.Before, function() return "hits" end, true)
	for _, it in ipairs(M.grouped(items, o, { { key = "hits", name = plural(FX.n, "match", "matches") } })) do out[#out + 1] = it end
	if FX.n == 0 then out[#out + 1] = { note = "0 matches", key = "note" } end
	if FX.n > #FX.top then out[#out + 1] = { note = ("%d more"):format(FX.n - #FX.top), key = "note:more" } end
	return out, false
end

-- A thing's page: its sections as headings over rows (the design, 9.3: what it does for you now,
-- what it gives, what it takes, what is still unknown; empty sections not drawn), a section longer
-- than SHOW its first rows and "All n", and the facts the preview says
local function itemRow(id, right, extra)
	local it = { key = "item:" .. id, name = itemName(id) or C.Claims.ItemName(id) or "An item the game has not sent yet", icon = R.ItemIcon(id) or NO_ICON,
		right = right or "", link = { item = id }, go = P.thing("item:" .. id) }
	for k, v in pairs(extra or {}) do it[k] = v end
	return it
end
M.itemRow = itemRow
-- A creature's loot (Loot's tallies, when loaded; the window design 2.4): each way it gives, a
-- section whose heading carries the count its rates are over (a rate without its count misleads at
-- small counts), a row an item and its rate; the preview's facts for a row the rate's 95% interval
-- (Wilson's), how many of how many, and what one is worth now. A group's kills apart (what a
-- group's corpse holds for us is not what a lone kill's holds), never mixed in.
local VERB = { { "^Corpses", "Drops" }, { "^Skinning", "Skinned" }, { "^Herbalism", "Herbs gathered" }, { "^Mining", "Mined" },
	{ "^Pickpocket", "Pickpocketed" }, { "^Herb Gathering", "Herbs gathered" }, { "^Opening", "Opened" } }
local function verb(label)
	for _, v in ipairs(VERB) do
		local out, n = label:gsub(v[1], v[2])
		if n > 0 then return out end
	end
	return label
end
local function interval(n, of)
	if of <= 0 then return 0, 1 end
	local z, p = 1.96, n / of
	local d = 1 + z * z / of
	local mid = (p + z * z / (2 * of)) / d
	local half = z * math.sqrt(p * (1 - p) / of + z * z / (4 * of * of)) / d
	return math.max(0, mid - half), math.min(1, mid + half)
end
M.interval = interval
local NODE_VERB = { herb = "Herbs gathered", mine = "Mined", chest = "Opened", object = "Opened" }
local function mobRows(s)
	local rows = {}
	local of = s.times or 0
	if s.coin and s.coin > 0 then rows[1] = { key = "coin", name = "Coin a kill", icon = COIN_ICON, right = money(s.coin) } end
	for _, d in ipairs(s.drops or {}) do
		local n, over = d.n, d.of or of
		local lo, hi = interval(n, over)
		rows[#rows + 1] = itemRow(d.id, pct(n / math.max(1, over)), { whyLines = {
			("%s, between %s and %s"):format(pct(n / math.max(1, over)), pct(lo), pct(hi)),
			("%d of %d"):format(n, over),
			(d.each or 0) > 0 and ("Each %s now"):format(money(d.each)) or nil } })
	end
	return rows
end
function M.mobSections(npc)
	local out = {}
	local D = WC.LootData
	local mob = D and D.Mob and D.Mob(npc)
	for i, ms in ipairs(mob and mob.sections or {}) do
		local of = ms.times or 0
		local rows = mobRows(ms)
		if #rows > 0 then
			out[#out + 1] = { label = verb(ms.label),
				right = of > 0 and (i == 1 and ("of %d looted"):format(of) or ("of %d"):format(of)) or "", rows = rows }
		end
	end
	local group = D and D.GroupMob and D.GroupMob(npc)
	local first = group and group.sections and group.sections[1]
	if first then
		local rows = mobRows(first)
		if #rows > 0 then out[#out + 1] = { label = "In a group", right = ("of %d looted"):format(first.times or 0), rows = rows } end
	end
	return out
end
-- what a kill of npc is worth (its lone kills' tallies at today's prices): the sum, the skinning's
-- share of it, the coin, the corpses it rests on; nil with no corpse on record
function M.killWorth(npc)
	local D = WC.LootData
	local mob = D and D.Mob and D.Mob(npc)
	local first = mob and mob.sections and mob.sections[1]
	if not first then return nil end
	local skin = 0
	for _, ms in ipairs(mob.sections) do if ms.label == "Skinning" then skin = ms.worth or 0 end end
	return mob.worth or 0, skin, first.coin or 0, first.times or 0
end
-- with n corpses looted, the rate under which a drop has a 1 in 20 chance of never having shown
local function unseenUnder(n) return 1 - 0.05 ^ (1 / n) end
M.unseenUnder = unseenUnder

-- an entry's sections: { { label, right, rows } }
M.SIDE = { A = "Alliance", H = "Horde" }
-- what a creature is, as our records read it: its levels (the range of every one read), and its
-- classification, creature type, unit class and PvP flag as last read; a type or class the game
-- does not name, no row (never its bare number)
function M.creatureRows(e)
	local rows = {}
	local lv = levels(e)
	if lv then rows[#rows + 1] = { key = "cr:level", name = "Level", right = lv:gsub("^level ", "") } end
	if CLASS[e.class or ""] then rows[#rows + 1] = { key = "cr:class", name = "Kind", right = CLASS[e.class] } end
	local ctype, uclass = M.typeName(e), e.uclass and R.ClassName(e.uclass)
	if ctype then rows[#rows + 1] = { key = "cr:type", name = "Type", right = ctype } end
	if uclass then rows[#rows + 1] = { key = "cr:uclass", name = "Class", right = uclass } end
	if e.pvp then rows[#rows + 1] = { key = "cr:pvp", name = "PvP", right = "flagged" } end
	return rows
end
-- The press that targets a creature and marks it (the player's ask: "target and mark the NPC from the
-- compendium"): the game takes a target and a raid mark only from the player's press, so it is a macro on
-- a secure button (UI.press). Its target is the creature's name as the game's client gave it (its
-- tooltip, C.NpcGameName: never a player's record of it nor a stand-in), and the game's /targetexact
-- finds the nearest unit of that name, whichever one that is. The current target is cleared first, so a
-- name not in reach marks nothing (never the target held before); the mark is the skull (/tm 8), kept if
-- it is there already ("!"). The commands are the client's own words for them (R.SlashWord). nil when
-- the client has not named it, or a name a macro line cannot hold
function M.targetMacro(npc)
	local name = C.NpcGameName(npc)
	if not name then return nil end
	local clear, exact, mark = R.SlashWord("CLEARTARGET"), R.SlashWord("TARGET_EXACT"), R.SlashWord("TARGET_MARKER")
	if not (clear and exact and mark) or name:find("[\n;%[%]]") then return nil end
	return ("%s\n%s %s\n%s [@target,exists] !8"):format(clear, exact, name, mark)
end
-- our creature type's name as its row says it: the game's, never type 10 (the client's "Not
-- specified": a row that says nothing); nil when there is no row
M.NO_TYPE = 10
function M.typeName(e)
	return e.ctype and e.ctype ~= M.NO_TYPE and R.CreatureTypeName(e.ctype) or nil
end
function M.sections(e)
	local out = {}
	local function section(label, right, rows, cols) if #rows > 0 then out[#out + 1] = { label = label, right = right or "", rows = rows, cols = cols } end end
	local rows = e.npc and M.creatureRows(e) or {}
	local target = e.npc and M.targetMacro(e.npc)
	if target then table.insert(rows, 1, { key = "target", name = "Target and mark", secure = target }) end
	section("Creature", nil, rows)
	rows = {}
	for _, what in ipairs(B.Services(e)) do
		if SERVICE[what] then rows[#rows + 1] = { key = "svc:" .. what, name = SERVICE[what], right = e.windows[what] and ("used %s"):format(day(e.windows[what])) or "offered", atlas = "chatballon" } end
	end
	if B.Fact(e, "repair") then rows[#rows + 1] = { key = "svc:repair", name = "Repairs your gear", right = "", atlas = REPAIR_ATLAS } end
	section("Services", nil, rows)
	local flies, flyCols, other = M.flightRows(e)
	section("Flies to" .. (other and M.ANOTHER or ""), tostring(#flies), flies, flyCols)
	if e.vendor then
		rows = {}
		if not e.vendor.whole then rows[1] = { key = "vendor:unread", name = "Some wares went unread", right = "", dim = true } end
		-- a ware only ever seen on sale during a holiday says so (the vendor's own times aside)
		local facts, mine = C.Facts(), e.npc and T.When(C.Facts(), "npc:" .. e.npc)
		for _, w in ipairs(e.vendor.rows) do
			local stock = (w.stock and w.stock >= 0) and ("%d left"):format(w.stock) or nil
			local only = e.npc and w.item and not mine and T.When(facts, ("ware:%s:%s"):format(e.npc, w.item))
			local when
			if only then
				local names = {}
				for id in pairs(only) do names[#names + 1] = R.HolidayName(id) or "a holiday" end
				table.sort(names)
				when = "during " .. table.concat(names, " or ")
			end
			-- whether it could be bought then (the reading character's), and whether it starts a quest
			rows[#rows + 1] = itemRow(w.item, join({ price(w), stock, when, w.purchasable == false and "not buyable then" or nil,
				w.queststart and "starts a quest" or nil }, "  "))
		end
		if #e.vendor.rows == 0 then rows[#rows + 1] = { key = "vendor:none", name = e.vendor.whole and "Sells nothing" or "Its wares went unread", right = "", dim = true } end
		section("Sells", tostring(#e.vendor.rows), rows)
	end
	if e.trainer then
		rows = {}
		if not e.trainer.whole then
			local why = (e.trainer.filtered and "A filter hid some lessons") or (e.trainer.hid and "Some lessons were hidden") or "Whether a filter hid some is not known"
			rows[1] = { key = "trainer:partial", name = why, right = "", dim = true }
		end
		-- each lesson's values: what it needs, its cost, and whether the character playing knows its spell
		-- (the game's answer; no column where the game says nothing). A profession's recipe says nothing:
		-- measured 2026-12-05 through the strip on a character with no profession, C_SpellBook.IsSpellKnown,
		-- IsPlayerSpell and C_TradeSkillUI.GetRecipeInfo's learned were all false for ten recipe spells
		-- (true there: it knows none) and both true for a spell of its spellbook; which answers truly for a
		-- recipe a character knows is not measured yet, so no recipe gets a value
		local lessons = {}
		for _, w in ipairs(e.trainer.rows) do
			local need = (w.rank and w.rank > 0 and ("rank %d"):format(w.rank)) or (w.level and w.level > 0 and ("level %d"):format(w.level)) or ""
			local cost = (w.cost or 0) > 0 and (B.Fact(e, "trainerType") == TRAINER.pet and plural(w.cost, "point", "points") or money(w.cost)) or ""
			local known
			if w.spell and not (C.ProfessionSpells or {})[w.spell] then known = R.SpellKnown(w.spell) end
			known = known == true and "Yes" or known == false and "No" or ""
			if w.item then
				lessons[#lessons + 1] = itemRow(w.item, "", { cols = { need, cost, "" } })
			elseif w.spell then
				lessons[#lessons + 1] = { key = "spell:" .. w.spell, name = R.SpellName(w.spell) or "A spell the game has not sent yet",
					icon = R.SpellIcon(w.spell) or NO_ICON, right = "", cols = { need, cost, known }, link = { spell = w.spell } }
			end
		end
		local cols = M.columns({ "Needs", "Cost", "Known" }, lessons)
		for _, r in ipairs(lessons) do rows[#rows + 1] = r end
		section("Teaches", tostring(#e.trainer.rows), rows, cols)
	end
	-- the game's errors at it (Harvest's balk lines, IDs and numbers only): each the game's own text of
	-- the error, its blank the number it carried and a blank it carried nothing for shown as "…"; how
	-- many times
	if e.balks then
		rows = {}
		for err, f in pairs(e.balks) do
			local words = R.GameText(err)
			words = words and words:gsub("%%[sd]", f.need and tostring(f.need) or "…")
			rows[#rows + 1] = { key = "balk:" .. err, name = words or "…", right = "", cols = { tostring(f.n) } }
		end
		table.sort(rows, function(a, b) return a.key < b.key end)
		section("Errors here", nil, rows, { "Times" })
	end
	-- the boss encounters it was in (Harvest's encounter lines): each one's fights, those won, its
	-- difficulties by the game's names and the group's size last
	-- (each by the client's name of the encounter, Encounters.lua; a difficulty the game does not name, none)
	for id, f in pairs(e.encounters or {}) do
		rows = { { key = "enc:fought", name = "Fought", right = tostring(f.n) }, { key = "enc:won", name = "Won", right = tostring(f.won) } }
		local ds = {}
		for d, n in pairs(f.difficulty) do
			local name = R.DifficultyName(d)
			if name then ds[#ds + 1] = name .. (n > 1 and (" x%d"):format(n) or "") end
		end
		table.sort(ds)
		if #ds > 0 then rows[#rows + 1] = { key = "enc:difficulty", name = "Difficulty", right = table.concat(ds, ", ") } end
		if f.size then rows[#rows + 1] = { key = "enc:size", name = "Group", right = tostring(f.size) } end
		section((C.Encounters or {})[id] or "Encounter", nil, rows)
	end
	local qs, state = questsOf(e), {}
	for _, q in ipairs(qs) do state[q] = questState(e, q) end
	table.sort(qs, function(a, b)
		local sa, sb = QUEST_ORDER[state[a]], QUEST_ORDER[state[b]]
		if sa ~= sb then return sa < sb end
		return a < b
	end)
	rows = {}
	for _, q in ipairs(qs) do
		local s = state[q]
		local by = e.handins[q]
		local done = s == "done" and by and by[me()]
		rows[#rows + 1] = { key = "quest:" .. q, name = questTitle(q) or "A quest the game has not sent yet", atlas = ICONS[s] or ART.quest,
			right = done and ("turned in %s"):format(day(done)) or QUEST_WORDS[s], link = { quest = q }, go = P.thing("quest:" .. q) }
	end
	section("Quests", nil, rows)
	if e.npc then
		for _, ms in ipairs(M.mobSections(e.npc)) do section(ms.label, ms.right, ms.rows) end
	elseif e.object and WC.LootData and WC.LootData.Node and WC.LootData.Node(e.object) then
		local o = WC.LootData.Node(e.object)
		local drops = WC.LootData.Drops(o.i, o.n)
		section(NODE_VERB[o.kind] or "Gave", ("of %d"):format(o.n), mobRows({ times = o.n, coin = (o.c or 0) / o.n, drops = drops }))
	elseif next(e.gave) then
		rows = {}
		local gave = {}
		for id in pairs(e.gave) do gave[#gave + 1] = id end
		table.sort(gave, function(a, b) return e.gave[a] > e.gave[b] or (e.gave[a] == e.gave[b] and a < b) end)
		for _, id in ipairs(gave) do rows[#rows + 1] = itemRow(id, ("%d in all"):format(e.gave[id])) end
		section("Gave", e.opened == 1 and "opened once" or ("opened %d times"):format(e.opened), rows)
	end
	for _, cs in ipairs(M.claimSections(e)) do section(cs.label, cs.right, cs.rows, cs.cols) end
	rows = {}
	for _, g in ipairs(gapsOf(e)) do rows[#rows + 1] = { key = "gap:" .. g.words, name = g.words, right = "?", aimHere = true } end
	local looted = e.npc and select(4, M.killWorth(e.npc))
	if looted and looted > 0 then
		rows[#rows + 1] = { key = "gap:rare", name = ("%s looted: a drop rarer than %s may not have shown yet"):format(plural(looted, "corpse", "corpses"),
			pct(unseenUnder(looted))), right = "?", aimHere = true }
	end
	section("To fill in", nil, rows)
	-- the zones it was seen in: each a door to that zone's list
	rows = {}
	local zs = {}
	for m, t in pairs(e.maps) do if not isWide(m) then zs[#zs + 1] = { m = m, t = t } end end
	table.sort(zs, function(a, b) return a.t > b.t end)
	for _, z in ipairs(zs) do
		rows[#rows + 1] = { key = "zone:" .. z.m, name = zoneName(z.m), right = day(z.t), go = P.list("zone", z.m, zoneName(z.m)), atlas = "poi-town", map = z.m }
	end
	section(#rows == 1 and "In" or "Seen in", nil, rows)
	return out
end

-- What other players recorded of entry e (Claims.lua), each section under a label saying whose it
-- is, never mixed into ours: services and quests ours lack; their read of its shop or lessons where
-- we have none, and where we have a whole read of ours, each of their wares we confirm or not; what
-- its windows gave them by each way (M.claimLootSections), their counts beside ours, never a rate
-- confirmed; the source last, with
-- its build, how many players' files, and the file's link.
local CLAIM = " (others)"
local DT = " (Drop Tables)"
-- Keep positionless beta reports in source details, not in the book's live zone list.
function M.dropSourceRows(dt, prefix)
	local src = C.Claims.DropSource()
	if not src then return {} end
	local out = { { key = prefix .. ":src", name = src.name, right = ("%d corpses"):format(dt.corpses), dim = true } }
	if dt.lo then
		out[#out + 1] = { key = prefix .. ":level", name = "Level", right = dt.hi and dt.hi ~= dt.lo and ("%d-%d"):format(dt.lo, dt.hi) or tostring(dt.lo), dim = true }
	end
	if dt.beta > 0 then
		out[#out + 1] = { key = prefix .. ":beta", name = "Counted on the beta", right = ("%d of %d corpses"):format(dt.beta, dt.corpses), dim = true }
	end
	if dt.betaReports then
		for _, r in ipairs(dt.betaReports) do
			out[#out + 1] = { key = prefix .. ":betamap" .. r.map, name = "Beta map " .. r.map .. " (no position)", right = ("%d killed"):format(r.kills), dim = true }
		end
	end
	out[#out + 1] = { key = prefix .. ":credits", name = "Credits", right = "", go = P.thing("credits:1"), atlas = "poi-town" }
	return out
end
-- the share of a count of corpses that had loot on them, by EG Link's own rule (DATASETS.md):
-- (deaths - empty - unknown) / (deaths - unknown), and how many were looked at; nil with none
function M.shareOf(c)
	local looked = c and c.deaths - c.unknown or 0
	if looked <= 0 then return nil, 0 end
	return (looked - c.empty) / looked, looked
end
-- a corpse key's share, by EG Link's rule: its own; a |group key's (a group's empty counts corpses meant
-- for another member) from the same key without it, only with 10 corpses looked at. With quest q, the
-- counts for that quest (a quest item's chance is its quest's own): the key's for q; a |group key's from
-- the lone key's for q, else its whole count, each only with 10 looked at. nil where there is none to
-- say (a key with no kills: a node, skinning, a container)
function M.lootShare(key, l, q)
	if not l.group then
		if not q then return (M.shareOf(l)) end
		local qs = C.Claims.LootQuests(key)
		return (M.shareOf(qs and qs[q]))
	end
	local lone = key:gsub("|group", "")
	if q then
		local qs = C.Claims.LootQuests(lone)
		local share, looked = M.shareOf(qs and qs[q])
		if looked >= 10 then return share end
	end
	local share, looked = M.shareOf(C.Claims.Loot(lone))
	return looked >= 10 and share or nil
end
-- an item's expected drops a kill (the share of corpses with loot times its drops of the windows
-- opened), "31%"; "" with no share
function M.perKill(share, drops, windows)
	return share and windows > 0 and pct(share * drops / windows) or ""
end
-- how many of an item a drop held: its units over the drops whose units were counted ("3", "2.5");
-- "" for one each or none counted
function M.each(drops, quantity)
	if not (quantity and drops and drops > 0 and quantity > drops) then return "" end
	local n = quantity / drops
	return (n == math.floor(n) and "%d" or "%.1f"):format(n)
end
-- a section's columns (titles) and its rows' values (each row's cols), the columns no row has a value in
-- left out
function M.columns(titles, rows)
	local keep = {}
	for j in ipairs(titles) do
		for _, r in ipairs(rows) do if r.cols and (r.cols[j] or "") ~= "" then keep[#keep + 1] = j break end end
	end
	local out = {}
	for _, j in ipairs(keep) do out[#out + 1] = titles[j] end
	for _, r in ipairs(rows) do
		if r.cols then
			local v = {}
			for _, j in ipairs(keep) do v[#v + 1] = r.cols[j] or "" end
			r.cols = v
		end
	end
	return out
end
-- a row of another's thing as values in columns: the values, then where it is (the row's own words)
function M.valuesRow(row, values)
	values[#values + 1] = row.right or ""
	row.cols, row.right = values, ""
	return row
end
-- a corpse key's corpses as rows of values over its drops: with loot of those looked at, and those the
-- game said nothing of; a group's only its corpses (its empty overcounts)
function M.corpseRows(key, l)
	if l.deaths <= 0 then return {} end
	if l.group then return { { key = "ckills:" .. key, name = "Corpses", right = tostring(l.deaths), dim = true } } end
	local rows, looked = {}, l.deaths - l.unknown
	if looked > 0 then rows[1] = { key = "ckills:" .. key, name = "With loot", right = ("%d of %d"):format(looked - l.empty, looked), dim = true } end
	if l.unknown > 0 then rows[#rows + 1] = { key = "cunknown:" .. key, name = "Unknown", right = tostring(l.unknown), dim = true } end
	return rows
end
-- Drop Tables' corpses of a creature, its solo kills apart from its groups' (a group's corpse meant for
-- another member is not lootable to the one counting): dt.solo, and the groups' as the whole less it
function M.dropGroups(dt)
	local s, held = dt.solo, {}
	for _, it in ipairs(s.items) do held[it.item] = it end
	local items = {}
	for _, it in ipairs(dt.items) do
		local mine = held[it.item]
		local d, q = it.drops - (mine and mine.drops or 0), it.qty - (mine and mine.qty or 0)
		if d > 0 then items[#items + 1] = { item = it.item, drops = d, qty = q } end
	end
	return { kills = dt.kills - s.kills, lootable = dt.lootable - s.lootable, opened = dt.opened - s.opened, items = items }
end
-- the solo kills' share with loot, nil with none
function M.dropShare(dt) return dt.solo.kills > 0 and dt.solo.lootable / dt.solo.kills or nil end
-- the solo corpses as rows of values: with loot, and its coin a kill (its copper over its corpses opened,
-- times the share) and its corpses opened with coin
function M.dropCorpseRows(dt)
	local s, rows, share = dt.solo, {}, M.dropShare(dt)
	if s.kills > 0 then rows[1] = { key = "cdt:kills", name = "With loot", right = ("%d of %d"):format(s.lootable, s.kills), dim = true } end
	if share and s.opened > 0 and s.copper > 0 then
		rows[#rows + 1] = { key = "cdt:coin", name = "Coin a kill", icon = COIN_ICON, dim = true, right = money(s.copper / s.opened * share) }
		rows[#rows + 1] = { key = "cdt:withcoin", name = "With coin", dim = true, right = ("%d of %d"):format(s.coin, s.opened) }
	end
	return rows
end
-- a loot claim's way past what it is ("Dropped by", "Drops"): its quest's drops, a group's corpses
-- and a talent's rank (Bountiful Harvest, Luremaster) apart (each key of Claims.lua's a way of its own)
function M.lootWay(l)
	return (l.quest and ", on its quest" or "") .. (l.group and ", in groups" or "")
		.. (l.harvest and (", Bountiful Harvest %d"):format(l.harvest) or "")
		.. (l.luremaster and (", Luremaster %d"):format(l.luremaster) or "")
end
-- the quest items of a |quest key: { [item] = { quest... } }, each item a quest the creature was tied to
-- asks for (its objectives, others' records) and whose own counts hold it; {} for any other key
function M.questItems(key, l)
	local out = {}
	local qs = l.quest and C.Claims.LootQuests(key)
	for q, lq in pairs(qs or {}) do
		local c = C.Claims.Quest(q)
		for _, o in ipairs(c and c.objectives or {}) do
			if o.kind == "item" and o.id then
				for _, it in ipairs(lq.items) do
					if it.item == o.id then
						out[o.id] = out[o.id] or {}
						table.insert(out[o.id], q)
					end
				end
			end
		end
	end
	for _, list in pairs(out) do table.sort(list) end
	return out
end
-- a quest's name for a label: the game's, else others' records', else "a quest"
function M.questLabel(q)
	local c = C.Claims.Quest(q)
	return questTitle(q) or (c and c.title) or "a quest"
end
M.LOOT_COLS = { "Looted", "A kill", "Each" }
-- What other players' windows of one thing held (Claims.lua's loot keys of it: a creature's corpses,
-- an object's or a container's windows, each gathering, skinning or opening spell's), a section a way
-- (base: what the thing's own windows are called, "Drops"): its corpses first (M.corpseRows), then each
-- item's values: its windows of those opened, what that is a kill (M.perKill) and how many a drop held
-- (M.each). A quest item of a |quest key (M.questItems) is under its quest's own section, by that
-- quest's counts, never the key's, which mix every quest's kills. Ways the words cannot tell apart (two
-- ranks of one spell) are one section, their windows added (and then no share a kill: each key's
-- corpses are its own). Returns the sections and the build of the first
function M.claimLootSections(side, id, base)
	local by, order, build = {}, {}, nil
	local function way(label)
		local w = by[label]
		if not w then
			w = { windows = 0, drops = {}, units = {}, counted = {}, keys = 0, corpses = {}, flagged = {} }
			by[label], order[#order + 1] = w, label
		end
		return w
	end
	local function add(w, windows, items, skip)
		w.windows = w.windows + windows
		for _, it in ipairs(items) do
			if not (skip and skip[it.item]) then
				w.drops[it.item] = (w.drops[it.item] or 0) + it.drops
				w.units[it.item] = (w.units[it.item] or 0) + it.quantity
				w.counted[it.item] = (w.counted[it.item] or 0) + it.drops - it.shared
			end
		end
	end
	for _, key in ipairs(C.Claims.LootOf(side, id)) do
		local l = C.Claims.Loot(key)
		if l and l.windows > 0 then
			build = build or l.build
			local label = (l.spell and verb(R.SpellName(l.spell) or "Gathered") or base) .. M.lootWay(l)
			local asked = M.questItems(key, l)
			local w = way(label)
			w.keys = w.keys + 1
			w.share, w.corpses = M.lootShare(key, l), M.corpseRows(key, l)
			add(w, l.windows, l.items, asked)
			-- an item EG Link flagged a quest item and no quest's own counts here hold: no share a kill
			for _, it in ipairs(l.items) do if it.quest and not asked[it.item] then w.flagged[it.item] = true end end
			-- each quest's items by its own counts
			local qs = C.Claims.LootQuests(key) or {}
			local quests = {}
			for _, list in pairs(asked) do for _, q in ipairs(list) do quests[q] = true end end
			for q in pairs(quests) do
				local lq = qs[q]
				local only = {}
				for _, it in ipairs(lq.items) do
					local wanted = false
					for _, aq in ipairs(asked[it.item] or {}) do if aq == q then wanted = true end end
					if wanted then only[#only + 1] = it end
				end
				local qw = way(("%s, for %s"):format(label, M.questLabel(q)))
				qw.keys = qw.keys + 1
				qw.share = M.lootShare(key, l, q)
				add(qw, lq.windows, only)
			end
		end
	end
	table.sort(order)
	local out = {}
	for _, label in ipairs(order) do
		local w, items = by[label], {}
		local share = w.keys == 1 and w.share or nil
		for item in pairs(w.drops) do items[#items + 1] = item end
		table.sort(items, function(a, b) return w.drops[a] > w.drops[b] or (w.drops[a] == w.drops[b] and a < b) end)
		local rows = {}
		if w.keys == 1 then for _, r in ipairs(w.corpses) do rows[#rows + 1] = r end end
		for _, item in ipairs(items) do
			rows[#rows + 1] = itemRow(item, "", { dim = true, cols = { ("%d of %d"):format(w.drops[item], w.windows),
				M.perKill(not w.flagged[item] and share or nil, w.drops[item], w.windows),
				M.each(w.counted[item], w.units[item]) } })
		end
		if #rows > 0 then out[#out + 1] = { label = label .. CLAIM, right = "", cols = M.columns(M.LOOT_COLS, rows), rows = rows } end
	end
	return out, build
end
function M.claimSections(e)
	local c = e.claims
	local out = {}
	if not c then return out end
	local CL = C.Claims
	local function section(label, right, rows) if #rows > 0 then out[#out + 1] = { label = label, right = right or "", rows = rows } end end
	-- what it is, as theirs say where ours do not: its levels, classification and creature type, and
	-- the side it is for (EG Link's); Drop Tables' levels go with its own counts (M.dropSourceRows)
	local rows = {}
	if e.npc then
		if c.lo and not e.level then
			rows[#rows + 1] = { key = "ccr:level", name = "Level", right = c.hi and c.hi ~= c.lo and ("%d-%d"):format(c.lo, c.hi) or tostring(c.lo), dim = true }
		end
		-- each where our row shows nothing of it (its type the client's name of it, the pack's)
		if CLASS[c.class or ""] and not CLASS[e.class or ""] then rows[#rows + 1] = { key = "ccr:class", name = "Kind", right = CLASS[c.class], dim = true } end
		if c.ctype and not M.typeName(e) then rows[#rows + 1] = { key = "ccr:type", name = "Type", right = c.ctype, dim = true } end
		if M.SIDE[c.side or ""] then rows[#rows + 1] = { key = "ccr:side", name = "Side", right = M.SIDE[c.side], dim = true } end
	end
	section("Creature" .. CLAIM, nil, rows)
	rows = {}
	for what in pairs(c.windows or {}) do
		if SERVICE[what] and not e.windows[what] and not (e.gossip and e.gossip[what]) then
			rows[#rows + 1] = { key = "csvc:" .. what, name = SERVICE[what], right = "others", atlas = "chatballon", dim = true }
		end
	end
	if c.repairs and B.Fact(e, "repair") == nil then rows[#rows + 1] = { key = "csvc:repair", name = "Repairs your gear", right = "others", atlas = REPAIR_ATLAS, dim = true } end
	table.sort(rows, function(a, b) return a.key < b.key end)
	section("Services" .. CLAIM, nil, rows)
	local own = M.standingWith(e.npc)
	local v = e.npc and CL.Vendor(e.npc)
	if v then
		rows = {}
		local ours = {}
		if e.vendor and e.vendor.whole then for _, w in ipairs(e.vendor.rows) do if w.item then ours[w.item] = true end end end
		local confirmed = 0
		for _, w in ipairs(v.rows) do
			if w.item then
				local mine = e.vendor and e.vendor.whole and (ours[w.item] and "confirmed" or "not in your read")
				if mine == "confirmed" then confirmed = confirmed + 1 end
				local r = itemRow(w.item, join({ mine or M.wareCost(w, own), M.wareStock(w) }, "  "))
				r.dim = mine ~= "confirmed"
				rows[#rows + 1] = r
			end
		end
		section("Sells" .. CLAIM, e.vendor and e.vendor.whole and ("%d of %d in your read"):format(confirmed, #v.rows) or tostring(#v.rows), rows)
	end
	local t = e.npc and not e.trainer and CL.Trainer(e.npc)
	if t then
		rows = {}
		for _, w in ipairs(t.rows) do
			-- its needs: a level and a skill's rank, each it has ("level 34  Poisons 1"); a skill the
			-- game does not name, its rank alone ("rank 1")
			local need = join({ w.level and w.level > 0 and ("level %d"):format(w.level) or nil,
				w.rank and w.rank > 0 and ("%s %d"):format(w.skill and R.SkillLineName(w.skill) or "rank", w.rank) or nil }, "  ")
			rows[#rows + 1] = { key = "cspell:" .. (w.spell or 0), name = R.SpellName(w.spell) or "A spell the game has not sent yet",
				icon = R.SpellIcon(w.spell) or NO_ICON, right = join({ need, M.prices(w.cost, own) }, "  "), link = { spell = w.spell }, dim = true }
		end
		section("Teaches" .. CLAIM, tostring(#t.rows), rows)
	end
	rows = {}
	local qs = {}
	for q in pairs(c.offers or {}) do if not e.offers[q] then qs[#qs + 1] = { q = q, w = "gives" } end end
	for q in pairs(c.takes or {}) do if not e.handins[q] then qs[#qs + 1] = { q = q, w = "takes" } end end
	table.sort(qs, function(a, b) return a.q < b.q or (a.q == b.q and a.w < b.w) end)
	for _, it in ipairs(qs) do
		rows[#rows + 1] = { key = "cquest:" .. it.q .. it.w, name = questTitle(it.q) or "A quest the game has not sent yet",
			atlas = it.w == "takes" and ART.ready or ART.quest, right = it.w, link = { quest = it.q }, go = P.thing("quest:" .. it.q), dim = true }
	end
	section("Quests" .. CLAIM, nil, rows)
	for _, s2 in ipairs(M.claimLootSections(e.npc and "npc" or "object", e.npc or e.object, e.npc and "Drops" or "Gave")) do out[#out + 1] = s2 end
	-- Drop Tables' counts of its corpses: each item's corpses of those opened, skinning's of those
	-- skinned; a section of its own under its own name, never added to EG Link's
	local dt = c.drops
	if dt and (dt.opened > 0 or (dt.skinned or 0) > 0) then
		local function counts(label, list, of, title, share, top)
			rows = top or {}
			table.sort(list, function(a, b) return a.drops > b.drops or (a.drops == b.drops and a.item < b.item) end)
			for _, it in ipairs(list) do
				rows[#rows + 1] = itemRow(it.item, "", { dim = true,
					cols = { ("%d of %d"):format(it.drops, of), M.perKill(share, it.drops, of), M.each(it.drops, it.qty) } })
			end
			if #rows > 0 then out[#out + 1] = { label = label .. DT, right = "", cols = M.columns({ title, "A kill", "Each" }, rows), rows = rows } end
		end
		-- its corpses and coin over the drops; skinning's windows are the skinned, no share a kill
		-- solo and in groups apart, a group's no share a kill (its corpses' share unknown)
		if dt.solo.opened > 0 then counts("Drops", dt.solo.items, dt.solo.opened, "Opened", M.dropShare(dt), M.dropCorpseRows(dt)) end
		local g = M.dropGroups(dt)
		if g.opened > 0 then
			counts("Drops, in groups", g.items, g.opened, "Opened", nil, { { key = "cdt:groups", name = "Corpses", right = tostring(g.kills), dim = true } })
		end
		if (dt.skinned or 0) > 0 then counts("Skinned", dt.skins, dt.skinned, "Skinned") end
		out[#out + 1] = { label = "Source" .. DT, right = "", rows = M.dropSourceRows(dt, "cdt") }
	end
	local node = e.npc and CL.Flight(e.npc)
	if node then
		rows = {}
		for _, r in ipairs(CL.Routes(node) or {}) do
			local master = CL.Master(r.to)
			local time = r.seconds and ("%d:%02d"):format(math.floor(r.seconds / 60), r.seconds % 60) or nil
			local words = join({ M.prices(r.cost, own), time, #r.hops > 2 and plural(#r.hops - 2, "stop", "stops") or nil }, "  ")
			local row = master and M.claimThingRow({ npc = master }, words)
				or { key = "cflight:" .. r.to, name = M.nodeName(r.to) or "A flight point not named", right = words, dim = true, unseen = true }
			row.key = "cflight:" .. r.to
			rows[#rows + 1] = row
		end
		table.sort(rows, function(a, b) return (a.name or "") < (b.name or "") or (a.name == b.name and a.key < b.key) end)
		section("Flies to" .. CLAIM, tostring(#rows), rows)
	end
	local src = c.build and CL.Source(c.build, "npcs")
	if src and #out > 0 or (src and e.unseen) then
		-- the record's, then each read of its own (its shop, its lessons, each way it gave, its routes):
		-- the build and how many players' files each came from, the credits last
		local rows = M.sourceRows(c.build, c.sources, "npcs", "csrc")
		local credits = table.remove(rows)
		local function read(key, name, build, sources)
			local s = build and CL.Source(build, "npcs")
			rows[#rows + 1] = { key = "csrc:" .. key, name = name, right = "", dim = true,
				cols = { sources and ("%d+"):format(sources) or "", s and s.build or "" } }
		end
		if v then read("shop", "Shop", v.build, v.sources) end
		local lessons = e.npc and CL.Trainer(e.npc)
		if lessons then read("lessons", "Lessons", lessons.build, lessons.sources) end
		for _, key in ipairs(CL.LootOf(e.npc and "npc" or "object", e.npc or e.object)) do
			local l = CL.Loot(key)
			if l then read("loot:" .. key, (l.spell and verb(R.SpellName(l.spell) or "Gathered") or (e.npc and "Drops" or "Gave")) .. M.lootWay(l), l.build, l.sources) end
		end
		for _, r in ipairs(node and CL.Routes(node) or {}) do
			read("route:" .. r.to, "Route to " .. (M.nodeName(r.to) or (CL.Master(r.to) and C.NpcName(CL.Master(r.to))) or "a flight point not named"), r.build, r.sources)
		end
		rows[#rows + 1] = credits
		out[#out + 1] = { label = "Source", right = "", rows = rows, cols = { "Players", "Build" } }
	end
	return out
end

-- The Credits page: every source the Compendium reads besides Harvest, its licence, the line it asks
-- to be credited with, and its link
function M.creditSections()
	local out = {}
	for i, cr in ipairs(C.Claims.CREDITS()) do
		out[#out + 1] = { label = cr.name, right = cr.licence, rows = {
			{ key = "credit:" .. i .. ":line", name = cr.line, right = "" },
			{ key = "credit:" .. i .. ":link", name = cr.link, right = "", dim = true } } }
	end
	out[#out + 1] = { label = "Harvest", right = "yours", rows = {
		{ key = "credit:harvest", name = "What your own play recorded (Harvest's journal): CC BY-SA 4.0 as this companion publishes it", right = "" } } }
	return out
end

function M.itemEvidenceLabel(id)
	local _, _, label = C.Sources.ItemAvailability(id)
	return label or "Evidence not loaded"
end
-- A spell is the recipe: even an enchant without an output item has a name and a page.
function M.recipeRow(spell, right)
	local key = "recipe:" .. spell
	local r = C.Recipes and C.Recipes[spell]
	return { key = key, name = (r and r[1]) or R.SpellName(spell) or ("Recipe " .. spell), right = right or M.recipeStatus(spell),
		link = { spell = spell }, go = P.thing(key) }
end
-- All entry points use the same distinction: a cast can prove the recipe but
-- cannot identify a teacher; a pattern in the client does not prove a lesson.
function M.recipeWitness(spell)
	local r = C.Recipes and C.Recipes[spell]
	local baked = r and r[4]
	if baked then return baked end
	if book.crafts and book.crafts[spell] then return "Cast by a player" end
	for _, known in pairs(book.recipes or {}) do
		if known[spell] then return "Known by a player" end
	end
	if book.trainerSpells and book.trainerSpells[spell] then return "Trainer offered" end
end
function M.recipeAnswer(spell)
	local tutors = {}
	for _, id in ipairs(C.RecipeTrainers[spell] or {}) do tutors[id] = true end
	for id in pairs(book.trainerSpells and book.trainerSpells[spell] or {}) do tutors[id] = true end
	return { witness=M.recipeWitness(spell), listedBy=tutors,
		patterns=C.RecipePatterns[spell], official=C.RecipeNotices[spell],
		noticeSource=C.RecipeNotices[spell] and C.RecipeNoticeSource }
end
function M.recipeStatus(spell)
	local w = M.recipeWitness(spell)
	if w then return w end
	local note = C.RecipeNotices[spell]
	return note and ("Blizzard documented this on " .. note[1]) or "Not confirmed in play"
end
function M.recipeRows(ids, right)
	local rows = {}
	for _, spell in ipairs(ids or {}) do rows[#rows + 1] = M.recipeRow(spell, right) end
	return rows
end
function M.recipeSections(spell)
	local out, r = {}, C.Recipes and C.Recipes[spell]
	if not r then return out end
	for side = 2, 3 do
		local rows = {}
		for i = 1, #r[side], 2 do
			local id, n = r[side][i], r[side][i + 1]
			local right = ("x%g"):format(n)
			if side == 3 then
				local price = WC.Market and MK.latest(MK.house(), id).cheapest
				right = right .. (price and ("   " .. money(price) .. " each") or "   No AH price")
			end
			rows[#rows + 1] = itemRow(id, right .. "   " .. M.itemEvidenceLabel(id))
		end
		if #rows > 0 then out[#out + 1] = { label = side == 2 and "Makes" or "Materials", right = "", rows = rows } end
	end
	return out
end
-- The game can answer a schematic after its profession data finishes loading.
M.recipes = {}
function M.recipe(spell)
	if not M.recipes[spell] then M.recipes[spell] = R.Recipe(spell) end
	return M.recipes[spell]
end
-- what an item is, as the game says it (the design: what it is first, as a creature's or a quest's):
-- its tooltip, Core's block (Style.ItemTip, the one read of the item: it asks the game for one it
-- has not sent); {} while the game has not answered (its arrival draws the page again)
function M.itemRows(id)
	local rows = {}
	local lines = R.ItemTip(id)
	if #lines == 0 then
		M.askedItems[id] = M.askedItems[id] or true
		return rows
	end
	rows[1] = { note = "", tip = lines, key = "it:tip" }
	return rows
end
-- What the characters' crafting made of item id (Book's b.made, b.crafts): how many times it was made
-- and how many in all; each recipe crafted whose schematic makes it (the game's), its profession, how
-- many times, the ranks it was crafted at and its colour the last time (the game's name), and where it
-- was crafted; the variants of it looted (Book's b.variants: each by the game's name of its link, how
-- many seen)
function M.craftSections(id)
	local out = {}
	-- this character's own, then the other characters' together, labelled
	local function split(per, add)
		local mine, theirs = per and per[me()], nil
		for who, x in pairs(per or {}) do
			if who ~= me() then theirs = theirs or {} add(theirs, x) end
		end
		return mine, theirs
	end
	local function madeRows(m, prefix)
		return { { key = prefix .. "n", name = "Made", right = tostring(m.n) }, { key = prefix .. "units", name = "Units", right = tostring(m.units) } }
	end
	local made, madeTheirs = split(book.made and book.made[id], function(to, x) to.n, to.units = (to.n or 0) + x.n, (to.units or 0) + x.units end)
	if made then out[#out + 1] = { label = "Made", right = "", rows = madeRows(made, "made:") } end
	if madeTheirs then out[#out + 1] = { label = "Made" .. M.ANOTHER, right = "", rows = madeRows(madeTheirs, "made:o:") } end
	-- each recipe whose schematic makes it: profession, times, the ranks crafted at; this character's
	-- colour of it the last time it crafted it (another's never: a colour is its crafter's then)
	local mine, theirs, places = {}, {}, {}
	for spell, per in pairs(book.crafts or {}) do
		local r = M.recipe(spell)
		if r and r.makes == id then
			local name = R.SpellName(spell) or r.name or "A recipe the game has not named"
			local function ranks(c) return c.lo and (c.lo == c.hi and tostring(c.lo) or ("%d-%d"):format(c.lo, c.hi)) or "" end
			local c, o = split(per, function(to, x)
				to.n, to.line = (to.n or 0) + x.n, to.line or x.line
				if x.lo then to.lo, to.hi = math.min(to.lo or x.lo, x.lo), math.max(to.hi or x.hi, x.hi) end
			end)
			if c then
				mine[#mine + 1] = { key = "craft:" .. spell, name = name, right = "", link = { spell = spell },
					cols = { c.line and R.SkillLineName(c.line) or "", tostring(c.n), ranks(c), c.color and R.CraftColorName(c.color) or "" } }
			end
			if o then
				theirs[#theirs + 1] = { key = "craft:o:" .. spell, name = name, right = "", link = { spell = spell },
					cols = { o.line and R.SkillLineName(o.line) or "", tostring(o.n), ranks(o) } }
			end
			for _, x in pairs(per) do
				for _, pr in ipairs(M.placeRows("craft:" .. spell .. ":", x.places, name, nil)) do places[pr.key] = pr end
			end
		end
	end
	local byName = function(a, b) return a.name < b.name or (a.name == b.name and a.key < b.key) end
	table.sort(mine, byName)
	table.sort(theirs, byName)
	if #mine > 0 then out[#out + 1] = { label = "Crafted", right = "", rows = mine, cols = M.columns({ "Profession", "Times", "Ranks", "Colour last" }, mine) } end
	if #theirs > 0 then out[#out + 1] = { label = "Crafted" .. M.ANOTHER, right = "", rows = theirs, cols = M.columns({ "Profession", "Times", "Ranks" }, theirs) } end
	local where = {}
	for _, pr in pairs(places) do where[#where + 1] = pr end
	table.sort(where, byName)
	if #where > 0 then out[#out + 1] = { label = "Where crafted", right = tostring(#where), rows = where } end
	local rows = {}
	for k, v in pairs(book.variants and book.variants[id] or {}) do
		-- the link's bonus IDs: their count, then each
		local bonus = {}
		for b in tostring(v.bonus or ""):gmatch("%d+") do bonus[#bonus + 1] = b end
		local link = ("item:%d::::::%s::::::%s"):format(id, v.suffix or "", #bonus > 0 and (#bonus .. ":" .. table.concat(bonus, ":")) or "")
		rows[#rows + 1] = { key = "variant:" .. k, name = R.ItemLinkName(link) or "A variant the game has not named", right = "",
			cols = { tostring(v.n) }, link = { item = id } }
	end
	table.sort(rows, function(a, b) return a.name < b.name or (a.name == b.name and a.key < b.key) end)
	if #rows > 0 then out[#out + 1] = { label = "Variants seen", right = "", rows = rows, cols = { "Seen" } } end
	return out
end
-- an item's page: what it is, then who sells it, who drops it, what gave it, who teaches it (all of
-- Harvest's records: the book's entries and Loot's tallies)
function M.itemSections(id)
	local out = {}
	local own = M.itemRows(id)
	if #own > 0 then out[1] = { label = "Item", right = "", rows = own } end
	local facts = {}
	local evidence, batch = C.Sources.ItemAvailability(id)
	for line in (evidence or ""):gmatch("[^\t]+") do
		facts[#facts + 1] = { key = "availability:" .. #facts, note = line }
	end
	if #facts == 0 then facts[1] = { key = "availability:none", note = batch and "No acquisition evidence in this batch" or "Evidence pack not loaded" } end
	out[#out + 1] = { label = "Availability evidence", right = batch and ("Batch " .. batch) or "", rows = facts }
	for _, group in ipairs({ { "Made from", C.RecipesMaking[id] }, { "Used in", C.RecipesUsing[id] } }) do
		if group[2] then out[#out + 1] = { label = group[1], right = tostring(#group[2]), rows = M.recipeRows(group[2]) } end
	end
	local pmap, px, py = player()
	local function section(label, rows, before)
		if #rows == 0 then return end
		table.sort(rows, before or byDistance)
		out[#out + 1] = { label = label, right = tostring(#rows), rows = rows }
	end
	local sells, drops, gave, teaches, ways = {}, {}, {}, {}, {}
	-- yours, each place apart (R.ItemHeld): equipped, in the bags (a door to Sell), in the bank (its
	-- age said while it is shut, MK.bankAge); the player's auctions
	-- of it up. This character's only: another's are not the game's to say.
	local yoursRows = {}
	local held = R.ItemHeld(id)
	if held and held.worn > 0 then yoursRows[#yoursRows + 1] = { key = "yours:worn", name = ("%d equipped"):format(held.worn), right = "", atlas = "bags-icon" } end
	if held and held.bags > 0 then yoursRows[#yoursRows + 1] = { key = "yours:bags", name = ("%d in bags"):format(held.bags), right = "", atlas = "bags-icon",
		go = WC.Companion.CanOpen and WC.Companion.CanOpen("selling") and { kind = "link", open = "selling", arg = id, name = "Sell" } or nil } end
	if held and (held.bank or 0) > 0 then yoursRows[#yoursRows + 1] = { key = "yours:bank", name = ("%d in bank"):format(held.bank), right = MK.bankAge() or "", atlas = "bags-icon" } end
	local T = WC.Trade
	local up = 0
	for _, a in pairs(T and T.Listings and T.Listings() or {}) do
		if type(a) == "table" and a.status == "active" and a.id == id then up = up + (a.units or 1) end
	end
	if up > 0 then yoursRows[#yoursRows + 1] = { key = "yours:up", name = ("%d up at the house"):format(up), right = "", atlas = "Auctioneer" } end
	if #yoursRows > 0 then out[#out + 1] = { label = "Yours", right = "", rows = yoursRows } end
	-- its price at each house read: the reads as a chart, the facts as rows; a house never read a gap
	if WC.Market then
		local q = MK.visit
		if not (q and q.id == id and q.ent == nav:Top()) then q = nil end
		local f = MK.facts(q and q.house or MK.house(), id)
		local rows = {}
		if q then
			rows[1] = { key = "price:quote", note = MK.quoteWords(q) }
			rows[2] = { key = "price:refresh", name = "Refresh price", dim = q.wait,
				act = not q.wait and function() if MK.visit == q then MK.priceVisit(q.ent, true) end end or nil }
		end
		-- History and the shop are destinations, independent of a pending or empty listing check.
		if q or f.count > 0 then
			rows[#rows + 1] = { key = "price:history", name = "History", right = plural(f.count, "scan", "scans"), go = P.chart(id, q and q.house) }
			if (q or f.cheapest) and WC.Companion.CanOpen and WC.Companion.CanOpen("buy") then
				rows[#rows + 1] = { key = "price:now", name = "View listings", right = q and "" or ("Last scan: %s, %d up"):format(money(f.cheapest), f.up),
					go = { kind = "link", open = "buy", arg = id, name = "Buy" } }
			end
			out[#out + 1] = { label = "Price", right = q and MK.quoteLabel(q) or f.read and MK.ago(f.read) or "", rows = rows }
		end
		-- when it sells: the units seen leaving the house, by the part of the day of the read that saw
		-- them gone (a read sees what left since the one before, so a part of the day is when it was seen)
		local parts, gone = { 0, 0, 0, 0 }, 0
		for _, r in ipairs(WC.Market.Series(MK.house(), id)) do
			if (r.gone or 0) > 0 then
				local hour = tonumber(date("%H", r.taken)) or 0
				local k = math.floor(hour / 6) + 1
				parts[k], gone = parts[k] + r.gone, gone + r.gone
			end
		end
		-- drawn as the day itself: four bars on a 0 to 24 axis, each with its count of units (four
		-- rows of "Night, 0 to 6 ... 26%" were "hard to parse"; a share of a few units claims more than
		-- the sample holds, so the counts)
		if gone > 0 then
			out[#out + 1] = { label = "When it sells", right = plural(gone, "unit seen gone", "units seen gone"),
				rows = { { note = "", bars = parts, key = "sells:bars" } } }
		end
		local gaps = {}
		for _, h in ipairs(MK.houses()) do
			if #WC.Market.Series(h, id) == 0 then gaps[#gaps + 1] = { key = "gap:house:" .. h, name = ("%s house"):format(h), right = "never read" } end
		end
		MK.gaps = gaps
	end
	-- used in: the recipes the player's characters know that take it (the game's own schematic of each)
	local used, seenRecipe = {}, {}
	for _, known in pairs(book.recipes or {}) do
		for spell in pairs(known) do
			if not seenRecipe[spell] then
				seenRecipe[spell] = true
				local r = M.recipe(spell)
				if r and r.takes[id] then
					used[#used + 1] = { key = "usedin:" .. spell, name = r.name or ("Recipe " .. spell), right = ("%d each"):format(r.takes[id]),
						link = r.makes and { item = r.makes } or nil, go = r.makes and P.thing("item:" .. r.makes) or nil }
				end
			end
		end
	end
	table.sort(used, function(x, y) return x.name < y.name end)
	if #used > 0 then out[#out + 1] = { label = "Used in", right = tostring(#used), rows = used } end
	local D = WC.LootData
	for _, t in ipairs({ book.npcs, book.objects }) do
		for _, e in pairs(t) do
			local here = pmap and e.maps[pmap]
			local function row(right)
				local it = M.thingRow(e, here and pmap or nil, here and true or false, px, py)
				it.right = join({ right, it.right }, "  ")
				return it
			end
			for _, w in ipairs(e.vendor and e.vendor.rows or {}) do
				if w.item == id then sells[#sells + 1] = row(price(w)) break end
			end
			for _, w in ipairs(e.trainer and e.trainer.rows or {}) do
				if w.item == id then teaches[#teaches + 1] = row(nil) break end
			end
			if e.gave and e.gave[id] then gave[#gave + 1] = row(("%d in all"):format(e.gave[id])) end
			if e.npc and D and D.Mob then
				local mob = D.Mob(e.npc)
				for i, ms in ipairs(mob and mob.sections or {}) do
					for _, d in ipairs(ms.drops or {}) do
						local over = d.of or ms.times
						if d.id == id then
							local way = i == 1 and drops or (ways[verb(ms.label)] or {})
							ways[verb(ms.label)] = i > 1 and way or ways[verb(ms.label)]
							way[#way + 1] = row(("%s of %d"):format(pct(d.n / math.max(1, over)), over))
							break
						end
					end
				end
			end
		end
	end
	section("Sold by", sells)
	section("Dropped by", drops)
	local wayNames = {}
	for label in pairs(ways) do wayNames[#wayNames + 1] = label end
	table.sort(wayNames)
	for _, label in ipairs(wayNames) do section(label .. " from", ways[label]) end
	section("Comes from", gave)
	section("Taught by", teaches)
	for _, s2 in ipairs(M.craftSections(id)) do out[#out + 1] = s2 end
	for _, s2 in ipairs(M.claimItemSections(id)) do out[#out + 1] = s2 end
	if MK.gaps and #MK.gaps > 0 then out[#out + 1] = { label = "To fill in", right = "", rows = MK.gaps } end
	MK.gaps = nil
	return out
end

-- a loot key's side (Claims.Loot's) as the way an item came from it
M.LOOT_FROM = { npc = "Dropped by", object = "Comes from", item = "Contained in", fishing = "Fished in" }
-- What other players recorded of item id (Claims.lua's item index): who sells it (the price at the
-- player's standing, M.priceAt; every standing's on the seller's page), and each way it came (a corpse, skinning or
-- gathering, an object, a container, a zone's fishing), each with its sample beside it (how many of how many, never
-- a rate made of it alone), and a container's own windows (what it holds); under labels saying
-- whose, the source last
function M.claimItemSections(id)
	local out = {}
	local ci = C.Claims.Item(id) or { vendors = {}, loot = {}, dropped = {}, skinned = {} }
	local function section(label, rows, titles)
		if #rows == 0 then return end
		table.sort(rows, byDistance)
		out[#out + 1] = { label = label .. CLAIM, right = tostring(#rows), rows = rows, cols = titles and M.columns(titles, rows) }
	end
	-- each seller's read its own Source row: the seller, how many players' files, its build
	local sells, reads, builds = {}, {}, {}
	for _, npc in ipairs(ci.vendors) do
		local v = C.Claims.Vendor(npc)
		local prices
		for _, w in ipairs(v and v.rows or {}) do
			if w.item == id then prices = M.wareCost(w, M.standingWith(npc), true) end
		end
		local row = M.claimThingRow({ npc = npc }, prices)
		sells[#sells + 1] = row
		local src = v and C.Claims.Source(v.build, "vendors")
		if src then
			reads[#reads + 1] = { key = "ci:read:" .. npc, name = row.name, right = join({ v.sources and ("%d+ players"):format(v.sources), src.build }, "  "),
				dim = true, unseen = row.unseen, icon = row.icon, atlas = row.atlas }
		end
	end
	section("Sold by", sells)
	table.sort(reads, function(a, b) return a.name < b.name or (a.name == b.name and a.key < b.key) end)
	local ways, order = {}, {}
	for _, key in ipairs(ci.loot) do
		local l = C.Claims.Loot(key)
		if l and l.id and l.windows > 0 then
			local got
			for _, it in ipairs(l.items) do if it.item == id then got = it end end
			if got and M.LOOT_FROM[l.side] then
				if l.build then builds[l.build] = true end
				-- the way: a corpse, an object, a container, a zone's fishing (its ID a map's); a
				-- spell's (skinning, gathering, opening) by the game's own name of the spell; a quest's
				-- drops and a group's corpses apart
				local label = (l.spell and (verb(R.SpellName(l.spell) or "Gathered") .. " from") or M.LOOT_FROM[l.side]) .. M.lootWay(l)
				-- a quest item of a |quest key by each quest's own counts, never the key's
				local counts = {}
				local asked = M.questItems(key, l)[id]
				if asked then
					local qs = C.Claims.LootQuests(key)
					for _, q in ipairs(asked) do
						for _, it in ipairs(qs[q].items) do
							if it.item == id then
								counts[#counts + 1] = { label = ("%s, for %s"):format(label, M.questLabel(q)), got = it, windows = qs[q].windows,
									share = M.lootShare(key, l, q), suffix = "|q" .. q }
							end
						end
					end
				else
					-- (a quest item no quest's counts here hold: no share a kill, never the key's mixed one)
					counts[1] = { label = label, got = got, windows = l.windows, share = not got.quest and M.lootShare(key, l) or nil, suffix = "" }
				end
				for _, k in ipairs(counts) do
					if not ways[k.label] then ways[k.label], order[#order + 1] = {}, k.label end
					local values = { ("%d of %d"):format(k.got.drops, k.windows), M.perKill(k.share, k.got.drops, k.windows),
						M.each(k.got.drops - k.got.shared, k.got.quantity) }
					local row
					if l.side == "item" then
						row = itemRow(l.id, "", { dim = true })
					elseif l.side == "fishing" then
						row = { name = zoneName(l.id), right = "", go = P.list("zone", l.id, zoneName(l.id)), atlas = "poi-town", map = l.id, dim = true }
					else
						row = M.claimThingRow(l.side == "npc" and { npc = l.id } or { object = l.id })
					end
					row.key = "ci:" .. key .. k.suffix
					local w = ways[k.label]
					w[#w + 1] = M.valuesRow(row, values)
				end
			end
		end
	end
	table.sort(order)
	for _, label in ipairs(order) do section(label, ways[label], { "Looted", "A kill", "Each", "Where" }) end
	-- a container's: what its windows held
	local holds, held = M.claimLootSections("item", id, "Contains")
	for _, s2 in ipairs(holds) do out[#out + 1] = s2 end
	if held then builds[held] = true end
	-- the Source: whose, every build the ways came from, each seller's read, the credits
	local src = #out > 0 and C.Claims.Source(nil, "loot")
	if src then
		local rows, named, seen = { { key = "ci:src", name = src.name, right = "", dim = true } }, {}, {}
		for b in pairs(builds) do
			local n = C.Claims.Source(b, "loot").build
			if n and not seen[n] then seen[n], named[#named + 1] = true, n end
		end
		table.sort(named)
		for _, n in ipairs(named) do rows[#rows + 1] = { key = "ci:build:" .. n, name = "Build", right = n, dim = true } end
		for _, r in ipairs(reads) do rows[#rows + 1] = r end
		rows[#rows + 1] = { key = "ci:credits", name = "Credits", right = "", go = P.thing("credits:1"), atlas = "poi-town" }
		out[#out + 1] = { label = "Source", right = "", rows = rows }
	end
	-- Drop Tables' corpses that held it, under its own name: each creature's corpses with it of those
	-- opened (skinned)
	local beta, corpses, dts = 0, 0, 0
	-- each way: its list of creatures, and of each its counts (solo, in groups, skinning)
	for _, way in ipairs({
		{ list = ci.dropped, label = "Dropped by", of = "opened", counts = function(dt) return dt.solo end, share = M.dropShare },
		{ list = ci.dropped, label = "Dropped by, in groups", of = "groups", counts = M.dropGroups },
		{ list = ci.skinned, label = "Skinned from", of = "skinned", title = "Skinned",
			counts = function(dt) return { opened = dt.skinned or 0, items = dt.skins } end } }) do
		local rows = {}
		for _, npc in ipairs(way.list) do
			local dt = C.Claims.Drops(npc)
			local c = dt and way.counts(dt)
			local of = c and c.opened or 0
			for _, it in ipairs(c and c.items or {}) do
				if it.item == id and of > 0 then
					local row = M.valuesRow(M.claimThingRow({ npc = npc }), { ("%d of %d"):format(it.drops, of),
						way.share and M.perKill(way.share(dt), it.drops, of) or "", M.each(it.drops, it.qty) })
					row.key = "cdt:" .. way.of .. ":" .. npc
					rows[#rows + 1] = row
					beta, corpses, dts = beta + dt.beta, corpses + dt.corpses, dts + 1
				end
			end
		end
		if #rows > 0 then
			table.sort(rows, byDistance)
			out[#out + 1] = { label = way.label .. DT, right = tostring(#rows), rows = rows,
				cols = M.columns({ way.title or "Opened", "A kill", "Each", "Where" }, rows) }
		end
	end
	if dts > 0 then out[#out + 1] = { label = "Source" .. DT, right = "", rows = M.dropSourceRows({ beta = beta, corpses = corpses }, "cidt") } end
	return out
end

-- a quest's page: who gives it and who takes it
-- points of a map (thousandths) as a place of no thing: its spots, as an object's (B.ObjectSpots); nil
-- on a map with no size (an instance)
function M.pointsPlace(map, pts)
	local m = C.Map(map)
	if not (m and pts and #pts > 0) then return nil end
	local yd = {}
	for i, p in ipairs(pts) do yd[i] = { x = p.x / 1000 * m.w, y = p.y / 1000 * m.h } end
	return { spots = B.ObjectSpots(yd, T.WINDOW), areas = {} }
end
-- maps of a quest's places ({ [map] = points }) as rows named name, one a map in its zone's name
-- order: the zone's name at the right, its spots in the preview, a door to the zone's list
function M.placeRows(prefix, maps, name, atlas)
	local out = {}
	for map, pts in pairs(maps) do
		out[#out + 1] = { key = prefix .. map, name = name, right = zoneName(map), map = map, placed = M.pointsPlace(map, pts),
			atlas = atlas, go = P.list("zone", map, zoneName(map)) }
	end
	table.sort(out, function(a, b) return a.right < b.right or (a.right == b.right and a.key < b.key) end)
	return out
end
M.FREQUENCY = { [1] = "daily", [2] = "weekly" }
-- A quest's page: ours first, in the page's one order (what it is, who gives and takes it, what it
-- gives, what it asks, the creatures for it, where it was done and where the map put it), then what
-- other players recorded (M.claimQuestSections)
function M.questSections(q)
	local out = {}
	local pmap, px, py = player()
	local Q = B.Quest(book, q)
	local function section(label, rows, right) if #rows > 0 then out[#out + 1] = { label = label, right = right or tostring(#rows), rows = rows } end end
	local rows = {}
	if Q then
		local kind = join({ M.FREQUENCY[Q.frequency], Q.repeatable and "repeatable" or nil, Q.trivial[me()] and "grey to you" or nil }, ", ")
		if kind ~= "" then rows[#rows + 1] = { key = "q:kind", name = "Kind", right = kind } end
		local line = Q.line and R.QuestLineName(q, Q.lineMap) -- never a bare ID: a line the game names
		if line then rows[#rows + 1] = { key = "q:line", name = "Quest line", right = line } end
	end
	section("Quest", rows, "")
	local gives, takes = {}, {}
	for _, t in ipairs({ book.npcs, book.objects }) do
		for _, e in pairs(t) do
			local here = pmap and e.maps[pmap]
			if e.offers[q] then gives[#gives + 1] = M.thingRow(e, here and pmap or nil, here and true or false, px, py) end
			if e.handins[q] or B.Takes(e, q) then takes[#takes + 1] = M.thingRow(e, here and pmap or nil, here and true or false, px, py) end
		end
	end
	table.sort(gives, byDistance)
	table.sort(takes, byDistance)
	section("Given by", gives)
	section("Handed in at", takes)
	-- what it gave and took, as one character's records say: this character's newest reward window
	-- (what it offered, what its hand-in took) and their turn-in after it (the coin and experience it
	-- paid them, at their level); with none of theirs, another character's, the section saying so
	local who = Q and (Q.handin[me()] or Q.turnin[me()]) and me()
	if Q and not who then
		local best
		for c, h in pairs(Q.handin) do if not best or (h.t or 0) > best then who, best = c, h.t or 0 end end
		if not who then for c, tn in pairs(Q.turnin) do if not best or (tn.t or 0) > best then who, best = c, tn.t or 0 end end end
	end
	local h, tn = who and Q.handin[who], who and Q.turnin[who]
	if h and tn and h.t and tn.t and tn.t < h.t then tn = nil end -- a turn-in before the window: another time's
	local whose = who and who ~= me() and "another character" or ""
	rows = {}
	local function items(list, words, keyPrefix)
		local ids = {}
		for id in pairs(list or {}) do ids[#ids + 1] = id end
		table.sort(ids)
		for _, id in ipairs(ids) do
			local n = list[id]
			rows[#rows + 1] = itemRow(id, join({ words, n > 1 and ("x%d"):format(n) or nil }, "  "), { key = keyPrefix .. id })
		end
	end
	if h then
		items(h.rewards, nil, "q:reward:")
		items(h.choices, "a choice", "q:choice:")
		local cs = {}
		for id in pairs(h.currencies or {}) do cs[#cs + 1] = id end
		table.sort(cs)
		for _, id in ipairs(cs) do
			rows[#rows + 1] = { key = "q:currency:" .. id, name = R.CurrencyName(id) or "A currency", icon = R.CurrencyIcon(id) or NO_ICON,
				right = ("x%d"):format(h.currencies[id]) }
		end
		for spell in tostring(h.spells or ""):gmatch("%d+") do
			spell = tonumber(spell)
			rows[#rows + 1] = { key = "q:spell:" .. spell, name = R.SpellName(spell) or "A spell the game has not sent yet",
				icon = R.SpellIcon(spell) or NO_ICON, right = "", link = { spell = spell } }
		end
		if (h.skill or 0) > 0 then rows[#rows + 1] = { key = "q:skill", name = "Skill points", right = tostring(h.skill) } end
	end
	local coin = (tn and tn.coin) or (h and h.coin)
	if (coin or 0) > 0 then rows[#rows + 1] = { key = "q:coin", name = "Coin", right = money(coin), icon = COIN_ICON } end
	local xp = (tn and tn.xp) or (h and h.xp)
	if (xp or 0) > 0 then rows[#rows + 1] = { key = "q:xp", name = "Experience", right = tostring(xp) } end
	section("Gives", rows, whose)
	rows = {}
	items(h and h.took, nil, "q:took:")
	section("Asks", rows, whose ~= "" and whose or nil)
	-- the creatures whose tooltips named it
	rows = {}
	for npc in pairs(Q and Q.creatures or {}) do
		local e = book.npcs[npc]
		if e then
			local here = pmap and e.maps[pmap]
			rows[#rows + 1] = M.thingRow(e, here and pmap or nil, here and true or false, px, py)
		end
	end
	table.sort(rows, byDistance)
	section("For it", rows)
	-- where each objective was done (any character's ticks), by the game's words of it, with this
	-- character's newest count; where the map put the quest and its offer
	rows = {}
	local objectives = {}
	for i in pairs(Q and Q.done or {}) do objectives[#objectives + 1] = i end
	table.sort(objectives)
	local mine = Q and Q.ticks[me()] or {}
	for _, i in ipairs(objectives) do
		local tick = mine[i]
		local count = tick and tick.have and tick.need and ("%d/%d"):format(tick.have, tick.need) or nil
		local name = join({ R.QuestObjective(q, i) or ("Objective %d"):format(i), count }, "  ")
		for _, r in ipairs(M.placeRows("q:tick:" .. i .. ":", Q.done[i], name, ART.log)) do rows[#rows + 1] = r end
		if not next(Q.done[i]) then rows[#rows + 1] = { key = "q:tick:" .. i, name = name, right = "" } end
	end
	for _, r in ipairs(M.placeRows("q:area:", Q and Q.areas or {}, "Quest area", ART.log)) do rows[#rows + 1] = r end
	for _, r in ipairs(M.placeRows("q:offer:", Q and Q.lines or {}, "Offered", ART.quest)) do rows[#rows + 1] = r end
	section("Where", rows)
	for _, s2 in ipairs(M.claimQuestSections(q, gives, takes)) do out[#out + 1] = s2 end
	return out
end

-- a character's newest of a table of reads keyed by character (Book's): this character's, else the
-- newest any character made, and whether it is another character's; nil for none
function M.mineElseNewest(per)
	if not per then return nil end
	local f, other = per[me()], false
	if not f then
		for _, x in pairs(per) do if not f or (x.t or 0) > (f.t or 0) then f, other = x, true end end
	end
	return f, other
end
M.ANOTHER = " (another character)"
-- a flight node's name: the client's own (WowCompanion_Travel's table, Sources' S.Travel), else the game's
-- list of a map our reads put it on; nil when neither names it
function M.nodeName(node)
	local T = C.Sources.Travel()
	local n = T and T.Data and T.Data.nodes and T.Data.nodes[node]
	if n and n.name then return n.name end
	for map in pairs(book.taxis or {}) do
		local live = R.TaxiNodes(map)[node]
		if live and live.name then return live.name end
	end
end
-- a flight node as a row: the master our reads put there (its page), else the one others' records do,
-- else the point by its name (M.nodeName)
function M.nodeRow(node)
	local mine = book.nodes and book.nodes[node]
	local e = mine and FX.entryOf("npc:" .. mine.npc)
	local it
	if e then it = M.thingRow(e, nil, false)
	elseif C.Claims.Master(node) then it = M.claimThingRow({ npc = C.Claims.Master(node) })
	else it = { name = M.nodeName(node) or "A flight point not named", right = "", dim = true } end
	it.key = "fl:" .. node
	return it
end
-- A flight master's flight map (Book's e.flights, this character's newest read, else another
-- character's, the section saying so): each node it reaches (M.nodeRow) with its cost and the stops
-- the game's route makes on the way, by name; the nodes it cannot reach counted. Returns the rows,
-- their columns and whether the read is another character's
function M.flightRows(e)
	local f, other = M.mineElseNewest(e.flights)
	if not f then return {}, nil, false end
	local reachable, unreachable = R.FlightState("Reachable"), R.FlightState("Unreachable")
	local rows, cannot = {}, 0
	for _, r in ipairs(f.rows) do
		if reachable and r.reach == reachable and r.node ~= f.node then
			local hops = 0
			for _ in tostring(r.hops or ""):gmatch("%d+") do hops = hops + 1 end
			rows[#rows + 1] = M.valuesRow(M.nodeRow(r.node), { r.cost and money(r.cost) or "", r.hops and tostring(hops - 1) or "" })
		elseif unreachable and r.reach == unreachable then
			cannot = cannot + 1
		end
	end
	table.sort(rows, function(a, b) return a.name < b.name or (a.name == b.name and a.key < b.key) end)
	local cols = M.columns({ "Cost", "Stops", M.WHERE }, rows)
	if cannot > 0 then rows[#rows + 1] = { key = "fl:cannot", name = "Can't reach", right = tostring(cannot), dim = true } end
	return rows, cols, other
end
-- The dungeon entrances on a map, from the client's own table (WowCompanion_Travel's entrances: its
-- continent and world place, its name): the map's parents walked up to its continent (a city under a
-- zone, a zone under a continent), each entrance's world place on that continent, then down the chain
-- the map the game puts at the point at each level (C_Map.GetMapInfoAtPosition) and its rectangle on
-- the level above (C_Map.GetMapRectOnMap), so only one the game puts on this map is on it, placed as its
-- thousandths; {} when that table is not there or the map has no continent. Kept a map (the table is
-- the client's: it never changes while the game runs)
M.entranceMemo = {}
function M.entrancesOn(map)
	if M.entranceMemo[map] then return M.entranceMemo[map] end
	local out = {}
	local T = C.Sources.Travel()
	local doors = T and T.Data and T.Data.entrances
	if not doors then return out end
	-- the chain from the map up to its continent
	local chain, at = { map }, map
	for _ = 1, 8 do
		local info = R.MapInfo(at)
		if not info or info.mapType == Enum.UIMapType.Continent then break end
		at = info.parentMapID
		if not at or at <= 0 then return out end
		chain[#chain + 1] = at
	end
	local cont = chain[#chain]
	local info = R.MapInfo(cont)
	if not (info and info.mapType == Enum.UIMapType.Continent) or cont == map then return out end
	local inst, ox, oy = R.MapOrigin(cont)
	local w, h = R.MapSize(cont)
	if not (inst and w and h and w > 0 and h > 0) then return out end
	for id, d in pairs(doors) do
		if d.c == inst then
			-- the continent's x runs west to east (world y falling), its y north to south (world x falling)
			local x, y = (oy - d.y) / w, (ox - d.x) / h
			local on = x >= 0 and x <= 1 and y >= 0 and y <= 1
			for i = #chain - 1, 1, -1 do
				if not on then break end
				local child, above = chain[i], chain[i + 1]
				local here = R.MapAt(above, x, y)
				local x0, x1, y0, y1 = R.MapRect(child, above)
				on = here ~= nil and here.mapID == child and x0 ~= nil and x1 > x0 and y1 > y0
				if on then x, y = (x - x0) / (x1 - x0), (y - y0) / (y1 - y0) end
			end
			if on then out[#out + 1] = { id = id, name = d.name, x = x * 1000, y = y * 1000 } end
		end
	end
	M.entranceMemo[map] = out
	return out
end
-- What the map showed of itself (Book's b.taxis, b.pois, b.graveyards) and the client's own table its
-- dungeon entrances, each a section of places on it: its flight points (the client's name; its side;
-- whether this character knows it, the game's answer, else this character's read, else another's, the
-- section saying so; the master there its door), points of interest (the game's name; the map it leads
-- into, its door; the faction it belongs to), graveyards (whether one can be chosen) and dungeon
-- entrances (M.entrancesOn), values in columns
function M.placeFill(it) it.placed = it.pt and M.pointsPlace(it.map, { it.pt }) or nil end
function M.mapSections(map)
	local out = {}
	-- each a place on the map, its spot made when its row is first painted (a zone's list holds dozens;
	-- the preview reads it then)
	local function place(key, name, r, values, go, atlas)
		local show = not go and r.x and r.y and C.Map(map) and M.openPoint or nil
		return { key = key, name = name, right = "", cols = #values > 0 and values or nil, map = map, go = go, act = show, actWords = show and "Show on map", atlas = atlas,
			pt = (r.x and r.y) and { x = r.x, y = r.y } or nil, fill = M.placeFill }
	end
	local function section(label, rows, titles)
		if #rows == 0 then return end
		table.sort(rows, function(a, b) return a.name < b.name or (a.name == b.name and a.key < b.key) end)
		out[#out + 1] = { label = label, right = tostring(#rows), rows = rows, cols = #titles > 0 and M.columns(titles, rows) or nil }
	end
	local rows, theirs = {}, false
	local taxis, other = M.mineElseNewest(book.taxis and book.taxis[map])
	local live = R.TaxiNodes(map)
	for _, r in ipairs(taxis and taxis.rows or {}) do
		-- a point the list places on this map (a continent's list holds every zone's, unplaced)
		if r.x and r.y then
			local master = (book.nodes and book.nodes[r.node] and book.nodes[r.node].npc) or C.Claims.Master(r.node)
			local known = live[r.node] and live[r.node].known
			if known == nil then
				known = r.known
				theirs = theirs or (other and known ~= nil)
			end
			rows[#rows + 1] = place("map:fl:" .. r.node, M.nodeName(r.node) or "A flight point not named", r,
				{ R.FlightFactionName(r.faction) or "", known == true and "Yes" or known == false and "No" or "" },
				master and FX.entryOf("npc:" .. master) and P.thing("npc:" .. master) or nil, "FlightMaster")
		end
	end
	section("Flight points" .. (theirs and M.ANOTHER or ""), rows, { "Side", "Known" })
	rows = {}
	local pois = book.pois and book.pois[map]
	for _, r in ipairs(pois and pois.rows or {}) do
		rows[#rows + 1] = place("map:poi:" .. r.poi, R.AreaPoiName(map, r.poi) or "A place the game has not named", r,
			{ r.link and zoneName(r.link) or "", r.faction and R.FactionName(r.faction) or "" },
			r.link and P.list("zone", r.link, zoneName(r.link)) or nil)
	end
	section("Points of interest", rows, { "Leads to", "Faction" })
	rows = {}
	local graves = book.graveyards and book.graveyards[map]
	for _, r in ipairs(graves and graves.rows or {}) do
		rows[#rows + 1] = place("map:gy:" .. r.graveyard, r.poi and R.AreaPoiName(map, r.poi) or "Graveyard", r,
			{ r.selectable == true and "Yes" or r.selectable == false and "No" or "" })
	end
	section("Graveyards", rows, { "Choosable" })
	rows = {}
	for _, d in ipairs(M.entrancesOn(map)) do rows[#rows + 1] = place("map:door:" .. d.id, d.name or "A dungeon not named", d, {}) end
	section("Dungeon entrances", rows, {})
	return out
end
-- the quests whose log zone other players' records put on map (Claims' QuestsOn; a quest's log zone,
-- not where it is done), a row each by level then name, one of an area within the map (a subzone, a
-- dungeon) saying the area; its title the game's once the row is painted (fill: never every row's
-- asked of the server at once), till then theirs
function M.zoneQuestRows(map)
	local out = {}
	for _, z in ipairs(C.Claims.QuestsOn(map)) do
		local q, c = z.quest, C.Claims.Quest(z.quest)
		out[#out + 1] = { key = "quest:" .. q, quest = q, name = c and c.title or "A quest the game has not sent yet", atlas = ART.quest,
			right = join({ c and c.level and c.level > 0 and ("level %d"):format(c.level) or nil, z.area and (R.AreaName(z.area) or ("area %d"):format(z.area)) or nil,
				M.otherSide(c and c.side) }, "  "),
			level = c and c.level or 0, link = { quest = q }, go = P.thing("quest:" .. q), dim = true, fill = M.zoneQuestFill }
	end
	table.sort(out, function(a, b) return a.level < b.level or (a.level == b.level and (a.name < b.name or (a.name == b.name and a.key < b.key))) end)
	return out
end
function M.zoneQuestFill(it) it.name = questTitle(it.quest) or it.name end
-- a search hit's item row painted: its icon and the game's name (coloured by quality) once sent
function M.itemHitFill(it)
	local full = itemRow(it.item, it.right, { dim = true })
	it.icon = full.icon
	if full.name ~= "An item the game has not sent yet" then it.name = full.name end
end
-- the side a thing or quest is for (others' "A", "H", "AH") when it is not this character's: its name
function M.otherSide(side)
	local mine = (R.PlayerFaction() or ""):sub(1, 1)
	if not M.SIDE[side or ""] or mine == "" or side == mine then return nil end
	return M.SIDE[side]
end
-- a row for a thing other players' records name (an NPC's or object's ID): its page when the book
-- holds it (an unseen entry for one only they saw), else its name alone
function M.claimThingRow(t, right)
	local key = t.npc and ("npc:" .. t.npc) or ("object:" .. t.object)
	local e = FX.entryOf(key)
	local pmap, px, py = player()
	if e then
		local here = pmap and e.maps[pmap]
		local it = M.thingRow(e, here and pmap or nil, here and true or false, px, py)
		if right then it.right = join({ right, it.right }, "  ") end
		return it
	end
	local c = t.npc and C.Claims.Npc(t.npc) or (t.object and C.Claims.Object(t.object))
	local name = (t.npc and C.NpcNamed(t.npc) and C.NpcName(t.npc)) or (c and c.name) or (t.npc and ("Creature %d"):format(t.npc) or ("Object %d"):format(t.object))
	return { key = "c" .. key, name = name, right = right or "", dim = true, unseen = true, icon = NO_ICON }
end
-- the source row of a claim: whose, which build, how many players' files, and the file
function M.sourceRows(build, sources, dataset, prefix)
	local src = C.Claims.Source(build, dataset)
	if not src then return {} end
	local rows = { { key = prefix .. ":src", name = src.name, right = sources and ("%s+ players"):format(sources) or "", dim = true } }
	if src.build then rows[#rows + 1] = { key = prefix .. ":build", name = "Build", right = tostring(src.build), dim = true } end
	rows[#rows + 1] = { key = prefix .. ":credits", name = "Credits", right = "", go = P.thing("credits:1"), atlas = "poi-town" }
	return rows
end
-- What other players recorded of quest q (Claims.lua), under labels saying whose: its levels and
-- the quests before and after it, what it asks (each objective's thing and count), what it gives,
-- who gives and takes it where ours lack them; the source last
M.OBJ = { monster = "Kill", item = "Bring", object = "Use", gameobject = "Use", event = "Do", reputation = "Reach", money = "Pay" }
function M.claimQuestSections(q, gives, takes)
	local out = {}
	local c = C.Claims.Quest(q)
	if not c then return out end
	local CLAIM = " (others)"
	local rows = {}
	if c.level then rows[#rows + 1] = { key = "cq:level", name = "Level", right = c.minLevel and c.minLevel ~= c.level and ("%d, taken from %d"):format(c.level, c.minLevel) or tostring(c.level), dim = true } end
	-- its log zone (the game's name of the area), whether it is for this character's race (when it is for
	-- some races only), its experience (the pack's, from the client's QuestXP)
	if c.zone then rows[#rows + 1] = { key = "cq:zone", name = "Log zone", right = R.AreaName(c.zone) or ("Area %d"):format(c.zone), dim = true } end
	if c.races and c.races ~= "*" then
		local ours = C.Claims.ForRace(c.races, R.PlayerRace())
		rows[#rows + 1] = { key = "cq:race", name = "Race", right = ours and "yours" or ours == false and "not yours" or "some races", dim = true }
	end
	if c.xp then rows[#rows + 1] = { key = "cq:xp", name = "Experience", right = tostring(c.xp), dim = true } end
	if M.SIDE[c.side or ""] then rows[#rows + 1] = { key = "cq:side", name = "Side", right = M.SIDE[c.side], dim = true } end
	for _, pq in ipairs(c.prev) do
		rows[#rows + 1] = { key = "cq:prev:" .. pq, name = questTitle(pq) or "A quest the game has not sent yet", right = "before it",
			atlas = ART.quest, link = { quest = pq }, go = P.thing("quest:" .. pq), dim = true }
	end
	if c.next then
		rows[#rows + 1] = { key = "cq:next", name = questTitle(c.next) or "A quest the game has not sent yet", right = "after it",
			atlas = ART.quest, link = { quest = c.next }, go = P.thing("quest:" .. c.next), dim = true }
	end
	if #rows > 0 then out[#out + 1] = { label = "Quest" .. CLAIM, right = "", rows = rows } end
	rows = {}
	for i, o in ipairs(c.objectives) do
		local verb = M.OBJ[o.kind] or "Do"
		local n = o.amount and o.amount > 1 and (" x%d"):format(o.amount) or ""
		if o.kind == "item" and o.id then
			rows[#rows + 1] = itemRow(o.id, verb .. n, { dim = true, key = "cq:obj:" .. i })
		elseif (o.kind == "monster" or o.kind == "object" or o.kind == "gameobject") and o.id then
			local r = M.claimThingRow(o.kind == "monster" and { npc = o.id } or { object = o.id }, verb .. n)
			r.key, r.dim = "cq:obj:" .. i, true
			rows[#rows + 1] = r
		else
			rows[#rows + 1] = { key = "cq:obj:" .. i, name = ("%s %s"):format(verb, o.kind ~= "" and o.kind or "something"), right = n, dim = true }
		end
	end
	if #rows > 0 then out[#out + 1] = { label = "Asks" .. CLAIM, right = tostring(#rows), rows = rows } end
	rows = {}
	for _, it in ipairs(c.items) do rows[#rows + 1] = itemRow(it.item, it.count > 1 and ("x%d"):format(it.count) or "", { dim = true, key = "cq:item:" .. it.item }) end
	for _, it in ipairs(c.choices) do rows[#rows + 1] = itemRow(it.item, join({ "a choice", it.count > 1 and ("x%d"):format(it.count) or nil }, "  "), { dim = true, key = "cq:choice:" .. it.item }) end
	if c.money and c.money > 0 then rows[#rows + 1] = { key = "cq:money", name = "Coin", right = money(c.money), icon = COIN_ICON, dim = true } end
	if #rows > 0 then out[#out + 1] = { label = "Gives" .. CLAIM, right = "", rows = rows } end
	local function others(list, ours, label)
		local have = {}
		for _, r in ipairs(ours) do if r.e then have[keyOf(r.e)] = true end end
		local rs = {}
		for _, t in ipairs(list) do
			local key = t.npc and ("npc:" .. t.npc) or ("object:" .. t.object)
			if not have[key] then rs[#rs + 1] = M.claimThingRow(t) end
		end
		table.sort(rs, byDistance)
		if #rs > 0 then out[#out + 1] = { label = label .. CLAIM, right = tostring(#rs), rows = rs } end
	end
	others(c.givers, gives, "Given by")
	others(c.enders, takes, "Handed in at")
	if #out > 0 then out[#out + 1] = { label = "Source", right = "", rows = M.sourceRows(c.build, nil, "quests.enUS", "cq") } end
	return out
end

-- a thing's key -> its entry (an NPC's or object's), item ID or quest ID
function M.thingOf(key)
	local side, id = key:match("^(%a+):(%d+)$")
	id = tonumber(id)
	if side == "npc" or side == "object" then return FX.entryOf(key), side, id end
	return nil, side, id
end
function M.thingName(key)
	local e, side, id = M.thingOf(key)
	if e then return nameOf(e) end
	if side == "item" then return R.ItemName(id) or "An item" end
	if side == "quest" then return questTitle(id) or "A quest" end
	if side == "recipe" then return C.Recipes[id][1] end
	if side == "credits" then return "Credits" end
	return "?"
end
function M.sectionsOf(key)
	local e, side, id = M.thingOf(key)
	if e then return M.sections(e) end
	if side == "item" then return M.itemSections(id) end
	if side == "quest" then return M.questSections(id) end
	if side == "recipe" then return M.recipeSections(id) end
	if side == "credits" then return M.creditSections() end
	return {}
end

-- a thing's page's items: each section's heading over its first SHOW rows and "All n" (a door to a
-- List of the section), what it is and where in the preview
local function thingList(ent)
	local key = ent.place.key
	local out = {}
	for _, s in ipairs(M.sectionsOf(key)) do
		out[#out + 1] = { heading = s.label, right = s.right, key = "head:" .. s.label, cols = s.cols }
		for i, r in ipairs(s.rows) do
			if i > SHOW and #s.rows > SHOW + 1 then
				out[#out + 1] = { key = "all:" .. s.label, name = ("All %d %s"):format(#s.rows, s.label:lower()), right = "",
					go = P.list("section", key .. "|" .. s.label, ("%s: %s"):format(M.thingName(key), s.label)) }
				break
			end
			out[#out + 1] = r
		end
	end
	if #out == 0 then out[1] = { note = "Nothing more known", key = "note" } end
	return out, false
end

-- all of one section of a thing
local function sectionList(ent)
	local key, label = ent.place.arg:match("^(.-)|(.*)$")
	for _, s in ipairs(M.sectionsOf(key)) do
		if s.label == label then
			local out = { { heading = s.label, right = s.right, key = "head:" .. s.label, cols = s.cols } }
			for _, r in ipairs(s.rows) do out[#out + 1] = r end
			return out, false
		end
	end
	return { { note = "Gone", key = "note" } }, false
end

-- Home: the search row (cross makes it a box in place, FX.type), the doors here (with their
-- counts), the needs as tiles (the nearest's distance); while words are asked, what they match in
-- their place, under the search row. Credits is no door of Home's (each thing's Source section
-- leads there)
local function homeItems(ent)
	local pmap = player()
	local out = {}
	local typed = FX.want or FX.query
	out[1] = { key = "home:find", name = typed ~= "" and typed or "Search", box = true, placeholder = typed == "",
		act = function(b) FX.type(b) end, actWords = "Search" }
	if FX.asked() then
		out[2] = { key = "home:status", note = "", status = true }
		return findRows(ent, out)
	end
	-- the status line under the search only while the journal is read (its bar); what is known is
	-- said in the band, at its right (the mock the player approved has no line there)
	FX.homeKnown = nil
	if not C.Ready() then out[2] = { key = "home:status", note = "", status = true } end
	local nHere, nearest, nd = 0, nil, nil
	local _, px, py = player()
	local todo = 0
	if C.Ready() then
		local known = 0
		for _, t in ipairs({ book.npcs, book.objects }) do
			for _, e in pairs(t) do
				known = known + 1
				if pmap and e.maps[pmap] and B.Holds(e, "all") then
					nHere = nHere + 1
					local placed = placeOf(e, pmap)
					local d = B.Distance(placed, px, py)
					if d and (not nd or d < nd) then nearest, nd = e, d end
					todo = todo + #todosOf(e, placed)
				end
			end
		end
		FX.homeKnown = ("%s known"):format(S.Count(known))
	end
	local so = C.Ready() and "" or " so far"
	-- what the preview says under this map (UI.zoneFacts)
	FX.homeFacts = C.Ready() and { { "Things", S.Count(nHere) }, { "Nearest", nd and yards(nd) or "--" }, { "To do", S.Count(todo) } } or nil
	out[#out + 1] = { heading = pmap and zoneName(pmap) or "Here", key = "head:here" }
	out[#out + 1] = { key = "home:nearby", name = "Nearby", go = P.list("nearby", nil, "Nearby"), icon = [[Interface\Icons\INV_Misc_Map_01]],
		right = nearest and ("%d   %s"):format(nHere, yards(nd)) or ("%d%s"):format(nHere, so) }
	out[#out + 1] = { key = "home:todo", name = "To do", go = P.list("todo", nil, "To do"), icon = [[Interface\Icons\INV_Misc_Note_01]], right = ("%d%s"):format(todo, so) }
	out[#out + 1] = { heading = "Everywhere", key = "head:everywhere" }
	out[#out + 1] = { key = "home:professions", name = "Professions", right = "", icon = [[Interface\Icons\Trade_Engineering]], go = P.list("recipes", nil, "Professions") }
	out[#out + 1] = { key = "home:zones", name = "Zones", go = P.list("zones", nil, "Zones"), icon = [[Interface\Icons\INV_Misc_Map02]], right = "" }
	if WC.Market then
		local latest = WC.Market.Latest(WC.Market.Home())
		out[#out + 1] = { key = "home:market", name = "Market", go = P.list("market", nil, "Market"), icon = [[Interface\Icons\INV_Misc_Coin_02]],
			right = latest and MK.ago(latest.taken) or "never read" }
	end
	local D = WC.LootData
	if D and D.Haul then
		local _, _, worth = haulList({ filter = "all" })
		local k = D.Haul("session").k or 0
		out[#out + 1] = { key = "home:haul", name = "Haul", go = P.list("haul", nil, "Haul"), icon = [[Interface\Icons\INV_Misc_Bag_08]],
			right = ("%s   %s"):format(worth ~= "" and worth or money(0), plural(k, "kill", "kills")) }
	end
	local nearestHead = { heading = "Nearest", key = "head:nearest" }
	out[#out + 1] = nearestHead
	local tiles, here = {}, 0
	-- a tile: the nearest answer here; else the nearest thing here that might answer but no record
	-- has checked ("?" and its distance; the preview names it and what would check it)
	for _, p in ipairs(FX.PICKS) do
		local best, _, all, near, unchecked = M.nearest(p)
		local sub = best or near
		local tile = { key = "pick:" .. p.key, tile = true, pick = p, name = p.short or p.name, icon = p.icon, go = P.list("pick", p.key, p.name),
			e = sub and sub.e, map = sub and sub.map, placed = sub and sub.placed,
			-- dim once read with no answer on this map (elsewhere, unchecked, none: the mock's): while
			-- the journal is read a tile is "not known yet", never "none" (visual critique r3)
			dim = C.Ready() and not sub }
		if not best and near then tile.unchecked, tile.lead = true, "?" end
		tile.right = (not C.Ready() and "") or (sub and M.led(tile, yards(sub.dist)))
			or (all > 0 and "elsewhere") or (unchecked > 0 and "unchecked") or "--"
		if sub then here = here + 1 end
		tiles[#tiles + 1] = tile
		out[#out + 1] = tile
	end
	-- none of them on this map: said once, on the label, the tiles dim with no word each (ten
	-- tiles reading "elsewhere" were a wall of one word: the player, 2026-12-05); "unchecked" is
	-- another fact and stays on its tile
	if C.Ready() and here == 0 then
		nearestHead.right = "none on this map"
		for _, tile in ipairs(tiles) do
			if tile.right == "elsewhere" then tile.right, tile.dim = "", true end
		end
	end
	return out, false
end

-- the place's items (each list's, the thing's, Home's)
function M.of(ent)
	local place = ent.place
	-- (Home's waits are said in its status line, never a list's bar: C.BookFinding draws it again)
	if place.kind == "home" then return { items = (homeItems(ent)) } end
	if place.kind == "map" then
		-- its first draw the list's rows as just drawn (the push costs no second making of them)
		local items = place.items or M.of(place.from).items
		place.items = nil
		return { items = items, map = true }
	end
	if place.kind == "thing" then return { items = thingList(ent) } end
	if place.kind == "chart" then return { items = {}, chart = true } end
	local set = place.set
	local items, waiting, right
	local chips
	if set == "nearby" or set == "zone" then
		chips = KIND_CHIPS
		local map = set == "nearby" and player() or place.arg
		if map == "none" then
			items = {}
			for _, t in ipairs({ book.npcs, book.objects }) do
				for _, e in pairs(t) do
					if next(e.maps) == nil and B.Holds(e, ent.filter or "all") then items[#items + 1] = M.thingRow(e, nil, false) end
				end
			end
			table.sort(items, byName)
		else
			items, waiting = onMap(ent, map, ent.filter or "all")
		end
	elseif set == "todo" then
		chips = TODO_CHIPS
		items, waiting = todoList(ent)
	elseif set == "zones" then
		items, waiting = zonesList(ent)
	elseif set == "pick" then
		if place.arg == "profession" then items, waiting = M.professionLevel(ent)
		else items, waiting = pickList(ent, FX.pick(place.arg)) end
	elseif set == "recipes" then
		items = {}
		if place.arg then
			chips = { { key = "all", name = "Confirmed in play" }, { key = "catalog", name = "Full catalog" } }
			for _, spell in ipairs(C.LineRecipes[place.arg] or {}) do
				local witness = M.recipeWitness(spell)
				if witness or ent.filter == "catalog" then
					items[#items + 1] = M.recipeRow(spell, witness)
				end
			end
		else
			for line, ids in pairs(C.LineRecipes) do
				local name = R.SkillLineName(line) or ("Skill " .. line)
				local confirmed = 0
				for _, spell in ipairs(ids) do if M.recipeWitness(spell) then confirmed = confirmed + 1 end end
				items[#items + 1] = { key = "line:" .. line, name = name, right = confirmed .. " confirmed", go = P.list("recipes", line, name) }
			end
			table.sort(items, byName)
		end
	elseif set == "profession" then
		items, waiting = M.professionTrainers(ent, place.arg)
	elseif set == "section" then
		items, waiting = sectionList(ent)
	elseif set == "haul" then
		chips = HAUL_CHIPS
		items, waiting, right = haulList(ent)
	elseif set == "haulhere" then
		items, waiting = haulHereList(ent)
	elseif set == "zonequests" then
		items = M.zoneQuestRows(place.arg)
	elseif set == "market" then
		chips = MK.CHIPS
		items, waiting, right = MK.list(ent)
	end
	-- what the map showed of itself (M.mapSections), whatever its things still wait on
	if set == "zone" and type(place.arg) == "number" and (ent.filter or "all") == "all" then
		for _, s in ipairs(M.mapSections(place.arg)) do
			items[#items + 1] = { heading = s.label, right = s.right, key = "head:" .. s.label }
			for _, r in ipairs(s.rows) do items[#items + 1] = r end
		end
	end
	if set == "zone" and type(place.arg) == "number" and (ent.filter or "all") == "all" and not waiting then
		-- the quests other players' records put in this zone, their first SHOW and a door to all
		local qs = M.zoneQuestRows(place.arg)
		if #qs > 0 then
			items[#items + 1] = { heading = "Quests logged here (others)", right = tostring(#qs), key = "head:zq" }
			for i, r in ipairs(qs) do
				if i > SHOW and #qs > SHOW + 1 then
					items[#items + 1] = { key = "all:zq", name = ("All %d"):format(#qs), right = "",
						go = P.list("zonequests", place.arg, ("%s: quests (others)"):format(zoneName(place.arg))) }
					break
				end
				items[#items + 1] = r
			end
		end
		-- the catches by the areas the game named where the line was cast (Loot's)
		local D = WC.LootData
		local areas = {}
		for area, n in pairs(D and D.FishAreas and D.FishAreas(place.arg) or {}) do
			areas[#areas + 1] = { key = "fisharea:" .. area, name = R.AreaName(area) or "An area the game has not named", right = "", cols = { tostring(n) } }
		end
		if #areas > 0 then
			table.sort(areas, function(a, b) return a.name < b.name or (a.name == b.name and a.key < b.key) end)
			items[#items + 1] = { heading = "Fished at", right = "", key = "head:fisharea", cols = { "Catches" } }
			for _, r in ipairs(areas) do items[#items + 1] = r end
		end
		local head, rows = haulHere(place.arg)
		if head then
			items[#items + 1] = head
			for i, r in ipairs(rows) do
				if i > SHOW and #rows > SHOW + 1 then
					items[#items + 1] = { key = "all:haul", name = ("All %d"):format(#rows), right = "",
						go = P.list("haulhere", place.arg, ("%s: your haul"):format(zoneName(place.arg))) }
					break
				end
				items[#items + 1] = r
			end
		end
	end
	items = items or {}
	local rows, needsPlaces = 0, false
	for _, it in ipairs(items) do
		if not (it.heading or it.note) then rows = rows + 1 end
		if it.e and it.e.npc and it.map and (it.pending or it.old) then
			L.W.awaited[it.e.npc .. ":" .. it.map] = true
			needsPlaces = true
		end
	end
	-- the one status (L): a list still waiting with rows says it on its last line (never a stop);
	-- with none, the page's bar says it (draw)
	if waiting and rows > 0 then
		local words, _, _, said = L.W.state()
		if words then items[#items + 1] = { note = ("Still %s (%s)"):format(words:sub(1, 1):lower() .. words:sub(2), said), key = "note" } end
	end
	return { items = items, chips = chips, chip = ent.filter or "all", waiting = waiting and rows == 0,
		needsPlaces = needsPlaces, count = rows, right = right }
end

-- a place's name, for the trail and the back prompt
function M.name(place)
	if place.kind == "home" then return "Home" end
	if place.kind == "tool" then return place.from.trail[#place.from.trail] end
	if place.kind == "chart" then return "Prices" end
	if place.kind == "link" then return place.name end
	if place.kind == "thing" then return M.thingName(place.key) end
	if place.kind == "map" then return "Map" end
	return place.name or "List"
end

-- The page ----------------------------------------------------------------------------------
-- UI: the page's frames and state (one table: the functions below would close over more than Lua
-- 5.1's 60 upvalues each otherwise). The rows column's items as drawn (UI.items), the stops among
-- them (UI.stops: index into UI.items, in order), the page's own cursor (UI.sel: a stop's index).
local UI = { rowPool = {}, headPool = {}, crumbs = {}, facts = {}, items = {}, stops = {}, sel = 1,
	ROW_LEAD = 40, ROW_TAIL = 28, ROW_GAP = 8, ROW_PAD = 8, ROW_UNDER = 2, -- a row's words: past its icon, short of its chevron, apart; a two-line row's
	HEAD_OPEN = 22, -- a heading that opens its list
	FACTS_ROOM = 8 + 8 * 17 } -- under the preview's map: its eight lines of Small words, 4 between

local page

local function window() return WC.Companion.window and WC.Companion.window() end

-- the rows column's width at the page's width (the design, section 6: one rule at every size)
local function split(w) return math.floor(math.max(240, math.min(340, w * 0.55))) end
-- Home's: the preview 38% of the page, 240 to 360 wide (its map at least 236 x 141), the rows the
-- rest; a page that leaves the rows under three tiles across has no preview, the rows all of it
function UI.homeSplit(w)
	local rows = w - S.SEAM - 12 - math.floor(math.max(240, math.min(360, w * 0.38)))
	if rows < 8 + 12 + 3 * TILE.min + 2 * TILE.gap then return w end
	return rows
end

-- what a row says, as one text: its name, its words at the right, its marks (a record draws the
-- page again only when this changed for a row of the place shown)
local function sig(it)
	return ("%s|%s|%s|%s|%s"):format(it.name or "", it.right or "", tostring(it.mark), tostring(it.offered), tostring(it.ready))
end
-- rowSaying(e): what e's rows in the place shown say now, nil where that place holds none: asked of
-- that one entry, never of the whole place (a record of each creature in a crowd would rebuild
-- every row for each); a thing's own page says something new for any record of it
rowSaying = function(e)
	local ent = nav:Top()
	local place = ent.place
	local key = keyOf(e)
	-- (Home's and Zones' counts are of everything: they are taken as the page is drawn, never
	-- again for each record, which in a crowd would count everything for each)
	if (place.kind == "home" and not FX.asked()) or place.set == "zones" then return rowSaid[key] end
	if place.set == "haul" or place.set == "haulhere" then
		local D = WC.LootData
		return D and D.Haul and tostring(D.Haul("session")) or rowSaid[key]
	end
	if place.kind == "thing" or place.set == "section" then
		local owner = place.key or (place.arg or ""):match("^(.-)|")
		if owner == key then return tostring(GetTime()) end
		return rowSaid[key]
	end
	local pmap = UI.drawnMap
	local px, py = UI.drawnX, UI.drawnY
	local filter = ent.filter or "all"
	local row
	if place.set == "nearby" or place.set == "zone" then
		local map = place.set == "nearby" and pmap or place.arg
		if map and e.maps[map] and B.Holds(e, filter) then row = M.thingRow(e, map, map == pmap, px, py) end
	elseif place.set == "pick" then
		row = M.pickRow(e, FX.pick(place.arg), pmap, px, py)
	elseif place.kind == "home" then
		if FX.hits[key] then
			local here = pmap and e.maps[pmap]
			row = M.thingRow(e, here and pmap or nil, here and true or false, px, py)
		end
	elseif place.set == "todo" then
		if pmap and e.maps[pmap] and B.Holds(e, "all") then
			local base = M.thingRow(e, pmap, true, px, py)
			local secs = {}
			for _, td in ipairs(todosOf(e, base.placed)) do
				if (filter == "all" or filter == td.key) and not secs[td.key] then secs[td.key] = true end
			end
			local words = {}
			for _, t in ipairs(B.TODO) do if secs[t.key] then words[#words + 1] = t.key .. "|" .. sig(base) end end
			return #words > 0 and table.concat(words, ";") or nil
		end
	end
	return row and sig(row) or nil
end

-- M.rowsOf(e): e's rows as the place shown makes them now, by key ({ [key] = item }), or nil where
-- that place's rows are not made one entry at a time (Home, Zones, Find, a page, the Haul, the
-- Market: those are drawn again whole)
function M.rowsOf(e)
	local ent = nav:Top()
	local place = ent.place
	local pmap, px, py = player()
	local filter = ent.filter or "all"
	local out = {}
	if place.set == "nearby" or place.set == "zone" then
		local map = place.set == "nearby" and pmap or place.arg
		if map and e.maps[map] and B.Holds(e, filter) then
			local it = M.thingRow(e, map, map == pmap, px, py)
			out[it.key] = it
		end
	elseif place.set == "pick" then
		local it = M.pickRow(e, FX.pick(place.arg), pmap, px, py)
		if it then out[it.key] = it end
	elseif place.set == "todo" then
		if pmap and e.maps[pmap] and B.Holds(e, "all") then
			local base = M.thingRow(e, pmap, true, px, py)
			local by = {}
			for _, td in ipairs(todosOf(e, base.placed)) do
				by[td.key] = by[td.key] or {}
				table.insert(by[td.key], td)
			end
			for sec, list in pairs(by) do
				if filter == "all" or filter == sec then
					local it = M.thingRow(e, pmap, true, px, py, ":" .. sec)
					it.todo, it.todoWords = sec, list
					out[it.key] = it
				end
			end
		end
	else
		return nil
	end
	return out
end
-- Preview ------------------------------------------------------------------------------------
-- The preview's map: the art, the pins and the player's arrow; the camera eases (E): cur, the
-- framing shown, approaches target, the one laid last, each frame by 1 - e^(-dt / EASE) of the way
-- (frame-rate independent; within half a pixel it snaps and its frame stops running), the centre in
-- yards and the scale in its logarithm; a new selection only moves the target. Another map is shown
-- at once, its art fading in (FADE). A framing: { map, m, layer, VW, VH, cx, cy, px }.
local E = { EASE = 0.09, FADE = 0.15, frame = CreateFrame("Frame"), marks = {} }
local pins, shadows = {}, {}
local function texture(pool, i, layer, sub)
	local t = pool[i]
	if not t then
		t = UI.marks:CreateTexture(nil, layer or "ARTWORK", nil, sub)
		pool[i] = t
	end
	t:Show()
	return t
end
local function hideFrom(pool, n) for i = n + 1, #pool do pool[i]:Hide() end end
-- which pins are shown now (a pin and its shadow show and hide together): a frame of the camera's
-- ease only moves each pin in view, its shadow anchored to it once when laid, and shows or hides
-- only those crossing the view's edge (each pin and shadow anchored again and shown every frame
-- was most of an ease frame's 18 ms on the Map, book_replay, 2026-12-05)
UI.pinShown = {}

local function drawArrow()
	local on = UI.shownOn
	local pmap, ppx, ppy = player()
	if not (on and pmap == on.map and ppx) then return UI.arrow:Hide() end
	UI.arrow:ClearAllPoints()
	UI.arrow:SetPoint("CENTER", UI.canvas, "TOPLEFT", ppx / on.m.w * on.CW, -ppy / on.m.h * on.CH)
	UI.arrow:SetRotation(R.Facing() or 0)
	UI.arrow:Show()
end

local function noMap()
	UI.mini:Hide()
	UI.shownOn, E.cur, E.target, E.scale, E.easing, E.sub = nil, nil, nil, nil, false, nil
	E.frame:SetScript("OnUpdate", nil)
	E.marks = {}
	hideFrom(pins, 0)
	hideFrom(shadows, 0)
	UI.pinShown = {}
	E.shapes = {}
	UI.layShapes()
	if UI.ring then UI.ring:Hide() end
	UI.arrow:Hide()
end

-- the canvas and the art at framing s; true when its scale changed (the marks are then placed again)
function E.apply(s)
	local m, layer, VW, VH = s.m, s.layer, s.VW, s.VH
	local scale = s.px * m.w / layer.layerWidth
	local CW, CH = layer.layerWidth * scale, layer.layerHeight * scale
	local rescaled = scale ~= E.scale
	if rescaled then
		E.scale = scale
		UI.canvas:SetSize(CW, CH)
		UI.art:Layout(scale)
	end
	local ox, oy = VW / 2 - s.cx / m.w * CW, VH / 2 - s.cy / m.h * CH
	ox = CW <= VW and (VW - CW) / 2 or math.max(VW - CW, math.min(0, ox))
	oy = CH <= VH and (VH - CH) / 2 or math.max(VH - CH, math.min(0, oy))
	UI.canvas:ClearAllPoints()
	UI.canvas:SetPoint("TOPLEFT", UI.view, "TOPLEFT", ox, -oy)
	UI.ox, UI.oy = ox, oy
	UI.art:Cull(-ox / CW, -oy / CH, (VW - ox) / CW, (VH - oy) / CH)
	UI.shownOn = { map = s.map, m = m, CW = CW, CH = CH }
	return rescaled
end
local placeMarks
function E.step(_, dt)
	if E.fading then
		E.fading = E.fading + math.max(dt, 0)
		UI.canvas:SetAlpha(math.min(1, E.fading / E.FADE))
		if E.fading >= E.FADE then E.fading = nil end
	end
	if not (E.cur and E.target) then
		if not E.fading then E.frame:SetScript("OnUpdate", nil) end
		return
	end
	local k = 1 - math.exp(-math.max(dt, 0) / E.EASE)
	E.cur.cx = E.cur.cx + (E.target.cx - E.cur.cx) * k
	E.cur.cy = E.cur.cy + (E.target.cy - E.cur.cy) * k
	E.cur.px = E.cur.px * (E.target.px / E.cur.px) ^ k
	local settled = math.abs(E.target.cx - E.cur.cx) * E.cur.px < 0.5 and math.abs(E.target.cy - E.cur.cy) * E.cur.px < 0.5
		and math.abs(E.target.px / E.cur.px - 1) * math.max(E.cur.VW, E.cur.VH) < 0.5
	if settled then
		E.cur.cx, E.cur.cy, E.cur.px = E.target.cx, E.target.cy, E.target.px
		if not E.fading then E.frame:SetScript("OnUpdate", nil) end
	end
	-- mid-ease the fog and the shapes are only scaled, at any scale; laid again as it settles
	E.easing = not settled
	E.apply(E.cur)
	if UI.fogMap then UI.drawFog() end
	placeMarks()
	drawArrow()
	-- the chosen pin's ring pulses once as the camera arrives
	if settled and UI.ring and UI.ring:IsShown() and UI.ring.pulse then UI.ring.pulse:Play() end
end
C.BookEase = { frame = E.frame, framing = function() return E.cur, E.target end, sub = function() return E.sub end } -- the window test steps it and reads what it frames

-- the view of map framing box (yards: x0, y0, x1, y1, or nil for the whole map): the box with a
-- fifth of margin, never closer than the art's own pixels, never wider than the whole map; eased to
-- from the framing shown on the same map and size, else shown at once (the art fading in)
function E.fit(m, layer, w, h)
	return math.min(w / m.w, h / (m.w * layer.layerHeight / layer.layerWidth))
end
function E.bound(cx, cy, px, m, layer, w, h)
	local function keep(c, span, extent)
		local half = span / 2
		return span >= extent and extent / 2 or math.max(half, math.min(extent - half, c))
	end
	return keep(cx, w / px, m.w), keep(cy, h / px * m.h * layer.layerWidth / (m.w * layer.layerHeight), m.h)
end
local function frame(map, box)
	local m = C.Map(map)
	local VW, VH = UI.mini:GetWidth(), UI.mini:GetHeight()
	if not m or VW < 10 or VH < 10 then return nil end
	local sameMap = E.cur and E.cur.map == map
	local layer = sameMap and UI.art.layer or UI.art:Draw(map)
	if not layer then return nil end
	if not sameMap then
		E.scale = nil
		UI.art:Shade()
	end
	local least = VW * m.w / layer.layerWidth
	local whole = E.fit(m, layer, VW, VH)
	local cx, cy, span
	if box then
		local bw, bh = box[3] - box[1], box[4] - box[2]
		cx, cy = (box[1] + box[3]) / 2, (box[2] + box[4]) / 2
		span = math.max(least, bw * (1 + 2 * MARGIN), bh * (1 + 2 * MARGIN) * VW / VH)
	else
		cx, cy, span = m.w / 2, m.h / 2, m.w
	end
	local px = math.max(whole, VW / span)
	local ent = nav:Top()
	local camera = ent.place.kind == "map" and ent.camera
	if camera then cx, cy, px = camera.x, camera.y, math.max(whole, camera.px) end
	cx, cy = E.bound(cx, cy, px, m, layer, VW, VH)
	E.target = { map = map, m = m, layer = layer, VW = VW, VH = VH, cx = cx, cy = cy, px = px }
	if camera and E.cur and sameMap then
		E.cur = E.target
	elseif E.cur and sameMap and E.cur.VW == VW and E.cur.layer == layer then
		E.cur.VH = VH
		E.frame:SetScript("OnUpdate", E.step)
	else
		E.cur = { map = map, m = m, layer = layer, VW = VW, VH = VH, cx = cx, cy = cy, px = E.target.px }
		if not sameMap then
			E.fading = 0
			UI.canvas:SetAlpha(0)
			E.frame:SetScript("OnUpdate", E.step)
		end
	end
	E.easing = E.cur.cx ~= E.target.cx or E.cur.cy ~= E.target.cy or E.cur.px ~= E.target.px
	E.apply(E.cur)
	return UI.shownOn
end

-- the marks at the framing shown: each pin its icon over its own soft shadow (no plate behind it,
-- the player, 2026-12-04); the chosen one larger with a gold ring. A set of marks is laid once (its
-- icons, sizes, colours: E.laid) and each frame of the camera's ease only moves them (the Map's
-- hundred pins were laid anew every frame of an ease, 2026-12-04); one out of view is hidden.
placeMarks = function()
	local f = UI.shownOn
	if not f then return end
	local m = f.m
	UI.scaleShapes(f.CW / m.w)
	local marks = E.marks
	if E.laid ~= marks then
		E.laid = marks
		-- each pin set only where its look differs from the one laid at its place last (the cursor
		-- moving down a list changes the lit pins at the end, never the set's)
		for i, k in ipairs(marks) do
			local size = k.lit and PIN * 1.3 or DIM_PIN
			k.size = size
			local look = ("%s|%s|%s|%s"):format(tostring(k.atlas), tostring(k.file), tostring(k.lit), tostring(k.other))
			local sh = texture(shadows, i, "ARTWORK", 1)
			local t = texture(pins, i, "ARTWORK", 2)
			UI.pinShown[i] = true
			sh:ClearAllPoints()
			sh:SetPoint("CENTER", t, "CENTER", 1, -1)
			if t.look ~= look then
				t.look = look
				t:SetDrawLayer(k.lit and "OVERLAY" or "ARTWORK", 2)
				for _, tex in ipairs({ sh, t }) do
					if k.atlas and WC.HasAtlas(k.atlas) then tex:SetAtlas(k.atlas)
					elseif k.file then tex:SetTexture(k.file)
					else tex:SetColorTexture(S.BRONZE_LIT[1], S.BRONZE_LIT[2], S.BRONZE_LIT[3], 0.95) end
					tex:SetSize(size, size)
				end
				t:SetVertexColor(1, 1, 1)
				t:SetAlpha(k.other and 0.5 or 1)
				sh:SetVertexColor(0, 0, 0)
				sh:SetAlpha(0.6)
			end
		end
		hideFrom(pins, #marks)
		hideFrom(shadows, #marks)
		for i = #marks + 1, #pins do UI.pinShown[i] = nil end
	end
	local ringed
	-- only what lies in view (a pin's width round it) is shown: the Map holds every thing of its set
	local x0, y0 = -(UI.ox or 0) - PIN, -(UI.oy or 0) - PIN
	local x1, y1 = x0 + UI.mini:GetWidth() + 2 * PIN, y0 + UI.mini:GetHeight() + 2 * PIN
	local shown = UI.pinShown
	for i, k in ipairs(marks) do
		local x, y = k.x / m.w * f.CW, k.y / m.h * f.CH
		local inView = not (x < x0 or x > x1 or y < y0 or y > y1)
		if inView then
			-- a pin holds its CENTER point alone: set again, it moves (no ClearAllPoints)
			pins[i]:SetPoint("CENTER", UI.canvas, "TOPLEFT", x, -y)
			if k.lit and not ringed then ringed = { x = x, y = y, size = k.size } end
		end
		if shown[i] ~= inView then
			shown[i] = inView
			pins[i]:SetShown(inView)
			shadows[i]:SetShown(inView)
		end
	end
	if ringed then
		-- Blizzard's gold ring (MiniMap-TrackingBorder: its circle sits off its file's centre, as
		-- Blizzard's HelpPlate places it)
		local s = ringed.size * 2.1
		UI.ring:SetSize(s, s)
		UI.ring:ClearAllPoints()
		UI.ring:SetPoint("CENTER", UI.canvas, "TOPLEFT", ringed.x + s * 12 / 64, -ringed.y - s * 13 / 64)
		UI.ring:Show()
	else
		UI.ring:Hide()
	end
end

-- The chosen thing's true shapes (E.shapes: { shape, fill, edge }), the open edge of where it moves
-- (the Map only) and, while it is on, its heat map, on UI.shapes: a frame over the art and the fog
-- and under the pins, scaled to the canvas's pixels a yard (UI.scaleShapes, the camera's one call a
-- frame of its ease). Each is a layer: laid once, in yards, into a frame of its own when it is first
-- shown, a slice a frame in the page's slice (UI.layWork), and after that only shown or hidden (a
-- moving creature's Weakly ground, edges and open edge laid again whole at each step and as the
-- camera settled took Map frames of 10 to 14 ms, book_replay, 2026-12-05). A layer being laid leaves
-- the one it replaces of the same thing shown (an occupancy made again as the player walks, a place
-- solved again: never a blank between); a layer's lines alone are set again, their thickness, when
-- the scale settles past laid.SPAN from the one they were set at (a frame's scale widens its
-- lines). An edge is one line a side of its outline (G.Outline: round every square of the shape, the
-- corners cut, never a staircase), the inside exactly what the edge holds, one texture a trapezoid
-- of it with its corners moved (G.Fill, SetVertexOffset), and the heat one texture a run of one
-- count, its squares the shape's own and so inside the edge, blended from heatLow (held by one
-- place) to heatHigh (by the most). Insides under the heat map, edges over it.
-- laid.pool: every layer { kind, key (what it draws), look, slot, frame, tex, lines, nt, nl, done,
-- co, k (the scale its lines were set at), used }; laid.want: { layer, slot } shown now, in order
local laid = { pool = {}, want = {}, slots = {}, SPAN = 1.4, use = 0, RANK = { fill = 1, heat = 2, edge = 3, open = 4 } }
function laid.texAt(l, i)
	local t = l.tex[i]
	if not t then
		t = l.frame:CreateTexture(nil, "ARTWORK")
		l.tex[i] = t
	end
	t:Show()
	return t
end
function laid.lineAt(l, i)
	local t = l.lines[i]
	if not t then
		t = l.frame:CreateLine(nil, "OVERLAY")
		l.lines[i] = t
	end
	t:Show()
	return t
end
local function blend(n, top)
	if n == 0 then return unpack(LOOK.heatEmpty) end
	local t = top > 1 and (n - 1) / (top - 1) or 1
	local a, b = LOOK.heatLow, LOOK.heatHigh
	return a[1] + (b[1] - a[1]) * t, a[2] + (b[2] - a[2]) * t, a[3] + (b[3] - a[3]) * t, a[4] + (b[4] - a[4]) * t
end
-- The occupancy drawn (T.Occupancy's counts, never a share without its sample): a square where it was
-- there at some looks by its share of them, in OCC_BINS steps from rarely to always, held to the
-- ground drawn when there is one (the player, 2026-12-04: "sometimes the heat map is outside of the
-- shape"); a square looked at OCC_EMPTY times or more and never holding it faintly grey ("empty",
-- the preview names the count; information only: a plate missing rules nothing out, Places.lua), round the ground drawn (two plates' reach past it: where it is
-- not, beside where it is); one looked at fewer times says nothing and is not drawn. A share is only
-- as sure as its sample: each square where it was is drawn at the weight its looks earn, n / (n +
-- OCC_EMPTY) (half at the player's line for "looked enough", OCC_EMPTY; a 1 of 1 a twelfth of the
-- way, 42 of 72 seven eighths), in the same OCC_BINS steps as the share, so a 1 of 1 never reads as
-- sure as 42 of 72. { step, rows = { [j] = { c0, c1, key, ... } } (key = bin * (top + 1) + weight:
-- bin 0 empty, its weight 0), top = OCC_BINS, most = { there, looks }, empty (its squares), looked
-- (squares looked at) }, kept per answer and ground drawn.
UI.OCC_BINS = 4 -- (UI's field: the main chunk is at Lua's 200 locals)
-- the looks a square needs before its counts are shown (grey) or the guide aims at it
UI.OCC_EMPTY = 10
-- The views and open edges made from an occupancy (a.views, a.open) are kept on the last few answers
-- drawn from (the creature shown, the guide's, the one just left), each of the rest let go: kept on
-- every answer, the creatures browsed in a session held them all (most of 13 MB in the replay, 2026-12-05)
UI.VIEWS_KEPT = 4
UI.viewsOn = {}
function UI.holdViews(a)
	local on = UI.viewsOn
	for i = #on, 1, -1 do
		if on[i] == a then table.remove(on, i) end
	end
	table.insert(on, 1, a)
	while #on > UI.VIEWS_KEPT do
		local gone = table.remove(on)
		gone.views, gone.open = nil, nil
	end
end
function UI.occView(a, d, pace)
	local OCC_BINS, OCC_EMPTY = UI.OCC_BINS, UI.OCC_EMPTY
	UI.holdViews(a)
	a.views = a.views or {}
	local views = a.views -- (a slice later, the answer may have let its views go: this one is still filled)
	local k = d or false
	if views[k] ~= nil then return views[k] or nil end
	local S = a.step
	local margin = 2 * G.REACH
	local box
	if d then
		local b = G.ShapeBox(d)
		box = { b[1] - margin, b[2] - margin, b[3] + margin, b[4] + margin }
	end
	local rows, most, empty, looked, there = {}, nil, 0, 0, 0
	for j, row in pairs(a.looks) do
		local is = {}
		for i in pairs(row) do
			if T.OccAt(a, i, j) > 0 then is[#is + 1] = i end
		end
		table.sort(is)
		local out = {}
		for _, i in ipairs(is) do
			local c1, c2 = T.OccAt(a, i, j)
			local x, y = (i + 0.5) * S, (j + 0.5) * S
			looked = looked + 1
			local bin
			if c2 > 0 then
				if not d or G.InShape(d, x, y) then
					bin = math.max(1, math.ceil(c2 / c1 * OCC_BINS)) * (OCC_BINS + 1)
						+ math.max(1, math.ceil(c1 / (c1 + OCC_EMPTY) * OCC_BINS))
					there = there + 1
					if not most or c2 * most[2] > most[1] * c1 or (c2 * most[2] == most[1] * c1 and c1 > most[2]) then most = { c2, c1 } end
				end
			elseif c1 >= OCC_EMPTY and box and x >= box[1] and x <= box[3] and y >= box[2] and y <= box[4] then
				bin = 0
				empty = empty + 1
			end
			if bin then
				local n = #out
				if n > 0 and out[n] == bin and out[n - 1] == i - 1 then
					out[n - 1] = i
				else
					out[n + 1], out[n + 2], out[n + 3] = i, i, bin
				end
			end
		end
		if #out > 0 then rows[j] = out end
		if pace then pace() end
	end
	local v = (there > 0 or empty > 0) and { step = S, rows = rows, top = OCC_BINS, most = most, empty = empty, there = there, looked = looked } or false
	views[k] = v
	return v or nil
end
-- Where a moving creature's drawn ground may go on unseen (the player, 2026-12-05: the journal is
-- biased to where the player walks, so a shape stopping at the edge of their habits read as "it never
-- goes there"): each side of a square of where it Weakly may be (placed.weak, Places' T.Tiers) whose
-- neighbour across it is ground the journal cannot speak for, looked at fewer than UI.OCC_EMPTY times
-- (the player's line for saying "never"), and ground one can walk (the walking maps' 4 yd cells,
-- C.Ground). Only where it moves: a spot or an area is where its own readings all hold, and they rule
-- out the ground outside it. Drawn as a dotted line half a square outside that
-- side, quieter than its edge (UI.layShapes): the edge is open there, never a filled area (a fill of
-- the never-looked ground beside it, d32a8fb, made the orphan's 3,856 squares read as 6,214, 60% of
-- its sampled squares on walls and cliffs, needed a chosen extent and blinked off at each new
-- occupancy; an open edge has no extent to choose). a: its occupancy; pace as T.Occupancy's, and
-- given (a walking-map tile still being read is asked again after it: unpaced, a tile held by a fight
-- was asked 1,000 times at 50 ms within one frame). { step, sides = { i, j, side, ... }
-- (side 1 west, 2 east, 3 north, 4 south), n, cells = { [fog cell] = true }: the cells of the ground
-- across them, where the guide goes }, nil with none; kept on a per shape.
UI.OPEN = { { -1, 0 }, { 1, 0 }, { 0, -1 }, { 0, 1 } } -- the four sides, west east north south
function UI.openEdge(a, d, map, pace)
	assert(pace, "UI.openEdge asks the walking maps: it needs a pace")
	UI.holdViews(a)
	a.open = a.open or {}
	local open = a.open -- (as occView's views)
	if open[d] ~= nil then return open[d] or nil end
	local m = C.Map(map)
	if not m then return nil end
	local S, enough, W = a.step, UI.OCC_EMPTY, math.ceil(m.w / a.step)
	local ground = {}
	local function walkable(i, j)
		local k = j * W + i
		local g = ground[k]
		while g == nil do
			g = C.Ground(map, (i + 0.5) * S, (j + 0.5) * S, 2)
			if g == nil then pace() end
		end
		ground[k] = g
		return g
	end
	local sides, cells, n = {}, {}, 0
	for j, run in pairs(d.rows) do
		for q = 1, #run, 2 do
			for i = run[q], run[q + 1] do
				for side, dv in ipairs(UI.OPEN) do
					local ni, nj = i + dv[1], j + dv[2]
					local x, y = (ni + 0.5) * S, (nj + 0.5) * S
					if ni >= 0 and nj >= 0 and x < m.w and y < m.h and not G.InShape(d, x, y) then
						if T.OccAt(a, ni, nj) < enough and walkable(ni, nj) then
							sides[#sides + 1], sides[#sides + 2], sides[#sides + 3] = i, j, side
							n = n + 1
							cells[math.floor(y / G.CELL) * m.cols + math.floor(x / G.CELL)] = true
						end
					end
				end
			end
		end
		pace()
	end
	open[d] = n > 0 and { step = S, sides = sides, n = n, cells = cells } or false
	return open[d] or nil
end
C.BookOpenEdge = UI.openEdge -- the replay holds it
-- the heat map's view of occupancy a held to ground d (UI.occView), made in the heat map's slice after
-- the occupancy (made at once, a large map's took a frame of 10 ms, 2026-12-05); nil until made
function UI.heatView(hk, a, d)
	local k = d or false
	local kept = a.views and a.views[k]
	if kept ~= nil then return kept or nil end
	if heatJob then return nil end
	heatJob = { key = "view:" .. hk.npc .. ":" .. hk.map, view = true,
		co = coroutine.create(function() return UI.occView(a, d, pace) end) }
	return nil
end
-- Where the creature shown may be while it moves (Places' T.Tiers), made only for it: the preview's,
-- the Map's and the guide's subject, in the heat map's slice (first: it is what is shown), its tiers
-- kept on its place until a re-solve (its records grew) makes a new place; its shapes' edges and fills
-- made in the same slice. Each mover costs 0.2 to 0.8 s of slices (Orgrimmar's, the real journal), so
-- made in every solve they starved the page's reader in a city (9a88965, reverted, 2026-12-05). True
-- once made (placed.sure and placed.weak then answer), nil while making.
function UI.tiersFor(e, map, placed)
	if not (placed and placed.moved and e and e.npc) then return true end
	if placed.tiers ~= nil then return true end
	if not (heatJob and heatJob.tiers == placed) then
		heatJob = { key = "tiers:" .. e.npc .. ":" .. map, tiers = placed,
			co = coroutine.create(function()
				local m = C.Map(map)
				local t = m and T.Tiers(C.Facts(), map, m, e.npc, placed.movers, pace)
				placed.sure, placed.weak = t and t.sure, t and t.weak
				for _, s in ipairs({ placed.sure or false, placed.weak or false }) do
					if s then
						G.Fill(s, pace)
					end
				end
				placed.tiers = t or false
				placed.drawn, placed.placeAt = nil, nil -- its ground drawn and its words, again with them
				return true
			end) }
	end
	return nil
end
-- the open edge of hk's creature's Weakly ground d (UI.openEdge) from its occupancy a, made in the heat map's
-- slice after it; while a new occupancy's is made, the last made for the same shape stays shown (one
-- made only after each new occupancy blinked off and on as the player walked, d32a8fb); nil until made.
-- The last shown is the shown creature's alone (one a creature, every creature's was kept)
function UI.openFor(hk, a, d)
	if not (a and d) then return nil end
	local key = hk.npc .. ":" .. hk.map
	local kept = a.open and a.open[d]
	if kept ~= nil then
		UI.openShown = { key = key, d = d, v = kept or nil }
		return kept or nil
	end
	if not (heatJob and not heatJob.open) then
		local jk = "open:" .. key
		if not (heatJob and heatJob.key == jk and heatJob.a == a and heatJob.d == d) then
			heatJob = { key = jk, a = a, d = d, open = true,
				co = coroutine.create(function() return UI.openEdge(a, d, hk.map, pace) end) }
		end
	end
	local last = UI.openShown
	return last and last.key == key and last.d == d and last.v or nil
end
-- the layer's lines at k pixels a yard: their thickness, which the frame's scale k widens, set back
function laid.thicken(l, k)
	l.k = k
	local w = (l.kind == "open" and LOOK.edge * 0.75 or LOOK.edge) / k
	for i = 1, l.nl or 0 do l.lines[i]:SetThickness(w) end
end
-- layer l laid (a coroutine's body, pace between its textures): what its kind draws of its key
function laid.lay(l)
	local nt, nl, k = 0, 0, l.k
	if l.kind == "fill" then
		local c = l.look
		for _, z in ipairs(G.Fill(l.key, pace)) do
			local y0, y1, a0, a1, b0, b1 = z[1], z[2], z[3], z[4], z[5], z[6]
			local x0, x1 = math.min(a0, a1), math.max(b0, b1)
			nt = nt + 1
			local t = laid.texAt(l, nt)
			t:SetColorTexture(c[1], c[2], c[3], c[4])
			t:ClearAllPoints()
			t:SetPoint("TOPLEFT", l.frame, "TOPLEFT", x0, -y0)
			t:SetSize(x1 - x0, y1 - y0)
			-- the box's corners moved onto the trapezoid's: 1 top left, 2 bottom left, 3 top right, 4
			-- bottom right
			t:SetVertexOffset(1, a0 - x0, 0)
			t:SetVertexOffset(2, a1 - x0, 0)
			t:SetVertexOffset(3, b0 - x1, 0)
			t:SetVertexOffset(4, b1 - x1, 0)
			pace()
		end
	elseif l.kind == "edge" then
		local c, w = l.look, LOOK.edge / k
		for _, line in ipairs(G.Outline(l.key, pace)) do
			local n = #line / 2
			for q = 1, n do
				local r = q % n + 1
				nl = nl + 1
				local t = laid.lineAt(l, nl)
				t:SetColorTexture(c[1], c[2], c[3], c[4])
				t:SetThickness(w)
				t:SetStartPoint("TOPLEFT", l.frame, line[2 * q - 1], -line[2 * q])
				t:SetEndPoint("TOPLEFT", l.frame, line[2 * r - 1], -line[2 * r])
				pace()
			end
		end
	elseif l.kind == "open" then
		-- a dash half a side long, half a square outside each open side, the roam's edge at half its
		-- strength and thinner
		local S, sd, c, w = l.key.step, l.key.sides, l.look, LOOK.edge * 0.75 / k
		for q = 1, #sd, 3 do
			local i, j, side = sd[q], sd[q + 1], sd[q + 2]
			local x0, y0, x1, y1
			if side <= 2 then
				x0 = side == 1 and (i - 0.5) * S or (i + 1.5) * S
				x1, y0, y1 = x0, (j + 0.25) * S, (j + 0.75) * S
			else
				y0 = side == 3 and (j - 0.5) * S or (j + 1.5) * S
				y1, x0, x1 = y0, (i + 0.25) * S, (i + 0.75) * S
			end
			nl = nl + 1
			local t = laid.lineAt(l, nl)
			t:SetColorTexture(c[1], c[2], c[3], c[4] / 2)
			t:SetThickness(w)
			t:SetStartPoint("TOPLEFT", l.frame, x0, -y0)
			t:SetEndPoint("TOPLEFT", l.frame, x1, -y1)
			pace()
		end
	else
		local heat = l.key
		local S = heat.step
		for j, row in pairs(heat.rows) do
			for q = 1, #row, 3 do
				nt = nt + 1
				local t = laid.texAt(l, nt)
				-- the key's share (its bin) and its sample's weight (occView)
				local key = row[q + 2]
				local r, g, b, al = blend(math.floor(key / (heat.top + 1)), heat.top)
				local w = key % (heat.top + 1)
				t:SetColorTexture(r, g, b, w > 0 and al * w / heat.top or al)
				t:ClearAllPoints()
				t:SetPoint("TOPLEFT", l.frame, "TOPLEFT", row[q] * S, -j * S)
				t:SetSize((row[q + 1] - row[q] + 1) * S, S)
				pace()
			end
		end
	end
	for i = nt + 1, #l.tex do l.tex[i]:Hide() end
	for i = nl + 1, #l.lines do l.lines[i]:Hide() end
	l.nt, l.nl, l.done = nt, nl, true
end
-- what is shown: each wanted layer once laid, else the last laid in its slot (the same thing's), and
-- the counts the window test reads
function laid.show()
	local on, counts = {}, { fills = 0, lines = 0, heats = 0, opens = 0 }
	for _, w in ipairs(laid.want) do
		local l = w.layer
		if l.done then
			laid.slots[w.slot] = l
		else
			l = laid.slots[w.slot]
			if not (l and l.done and l.slot == w.slot) then l = nil end
		end
		if l then on[l] = true end
	end
	local name = { fill = "fills", edge = "lines", open = "opens", heat = "heats" }
	for _, l in ipairs(laid.pool) do
		l.frame:SetShown(on[l] == true)
		l.on = on[l] == true
		if l.on then
			local c = name[l.kind]
			counts[c] = counts[c] + ((l.kind == "edge" or l.kind == "open") and l.nl or l.nt)
		end
	end
	laid.counts = counts
end
-- the layers waiting, laid in the page's slice, first in it (what is shown); true when it laid
function UI.layWork()
	if not (laid.jobs and laid.jobs[1]) then return false end
	local done = false
	while laid.jobs[1] and not spent() do
		local l = laid.jobs[1]
		local t0 = debugprofilestop()
		local ok, err = coroutine.resume(l.co)
		HW = HW or {}
		HW["lay:" .. l.kind] = (HW["lay:" .. l.kind] or 0) + debugprofilestop() - t0
		if not ok then
			l.co, l.key, l.slot = nil, nil, nil
			table.remove(laid.jobs, 1)
			geterrorhandler()(err)
		elseif coroutine.status(l.co) == "dead" then
			l.co = nil
			table.remove(laid.jobs, 1)
			done = true
		end
	end
	if done then laid.show() end
	return true
end
local function sameLook(a, b)
	if a == b then return true end
	if not (a and b) then return false end
	for i = 1, 4 do
		if a[i] ~= b[i] then return false end
	end
	return true
end
function UI.layShapes()
	local f = UI.shownOn
	-- the heat map: its occupancy, held to the ground drawn (occView), and where it moves the edge
	-- open on ground never looked at (UI.openEdge), the heat map on or off
	local occ = E.heatKey and f and heatOf(E.heatKey)
	local heat = UI.heat and occ and UI.heatView(E.heatKey, occ, E.drawn) or nil
	local open = occ and E.weak and UI.openFor(E.heatKey, occ, E.weak) or nil
	laid.shapes, laid.heat, laid.drawn = {}, heat, E.drawn
	local want = {}
	if f then
		for i, sp in ipairs(E.shapes or {}) do
			laid.shapes[i] = sp.shape
			want[#want + 1] = { kind = "fill", key = sp.shape, look = sp.fill, slot = i }
			if sp.edge then want[#want + 1] = { kind = "edge", key = sp.shape, look = sp.edge, slot = i } end
		end
		-- the open edge only on the Map: at the preview's scale its dashes read as noise (the critic, 2026-12-05)
		if open and nav:Top().place.kind == "map" then want[#want + 1] = { kind = "open", key = open, look = LOOK.roamEdge, slot = 0 } end
		if heat then want[#want + 1] = { kind = "heat", key = heat, slot = 0 } end
	end
	-- each wanted layer: the one laid of it, else a layer neither wanted nor standing in for one (the
	-- longest unshown first), else a new one, laid in the page's slice
	local thing = E.thing or ""
	local taken = {}
	for _, w in ipairs(want) do
		w.slot = thing .. ":" .. w.kind .. ":" .. w.slot
		for _, l in ipairs(laid.pool) do
			if l.kind == w.kind and l.key == w.key and sameLook(l.look, w.look) and l.slot == w.slot then w.layer = l break end
		end
		if w.layer then taken[w.layer] = true end
		local old = laid.slots[w.slot]
		if old and old.slot == w.slot then taken[old] = true end
	end
	local k = f and f.CW / f.m.w
	for _, w in ipairs(want) do
		if not w.layer then
			local l
			for _, o in ipairs(laid.pool) do
				if not taken[o] and (not l or o.used < l.used) then l = o end
			end
			if not l then
				l = { frame = WC.ChildFrame("Frame", UI.shapes, true), tex = {}, lines = {}, used = 0 }
				l.frame:SetPoint("TOPLEFT")
				l.frame:SetSize(1, 1)
				laid.pool[#laid.pool + 1] = l
			end
			taken[l] = true
			l.kind, l.key, l.look, l.slot, l.done, l.k = w.kind, w.key, w.look, w.slot, false, k
			l.frame:SetFrameLevel(UI.shapes:GetFrameLevel() + laid.RANK[w.kind])
			l.co = coroutine.create(function() return laid.lay(l) end)
			w.layer = l
		end
		laid.use = laid.use + 1
		w.layer.used = laid.use
	end
	laid.want = want
	-- layers being laid that nothing wants now are dropped
	laid.jobs = {}
	for _, w in ipairs(want) do
		if w.layer.co then laid.jobs[#laid.jobs + 1] = w.layer end
	end
	for _, l in ipairs(laid.pool) do
		if l.co and not l.done and not taken[l] then l.co, l.key, l.slot = nil, nil, nil end
	end
	laid.show()
	if k then UI.scaleShapes(k) end
end
-- the canvas at k pixels a yard: the layers scaled to it; their lines set again once the camera
-- has settled past laid.SPAN from the scale they were set at
function UI.scaleShapes(k)
	UI.shapes:SetScale(k)
	if E.easing then return end
	for _, l in ipairs(laid.pool) do
		if l.on and l.nl and l.nl > 0 and (k / l.k > laid.SPAN or l.k / k > laid.SPAN) then laid.thicken(l, k) end
	end
end
-- the heat map on or off (R3, or the map's Heat button)
function UI.toggleHeat()
	UI.heat = not UI.heat
	UI.drawShown()
end
C.BookShapes = laid -- the window test counts what is drawn
C.BookOccView = function(a, d) return UI.occView(a, d) end -- the replay holds it to the ground drawn

-- the yards box round the player (when on map) and a place's spots, areas apart from its spots and
-- where it may be while it moves (Weakly, which holds Sure)
local function boxOf(map, placed)
	local pmap, px, py = player()
	local x0, y0, x1, y1
	local function take(x, y, r)
		x0, y0 = math.min(x0 or x - r, x - r), math.min(y0 or y - r, y - r)
		x1, y1 = math.max(x1 or x + r, x + r), math.max(y1 or y + r, y + r)
	end
	if pmap == map and px then take(px, py, 10) end
	local function shaped(p)
		local b = G.ShapeBox(p.shape)
		take(b[1], b[2], 0)
		take(b[3], b[4], 0)
	end
	if placed then
		for _, p in ipairs(placed.spots) do take(p.x, p.y, 10) end
		for _, p in ipairs(B.Apart(placed)) do shaped(p) end
		if placed.weak then shaped({ shape = placed.weak }) end
	end
	if not x0 then return nil end
	return { x0, y0, x1, y1 }
end

-- each frame while a framing holds the player: the camera's target follows the player's place as
-- it changes (the page's own redraws come at most every half second, and only when words change:
-- a target moved only then stepped, the camera's ease chasing each step, the player, 2026-12-04);
-- nothing laid again but the framing, nothing done while the player stands still
function E.follow()
	local sub = E.sub
	if not (sub and not sub.whole and UI.mini:IsShown()) or nav:Top().camera then return end
	local pmap, px, py = player()
	if pmap ~= sub.map or not px or (px == E.atX and py == E.atY) then return end
	E.atX, E.atY = px, py
	frame(sub.map, not sub.whole and boxOf(sub.map, sub.placed) or nil)
end
local function drawMap(sub)
	if not (sub and sub.map and C.Map(sub.map)) then return noMap() end
	local box = not sub.whole and boxOf(sub.map, sub.placed) or nil
	if not frame(sub.map, box) then return noMap() end
	E.sub = sub
	E.atX, E.atY = select(2, player())
	UI.mini:Show()
	-- the set's pins, the chosen thing's among them (its lit ones laid over them last): the set's
	-- part the same whichever row is chosen, so a move down the list lays only the lit pins
	E.marks = {}
	for _, it in ipairs(sub.set or {}) do
		if it.e and it.map == sub.map and it.placed then
			for _, p in ipairs(it.placed.spots) do E.marks[#E.marks + 1] = { x = p.x, y = p.y, e = it.e, atlas = entryAtlas(it.e), other = it.placed.claimed } end
		end
	end
	-- the chosen thing: its spots lit pins; where it may stand apart from them its true shape, an
	-- opaque edge round a translucent inside; where it may be while it moves (Places' T.Tiers) the
	-- same in blue, Weakly faint and Sure over it at full strength (never a pin at an area's middle,
	-- where nothing need stand), a moving one's icon at the top of where it is Sure (else Weakly) to be;
	-- the heat map over them when it is on (UI.heat)
	-- (its areas apart from its spots drawn as the one place they make: a creature of a hundred
	-- lives is one edge, not a hundred)
	local placed = sub.placed
	E.shapes, E.heatKey, E.drawn, E.weak = {}, nil, nil, nil
	E.thing = sub.e and keyOf(sub.e) .. ":" .. sub.map
	if placed then UI.tiersFor(sub.e, sub.map, placed) end
	if placed then
		if placed.drawn == nil then prepare(placed) end -- one not from the solver (the Map's ground)
		E.drawn = B.Drawn(placed)
		if placed.apart then
			-- ground other players' records put it on: the same edge and inside at half their strength
			local fill, edge = LOOK.area, LOOK.areaEdge
			if placed.claimed then
				fill = { fill[1], fill[2], fill[3], (fill[4] or 1) / 2 }
				edge = { edge[1], edge[2], edge[3], (edge[4] or 1) / 2 }
			end
			E.shapes[#E.shapes + 1] = { shape = placed.apart, fill = fill, edge = edge }
		end
		-- where it may be while it moves: Weakly faint, Sure over it at full strength, two tiers,
		-- never one outline (the player's approval of the tiers, 2026-12-05)
		if placed.weak then
			-- a Weakly ground wider than one plate's circle (508 squares: the most one reading bounds)
			-- fades by the square root of how much wider, so a district-sized one never carries the eye
			-- (the critic, 2026-12-05: Kolark's filled most of the Valley of Honor) yet is found without
			-- hunting (the next critic: the orphan's read as a near-invisible haze); no edge of its own
			local w = LOOK.weak
			local fade = math.min(1, math.floor(math.pi * ((G.SETTING + T.PLATE) / G.SHAPE) ^ 2) / placed.weak.n) ^ 0.5
			E.shapes[#E.shapes + 1] = { shape = placed.weak, fill = { w[1], w[2], w[3], w[4] * fade } }
			E.weak = placed.weak
		end
		if placed.sure then E.shapes[#E.shapes + 1] = { shape = placed.sure, fill = LOOK.roam, edge = LOOK.roamEdge } end
	end
	if placed and not sub.e then
		for _, p in ipairs(placed.spots) do E.marks[#E.marks + 1] = { x = p.x, y = p.y, atlas = sub.atlas or ART.quest, lit = true } end
	end
	if placed and sub.e then
		for _, p in ipairs(placed.spots) do E.marks[#E.marks + 1] = { x = p.x, y = p.y, e = sub.e, atlas = entryAtlas(sub.e), lit = true, other = placed.claimed } end
		local killed = placed.killed
		for i = 1, killed and #killed.x or 0 do E.marks[#E.marks + 1] = { x = killed.x[i], y = killed.y[i], e = sub.e, atlas = entryAtlas(sub.e), other = true } end
		-- a thing placed by us: where other players saw it too, faint (their records, never its place)
		if not placed.claimed then
			for _, p in ipairs(FX.othersAt(sub.e, sub.map)) do E.marks[#E.marks + 1] = { x = p.x, y = p.y, e = sub.e, atlas = entryAtlas(sub.e), other = true } end
		end
		if #placed.spots == 0 and (placed.sure or placed.weak) then
			local s = placed.sure or placed.weak
			local row = s.rows[s.j0]
			E.marks[#E.marks + 1] = { x = (row[1] + row[2] + 1) * s.step / 2, y = s.j0 * s.step, e = sub.e, atlas = entryAtlas(sub.e), lit = true }
		end
		if sub.e.npc then E.heatKey = { npc = sub.e.npc, map = sub.map } end
	end
	UI.layShapes()
	placeMarks()
	drawArrow()
end

-- the preview's lines: what the subject is, where it stands, what is still unknown ("?"); never its
-- name (the row under the cursor, or the band, says it: under the map it was said again)
local function factLines(it, placed)
	local out = {}
	local e = it and it.e
	local pmap, px, py = player()
	if it and it.tile then
		local f = it.pick.fact and B.FACTS[it.pick.fact]
		if e and it.unchecked then
			local d = B.Distance(it.placed, px, py)
			out[#out + 1] = ("Nearest unchecked: %s%s"):format(nameOf(e), d and (", " .. yards(d)) or "")
			out[#out + 1] = ("? %s"):format(f.check)
		elseif e then
			out[#out + 1] = ("Nearest: %s, %s"):format(nameOf(e), it.right)
		elseif it.right == "unchecked" then
			out[#out + 1] = "None checked here yet"
			out[#out + 1] = ("? %s"):format(f.check)
		else
			out[#out + 1] = it.right == "--" and "None seen yet" or it.right == "elsewhere" and "None seen here" or it.right
		end
		return out
	end
	if it and it.zone then
		out[1] = ("%s seen"):format(it.right)
		if it.mark then out[2] = "? to fill in" end
		return out
	end
	if not e then
		if it and it.why then out[#out + 1] = it.why end
		for _, w in ipairs(it and it.whyLines or {}) do out[#out + 1] = w end
		return out
	end
	if e.unseen then out[#out + 1] = "|cff9d9d9dOthers only|r"
	elseif it.placed and it.placed.claimed then out[#out + 1] = "|cff9d9d9dPlace: others'|r"
	elseif it.map then
		local n = #FX.othersAt(e, it.map)
		if n > 0 then out[#out + 1] = ("|cff9d9d9dOthers: %s|r"):format(plural(n, "place", "places")) end
	end
	local about = says(e, B.Word(e))
	if about ~= "" then out[#out + 1] = about end
	local when, on = FX.during(e)
	if when then out[#out + 1] = ("Seen only during %s, %s"):format(when, on and "on now" or "not on now") end
	if it.why then out[#out + 1] = it.why end
	if it.map and it.map == pmap then
		UI.previewWhere = not it.pending and whereWords(it.placed, px, py, true, true) or nil
		out[#out + 1] = it.pending and "Finding where it stands" or UI.previewWhere
	elseif it.map then
		out[#out + 1] = ("In %s"):format(zoneName(it.map))
	else
		out[#out + 1] = "Its place was never recorded"
	end
	if e.npc then
		local reaction = REACTION[e.reaction or 0]
		out[#out + 1] = join({ reaction and (reaction:sub(1, 1):upper() .. reaction:sub(2)) or nil, levels(e) }, ", ")
		if e.kills > 0 then out[#out + 1] = ("Killed %s"):format(plural(e.kills, "time", "times")) end
		local worth, skin, coin = M.killWorth(e.npc)
		if worth then
			out[#out + 1] = ("A kill is worth %s"):format(money(worth))
			if skin > 0 then out[#out + 1] = ("of that, skinning %s"):format(money(skin)) end
			if coin > 0 then out[#out + 1] = ("Coin %s a kill"):format(money(coin)) end
		end
	end
	if UI.heat and e.npc and it.map then
		local a = heats[e.npc .. ":" .. it.map]
		local v = a and a.views and a.views[placed and placed.drawn or false] or nil
		if v then
			if v.most then
				out[#out + 1] = ("Heat: there at most %d of %d looks at one spot"):format(v.most[1], v.most[2])
			end
			if v.empty > 0 then
				out[#out + 1] = ("Grey: %s looked at %d+ times, never there"):format(plural(v.empty, "spot", "spots"), UI.OCC_EMPTY)
			end
		elseif a == nil then
			out[#out + 1] = "Heat: counting where it was looked for"
		else
			out[#out + 1] = "Heat: its ground never looked at with Harvest mode's settings"
		end
	end
	for _, td in ipairs(it.todoWords or {}) do out[#out + 1] = ("? %s"):format(td.words) end
	if not it.todoWords then
		for _, g in ipairs(gapsOf(e)) do out[#out + 1] = ("? %s"):format(g.words) end
	end
	return out
end

-- the preview for the cursor's item: the nearest thing with a place reading outward from the
-- cursor (the design, section 6): the row's thing, else the page's thing, else the page's zone
-- the item the preview is about: the Chart's, the row's (an item row), else the page's (an item's)
function UI.previewItem(it, top)
	if top.place.kind == "chart" then return top.place.item end
	if it and it.e then return nil end
	if it and (it.item or (it.link and it.link.item)) then return it.item or it.link.item end
	if top.place.kind == "thing" then return tonumber(top.place.key:match("^item:(%d+)$")) end
end
UI.CHART_RANGES = { { 86400, "a day" }, { 7 * 86400, "a week" }, { 14 * 86400, "14 days" }, { 30 * 86400, "a month" }, { nil, "all" } }
function UI.readWords(r)
	if r.live then return ("Listing buyout at %s: %s"):format(date("%b %d, %H:%M:%S", r.t) or "", money(r.low)) end
	return ("%s    cheapest %s    %s"):format(date("%b %d, %H:%M", r.t) or "", money(r.low),
		r.gone > 0 and ("%d left by then"):format(r.gone) or "none seen leaving")
end
function UI.readTip(owner, r)
	if not r then
		if GameTooltip:IsOwned(owner) then GameTooltip:Hide() end
		return
	end
	GameTooltip:SetOwner(owner, "ANCHOR_CURSOR")
	GameTooltip:SetText(UI.readWords(r))
	GameTooltip:Show()
end
-- the Chart's band: the read under its cursor, then the range's statistics
function UI.chartLines(ent, f)
	local out = {}
	local priced = {}
	for _, r in ipairs(f.reads) do if r.low then priced[#priced + 1] = r end end
	ent.read = math.max(1, math.min(ent.read or #priced, #priced))
	local r = not WC.Mouse() and priced[ent.read]
	if r then out[#out + 1] = UI.readWords(r) end
	local span = UI.CHART_RANGES[ent.range or 3]
	local from = span[1] and time() - span[1] or 0
	local lows = {}
	for _, x in ipairs(priced) do if not x.live and x.t >= from then lows[#lows + 1] = x.low end end
	table.sort(lows)
	if #lows > 0 then
		out[#out + 1] = ("%s: middle %s    low %s    high %s    %s"):format(span[2], money(lows[math.floor((#lows - 1) / 2) + 1]), money(lows[1]),
			money(lows[#lows]), plural(#lows, "read", "reads"))
	end
	return out, r
end
-- Under Home's map, the zone's facts (the player's pick of three: the mock's): how much of it is
-- walked, with its bar, then what Home counted there (FX.homeFacts); values on one edge. The
-- walked share is of the cells with ground to walk, counted again only when the map's clear
-- cells change. map nil hides them.
function UI.zoneFacts(map, y)
	local rows = {}
	local m = map and C.Map(map)
	if m then
		local memo = UI.zoneWalked
		if not (memo and memo.map == map and memo.stamp == C.ClearStamp(map)) then
			local walked, off = 0, 0
			for _ in pairs(C.Whole(map)) do walked = walked + 1 end
			for _ in pairs(C.Off(map)) do off = off + 1 end
			memo = { map = map, stamp = C.ClearStamp(map), share = walked / math.max(1, m.cols * m.rows - off) }
			UI.zoneWalked = memo
		end
		rows[1] = { "Walked", ("%d%%"):format(math.floor(memo.share * 100 + 0.5)), memo.share }
		for _, f in ipairs(map == player() and FX.homeFacts or {}) do rows[#rows + 1] = f end
	end
	UI.factRows(rows, y)
end
-- Measure label and value in their own font before placing either. Give a
-- pair that cannot share a line the whole width, label first.
function UI.factSize(r, room)
	local lw, vw = UI.measureText("caption", r[1], 0), UI.measureText("caption", r[2], 0)
	r.labelW, r.valueW = math.min(room, lw), math.min(room, vw)
	local lh = UI.measureText("caption", r[1], room)
	r.below = lw > 0 and vw > 0 and lw + 5 + vw > room and lh + 2 or 0
	r.high = math.max(14, lh, r.below + UI.measureText("caption", r[2], room))
end
-- the preview's facts as rows, a label at the left and its value at the right edge (a third thing
-- in a row: a share, drawn as a bar under it); -> where they end. One set of rows, laid again at
-- every draw, the rows no longer wanted hidden.
function UI.factRows(rows, y)
	UI.zoneRows = UI.zoneRows or {}
	-- a table, as every list and table of ours (Style.Band's rule): the rows in a container, their
	-- words in from its frame, every other row banded inside it
	local PADX, AIR = 8, 5
	local W = UI.preview:GetWidth() - 8
	local room = math.max(1, W - 2 * PADX)
	local foot, keep = y - 2, 0
	local cue = rows.more and { rows.more, "" }
	if cue then UI.factSize(cue, room) end
	for i, r in ipairs(rows) do
		UI.factSize(r, room)
		foot = foot - (r.high + 2 * AIR + (r[3] and 18 or 0))
		if cue then
			local remaining = UI.preview:GetHeight() + foot - 2
			if remaining < 0 then
				for j = #rows, keep + 1, -1 do rows[j] = nil end
				rows[#rows + 1] = cue
				break
			end
			if r[2] ~= "" and remaining >= cue.high + 2 * AIR then keep = i end
		end
	end
	local bar = false
	local top = y
	UI.factBox = UI.factBox or S.Container(UI.preview)
	if #rows > 0 then y = y - 2 end
	for i = 1, math.max(#rows, #UI.zoneRows) do
		local r, f = rows[i], UI.zoneRows[i]
		if r and not f then
			f = { label = UI.preview:CreateFontString(nil, "OVERLAY", S.FONT.caption), value = UI.preview:CreateFontString(nil, "OVERLAY", S.FONT.caption),
				band = S.Band(UI.preview) }
			f.label:SetJustifyH("LEFT")
			f.value:SetJustifyH("RIGHT")
			UI.zoneRows[i] = f
		end
		if r then
			local rowTop = y
			y = y - AIR
			f.label:SetText(r[1])
			f.value:SetText(r[2])
			f.label:ClearAllPoints()
			f.label:SetPoint("TOPLEFT", UI.preview, "TOPLEFT", 4 + PADX, y)
			f.value:ClearAllPoints()
			f.label:SetWidth(r.labelW)
			f.value:SetWidth(r.valueW)
			f.value:SetPoint("TOPRIGHT", UI.preview, "TOPLEFT", 4 + W - PADX, y - r.below)
			f.label:Show()
			f.value:Show()
			y = y - r.high
			if r[3] then
				bar = true
				UI.walkBar:SetHeight(12)
				UI.walkBar:ClearAllPoints()
				UI.walkBar:SetPoint("TOPLEFT", UI.preview, "TOPLEFT", 4 + PADX, y - 4)
				UI.walkBar:SetWidth(W - 2 * PADX)
				UI.walkBar:Set(r[3] * 100, 100, "")
				y = y - 18
			end
			y = y - AIR
			f.band:ClearAllPoints()
			f.band:SetPoint("TOPLEFT", UI.preview, "TOPLEFT", 5, rowTop)
			f.band:SetSize(W - 2, rowTop - y)
			f.band:SetShown(i % 2 == 0)
		elseif f then
			f.label:Hide()
			f.value:Hide()
			f.band:Hide()
		end
	end
	if #rows > 0 then
		UI.factBox:Set(4, top, W, top - y + 2)
		y = y - 6
	else
		UI.factBox:Hide()
	end
	UI.walkBar:SetShown(bar)
	return y
end

-- Only the active input owns the row lamp and its preview.
function UI.litStop()
	if WC.Mouse() then return UI.hoverAt end
	return UI.sel
end
local function previewContents()
	UI.previewSubject = nil
	local it = UI.items[UI.stops[UI.litStop()] or 0]
	local top = nav:Top()
	-- Preview the same recipe from its profession, search, or an item's recipe links.
	local spell = it and it.go and it.go.key and tonumber(it.go.key:match("^recipe:(%d+)$"))
	if spell then
		noMap()
		UI.chart:Hide()
		UI.chartShown, UI.previewChartable = nil, false
		if UI.previewRule then UI.previewRule:Hide() end
		for _, f in ipairs(UI.facts) do f:Hide() end
		local rows = { { it.name, R.SkillLineName(C.ProfessionSpells[spell]) or "Recipe" }, more = "Open recipe for full details" }
		for _, section in ipairs(M.recipeSections(spell)) do
			rows[#rows + 1] = { "|cffffd100" .. section.label .. "|r", "" }
			for _, r in ipairs(section.rows) do rows[#rows + 1] = { r.name, r.right } end
		end
		UI.factRows(rows, -4)
		return
	end
	if top.place.kind == "chart" then MK.priceVisit(top) end
	local item = WC.Market and UI.previewItem(it, top)
	local q = MK.visit
	if not (q and q.ent == top and q.id == item) then q = nil end
	local f = item and MK.facts(top.place.house or (q and q.house) or MK.house(), item, true)
	if q and f then WC.ChartQuote(f.reads, q.look, q.house, item) end
	local showPrices = q ~= nil
	for _, r in ipairs(f and f.reads or {}) do if r.low then showPrices = true break end end
	UI.previewChartable = showPrices and top.place.kind == "thing"
	local fullChart = top.place.kind == "chart"
	if fullChart or (showPrices and not UI.previewMap) then
		noMap()
		-- under the chart: the item's price facts as rows, then the row's own words (a bag item's
		-- count and worth); on the Chart level, the read under the cursor
		local lines, cursor, rows = {}, nil, {}
		if fullChart then
			lines, cursor = UI.chartLines(top, f or { reads = {} })
			if WC.Mouse() then
				UI.chartFilters(top)
			end
		else
			rows = MK.priceRows(f, q)
			for _, l in ipairs(it and not it.e and it.whyLines or {}) do lines[#lines + 1] = l end
		end
		if q then table.insert(lines, 1, MK.quoteLabel(q) .. ": " .. MK.quoteWords(q)) end
		UI.chart:Show()
		local span = UI.CHART_RANGES[fullChart and (top.range or 3) or 3]
		UI.chart:Inspect(WC.Mouse() and UI.readTip or nil)
		UI.chart:Plot(f and f.reads or {}, nil, cursor, span[1], nil, UI.chartShown == top.place.id)
		UI.chartShown = top.place.id
		local y = UI.factRows(rows, -(UI.chart:GetHeight() + 8 + (fullChart and WC.Mouse() and 32 or 0)))
		for i = 1, 8 do
			local fs = UI.facts[i]
			if lines[i] then
				-- the thing's name, in gold, is the preview's heading: Body; its lines Small
				fs:SetFontObject(lines[i]:find("^|cffffd100") and S.FONT.row or S.FONT.caption)
				fs:SetText(lines[i])
				fs:ClearAllPoints()
				fs:SetPoint("TOPLEFT", UI.preview, "TOPLEFT", 4, y)
				fs:SetWidth(UI.preview:GetWidth() - 8)
				fs:Show()
				y = y - math.floor(fs:GetStringHeight() + 4)
			else
				fs:Hide()
			end
		end
		return
	end
	UI.chart:Hide()
	UI.chartShown = nil
	local sub
	if it and it.e and it.map then
		sub = { e = it.e, map = it.map, placed = it.placed or placeOf(it.e, it.map), set = UI.items }
	elseif it and it.map and it.placed then
		-- a place of no thing (where a quest's objective ticked): its spots, marked with the row's art
		sub = { map = it.map, placed = it.placed, atlas = it.atlas, set = UI.items }
	elseif it and it.zone then
		sub = { map = it.zone, whole = true }
	elseif top.place.kind == "thing" then
		local e = M.thingOf(top.place.key)
		local at = e and (e.maps[player() or 0] and player() or lastMap(e))
		if e and at then sub = { e = e, map = at, placed = placeOf(e, at) } end
		-- A map-only record is a fallback, not a point to frame in preference
		-- to a later placed source. The active row above still owns its preview.
		if not e then
			for _, x in ipairs(UI.items) do
				if x.e and x.map then
					local placed = x.placed or placeOf(x.e, x.map)
					if B.Place(placed) then
						sub = { e = x.e, map = x.map, placed = placed, set = UI.items }
						break
					end
					sub = sub or { e = x.e, map = x.map, set = UI.items }
				end
			end
		end
	end
	if not sub and top.place.kind == "list" and top.place.set == "zone" and type(top.place.arg) == "number" then
		sub = { map = top.place.arg, whole = true, set = UI.items }
	end
	if not sub then sub = { map = player(), set = UI.items, overview = true } end
	if not sub.overview or top.place.kind == "home" or top.place.set == "nearby" then UI.previewSubject = sub end
	local lines
	if top.place.kind == "home" and not (it and it.e) then
		-- Home's picture names what it shows (the place), never the row's own words ("Find anything")
		lines = { ("|cffffd100%s|r"):format(zoneName(sub.map) or "") }
	else
		lines = factLines(it or (top.place.kind == "thing" and { e = M.thingOf(top.place.key), map = sub and sub.map, placed = sub and sub.placed }) or nil, sub.placed)
	end
	-- Frame the map once, inside the space left by the actual caption lines.
	-- The list and the preview commands are anchored to the panes, not the map.
	local room = UI.preview:GetHeight() - 8
	for i = 1, math.min(#UI.facts, #lines) do
		local face = lines[i]:find("^|cffffd100") and "row" or "caption"
		room = room - UI.measureText(face, lines[i], math.max(1, UI.preview:GetWidth() - 8)) - 4
	end
	if UI.mapMax then UI.mini:SetHeight(math.min(UI.mapMax, math.max(1, room))) end
	if top.place.kind == "home" and not UI.homeRoom then noMap() else drawMap(sub) end
	local y = -(UI.mini:IsShown() and UI.mini:GetHeight() + 8 or 4)
	for i = 1, 8 do
		local f = UI.facts[i]
		local line = lines[i]
		if line then
			-- the thing's name, in gold, is the preview's heading: Body; its lines Small
			f:SetFontObject(line:find("^|cffffd100") and S.FONT.row or S.FONT.caption)
			f:SetText(line)
			f:ClearAllPoints()
			f:SetPoint("TOPLEFT", UI.preview, "TOPLEFT", 4, y)
			f:SetWidth(UI.preview:GetWidth() - 8)
			f:Show()
			y = y - math.floor(f:GetStringHeight() + 4)
		else
			f:Hide()
		end
	end
	if not UI.previewRule then
		UI.previewRule = UI.preview:CreateTexture(nil, "ARTWORK")
		UI.previewRule:SetHeight(1)
		local c = S.BRONZE
		UI.previewRule:SetColorTexture(c[1], c[2], c[3], 0.6)
	end
	UI.previewRule:ClearAllPoints()
	-- the place's name stands midway between the map's foot and this rule, by its body (measured
	-- on the window: with the rule 6 under the lines' foot the name stood 1.5 px high)
	UI.previewRule:SetPoint("TOPLEFT", UI.preview, "TOPLEFT", 4, y - 3)
	UI.previewRule:SetPoint("TOPRIGHT", UI.preview, "TOPRIGHT", -4, y - 3)
	UI.previewRule:SetShown(top.place.kind == "home")
	UI.zoneFacts(top.place.kind == "home" and not (it and it.e) and sub.map, y - 14)
end
local function drawPreview()
	previewContents()
	UI.updatePreviewTools()
end
-- the picture shown drawn again: the Map's, else the preview
function UI.drawShown()
	if nav:Top().place.kind == "map" then UI.drawMapPlace(nav:Top()) else drawPreview() end
end

-- The Map (the design, 9.5): the set of the place it was opened from, drawn on the ground across
-- the page, a two-line band at its foot about the thing chosen; the same cursor (by identity, the
-- place it came from left on what was chosen here); the unwalked ground under its fog (Grid's
-- G.Fog over Checklist's cells: walked is seen whole, C.Whole; no ground none, C.Off). The d-pad
-- steps to the nearest thing in that direction, cross opens its page, triangle goes to the nearest
-- unwalked ground (its band says so, square aims there, let go once it is walked); the mouse's
-- wheel zooms at the pointer; dragging moves the canvas; clicking a drawn pin opens its record.
local FOG_VERSION = 1 -- tools/make_fog_art.py's VERSION
local FOG_ART = [[Interface\AddOns\Harvest_Checklist\Art\Fog-]]
local FOG_FILE = { edgeX = "Edge", edgeY = "Edge", mitre = "Mitre", round = "Round" }
local fogs = {}
-- how many of fogs may be shown: the pieces past those laid now are hidden up to it, never the
-- whole pool again (every draw of a list, the fog off, walked the thousands of a map laid once)
UI.fogShown = 0
-- a thing of the set's place on map: { x, y } yards (its first spot, else area, else patch)
local function centreOf(it, map)
	local p = it.e and it.map == map and it.placed
	return p and B.Middle(p) or nil
end
function UI.mapStops(ent)
	local out = {}
	for _, it in ipairs(UI.items) do
		if it.e and centreOf(it, ent.place.map) then out[#out + 1] = it end
	end
	return out
end
-- the fog over the map's unwalked cells, at the framing shown (drawn again when its scale changed)
-- The fog is laid at one scale over the cells in view and a third of a view round them, and while its
-- map's ground walked is as laid (C.ClearStamp), the camera within UI.FOG_SPAN of that scale and the
-- view inside what was laid, it is only scaled (UI.fog:SetScale), never laid again (each frame of a
-- zoom, and each step on the Map, laid it anew, 2026-12-04). Laying it is spread: the view's rows
-- from its middle out, then the margin round them, a few milliseconds a frame (UI.fogMore; the whole
-- at once made the Map's push 8 to 10 ms on the real journal, 5 of them the fog).
UI.FOG_SPAN = 1.4
UI.FOG_VIEW_MS = 3 -- the view's share of the frame that pushes the Map
UI.fogLaid = {}
-- one row's pieces from column c0 to c1, after the n laid (UI.fogCtx: the map and the scale laid at)
function UI.fogRow(row, c0, c1)
	local x = UI.fogCtx
	G.Fog(x.m, x.clear, row, c0, c1, function(half, a, b, kind, right)
		local n = x.n + 1
		x.n = n
		local t = fogs[n]
		if not t then
			t = UI.fog:CreateTexture(nil, "ARTWORK")
			fogs[n] = t
		end
		t:Show()
		if n > UI.fogShown then UI.fogShown = n end
		-- its art, corners and colour set only when they differ from what it holds (the fog is
		-- laid again as the camera moves on: most pieces keep their look)
		local look = kind .. (half == 1 and "1" or "0") .. (right and "r" or "l")
		if t.look ~= look then
			t.look = look
			if kind == "solid" then
				t:SetColorTexture(1, 1, 1, 1)
				t:SetTexCoord(0, 1, 0, 1)
			else
				t:SetTexture(FOG_ART .. FOG_FILE[kind] .. "-" .. FOG_VERSION, "CLAMP", "CLAMP", "LINEAR")
				local t0 = half == 1 and 1 or 0
				if kind == "edgeY" then t:SetTexCoord(t0, 0, 1 - t0, 0, t0, 1, 1 - t0, 1)
				else
					local l = right and 1 or 0
					t:SetTexCoord(l, 1 - l, t0, 1 - t0)
				end
			end
			t:SetVertexColor(unpack(C.MapArt.LOOK.fog))
		end
		local top = row * x.ch + half * x.ch / 2
		t:ClearAllPoints()
		t:SetPoint("TOPLEFT", UI.fog, "TOPLEFT", a * x.cw / 2, -top)
		t:SetPoint("BOTTOMRIGHT", UI.fog, "TOPLEFT", math.min((b + 1) * x.cw / 2, x.CW), -math.min(top + x.ch / 2, x.CH))
	end)
end
-- the rows still to lay (UI.fogCtx.left: { row, c0, c1 } each), ms of them at once (the view's), else
-- in the background's slice; the laid bounds grown to the whole once none is left
function UI.fogMore(ms)
	local x = UI.fogCtx
	if not (x and x.left) then return end
	local t0 = debugprofilestop()
	while x.at <= #x.left and (ms and debugprofilestop() - t0 < ms or not ms and not spent()) do
		local seg = x.left[x.at]
		x.at = x.at + 1
		UI.fogRow(seg[1], seg[2], seg[3])
	end
	if x.at > #x.left then x.left = nil end
end
function UI.drawFog()
	local f, map = UI.shownOn, UI.fogMap
	local m = map and C.Map(map)
	local n = 0
	if f and m and f.map == map then
		local s = G.CELL
		local cw, ch = s / m.w * f.CW, s / m.h * f.CH
		-- the cells in view (the canvas's part the view shows)
		local vx, vy, vw, vh = -(UI.ox or 0), -(UI.oy or 0), UI.mini:GetWidth(), UI.mini:GetHeight()
		local c0, c1 = math.max(0, math.floor(vx / cw)), math.min(m.cols - 1, math.floor((vx + vw) / cw))
		local r0, r1 = math.max(0, math.floor(vy / ch)), math.min(m.rows - 1, math.floor((vy + vh) / ch))
		local L = UI.fogLaid
		local kb = f.CW / m.w
		local stamp = C.ClearStamp(map)
		if L.map == map and L.stamp == stamp and L.kb and (E.easing or kb / L.kb < UI.FOG_SPAN and L.kb / kb < UI.FOG_SPAN)
			and c0 >= L.c0 and c1 <= L.c1 and r0 >= L.r0 and r1 <= L.r1 then
			UI.fog:SetScale(kb / L.kb)
			return
		end
		UI.fog:SetScale(1)
		local mc, mr = math.ceil(vw / cw / 3), math.ceil(vh / ch / 3)
		local C0, C1 = math.max(0, c0 - mc), math.min(m.cols - 1, c1 + mc)
		local R0, R1 = math.max(0, r0 - mr), math.min(m.rows - 1, r1 + mr)
		-- what is laid: the view's cells now, its margin in the frames after (UI.fogMore), counted laid
		-- from now (the camera's first moves inside it only scale it: laying the whole again for a
		-- margin a frame away made each frame of an ease cost the push again)
		L.map, L.stamp, L.kb, L.c0, L.c1, L.r0, L.r1 = map, stamp, kb, C0, C1, R0, R1
		local x = { m = m, clear = C.Clear(map), cw = cw, ch = ch, CW = f.CW, CH = f.CH, n = 0, left = {}, at = 1 }
		UI.fogCtx = x
		-- the view's rows first, from its middle out, then the margin: as many as UI.FOG_VIEW_MS of this
		-- frame holds now, the rest in the background's slice after (cells of REACH / sqrt 2, three times the
		-- old count, made laying the whole view 8 ms of the Map's push on the real journal)
		local mid = math.floor((r0 + r1) / 2)
		for k = 0, 2 * (r1 - r0) do
			local row = k % 2 == 0 and mid + k / 2 or mid - (k + 1) / 2
			if row >= r0 and row <= r1 then x.left[#x.left + 1] = { row, c0, c1 } end
		end
		for row = R0, R1 do
			if row < r0 or row > r1 then x.left[#x.left + 1] = { row, C0, C1 }
			else
				if C0 < c0 then x.left[#x.left + 1] = { row, C0, c0 - 1 } end
				if C1 > c1 then x.left[#x.left + 1] = { row, c1 + 1, C1 } end
			end
		end
		UI.fogMore(UI.FOG_VIEW_MS)
		n = x.n
	else
		UI.fogCtx = nil
	end
	for i = n + 1, UI.fogShown do fogs[i]:Hide() end
	UI.fogShown = n
	if n == 0 and not (UI.fogCtx and UI.fogCtx.left and #UI.fogCtx.left > 0) then UI.fogLaid.map = nil end
end
-- the Map drawn: the chosen thing (or ground) framed with the player, every thing of the set a pin,
-- the chosen lit, the fog, the band
function UI.drawMapPlace(ent)
	local map = ent.place.map
	C.Walk(map)
	local stops = UI.mapStops(ent)
	local subject = ent.place.subject
	if subject and subject.e then
		local found
		for _, it in ipairs(stops) do if keyOf(it.e) == keyOf(subject.e) then found = it break end end
		if not found then stops[#stops + 1] = subject; found = subject end
		if not ent.cursor then ent.cursor = found.key end
	end
	UI.mapSet = stops
	local chosen, ground
	if ent.cursor and ent.cursor:find("^ground:") then
		local cell = tonumber(ent.cursor:match("^ground:(%d+)$"))
		local m = C.Map(map)
		if cell and m then ground = { cell = cell, x = (cell % m.cols + 0.5) * G.CELL, y = (math.floor(cell / m.cols) + 0.5) * G.CELL } end
	end
	if not ground then
		for _, it in ipairs(stops) do if it.key == ent.cursor then chosen = it end end
		if not ent.place.fromPointer then chosen = chosen or stops[1] end
		ent.cursor = chosen and chosen.key or nil
		if ent.place.from and chosen then ent.place.from.cursor = chosen.key end
	end
	UI.mapChosen, UI.mapGround = chosen, ground
	UI.fogMap = C.Map(map) and map or nil
	local sub = chosen and { e = chosen.e, map = map, placed = chosen.placed, set = stops }
		or { map = map, set = stops, placed = ground and { spots = {}, areas = { { x = ground.x, y = ground.y,
			shape = G.BoxShape(ground.x - G.CELL / 2, ground.y - G.CELL / 2, ground.x + G.CELL / 2, ground.y + G.CELL / 2) } } } or nil }
	if not chosen and not ground and subject then sub.placed = subject.placed end
	drawMap(sub)
	UI.drawFog()
	UI.mapTools:SetShown(WC.Mouse())
	if WC.Mouse() and UI.mini:IsMouseOver() and not UI.mini:GetScript("OnUpdate") then
		UI.mini:GetScript("OnEnter")(UI.mini)
	end
	UI.updateMapGuide()
	UI.mapHeat:SetShown(E.heatKey ~= nil)
	UI.mapHeat:SetLabel(UI.heat and "Hide heat" or "Show heat", "Show heat")
	local lines
	if ground then
		local _, px, py = player()
		local d = px and math.sqrt((px - ground.x) ^ 2 + (py - ground.y) ^ 2)
		lines = { "|cffffd100Ground never walked|r", d and ("%s from you; walk it with Harvest mode on (every nameplate, off the screen too)"):format(yards(d)) or "Walk it with Harvest mode on (every nameplate, off the screen too)" }
	elseif chosen then
		local all = factLines(chosen, sub.placed)
		lines = { join({ all[1], all[2] }, "  "), join({ all[3], all[#all] ~= all[3] and all[#all] or nil }, "  ") }
	else
		lines = { ent.place.fromPointer and (zoneName(map) or "Map") or "None here" }
	end
	for i = 1, 8 do
		local f = UI.facts[i]
		if lines[i] then
			-- the thing's name, in gold, is the preview's heading: Body; its lines Small
			f:SetFontObject(lines[i]:find("^|cffffd100") and S.FONT.row or S.FONT.caption)
			f:SetText(lines[i])
			f:ClearAllPoints()
			f:SetPoint("TOPLEFT", UI.mini, "BOTTOMLEFT", 4, -4 - (i - 1) * 16)
			f:SetWidth(UI.mini:GetWidth() - 8)
			f:Show()
		else
			f:Hide()
		end
	end
end
-- the d-pad on the Map: the nearest thing of the set in that direction (within 60 degrees of it)
function UI.mapMove(dx, dy)
	local ent = nav:Top()
	local map = ent.place.map
	local from = UI.mapChosen and centreOf(UI.mapChosen, map) or UI.mapGround
	if not from then
		local _, px, py = player()
		from = px and { x = px, y = py }
	end
	if not from then return end
	local best, bd
	for _, it in ipairs(UI.mapSet or {}) do
		local c = centreOf(it, map)
		if c and it ~= UI.mapChosen then
			local vx, vy = c.x - from.x, c.y - from.y
			local d = math.sqrt(vx * vx + vy * vy)
			if d > 0 and (vx * dx + vy * dy) / d >= 0.5 and (not bd or d < bd) then best, bd = it, d end
		end
	end
	if best then
		ent.camera = nil
		ent.cursor = best.key
		if ent.place.from then ent.place.from.cursor = best.key end
		UI.drawMapPlace(ent)
	end
end
-- triangle on the Map: the nearest unwalked ground from the player (else the chosen thing)
function UI.mapUnwalked()
	local ent = nav:Top()
	local map = ent.place.map
	local m = C.Map(map)
	if not (m and C.Ready()) then return end
	local _, px, py = player()
	local from = px and { x = px, y = py } or (UI.mapChosen and centreOf(UI.mapChosen, map))
	if not from then return end
	local e = G.Nearest(m, C.Clear(map), from.x, from.y, 1)[1]
	if not e then return end
	ent.camera = nil
	ent.cursor = "ground:" .. (e.row * m.cols + e.col)
	UI.drawMapPlace(ent)
end
-- Mouse coordinates and hit rectangles use the same clipped viewport and art scale as placeMarks.
local MP = {}
function MP.point()
	local v = UI.view
	local l, t = v:GetLeft(), v:GetTop()
	if not (l and t) then return end
	local x, y = GetCursorPosition()
	local scale = v:GetEffectiveScale()
	return x / scale - l, t - y / scale
end
function MP.hits(x, y)
	local f, hits, at = UI.shownOn, {}, {}
	if not (f and x and x >= 0 and y >= 0 and x <= UI.mini:GetWidth() and y <= UI.mini:GetHeight()) then return hits end
	for i, k in ipairs(E.marks) do
		if k.e and k.size and UI.pinShown[i] and math.abs(x - UI.ox - k.x * f.CW / f.m.w) <= k.size / 2
			and math.abs(y - UI.oy - k.y * f.CH / f.m.h) <= k.size / 2 then
			local id = keyOf(k.e)
			if not at[id] then
				at[id] = { id = id, name = nameOf(k.e), pins = {} }
				hits[#hits + 1] = at[id]
			end
			table.insert(at[id].pins, i)
		end
	end
	table.sort(hits, function(a, b) return a.id < b.id end)
	return hits
end
function MP.same(a, b)
	if not a or not b or #a ~= #b then return false end
	for i = 1, #a do if a[i].id ~= b[i].id then return false end end
	return true
end
function MP.clear()
	for _, h in ipairs(MP.over or {}) do
		for _, i in ipairs(h.pins) do pins[i]:SetBlendMode("BLEND"); pins[i]:SetVertexColor(1, 1, 1) end
	end
	MP.over, MP.x = nil, nil
	if GameTooltip:IsOwned(UI.mini) then GameTooltip:Hide() end
end
function MP.hover(x, y)
	local f = UI.shownOn
	if not f then return MP.clear() end
	if MP.x == x and MP.y == y and MP.ox == UI.ox and MP.oy == UI.oy and MP.cw == f.CW and MP.marks == E.marks then return end
	MP.clear()
	MP.x, MP.y, MP.ox, MP.oy, MP.cw, MP.marks = x, y, UI.ox, UI.oy, f.CW, E.marks
	local hits = MP.hits(x, y)
	MP.over = hits
	if MP.down and not MP.same(MP.down, hits) then MP.down = nil end
	if #hits == 0 then return end
	GameTooltip:SetOwner(UI.mini, "ANCHOR_CURSOR")
	for _, h in ipairs(hits) do
		for _, i in ipairs(h.pins) do
			pins[i]:SetBlendMode(MP.down and "BLEND" or "ADD")
			local light = MP.down and 0.65 or 1
			pins[i]:SetVertexColor(light, light, light)
		end
		GameTooltip:AddLine(h.name)
	end
	GameTooltip:Show()
end
function MP.open(ent, id)
	if nav:Top() ~= ent then return end
	for _, it in ipairs(UI.mapSet or {}) do
		if it.e and keyOf(it.e) == id then
			ent.cursor = it.key
			if ent.place.from then ent.place.from.cursor = it.key end
			UI.push(P.thing(id))
			return
		end
	end
end
function MP.click(ent, hits)
	if #hits == 1 then return MP.open(ent, hits[1].id) end
	if #hits > 1 then
		MenuUtil.CreateContextMenu(UI.mini, function(_, root)
			local counts = {}
			for _, h in ipairs(hits) do counts[h.name] = (counts[h.name] or 0) + 1 end
			for _, h in ipairs(hits) do
				local label = h.name
				if counts[label] > 1 then label = ("%s (%s)"):format(label, h.id) end
				root:CreateButton(label, function() MP.open(ent, h.id) end)
			end
		end)
	end
end
-- Keep the world point (wx, wy) under the viewport point (x, y); only map edges constrain it.
-- Move the existing canvas and marks, not the page model or its expensive place/heat data.
function MP.camera(x, y, wx, wy, px)
	local s, ent = E.cur, nav:Top()
	if not (s and ent.place.kind == "map") then return end
	local rw, rh = s.VW / px, s.VH / (px * s.m.w * s.layer.layerHeight / s.layer.layerWidth / s.m.h)
	s.cx, s.cy = E.bound(wx + (0.5 - x / s.VW) * rw, wy + (0.5 - y / s.VH) * rh, px, s.m, s.layer, s.VW, s.VH)
	s.px = px
	ent.camera = { x = s.cx, y = s.cy, px = px }
	E.target, E.easing = s, false
	E.apply(s)
	UI.drawFog()
	placeMarks()
	drawArrow()
end
function MP.world(x, y)
	local f = UI.shownOn
	return (x - UI.ox) / f.CW * f.m.w, (y - UI.oy) / f.CH * f.m.h
end
function MP.update()
	local x, y = MP.point()
	if not x or nav:Top().place.kind ~= "map" then return end
	if MP.drag then
		if MP.drag.ent == nav:Top() and E.cur and (x ~= MP.drag.x or y ~= MP.drag.y) then
			MP.drag.x, MP.drag.y = x, y
			MP.camera(x, y, MP.drag.wx, MP.drag.wy, E.cur.px)
		end
	else MP.hover(x, y) end
end
function MP.stop(self)
	MP.clear()
	MP.down, MP.drag = nil, nil
	self:SetScript("OnUpdate", nil)
end
-- the map a place's Map shows: a zone's list its zone, a thing's page where it was seen (here
-- first), else the player's
function UI.mapOf(ent)
	local p = ent.place
	if p.set == "zone" and type(p.arg) == "number" then return p.arg end
	if p.kind == "thing" then
		local e = M.thingOf(p.key)
		local pmap = player()
		if e then return (pmap and e.maps[pmap]) and pmap or lastMap(e) end
	end
	return player()
end

-- Rows ----------------------------------------------------------------------------------------
-- A row: its icon, its name, its words at the right, a chevron when it goes deeper; lit while the
-- cursor is on it. Made when first needed (WC.ChildFrame: no frame is made with a parent once the
-- window is built).
function UI.solid(owner, layer, sub)
	local t = owner:CreateTexture(nil, layer, nil, sub)
	t:SetColorTexture(1, 1, 1, 1)
	return t
end
-- A tile's own art (Home's needs), made on the row that first shows one: a slab of the lighter
-- stone outlined in full bronze, the need's icon on the stone itself (no socket behind it: a box in
-- a box, the dark square behind icons the player names; visual critique r3), its selection
-- Ember (Style.lua)
function UI.tileArt(b)
	if b.art then return b.art end
	local art = { all = {} }
	art.slab = b:CreateTexture(nil, "BACKGROUND", nil, 1)
	art.slab:SetPoint("TOPLEFT", 1, -1)
	art.slab:SetPoint("BOTTOMRIGHT", -1, 1)
	S.Stone(art.slab, "claude")
	art.all[1] = art.slab
	local c = S.BRONZE
	for _, side in ipairs({ { "TOPLEFT", "TOPRIGHT", true }, { "BOTTOMLEFT", "BOTTOMRIGHT", true },
		{ "TOPLEFT", "BOTTOMLEFT", false }, { "TOPRIGHT", "BOTTOMRIGHT", false } }) do
		local t = b:CreateTexture(nil, "BORDER")
		t:SetColorTexture(c[1], c[2], c[3], S.CONTAINER_LINE)
		t:SetPoint(side[1])
		t:SetPoint(side[2])
		if side[3] then t:SetHeight(1) else t:SetWidth(1) end
		art.all[#art.all + 1] = t
	end
	b.art = art
	return art
end
local function makeRow(i)
	local solid = UI.solid
	local b = WC.ChildFrame("Button", UI.content, true)
	b:SetHeight(ROW_H)
	-- the search's field (Home's Find, a box to type in), every list's (Style.Field), the magnifier
	-- at its right
	b.field = S.Field(b)
	-- One lamp for the pointer or the controller cursor.
	b.lit = S.Lamp(b)
	b.band = S.Band(b)
	b.band:SetPoint("TOPLEFT", 1, 0) -- inside its container's side lines
	b.band:SetPoint("BOTTOMRIGHT", -1, 0)
	b.field:SetShown(false)
	-- the hairline under a row, as every list's (Style.lua)
	b.rule = S.Hairline(b, "BACKGROUND", 3)
	b.rule:SetPoint("BOTTOMLEFT", 10, 0)
	b.rule:SetPoint("BOTTOMRIGHT", -10, 0)
	b.rule:SetVertexColor(S.BRONZE[1], S.BRONZE[2], S.BRONZE[3], 0.14)
	b.icon = b:CreateTexture(nil, "ARTWORK")
	b.icon:SetPoint("CENTER", b, "LEFT", 20, 0)
	b.chev = b:CreateTexture(nil, "OVERLAY")
	b.chev:SetSize(16, 16)
	b.chev:SetPoint("RIGHT", -8, 0)
	b.chev:SetAtlas("uitools-icon-chevron-right")
	b.chev:SetVertexColor(S.BRONZE[1], S.BRONZE[2], S.BRONZE[3])
	b.right = b:CreateFontString(nil, "OVERLAY", S.FONT.caption)
	b.right:SetPoint("RIGHT", -28, S.Line(S.SIZE.row, S.SIZE.caption))
	b.right:SetJustifyH("RIGHT")
	b.right:SetWordWrap(false)
	b.name = b:CreateFontString(nil, "OVERLAY", S.FONT.row)
	b.name:SetPoint("LEFT", 40, S.Line(S.SIZE.row))
	b.name:SetPoint("RIGHT", b.right, "LEFT", -8, S.Baseline(S.SIZE.row, S.SIZE.caption))
	b.name:SetJustifyH("LEFT")
	b.name:SetWordWrap(false)
	b.dot = b:CreateTexture(nil, "OVERLAY")
	b.dot:SetSize(9, 9)
	b.dot:SetPoint("LEFT", b.icon, "TOPRIGHT", -3, -1)
	if WC.HasAtlas(ART.mark) then b.dot:SetAtlas(ART.mark) end
	b:SetPushedTexture([[Interface\Buttons\WHITE8X8]])
	b:GetPushedTexture():SetVertexColor(0, 0, 0, 0.35)
	b:RegisterForClicks("LeftButtonUp", "RightButtonUp")
	b:SetScript("OnMouseDown",function(self,button)
		if button=="RightButton" then
			local r=self.item
			self.menuPage,self.menuKey,self.menuMap,self.menuObject=nav:Top(),r and r.key,r and (r.map or r.zone),r and r.e and keyOf(r.e)
		end
	end)
	b:SetScript("OnEnter", function(self)
		if not WC.Mouse() then return end
		UI.hover(self.stop)
		if not self.stop then UI.rowTip(self) end
	end)
	b:SetScript("OnLeave", function(self)
		self.menuPage=nil
		if UI.tipRow == self then UI.rowTip(nil) end
		if self.stop and UI.hoverAt == self.stop then UI.hover(nil) end
	end)
	b:SetScript("OnClick", function(self, button)
		-- shift-clicked, the thing's link into the chat box the player has open
		local l = self.item and self.item.link
		local link = l and (l.item and "item:" .. l.item or l.spell and "spell:" .. l.spell or l.quest and "quest:" .. l.quest)
		if button == "LeftButton" and WC.ChatLink(link) then return end
		if not self.stop then return end
		if button == "RightButton" then
			local r=self.item
			local valid=self.menuPage==nav:Top() and r and self.menuKey==r.key and self.menuMap==(r.map or r.zone) and self.menuObject==(r.e and keyOf(r.e))
			self.menuPage=nil
			if valid then UI.rowMenu(self) end
			return
		end
		UI.cross(self.stop)
	end)
	UI.rowPool[i] = b
	return b
end
local function makeHead(i)
	local f = WC.ChildFrame("Frame", UI.content, true)
	f:SetHeight(HEAD_H)
	f.text = f:CreateFontString(nil, "OVERLAY", S.FONT.caps)
	f.text:SetJustifyH("LEFT")
	f.right = f:CreateFontString(nil, "OVERLAY", S.FONT.caption)
	f.right:SetPoint("BOTTOMRIGHT", -28, 4) -- on the rows' values' edge
	f.line = WC.ChildFrame("Frame", f, true)
	f.line:SetHeight(16)
	f.line:SetPoint("LEFT", f.text, "RIGHT", 8, 0)
	f.line:SetPoint("RIGHT", f.right, "LEFT", -8, 0)
	S.VineLine(f.line, "Thin", false, true, true)
	UI.headPool[i] = f
	return f
end

-- the trail's crumbs as the stack says, folded when they do not fit (Nav.Fold)
local function drawTrail()
	local names, at = {}, {}
	local first = 1
	for i = 1, nav:Depth() do if nav:Entry(i).place.kind == "tool" then first = i end end
	for i = first, nav:Depth() do
		local place = nav:Entry(i).place
		if place.kind == "tool" then
			for _, t in ipairs(place.from.trail) do names[#names + 1], at[#names + 1] = t, i end
		else
			names[#names + 1], at[#names + 1] = M.name(place), i
			local item = place.kind == "thing" and tonumber(place.key:match("^item:(%d+)$"))
			local colour = item and ITEM_QUALITY_COLORS[R.ItemQuality(item) or -1]
			if colour then names[#names] = colour.hex .. names[#names] .. "|r" end
		end
	end
	local indRoom = UI.indicators and UI.indicators:Draw() or 0
	local startX = PAD + indRoom
	-- laid out again only when its words, its room or the back button changed: a draw that leaves
	-- the trail as it was touches none of its frames (the player saw the head stutter)
	local count = nav:Top().place.kind == "home" and FX.homeKnown
		or UI.model and nav:Top().place.kind == "list" and (UI.model.right or (UI.model.count and tostring(UI.model.count))) or ""
	if count ~= UI.countText then
		UI.countText = count
		UI.count:SetText(count)
	end
	local countW = (count or "") ~= "" and (UI.count:GetStringWidth() + 12) or 0
	local backW = UI.back:IsShown() and 24 or 0
	local room = UI.trail:GetWidth() - (WC.Mouse() and not UI.homeRoom and 26 or 0) - startX - backW - S.HEAD_END - countW - 16
	local key = table.concat(names, "\1") .. "\2" .. table.concat(at, ",") .. "\2" .. startX .. "\2" .. room .. "\2" .. tostring(UI.back:IsShown())
	if key == UI.trailKey then return end
	UI.trailKey = key
	UI.back:ClearAllPoints()
	UI.back:SetPoint("LEFT", UI.trail, "LEFT", startX - 6, 0)
	local measure = UI.measure
	local crumbs = WC.Nav.Fold(names, function(texts)
		local w = 0
		for i, t in ipairs(texts) do
			measure:SetFontObject(i == #texts and S.FONT.title or S.FONT.caption)
			measure:SetText(t)
			w = w + measure:GetStringWidth() + 18
		end
		return w <= room
	end)
	local x = startX + backW
	local maxRight = x + room
	for i = 1, math.max(#crumbs, #UI.crumbs) do
		local b = UI.crumbs[i]
		local c = crumbs[i]
		if c then
			if not b then
				b = WC.ChildFrame("Button", UI.trail, true)
				b.text = b:CreateFontString(nil, "OVERLAY", S.FONT.caption)
				b.text:SetPoint("LEFT")
				b.text:SetWordWrap(false)
				b.sep = UI.trail:CreateFontString(nil, "OVERLAY", S.FONT.caption)
				b:SetScript("OnClick", function(self) if self.at then UI.popTo(self.at) end end)
				S.Hover(b)
				UI.crumbs[i] = b
			end
			local last = i == #crumbs
			b.text:SetFontObject(last and S.FONT.title or S.FONT.caption)
			b.text:SetWidth(0)
			b.text:SetText(c.text)
			-- an earlier crumb on the title's baseline
			local drop = last and S.HeadLine() or S.HeadLine(S.SIZE.caption)
			b.text:ClearAllPoints()
			b.text:SetPoint("LEFT", 0, drop)
			b.at = (not last) and c.at and at[c.at] or nil
			local w = math.max(8, b.text:GetStringWidth())
			if last and maxRight > 0 and x + w > maxRight then
				w = math.max(20, maxRight - x)
				b.text:SetWidth(w)
			end
			b:SetSize(w, S.HEAD_H)
			b:ClearAllPoints()
			b:SetPoint("LEFT", UI.trail, "LEFT", x, 0)
			b:Show()
			x = x + b:GetWidth()
			if not last then
				b.sep:SetText(">")
				b.sep:ClearAllPoints()
				b.sep:SetPoint("LEFT", UI.trail, "LEFT", x + 5, drop)
				b.sep:Show()
				x = x + 18
			else
				b.sep:Hide()
			end
		elseif b then
			b:Hide()
			b.sep:Hide()
		end
	end
end

-- the chips (a List's filter, Style.Chips), the one on gold
local function drawChips(model)
	UI.chipBar:SetShown(model.chips ~= nil)
	if model.chips then UI.chipBar:Set(model.chips, model.chip, UI.setFilter) end
end

-- The rows column, Home's tiles. A list is laid out as numbers first (UI.slots: each item's top,
-- height and place, its stop, line and column), and frames are given only to the items in view
-- and a view's height either side (UI.paint): a list's frames are as many as its view holds, never
-- as many as its rows (the Market's 7,597 items once made 7,597 buttons, kept for the session and
-- walked at every draw, 2026-12-04). The scroll is the page's own (UI.vscroll): the content frame
-- is the view's size and the rows are placed at their top less the scroll, so no frame grows with
-- a list's length.
UI.slots, UI.slotOf, UI.lines, UI.painted, UI.vscroll, UI.total = {}, {}, {}, {}, 0, 0

-- the view's height and the farthest the scroll goes
function UI.viewH() return math.max(1, UI.scroll:GetHeight() or 1) end
function UI.most() return math.max(0, UI.total - UI.viewH()) end

-- the row button of stop i, while it is painted
local function rowOf(i) return UI.painted[i] end

-- a row's icon, words and mark as item it says (each set only when it differs from what the row
-- shows: a page drawn again, or a row patched for a record, sets only what changed)
UI.DIM = { 0.55, 0.53, 0.5 }
UI.UNSEEN = { 0.76, 0.73, 0.66 }
-- Controller cross uses this bound action. Mouse users click a secure control on the named row.
UI.press = CreateFrame("Button", "WCBookPress", UIParent, "SecureActionButtonTemplate")
UI.press:RegisterForClicks("AnyDown")
UI.press:SetAttribute("type", "macro")
UI.press:Hide()
-- the button's macro set to macro (out of a fight only): its name, or nil when it cannot be now
function UI.armPress(macro)
	if UI.press:GetAttribute("macrotext") ~= macro then
		if InCombatLockdown() then return nil end
		UI.press:SetAttribute("macrotext", macro)
	end
	return "WCBookPress"
end
function UI.paintRow(b, it)
	if it.wordsStale then UI.reword(it) end
	local atlas = it.atlas and WC.HasAtlas(it.atlas) and it.atlas or nil
	local icon = atlas or it.icon or false
	if b.shownIcon ~= icon then
		b.shownIcon = icon
		S.Icon(b, b.icon, atlas or it.icon, atlas ~= nil, it.tile and TILE.icon or 24)
	end
	-- an unseen thing (other players' claims alone): its name a little greyer, its icon fainter
	local unseen = (it.unseen or (it.e and it.e.unseen)) and true or false
	local name, right = it.name or "", it.right or ""
	local dim = it.dim and "dim" or unseen and "unseen" or "plain"
	if b.shownName ~= name then b.shownName = name b.name:SetText(name) end
	if it.placeholder then dim = "hint" end
	if b.shownDim ~= dim then
		b.shownDim = dim
		b.base = dim == "dim" and UI.DIM or dim == "unseen" and UI.UNSEEN or dim == "hint" and S.FIELD_HINT or S.PARCHMENT
		UI.setLit(b, b.isLit)
	end
	if b.shownUnseen ~= unseen then b.shownUnseen = unseen S.IconAlpha(b.icon, unseen and 0.6 or 1) end
	if b.shownRight ~= right then b.shownRight = right b.right:SetText(right) end
	b.dot:SetShown(it.mark and WC.HasAtlas(ART.mark) and not it.tile or false)
end
-- a row lit or not: the lamp, its name in gold over its own colour; the search's field by its own
-- rim (Style.Field), its words bright
function UI.setLit(b, on)
	on = on and true or false
	b.isLit = on
	local box, tile = b.form == "box", b.form ~= nil and b.form:find("^tile") ~= nil
	-- each kind its own state: a row the lamp and its name gold, the field its own rim and its
	-- words bright, a tile Ember alone (its name as at rest)
	b.lit:SetShown(on and not box and not tile)
	b.field:Lit(on and box)
	if tile then
		b.ember = b.ember or S.Ember(b)
		b.ember:SetShown(on)
	elseif b.ember then
		b.ember:SetShown(false)
	end
	local c = (on and not tile) and (box and S.PARCHMENT or S.GOLD) or b.base or S.PARCHMENT
	b.name:SetTextColor(c[1], c[2], c[3], c[4] or 1)
end
-- a memo of the most recently used: a key used is kept, one unused through a whole generation is let
-- go; recall(m, k) its value, keep(m, k, v), turn(m) between lays (a generation ends there once it
-- holds n keys: never within a lay, so a list longer than n is measured once, its keys all in the
-- generation it made)
function UI.memo(n) return { n = n, now = {}, was = {}, count = 0 } end
function UI.keep(m, k, v)
	if m.now[k] == nil then m.count = m.count + 1 end
	m.now[k] = v
end
function UI.turn(m)
	if m.count >= m.n then m.was, m.now, m.count = m.now, {}, 0 end
end
function UI.recall(m, k)
	local v = m.now[k]
	if v == nil then
		v = m.was[k]
		if v ~= nil then UI.keep(m, k, v) end
	end
	return v
end
-- the probes: words measured on font strings shown at no alpha (a hidden font string's wrapped height
-- is not one to trust, Style.List); the faces' sizes, which the interface's fonts may change, are in
-- every memo's key
function UI.probe(face)
	if not UI.probes then
		UI.probes = {}
		for _, f in ipairs({ "row", "caption", "caps" }) do
			local fs = UI.content:CreateFontString(nil, "OVERLAY", S.FONT[f])
			fs:SetAlpha(0)
			fs:SetPoint("TOPLEFT")
			UI.probes[f] = fs
		end
	end
	return UI.probes[face]
end
-- words wrapped at w: their height; w 0: one line's width
function UI.gauge(face, text, w)
	local fs = UI.probe(face)
	fs:SetWordWrap(w > 0)
	fs:SetMaxLines(0)
	fs:SetWidth(w)
	fs:SetText(text)
	return w > 0 and fs:GetStringHeight() or fs:GetStringWidth()
end
-- a row's height in a rows column W wide, from its words (the player, 2026-12-05: a seller's name cut
-- to "J...", a price's standing cut off the row's left; nothing of a row is ever cut): one line when
-- its name and the words at its right fit side by side with a pixel to spare (a probe's measure and
-- the row's drawing may differ by less), else two runs of lines, the name wrapped over the whole row
-- and the words wrapped under it (it.two). A list's rows are made anew at each draw, so the sizes are
-- kept by what decides them (the words, the faces' sizes, the width), the most recently used
-- A row of values in columns (it.cols; its section's columns it.colG: UI.layCols) lays them as its
-- section's mode says (UI.colRows); its height is the name's lines and the lines under it.
UI.sizes = UI.memo(4000)
function UI.rowSize(it, W)
	local name, right = it.name or "", it.right or ""
	local g = it.colG
	local cols = g and (table.concat(g.w, ",") .. "m" .. g.mode .. "u" .. tostring(g.under) .. "\0" .. table.concat(it.cols or {}, "\1")) or ""
	local key = name .. "\0" .. right .. "\0" .. W .. "\0" .. cols .. "\0" .. tostring(select(2, UI.probe("row"):GetFont()))
		.. "\0" .. tostring(select(2, UI.probe("caption"):GetFont()))
	local size = UI.recall(UI.sizes, key)
	if not size and g then
		local lay = UI.colRows(it, W)
		local h = lay.nameH + 2 * UI.ROW_PAD
		if lay.numsBelow then h = h + UI.ROW_UNDER + lay.capH end
		if lay.underH > 0 then h = h + UI.ROW_UNDER + lay.underH end
		size = math.max(ROW_H, math.ceil(h)) * 2
		UI.keep(UI.sizes, key, size)
	elseif not size then
		local room = W - UI.ROW_LEAD - UI.ROW_TAIL
		size = ROW_H * 2
		if UI.gauge("row", name, 0) + (right ~= "" and UI.gauge("caption", right, 0) + UI.ROW_GAP or 0) + 1 > room then
			local words = right ~= "" and UI.gauge("caption", right, room) + UI.ROW_UNDER or 0
			size = math.max(ROW_H, math.ceil(UI.gauge("row", name, room) + words + 2 * UI.ROW_PAD)) * 2 + 1
		end
		UI.keep(UI.sizes, key, size)
	end
	-- a row filled at its paint is laid at this height the next time, before its words are made
	if it.key then UI.keep(UI.filled, it.key .. "\0" .. W, size) end
	it.two = size % 2 == 1
	return math.floor(size / 2), it.two
end
UI.filled = UI.memo(4000)
-- Columns: a section whose rows are values side by side (a creature's drops: looted, a kill, each)
-- gives its heading the columns' titles (cols) and each row its values (cols); every column as wide as
-- the widest of its title and its values, right-aligned at the rows' values' edge, UI.COL_GAP apart:
-- never cut, the same place on every row of the section
UI.COL_GAP = 12
-- Intrinsic width (w=0) or wrapped height. Share the same bounded
-- measurements between the row, its heading and the preview.
UI.textMeasures = UI.memo(4000)
function UI.measureText(face, text, w)
	if (text or "") == "" then return 0 end
	local path, size, flags = UI.probe(face):GetFont()
	local key = table.concat({ face, path or "", size or 0, flags or "", w, text }, "\0")
	local n = UI.recall(UI.textMeasures, key)
	if not n then
		n = math.ceil(UI.gauge(face, text, w))
		UI.keep(UI.textMeasures, key, n)
	end
	return n
end
-- the room columns of widths w take beside a name (a column of width 0 is not laid: none)
function UI.colsWidth(w)
	local s = 0
	for _, x in ipairs(w) do if x > 0 then s = s + x + UI.COL_GAP end end
	return s
end
-- the width of a name's longest word: the least room it is ever given beside columns (a word is
-- never cut, the player's photo)
function UI.longestWord(name)
	local most = 0
	for word in (name or ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):gmatch("%S+") do
		most = math.max(most, UI.measureText("row", word, 0))
	end
	return most
end
M.WHERE = "Where" -- the column that may go under a row's name (its values' length varies most)
-- each section's columns, shared by its heading and its rows (it.colG): their widths (w), the column
-- that may go under the name (under: Where's), and the section's mode, the first whose names' room
-- holds every row's longest word: 1 every column beside the name; 2 Where under the name, the others
-- beside it; 3 the name over the whole row, the other columns on a line under it, Where under them
function UI.layCols(items, W)
	local g, rows
	local function close()
		if not g then return end
		local floor = 0
		for _, it in ipairs(rows) do floor = math.max(floor, UI.longestWord(it.name)) end
		local room = W - UI.ROW_LEAD - UI.ROW_TAIL
		local all = UI.colsWidth(g.w)
		local nums = all - (g.under and (g.w[g.under] + UI.COL_GAP) or 0)
		g.mode = room - all >= floor and 1 or (g.under and room - nums >= floor) and 2 or 3
		g.floor = floor
	end
	for _, it in ipairs(items) do
		if it.heading or it.note then
			close()
			g, rows = nil, {}
			if it.cols then
				g = { w = {} }
				for j, title in ipairs(it.cols) do
					g.w[j] = UI.measureText("caption", title, 0)
					if title == M.WHERE then g.under = j end
				end
				it.colG, it.colW = g, g.w
			end
		elseif it.cols then
			if not g then g, rows = { w = {} }, {} end
			for j, v in ipairs(it.cols) do g.w[j] = math.max(g.w[j] or 0, UI.measureText("caption", v, 0)) end
			it.colG, it.colW = g, g.w
			rows[#rows + 1] = it
		end
	end
	close()
end
-- a row's columns as its section's mode lays them: { texts, w (those beside or under the name, the
-- others ""), nameRoom, nameH, numsBelow (the columns on a line under the name), under (Where's text
-- under), underH, capH (a line of Small words) }
function UI.colRows(it, W)
	local g = it.colG
	local room = W - UI.ROW_LEAD - UI.ROW_TAIL
	local texts, w = {}, {}
	for j, x in ipairs(g.w) do
		local away = g.mode > 1 and j == g.under
		texts[j], w[j] = away and "" or (it.cols[j] or ""), away and 0 or x
	end
	local under = g.mode > 1 and g.under and it.cols[g.under] or ""
	local beside = g.mode == 3 and 0 or UI.colsWidth(w)
	local nameRoom = math.max(1, room - beside)
	local lay = { texts = texts, w = w, nameRoom = nameRoom, numsBelow = g.mode == 3, under = under, capH = UI.gauge("caption", "0", room) }
	lay.nameH = UI.gauge("row", it.name or "", nameRoom)
	lay.underH = under ~= "" and UI.gauge("caption", under, g.mode == 2 and nameRoom or room) or 0
	return lay
end
-- Lay a section title against the same right edge as its values. If the
-- title and labels collide, the title wraps above them, not behind them.
function UI.headSize(it, s, W, base)
	local face = it.note and "caption" or "caps"
	local text = it.note or it.heading:upper()
	local right = UI.measureText("caption", it.right, 0)
	if it.colG then
		local g = it.colG
		right = UI.colsWidth(g.w)
		if g.mode > 1 and g.under then right = right - g.w[g.under] - UI.COL_GAP end
		right = math.max(0, right - UI.COL_GAP)
	end
	local wide = math.max(1, W - 16)
	local title = UI.measureText(face, text, 0)
	s.headWidth = math.min(wide, title)
	local valueRoom = math.max(1, W - 8 - UI.ROW_TAIL)
	s.valueWidth = math.min(right, valueRoom)
	s.headLift = right > 0 and 8 + title + 8 > W - UI.ROW_TAIL - right
		and 4 + UI.measureText("caption", it.colG and "0" or it.right, valueRoom) or 0
	local high = UI.measureText(face, text, wide)
	return base + s.headLift + math.max(0, high - UI.measureText(face, "0", wide))
end
-- a frame's column font strings (f.colFs) set to texts at the widths w, right-aligned from the rows'
-- values' edge, each on y below the frame's top (or above its bottom); the leftmost's, or nil
function UI.setCols(f, texts, w, point, y)
	f.colFs = f.colFs or {}
	local x, left = UI.ROW_TAIL, nil
	for j = #(w or {}), 1, -1 do
		local fs = f.colFs[j]
		if not fs then
			fs = f:CreateFontString(nil, "OVERLAY", S.FONT.caption)
			fs:SetJustifyH("RIGHT")
			fs:SetWordWrap(false)
			f.colFs[j] = fs
		end
		fs:ClearAllPoints()
		if w[j] > 0 then
			fs:SetPoint(point, -x, y)
			fs:SetText(texts[j] or "")
			fs:Show()
			x, left = x + w[j] + UI.COL_GAP, fs
		else
			fs:SetText("")
			fs:Hide()
		end
	end
	for j = #(w or {}) + 1, #f.colFs do f.colFs[j]:Hide() end
	return left
end
-- A block: a non-stop item that is more than a line of words, drawn in a heading's frame: an item's
-- tooltip (it.tip: Core's block, Style.TipBlock) or, inside a container, the day's four bars (it.bars:
-- units by six hours on a 0 to 24 axis, each bar's count over it, an empty span a foot only).
UI.BARS_H = 104
function UI.tipHigh(it, W) return S.TipHeight(it.tip, W) + 6 end
function UI.paintBlock(h, it, s)
	h.block = h.block or { bars = {}, counts = {}, hours = {} }
	local k = h.block
	for _, set in ipairs({ k.counts, k.hours }) do
		for _, r in ipairs(set) do r:Hide() end
	end
	if k.tip then k.tip:Hide() end
	for _, bar in ipairs(k.bars) do
		bar.foot:Hide()
		bar.body:Hide()
		bar.top:Hide()
	end
	if k.box then k.box:Hide() end
	if not (it.tip or it.bars) then return end
	local W = UI.content:GetWidth()
	if it.tip then
		k.tip = k.tip or S.TipBlock(h)
		k.tip:Set(it.tip, 0, 0, W)
		return
	end
	k.box = k.box or S.Container(h)
	k.box:Set(0, 0, W, s.h - 6)
	local function words(set, i, face)
		local fs = set[i]
		if not fs then
			fs = h:CreateFontString(nil, "OVERLAY", face)
			set[i] = fs
		end
		fs:ClearAllPoints()
		fs:Show()
		return fs
	end
	local most = 1
	for _, n in ipairs(it.bars) do most = math.max(most, n) end
	local x0, x1, base, tall = 18, W - 18, s.h - 6 - 26, 44
	local wide = (x1 - x0) / #it.bars
	for i, n in ipairs(it.bars) do
		local bar = k.bars[i]
		if not bar then
			bar = { foot = h:CreateTexture(nil, "ARTWORK"), body = h:CreateTexture(nil, "ARTWORK"), top = h:CreateTexture(nil, "OVERLAY") }
			k.bars[i] = bar
		end
		local l, r = x0 + (i - 1) * wide + 3, x0 + i * wide - 3
		local high = math.floor(tall * n / most + 0.5)
		bar.foot:SetColorTexture(S.BRONZE[1] * 0.45, S.BRONZE[2] * 0.45, S.BRONZE[3] * 0.45, 1)
		bar.foot:ClearAllPoints()
		bar.foot:SetPoint("TOPLEFT", h, "TOPLEFT", l, -(base - 3))
		bar.foot:SetSize(r - l, 3)
		bar.foot:Show()
		bar.body:SetColorTexture(S.BRONZE[1] * 0.7, S.BRONZE[2] * 0.7, S.BRONZE[3] * 0.7, 1)
		bar.body:ClearAllPoints()
		bar.body:SetPoint("BOTTOMLEFT", h, "TOPLEFT", l, -base)
		bar.body:SetSize(r - l, math.max(1, high))
		bar.body:SetShown(high > 0)
		bar.top:SetColorTexture(S.BRONZE_LIT[1], S.BRONZE_LIT[2], S.BRONZE_LIT[3], 0.8)
		bar.top:ClearAllPoints()
		bar.top:SetPoint("BOTTOMLEFT", bar.body, "TOPLEFT", 0, -1)
		bar.top:SetSize(r - l, 1)
		bar.top:SetShown(high > 0)
		local count = words(k.counts, i, S.FONT.caption)
		count:SetJustifyH("CENTER")
		count:SetPoint("BOTTOM", h, "TOPLEFT", (l + r) / 2, -(base - high - 4))
		count:SetText(tostring(n))
		local lit = n == most and S.PARCHMENT or S.CAPTION
		count:SetTextColor(lit[1], lit[2], lit[3], lit[4] or 1)
	end
	for i = 0, #it.bars do
		local hour = words(k.hours, i + 1, S.FONT.caption)
		hour:SetJustifyH("CENTER")
		hour:SetPoint("TOP", h, "TOPLEFT", x0 + i * wide, -(base + 5))
		hour:SetText(tostring(i * 24 / #it.bars))
		hour:SetTextColor(S.CAPTION[1], S.CAPTION[2], S.CAPTION[3], 0.6)
	end
end
-- one item given its frame: a heading or a note, else a row or a tile
function UI.paintItem(it, s, nh, nr)
	local y = -(s.top - UI.vscroll)
	if it.heading or it.note then
		local h = UI.headPool[nh] or makeHead(nh)
		UI.paintBlock(h, it, s)
		-- Home's status line: the journal's bar in it while it is read, else its words
		local bar = it.status and UI.homeLoading
		h.text:SetText(bar and "" or it.note or it.heading:upper())
		h.text:SetFontObject(it.note and S.FONT.caption or S.FONT.caps)
		h.text:SetWidth(s.headWidth or 0)
		h.text:SetPoint("BOTTOMLEFT", 8, 4 + (s.headLift or 0))
		h.right:SetText(it.colW and "" or it.right or "")
		h.right:SetWidth(s.valueWidth or 0)
		local tt, tw = it.cols or {}, it.colW
		if it.colG and it.colG.mode > 1 and it.colG.under then
			tt, tw = {}, {}
			for j, x in ipairs(it.colG.w) do tt[j], tw[j] = j == it.colG.under and "" or it.cols[j], j == it.colG.under and 0 or x end
		end
		local titles = UI.setCols(h, tt, tw, "BOTTOMRIGHT", 4)
		-- with no count the vine runs to the rows' edge; with one (or columns' titles), to a gap before it
		h.line:ClearAllPoints()
		h.line:SetPoint("LEFT", h.text, "RIGHT", 8, 0)
		if titles then h.line:SetPoint("RIGHT", titles, "LEFT", -8, 0)
		elseif (it.right or "") == "" then h.line:SetPoint("RIGHT", h, "RIGHT", 0, 0)
		else h.line:SetPoint("RIGHT", h.right, "LEFT", -8, 0) end
		h.line:SetShown(not it.note and s.headLift == 0)
		h:SetHeight(s.h)
		h:ClearAllPoints()
		h:SetPoint("TOPLEFT", UI.content, "TOPLEFT", 0, y)
		h:SetPoint("TOPRIGHT", UI.content, "TOPRIGHT", 0, y)
		h:Show()
		if bar then
			UI.homeBar:ClearAllPoints()
			UI.homeBar:SetPoint("TOPLEFT", UI.content, "TOPLEFT", 6, y - 4)
			UI.homeBar:SetPoint("TOPRIGHT", UI.content, "TOPRIGHT", -6, y - 4)
			UI.homeBar:Show()
		end
		return
	end
	if it.fill then
		local fill = it.fill
		it.fill = nil
		fill(it)
		-- its words known now: a height other than the one laid lays the list again (UI.paint's end)
		if not (it.tile or it.box) and UI.rowSize(it, UI.content:GetWidth()) ~= s.h then UI.relayRows = true end
	end
	local b = UI.rowPool[nr] or makeRow(nr)
	b.item, b.stop, b.y = it, s.stop, -s.top
	b.line, b.col = s.line, s.col
	-- A link without a primary action still has its tooltip and Shift-click, not a button lamp.
	b:EnableMouse(s.stop ~= nil or it.link ~= nil)
	b:GetPushedTexture():SetAlpha(s.stop and 1 or 0)
	-- its form set only when it changes (a tile, or a row), its place only when it moved (a page
	-- drawn again, or scrolled by a row, set every painted row's anchors and texts each time)
	local form = it.tile and ("tile" .. UI.tileW) or it.box and "box" or it.colW and "cols" or it.two and "two" or "row"
	if b.form ~= form then
		b.form, b.at = form, nil
		local tile, box = it.tile and true or false, it.box and true or false
		local art = tile and UI.tileArt(b) or b.art
		for _, t in ipairs(art and art.all or {}) do t:SetShown(tile) end
		b.field:SetShown(box)
		b.icon:ClearAllPoints()
		b.name:ClearAllPoints()
		b.right:ClearAllPoints()
		-- a tile's name is Small, as the mock's (its picture and its distance carry it); a row's Body
		b.name:SetFontObject(tile and S.FONT.caption or S.FONT.row)
		b.name:SetJustifyH(tile and "CENTER" or "LEFT")
		local two, cols = form == "two", form == "cols"
		b.right:SetJustifyH(tile and "CENTER" or two and "LEFT" or "RIGHT")
		b.name:SetWordWrap(tile or two or cols)
		b.right:SetWordWrap(two)
		b.name:SetMaxLines(tile and 2 or (two or cols) and 0 or 1)
		b.right:SetMaxLines(two and 0 or 1)
		b.rule:SetShown(not tile and not box)
		if tile then
			b:SetSize(UI.tileW, TILE.h)
			b.icon:SetPoint("CENTER", b, "TOP", 0, -(12 + TILE.icon / 2))
			b.chev:Hide()
			b.name:SetPoint("TOPLEFT", 6, -(12 + TILE.icon + 8))
			b.name:SetPoint("BOTTOMRIGHT", -6, 24)
			b.right:SetPoint("BOTTOMLEFT", 8, 8)
			b.right:SetPoint("BOTTOMRIGHT", -8, 8)
		elseif cols then
			-- the name from the top, wrapped short of the columns (UI.paintItem sets its right edge)
			b.icon:SetPoint("CENTER", b, "LEFT", 20, 0)
			b.name:SetPoint("TOPLEFT", UI.ROW_LEAD, -UI.ROW_PAD)
		elseif two then
			-- the name over the whole row, the words under it, both wrapped
			b.icon:SetPoint("CENTER", b, "LEFT", 20, 0)
			b.name:SetPoint("TOPLEFT", UI.ROW_LEAD, -UI.ROW_PAD)
			b.name:SetPoint("TOPRIGHT", -UI.ROW_TAIL, -UI.ROW_PAD)
			b.right:SetPoint("TOPLEFT", b.name, "BOTTOMLEFT", 0, -UI.ROW_UNDER)
			b.right:SetPoint("TOPRIGHT", b.name, "BOTTOMRIGHT", 0, -UI.ROW_UNDER)
		else
			b.icon:SetPoint("CENTER", b, "LEFT", 20, 0)
			b.right:SetPoint("RIGHT", box and -36 or -28, S.Line(S.SIZE.row, S.SIZE.caption))
			if box then b.name:SetPoint("LEFT", 12, S.Line(S.SIZE.row))
			else b.name:SetPoint("LEFT", 40, S.Line(S.SIZE.row)) end
			b.name:SetPoint("RIGHT", b.right, "LEFT", -8, S.Baseline(S.SIZE.row, S.SIZE.caption))
		end
		b.shownDim, b.shownIcon = nil, nil -- its icon's box is the form's
	end
	local at = (it.tile and s.x or 0) .. " " .. y
	if b.at ~= at then
		b.at = at
		b:ClearAllPoints()
		if it.tile then
			b:SetPoint("TOPLEFT", UI.content, "TOPLEFT", s.x, y)
		else
			b:SetPoint("TOPLEFT", UI.content, "TOPLEFT", 0, y)
			b:SetPoint("TOPRIGHT", UI.content, "TOPRIGHT", 0, y)
		end
	end
	-- the columns as the section's mode lays them (UI.colRows): beside the name's first line, or on a
	-- line under the name; Where under the name (or under the columns' line), wrapped
	if it.colG then
		local W = UI.content:GetWidth()
		local lay = UI.colRows(it, W)
		local colsY = lay.numsBelow and -(UI.ROW_PAD + lay.nameH + UI.ROW_UNDER) or -(UI.ROW_PAD + S.SIZE.row - S.SIZE.caption)
		UI.setCols(b, lay.texts, lay.w, "TOPRIGHT", colsY)
		b.name:SetPoint("TOPRIGHT", -(W - UI.ROW_LEAD - lay.nameRoom), -UI.ROW_PAD)
		b.right:ClearAllPoints()
		b.right:SetJustifyH("LEFT")
		b.right:SetWordWrap(true)
		b.right:SetMaxLines(0)
		local underY = -(UI.ROW_PAD + lay.nameH + UI.ROW_UNDER + (lay.numsBelow and lay.capH + UI.ROW_UNDER or 0))
		b.right:SetPoint("TOPLEFT", UI.ROW_LEAD, underY)
		b.right:SetPoint("TOPRIGHT", -(lay.numsBelow and UI.ROW_TAIL or (W - UI.ROW_LEAD - lay.nameRoom)), underY)
		b.under = lay.under
	else
		UI.setCols(b, {}, nil, "TOPRIGHT", 0)
		b.under = nil
	end
	if not it.tile then
		b:SetHeight(s.h)
		b.chev:SetShown(s.stop ~= nil and it.go ~= nil and not it.box)
		b.rule:SetShown(not it.box and not s.last) -- none under its run's last row (its container's foot)
		b.rule:Fit()
	end
	-- a row of one line, read across from its name to its value, is banded every other one of its
	-- run; a row with words under its name, a tile and the field never (Style.Band)
	b.band:SetShown(not it.tile and not it.box and not b.under and s.h <= ROW_H and s.nth ~= nil and s.nth % 2 == 0)
	UI.paintRow(b, it)
	-- Where's text under the name (a row of values' own words at its right are none)
	if b.under and b.shownRight ~= b.under then b.shownRight = b.under b.right:SetText(b.under) end
	UI.setLit(b, s.stop and s.stop == UI.litStop())
	b:Show()
	if s.stop then UI.painted[s.stop] = b end
end

-- frames for the items in view and a view's height either side; the rest none
function UI.paint()
	local h = UI.viewH()
	local lo, hi = UI.vscroll - h, UI.vscroll + 2 * h
	local slots, items = UI.slots, UI.items
	wipe(UI.painted)
	UI.fade:SetShown(UI.vscroll < UI.most() - 1)
	-- the runs' containers in and near the view
	UI.boxes = UI.boxes or {}
	local boxes = 0
	for _, run in ipairs(UI.runs or {}) do
		if run.top <= hi and run.top + run.h >= lo then
			boxes = boxes + 1
			UI.boxes[boxes] = UI.boxes[boxes] or S.Container(UI.content)
			UI.boxes[boxes]:Set(0, -(run.top - UI.vscroll), UI.content:GetWidth(), run.h)
		end
	end
	for j = boxes + 1, #UI.boxes do UI.boxes[j]:Hide() end
	UI.homeBar:Hide()
	-- the first slot that may reach the window (slots are in order of their top)
	local a, z = 1, #slots
	while a < z do
		local m = math.floor((a + z) / 2)
		if slots[m].top + slots[m].h < lo then a = m + 1 else z = m end
	end
	local nr, nh = 0, 0
	for i = a, #slots do
		local s = slots[i]
		if s.top > hi then break end
		if s.top + s.h >= lo then
			local it = items[s.item]
			if it.heading or it.note then nh = nh + 1 else nr = nr + 1 end
			UI.paintItem(it, s, nh, nr)
		end
	end
	for i = nr + 1, #UI.rowPool do
		UI.rowPool[i]:Hide()
		UI.rowPool[i].stop, UI.rowPool[i].item = nil, nil
	end
	for i = nh + 1, #UI.headPool do UI.headPool[i]:Hide() end
	UI.content:SetHeight(h)
	if UI.relayRows then
		UI.relayRows = nil
		return UI.layRows()
	end
	if UI.added then
		UI.added = nil
		WC.RereadCursor(UI.content)
	end
	-- rows dealt anew under a still pointer (a scroll, a list laid again) fire no OnEnter
	UI.attachRowActions()
	local pointed = UI.pointerRow()
	UI.hover(pointed and pointed.stop)
	UI.rowTip(pointed)
end

-- the scroll set (kept within the list) and the rows painted for it
function UI.setScroll(v)
	v = math.min(UI.most(), math.max(0, v or 0))
	if v == UI.vscroll and next(UI.painted) then return end
	UI.vscroll = v
	UI.paint()
end
function UI.getScroll() return UI.vscroll end

local function visibleSlot(s, at)
	return s and s.top + s.h > at and s.top < at + UI.viewH()
end
function UI.padStop()
	if visibleSlot(UI.slotOf[UI.sel], UI.vscroll) then return UI.sel end
end
-- Reveal a chosen action. A row taller than the viewport stays at its
-- readable position instead of alternating between its two ends.
local function inView(i)
	local s = i and UI.slotOf[i]
	if not s then return end
	local h, at = UI.viewH(), UI.vscroll
	if s.h > h then
		if not visibleSlot(s, at) then UI.setScroll(s.top > at and s.top or s.top + s.h - h) end
		return
	end
	if s.top < at then UI.setScroll(s.top)
	elseif s.top + s.h > at + h then UI.setScroll(s.top + s.h - h) end
end

-- Only an available primary command owns a navigation stop. A caption, icon or
-- tooltip is content, not a command.
function UI.rowAction(it)
	if it.box then return FX.canType() end
	if it.go then return it.go.kind == "link" or it.go.id ~= nav:Top().place.id end
	return it.act or (it.secure and not InCombatLockdown())
end

-- the layout as numbers: each item's top, height and place (a heading's, a row's, a tile's on its
-- line), the stops in order, each line's stops (the d-pad's up and down)
local function layRows()
	UI.turn(UI.sizes)
	UI.turn(UI.filled)
	UI.turn(UI.textMeasures)
	UI.layCols(UI.items, UI.content:GetWidth())
	local items = UI.items
	local y = 0
	UI.stops, UI.slots, UI.slotOf, UI.lines = {}, {}, {}, {}
	-- each run of rows (between headings, the field and the tiles): its container's top and height
	UI.runs = {}
	local run, lastRow
	local function close()
		if run then
			run.h = y - run.top
			UI.runs[#UI.runs + 1] = run
			lastRow.last = true
		end
		run = nil
	end
	local W = UI.content:GetWidth()
	local tileCol, tileLine = 0, 0
	-- the grid's edges are the containers' and the field's (it stood 6 inside them)
	local perLine = math.max(1, math.min(TILE.most, math.floor((W + TILE.gap) / (TILE.min + TILE.gap))))
	UI.tileW = math.floor((W - (perLine - 1) * TILE.gap) / perLine)
	local line = 0
	for i, it in ipairs(items) do
		local s = { item = i }
		if it.heading or it.note then
			close()
			if tileCol > 0 then y = y + TILE.h + TILE.gap tileCol = 0 end
			-- a heading that opens the list has nothing over it to stand apart from: its words level
			-- with the preview's top (at HEAD_H the rows began 23 under the map beside them)
			s.top, s.h = y, it.tip and UI.tipHigh(it, W) or it.bars and UI.BARS_H or it.status and STATUS_H
				or UI.headSize(it, s, W, i == 1 and UI.HEAD_OPEN or HEAD_H)
			y = y + s.h
		else
			if UI.rowAction(it) then
				UI.stops[#UI.stops + 1] = i
				s.stop = #UI.stops
			end
			if it.tile then
				close()
				if tileCol == 0 then line = line + 1 tileLine = line end
				s.top, s.h, s.x = y, TILE.h, tileCol * (UI.tileW + TILE.gap)
				s.line, s.col = tileLine, tileCol + 1
				tileCol = tileCol + 1
				if tileCol >= perLine then y = y + TILE.h + TILE.gap tileCol = 0 end
			else
				if tileCol > 0 then y = y + TILE.h + TILE.gap tileCol = 0 end
				if s.stop then line = line + 1 end
				if it.box then close() elseif not run then run = { top = y, rows = 0 } end
				-- its place in its run, for the bands
				if run then
					run.rows = run.rows + 1
					s.nth = run.rows
				end
				-- a row's height from its words (UI.rowSize); one whose words come at its paint (fill)
				-- as last measured, laid again once they come
				local filled = it.fill and it.key and UI.recall(UI.filled, it.key .. "\0" .. W)
				local rh = it.box and ROW_H or it.fill and (filled and math.floor(filled / 2) or ROW_H) or UI.rowSize(it, W)
				s.top, s.h, s.line, s.col = y, rh, line, 1
				y = y + rh
				if not it.box then lastRow = s end
			end
			if s.stop then
				UI.slotOf[s.stop] = s
				UI.lines[s.line] = UI.lines[s.line] or {}
				table.insert(UI.lines[s.line], s)
			end
		end
		UI.slots[#UI.slots + 1] = s
	end
	close()
	if tileCol > 0 then y = y + TILE.h + TILE.gap end
	UI.total = y
	UI.vscroll = math.min(UI.vscroll, UI.most())
	UI.paint()
end
UI.layRows = layRows -- a row's words that came at its paint lay the list again (UI.paint)

-- The rows of the things in keys made again in place (a record or a place of each since the page
-- was drawn): each row its words, icon and mark anew, the held order kept; the preview again when
-- the cursor's thing is among them; on the Map its pins. false when the place shown cannot be made
-- so (a thing's rows came or went, or the place is drawn only whole): the caller draws the page.
function UI.patch(keys)
	if not next(keys) then return true end
	FX.nearestMemo = nil
	local ent = nav:Top()
	local place = ent.place
	if place.kind == "chart" then return true end
	if place.kind == "map" then
		for _, it in ipairs(UI.mapSet or {}) do
			if it.e and keys[keyOf(it.e)] then
				it.placed = placeOf(it.e, place.map)
				UI.drawMapPlace(ent)
				break
			end
		end
		return true
	end
	if place.kind == "home" then
		-- Home counts and measures the things of the player's map only; its matches, while words are
		-- asked, what they hold
		local pmap = player()
		for key in pairs(keys) do
			local e = FX.entryOf(key)
			if e and ((pmap and e.maps[pmap]) or (FX.asked() and FX.hits[key])) then return false end
		end
		return true
	end
	if place.kind ~= "list" then
		-- a thing's page (or a section of one): drawn again when it is the thing's own
		local owner = place.key or (place.arg or ""):match("^(.-)|")
		return not keys[owner or ""]
	end
	local buttons = {}
	for _, b in ipairs(UI.rowPool) do if b:IsShown() and b.item then buttons[b.item] = b end end
	local byKey = {}
	for _, it in ipairs(UI.items) do if it.key then byKey[it.key] = it end end
	local cursor = UI.items[UI.stops[UI.litStop()] or 0]
	local redraw, relay = false, false
	for key in pairs(keys) do
		local e = FX.entryOf(key)
		local rows = e and M.rowsOf(e)
		if rows == nil and e then return false end
		-- the rows it has shown and those it has now: the same keys, else the list is made again
		local shown = {}
		for _, it in ipairs(UI.items) do
			if it.e and keyOf(it.e) == key then shown[it.key] = it end
		end
		for k in pairs(shown) do if not (rows and rows[k]) then return false end end
		for k in pairs(rows or {}) do if not byKey[k] then return false end end
		for k, new in pairs(rows or {}) do
			local it = byKey[k]
			if (not not UI.rowAction(it)) ~= (not not UI.rowAction(new)) then return false end
			local wasH, wasTwo = UI.rowSize(it, UI.content:GetWidth())
			for f in pairs(it) do if f ~= "key" then it[f] = nil end end
			for f, v in pairs(new) do it[f] = v end
			-- words that need another height or shape lay the list again
			local h, two = UI.rowSize(it, UI.content:GetWidth())
			if h ~= wasH or two ~= wasTwo then relay = true end
			local b = buttons[it]
			if b then
				UI.paintRow(b, it)
				if b == UI.tipRow then UI.rowTip(b) end
			end
			if it == cursor then redraw = true end
		end
		if e then
			local said = rowSaying(e)
			if said ~= nil then rowSaid[key] = said end
		end
	end
	if relay then UI.layRows() end
	if redraw then drawPreview() end
	return true
end

-- Drawing ---------------------------------------------------------------------------------------
-- The page from the top entry: its model, the trail, the chips, the rows (or the bar while nothing
-- has arrived), the cursor where the entry says (on its thing by identity, else its row), and the
-- preview. A slide (UI.slide) when the depth changed.
C.BookDraws = 0
local function draw()
	FX.nearestMemo = nil
	if not (page and page:IsVisible()) then return end
	C.BookDraws = C.BookDraws + 1
	resolveWanted = true
	local ent = nav:Top()
	MK.priceVisit(ent)
	local model = M.of(ent)
	UI.model = model
	UI.items = model.items
	-- what the page shows is still arriving (its bar, or a list's last line saying so): drawn again
	-- at each tick until it has
	UI.arriving = model.waiting or false
	for _, it in ipairs(model.items) do if it.note and it.key == "note" and it.note:find("^Still") then UI.arriving = true end end
	if nav:Top().place.kind == "home" and C.BookFinding() then UI.arriving = true end
	listDirty = false
	UI.relay = model.items ~= UI.laid or UI.content:GetWidth() ~= UI.laidW
	-- rowSaid: what each entry's rows say now in the place shown (the record handler compares what
	-- a record makes them say with this)
	-- the trail in the window's header band: Home its name alone, every place inside behind the back arrow
	UI.back:SetShown(nav:Depth() > 1)
	drawTrail()
	drawChips(model)
	-- the body under the chips
	UI.body:ClearAllPoints()
	UI.body:SetPoint("TOPLEFT", 0, -((model.chips and UI.chipBar:GetHeight() or 0) + 2))
	UI.body:SetPoint("BOTTOMRIGHT")
	L.W.log(C.BookFinding())
	-- the one status (L): a list with nothing yet, the bar; Home, the bar in its status line (drawn
	-- with the line, UI.paintItem); a list with rows says it on its last line (M.of)
	local words, d, t, said = L.W.state()
	if words and model.waiting then
		UI.bar:Set(d, t, ("%s  %s"):format(words, said))
		UI.bar:Show()
	else
		UI.bar:Hide()
	end
	UI.homeLoading = words ~= nil and ent.place.kind == "home"
	if UI.homeLoading then UI.homeBar:Set(d, t, ("%s  %s"):format(words, said)) end
	local onMap = ent.place.kind == "map"
	local onChart = ent.place.kind == "chart"
	local mode = onMap and "map" or onChart and "chart" or ent.place.kind == "home" and "home" or "list"
	if UI.wasMode ~= mode then
		UI.wasMode = mode
		UI.lay()
	end
	if not onMap then
		UI.mapTools:Hide()
		MP.stop(UI.mini)
		UI.fogMap = nil
		UI.drawFog()
	end
	UI.scroll:SetShown(not (onMap or onChart))
	UI.dark:SetShown(not (onMap or onChart))
	if onMap or onChart then UI.previewTools:Hide(); UI.expand:Hide() end
	if onChart then
		UI.stops, UI.sel, UI.hoverAt = {}, 0, nil
		UI.rowTip(nil)
		for _, b in ipairs(UI.rowPool) do b:Hide() end
		for _, h in ipairs(UI.headPool) do h:Hide() end
		wipe(UI.painted)
		drawPreview()
		changed = {}
		wipe(touched)
		UI.drawnMap, UI.drawnX, UI.drawnY = player()
		UI.drawnW, UI.drawnH = page:GetWidth(), page:GetHeight()
		return
	end
	if onMap then
		UI.chart:Hide()
		UI.stops, UI.sel, UI.hoverAt = {}, 0, nil
		UI.rowTip(nil)
		for _, b in ipairs(UI.rowPool) do b:Hide() end
		for _, h in ipairs(UI.headPool) do h:Hide() end
		wipe(UI.painted)
		UI.drawMapPlace(ent)
		changed = {}
		wipe(touched)
		UI.drawnMap, UI.drawnX, UI.drawnY = player()
		UI.drawnW, UI.drawnH = page:GetWidth(), page:GetHeight()
		return
	end
	-- laid out again for other rows or another width; the same rows (a list made once, the market's)
	-- only painted again
	if UI.relay then
		layRows()
		UI.laid, UI.laidW = model.items, UI.content:GetWidth()
	else
		UI.paint()
	end
	-- A mouse command gets its subject from the click. Only the pad restores
	-- a list cursor after a redraw or a return to this entry.
	local mouse = WC.Mouse()
	UI.sel = 0
	if not mouse and #UI.stops > 0 and ent.row ~= 0 then
		local want = math.max(1, math.min(ent.row or 1, #UI.stops))
		if ent.cursor then
			for i, idx in ipairs(UI.stops) do
				if model.items[idx].key == ent.cursor then want = i break end
			end
		end
		if ent.cursor or visibleSlot(UI.slotOf[want], UI.restoreScroll or UI.vscroll) then
			UI.sel = want
			ent.row, ent.cursor = want, model.items[UI.stops[want]].key
		end
	end
	local pointed = UI.pointerRow()
	UI.hoverAt = pointed and pointed.stop
	ent.taken = nil
	local lit = UI.litStop()
	for stop, b in pairs(UI.painted) do UI.setLit(b, stop == lit) end
	if UI.restoreScroll then
		UI.setScroll(UI.restoreScroll)
		UI.restoreScroll = nil
	end
	if not mouse and not visibleSlot(UI.slotOf[UI.sel], UI.vscroll) then inView(UI.sel) end
	drawPreview()
	changed = {}
	wipe(touched)
	UI.drawnMap, UI.drawnX, UI.drawnY = player()
	UI.drawnW, UI.drawnH = page:GetWidth(), page:GetHeight()
	-- (each entry's rows' words as rowSaying says them, from the rows just made: To do's a section
	-- each, in B.TODO's order; a thing's page's are its own)
	wipe(rowSaid)
	local secs = {}
	for _, it in ipairs(model.items) do
		local k = it.e and keyOf(it.e)
		if k and it.todo then
			secs[k] = secs[k] or {}
			secs[k][it.todo] = sig(it)
		elseif k and rowSaid[k] == nil then
			rowSaid[k] = sig(it)
		end
	end
	for k, by in pairs(secs) do
		local words = {}
		for _, t in ipairs(B.TODO) do if by[t.key] then words[#words + 1] = t.key .. "|" .. by[t.key] end end
		rowSaid[k] = table.concat(words, ";")
	end
end
draw = WC.Perf.Wrap("Compendium", draw)
C.BookRedraw = function() draw() end -- the window test draws after sizing the trail

-- whether a row's words (or the preview's) would read differently with the player at x, y: the
-- page is drawn again for a move only then (a step that changes no distance shown draws nothing)
function UI.wordsMoved(map, x, y)
	if map ~= UI.drawnMap then return true end
	for _, it in ipairs(UI.items) do
		if it.placed and it.map == map and not it.pending then
			if it.tile then
				local d = B.Distance(it.placed, x, y)
				if d and M.led(it, yards(d)) ~= it.right then return true end
			elseif it.e and M.led(it, whereWords(it.placed, x, y)) ~= it.right and it.right ~= "" then
				return true
			end
		end
	end
	local cur = UI.items[UI.stops[UI.litStop()] or 0]
	if cur and cur.e and cur.map == map and cur.placed and UI.previewWhere and whereWords(cur.placed, x, y, true, true) ~= UI.previewWhere then return true end
	return false
end

-- the player moved and nothing else changed: each row's distance said again in place, and the
-- preview (never the whole page made again: the walk's frames)
function UI.retext(map, x, y)
	-- every row's words go stale (cheap), and are made again as a row is painted: the painted ones
	-- now, one out of view when scrolled to (every row's distance made again at each move took 4 ms
	-- in the game, 2026-12-04, most of them rows out of view)
	UI.wordsAt = { map = map, x = x, y = y }
	for _, it in ipairs(UI.items) do
		if it.placed and it.map == map and not it.pending and (it.tile or (it.e and it.right ~= "")) then
			it.wordsStale = true
			if it.e then rowSaid[keyOf(it.e)] = nil end
		end
	end
	for _, b in ipairs(UI.rowPool) do if b:IsShown() and b.item then UI.paintRow(b, b.item) end end
	UI.drawShown()
	UI.drawnX, UI.drawnY = x, y
end
-- a row's words at the player's place as of the last move (UI.retext), made when it is painted
function UI.reword(it)
	it.wordsStale = nil
	local at = UI.wordsAt
	if not at then return end
	if it.tile then
		local d = B.Distance(it.placed, at.x, at.y)
		if d then it.right = M.led(it, yards(d)) end
	else
		it.right, it.dist = M.led(it, whereWords(it.placed, at.x, at.y)), B.Distance(it.placed, at.x, at.y)
	end
end

-- Include tooltip-only rows in pointer lookup, never in the stop list.
function UI.pointerRow() return WC.Pointed(UI.rowPool) end
-- A pooled row can change records without a pointer event. The tooltip
-- belongs to the pointed frame and its current link, not to its pool slot.
function UI.rowTip(row)
	local link = row and row.item and row.item.link
	local kind = link and (link.item and "item" or link.spell and "spell" or link.quest and "quest")
	local id = kind and link[kind]
	if UI.tipRow == row and UI.tipKind == kind and UI.tipID == id then return end
	if UI.tipRow and GameTooltip:IsOwned(UI.tipRow) then GameTooltip:Hide() end
	UI.tipRow, UI.tipKind, UI.tipID = kind and row, kind, id
	if not id then return end
	GameTooltip:SetOwner(row, "ANCHOR_RIGHT")
	if kind == "item" then GameTooltip:SetItemByID(id)
	elseif kind == "spell" then GameTooltip:SetSpellByID(id)
	else GameTooltip:SetHyperlink(("quest:%d"):format(id)) end
	GameTooltip:Show()
end
-- Enter/leave and recycled rows both transfer the same lamp.
function UI.hover(i)
	UI.rowTip(rowOf(i))
	if UI.hoverAt == i then return end
	local was = UI.hoverAt
	UI.hoverAt = i
	if not WC.Mouse() then return end
	if rowOf(was) then UI.setLit(rowOf(was), false) end
	if rowOf(i) then UI.setLit(rowOf(i), true) end
	drawPreview()
end
function UI.choose(i)
	if WC.Mouse() or i < 0 or i > #UI.stops then return end
	local was = rowOf(UI.sel)
	if was then UI.setLit(was, false) end
	UI.sel = i
	inView(i)
	local b = rowOf(i)
	if b then UI.setLit(b, true) end
	local ent = nav:Top()
	local it = UI.items[UI.stops[i] or 0]
	ent.cursor, ent.row = it and it.key, i
	drawPreview()
end


-- The slide (the design, section 3: going in moves): the body comes in from the right over 0.15 s,
-- 24 units of travel with a fade, on a push; from the left on a pop. A change of filter, which is
-- not depth, does not slide.
local SLIDE, TRAVEL = 0.15, 24
UI.slider = CreateFrame("Frame")
local function slid(k)
	local ease = 1 - (1 - k) * (1 - k)
	UI.body:SetAlpha(ease)
	UI.shift:ClearAllPoints()
	UI.shift:SetPoint("TOPLEFT", UI.body, "TOPLEFT", UI.slideDir * TRAVEL * (1 - ease), 0)
	UI.shift:SetPoint("BOTTOMRIGHT", UI.body, "BOTTOMRIGHT", UI.slideDir * TRAVEL * (1 - ease), 0)
end
function UI.slide(dir)
	UI.slideT, UI.slideDir = 0, dir
	slid(0)
	UI.slider:SetScript("OnUpdate", function(self, dt)
		UI.slideT = UI.slideT + math.max(dt, 0)
		local k = math.min(1, UI.slideT / SLIDE)
		slid(k)
		if k >= 1 then self:SetScript("OnUpdate", nil) end
	end)
end
C.BookSlide = UI.slider -- the window test steps it

-- Moving through places -------------------------------------------------------------------------
-- the top entry's memory kept (its scroll), then a push: the place cross names
function UI.push(place)
	nav:Top().scroll = UI.vscroll
	local depth = nav:Depth()
	nav:Push(place)
	FX.done(true)
	UI.restoreScroll = nav:Depth() <= depth and nav:Top().scroll or 0
	if nav:Depth() <= depth then nav:Top().reorder = true end
	UI.slide(nav:Depth() > depth and 1 or -1)
	draw()
end
-- the top come down to a tool's place: the Compendium back at Home, the player back at the tool
local function handBack()
	local top = nav:Top().place
	if top.kind ~= "tool" then return false end
	nav:Reset()
	draw()
	top.from.back()
	return true
end
function UI.pop()
	if nav:Depth() <= 1 then return end
	FX.done(true)
	local ent = nav:Pop()
	if handBack() then return end
	ent.reorder = true
	UI.restoreScroll = ent.scroll
	UI.slide(-1)
	draw()
end
function UI.popTo(i)
	if i >= nav:Depth() then return end
	FX.done(true)
	local ent = nav:PopTo(i)
	if handBack() then return end
	ent.reorder = true
	UI.restoreScroll = ent.scroll
	UI.slide(-1)
	draw()
end
-- a List's filter (its chips): the rows change at once, no slide; the order taken anew
function UI.setFilter(key)
	local ent = nav:Top()
	if ent.filter == key or (not ent.filter and key == "all") then return end
	ent.filter, ent.order, ent.cursor, ent.row = key, nil, nil, 1
	UI.vscroll = 0
	draw()
end
-- cross: in (the row's place), or its one action
function UI.cross(stop)
	if nav:Top().place.kind == "chart" then
		if MK.visit then MK.priceVisit(nav:Top(), true); drawPreview() end
		return
	end
	if nav:Top().place.kind == "map" then
		if UI.mapChosen then UI.push(P.thing(keyOf(UI.mapChosen.e))) end
		return
	end
	stop = stop or UI.padStop()
	local it = UI.items[UI.stops[stop] or 0]
	if not it then return end
	if it.act then return it.act(rowOf(stop)) end
	-- a link to another tab (the Counter's Sell on this item): that tab, this page beneath it
	if it.go and it.go.kind == "link" then
		local top = nav:Top().place
		return WC.Companion.Open(it.go.open, it.go.arg, { key = "compendium:" .. top.id, tab = "Compendium", trail = { "Compendium", M.name(top) },
			back = function() if WC.Companion.ShowTab then WC.Companion.ShowTab("Compendium") end draw() end })
	end
	if it.go then UI.push(it.go) end
end

-- the d-pad: up and down along the stops (Home's tiles by line), left and right sideways: a tile on
-- the same line, else the List's filter
function UI.move(dx, dy)
	if nav:Top().place.kind == "map" then return UI.mapMove(dx, dy) end
	if nav:Top().place.kind == "chart" then
		local ent = nav:Top()
		if dx ~= 0 then ent.read = math.max(1, (ent.read or 1) + dx) end
		if dy ~= 0 then
			local hs = MK.houses()
			local at = 1
			for i, h in ipairs(hs) do if h == (ent.place.house or MK.house()) then at = i end end
			ent.place.house = hs[(at - 1 + dy) % #hs + 1]
			ent.read = nil
		end
		return drawPreview()
	end
	local cur = UI.slotOf[UI.sel]
	if dy ~= 0 then
		local best, bd
		if cur then
			for _, s in ipairs(UI.lines[cur.line + dy] or {}) do
				local d = math.abs(s.col - cur.col)
				if not bd or d < bd then best, bd = s, d end
			end
		else
			-- While reading between actions, the first action in the
			-- direction of travel is the next possible cursor.
			local first, last = 1, #UI.stops
			if dy < 0 then first, last = last, first end
			for i = first, last, dy do
				local s = UI.slotOf[i]
				if dy > 0 and s.top + s.h > UI.vscroll or dy < 0 and s.top < UI.vscroll + UI.viewH() then best = s; break end
			end
		end
		local at = math.max(0, math.min(UI.most(), UI.vscroll + dy * math.min(ROW_H, UI.viewH())))
		-- If both actions fit together, one press reveals the next without skipping any text.
		-- Across a longer passage, read toward it one row at a time.
		if best and (visibleSlot(best, UI.vscroll) or (visibleSlot(cur, UI.vscroll)
			and math.max(cur.top + cur.h, best.top + best.h) - math.min(cur.top, best.top) <= UI.viewH())) then
			return UI.choose(best.stop)
		end
		if at ~= UI.vscroll then
			if not visibleSlot(cur, at) and nav:Top().row ~= 0 then UI.choose(0) end
			UI.setScroll(at)
			-- Stop on a newly exposed action once all of it fits; never
			-- jump another screen over prose to reveal its far edge.
			if best and best.top >= at and best.top + best.h <= at + UI.viewH() then UI.choose(best.stop) end
		end
		return
	end
	for _, s in ipairs(cur and UI.lines[cur.line] or {}) do
		if s.col == cur.col + dx then return UI.choose(s.stop) end
	end
	if UI.model and UI.model.chips then return UI.turnChip(dx) end
	if UI.previewChartable then
		UI.previewMap = not UI.previewMap
		drawPreview()
	end
end
function UI.turnChip(dx) UI.setFilter(UI.chipBar:Turn(UI.model.chips, UI.model.chip, dx)) end

-- triangle: the Map of what the page holds; on the Map, the nearest unwalked ground
function UI.triangle()
	local ent = nav:Top()
	if ent.place.kind == "map" then return UI.mapUnwalked() end
	if ent.place.kind == "chart" then
		ent.range = (ent.range or 3) % #UI.CHART_RANGES + 1
		return drawPreview()
	end
	if ent.place.kind == "home" then return end
	local map = UI.mapOf(ent)
	if not (map and C.Map(map)) then return end
	local place = P.map(ent)
	place.map, place.items = map, UI.items
	UI.push(place)
end
-- Guide me: the one aim (WC.Aim) at the thing under the cursor (a tile's: the nearest answer), else
-- the page's thing
local function subjectRow()
	if nav:Top().place.kind == "map" then
		local c = UI.mapChosen
		if c then return { e = c.e, map = nav:Top().place.map, placed = c.placed, name = nameOf(c.e) } end
		return nil
	end
	local it = UI.items[UI.stops[UI.padStop()] or 0]
	if it and it.e and it.map then return { e = it.e, map = it.map, placed = it.placed, name = nameOf(it.e) } end
	local top = nav:Top().place
	if top.kind == "thing" then
		local e = M.thingOf(top.key)
		local at = e and (e.maps[player() or 0] and player() or lastMap(e))
		if e and at then return { e = e, map = at, name = nameOf(e) } end
	end
end
-- The guide (square, "Guide me"): the one aim (WC.Aim) at a thing's places, one owner of where the
-- arrow points for the Compendium. A thing's places are its spots (reached within a window's reach,
-- T.WINDOW), the areas it may stand in apart from them and where it moves, Sure then Weakly (each
-- reached by walking out of it again without seeing it), or a cell of ground never walked (reached once
-- walked: the cells across where its Weakly ground's edge is open, UI.openEdge, as made for its
-- occupancy when its map was shown; each reached standing within G.REACH / 2 of its middle, half a
-- cell's diagonal, so the look covers it whole: where it may walk unseen is where to look next). By
-- rank, nearest first in each: its spots (where it stands), then its areas and Sure, then Weakly, then
-- those cells; an area round a spot never takes the arrow off the spot (Lumak's, 2026-12-05). The
-- guide goes to the nearest place not yet reached this session (by the distance to its edge), and
-- moves on to the next nearest when that one is reached;
-- with none left it lets go, and at once when a record says the player reached the thing (spoke to
-- it, killed or looted it: REACHED, GD.found) (the player, 2026-12-04, via Dev: aiming at a creature
-- known only by an area, or one that roams or has several spots, was "not useful": it pointed at an
-- area's edge and let go inside). An area is its true shape (T.Shape: every point its records allow, never the
-- circle round it). Outside one the arrow points at its nearest point (taken as the place is
-- chosen); inside it the arrow gives way (the aim held with no point, WC.Aim.Hold: never the area's
-- middle, where nothing need stand), and a line says so once ("you're in its area, 60 yd across").
-- Inside an area whose ground holds heat (the player, 2026-12-04: "once you get into the heat map we
-- could literally show how hot/cold you are"), the arrow goes on to its warmest square instead
-- (GD.crown, Places.lua's T.Crown: the square of the area's walkable ground warmest by the map's heat, its
-- share there of its looks weighed by its sample, among the squares looked at UI.OCC_EMPTY times or more;
-- a tie the nearest; the square aimed at kept until another is surely warmer, by their Wilson bounds),
-- else, when any of its ground was looked at enough for the Crown to say something, to its nearest
-- ground never looked at (not just looked at by the player), with the arrow's Crown
-- round the needle (the player's pick: WC.Aim.Crown, each of twelve ways' warmest, the unknown ways
-- hollow, the ways whose warmest was gone to and found empty notched, the done mark while standing by a
-- square so gone to), and a line says the ground under the player and that square ("here 3 of 12 looks;
-- warmest 4 of 10, 12 yd"). Reaching it (within T.WINDOW of its middle) marks it gone to and found
-- empty; the thing's plate appearing there marks it seen at, never empty; either goes on to the next;
-- with none, the arrow gives way as above.
-- When the thing's nameplate appears (NAME_PLATE_UNIT_ADDED with its creature ID, read through
-- Game.lua) a line says it is in view. Only reaching a place advances the guide.
local GD = { frame = CreateFrame("Frame") }
-- a thing's places on its map for the guide
local function guidePlaces(placed)
	local out = {}
	if not placed then return out end
	for _, p in ipairs(placed.spots) do out[#out + 1] = { kind = "spot", x = p.x, y = p.y, r = T.WINDOW, rank = 1 } end
	for _, p in ipairs(B.Apart(placed)) do out[#out + 1] = { kind = "area", x = p.x, y = p.y, shape = p.shape, rank = 2 } end
	-- where it may be while it moves: Sure first, then Weakly (each walked out of once, searched)
	if placed.sure then out[#out + 1] = { kind = "area", shape = placed.sure, rank = 2 } end
	if placed.weak then out[#out + 1] = { kind = "area", shape = placed.weak, rank = 3 } end
	return out
end
GD.places = guidePlaces
local function say(text) if WC.Say then WC.Say(text) end end
-- g's creature's open edge, as ground places beside its own (above); false while its map has not
-- made it (its occupancy's, kept for where it roams)
function GD.unknown(g)
	local m = C.Map(g.map)
	local d = g.placed and g.placed.weak
	if not (d and m) then return true end
	local a = g.npc and T.OccupancyKept(C.Facts(), g.map, g.npc)
	local v = a and a.open and a.open[d]
	if v == nil then return false end
	local keys = {}
	for cell in pairs(v and v.cells or {}) do keys[#keys + 1] = cell end
	table.sort(keys)
	for _, cell in ipairs(keys) do
		g.places[#g.places + 1] = { kind = "ground", unknown = true, cell = cell, r = 0, rank = 4,
			x = (cell % m.cols + 0.5) * G.CELL, y = (math.floor(cell / m.cols) + 0.5) * G.CELL }
	end
	return true
end
-- how far the player at px, py is from guide place p: a spot's or a cell's circle's edge, an area's
-- shape's nearest point (0 inside), and that point
local function apart(p, px, py)
	if p.kind == "area" then return G.ShapeNear(p.shape, px, py) end
	return math.max(0, math.sqrt((px - p.x) ^ 2 + (py - p.y) ^ 2) - p.r), p.x, p.y
end
local function within(p, px, py)
	if p.kind == "area" then return G.InShape(p.shape, px, py) end
	return (px - p.x) ^ 2 + (py - p.y) ^ 2 <= p.r ^ 2
end
-- the arrow at place i of the guide (an area's nearest point from the player, a spot or a cell's
-- middle), or held with none while the player stands inside it
local function point(g, i, px, py)
	local p = g.places[i]
	local m = C.Map(g.map)
	if not (p and m) then return end
	local x, y = p.x, p.y
	if p.kind == "area" then
		if px and within(p, px, py) then return WC.Aim.Hold("compendium", g.key) end
		if px then
			local _, nx, ny = apart(p, px, py)
			x, y = nx, ny
		else
			-- the player off its map: a square of it (its top row's first), never a middle
			local row = p.shape.rows[p.shape.j0]
			x, y = (row[1] + 0.5) * p.shape.step, (p.shape.j0 + 0.5) * p.shape.step
		end
	end
	local label = p.kind == "area" and ("%s: the edge of where it may stand"):format(g.name)
		or p.unknown and ("%s: never looked"):format(g.name) or g.name
	WC.Aim.Set("compendium", g.key, { { map = g.map, x = x / m.w * 100, y = y / m.h * 100, label = label } }, g.name)
end
-- The Crown of area place p for the player at px, py (T.Crown, from the middle of the player's square):
-- { ways, best, under, unlooked, centre }, nil with no heat kept for it. Over the area's ground one can
-- walk (C.Ground's 4 yd cells, which hold walls out; and no cell C.Off calls none, unreachable or
-- elsewhere); squares gone to and found empty are g.hot (notched), those the creature was seen at
-- g.seenAt; the unknown squares within G.REACH of the player are marked looked at now (g.fresh: the
-- counts come in later), so the guide's unknown ground moves on as the player looks. centre "done"
-- while the player stands within T.WINDOW of a square gone to. Made again, as background work (T.CrownJob:
-- an area of thousands of squares is several ms), only when its inputs change: the heat (a new answer),
-- the place, the walking maps read further (C.ClearStamp), the player's square, what was gone to, seen or
-- looked at, the square aimed at; the last made stands meanwhile (nil before the first).
function GD.crown(g, p, px, py)
	local function count(t) local n = 0 for _ in pairs(t) do n = n + 1 end return n end
	local occ = g.npc and p.kind == "area" and T.OccupancyKept(C.Facts(), g.map, g.npc)
	if not occ then return nil end
	local S = occ.step
	local pi, pj = math.floor(px / S), math.floor(py / S)
	-- the unknown squares round the player are looked at now
	local reach = math.ceil(G.REACH / S)
	for j = pj - reach, pj + reach do
		local row = p.shape.rows[j]
		for q = 1, row and #row or 0, 2 do
			for i = math.max(row[q], pi - reach), math.min(row[q + 1], pi + reach) do
				if ((i - pi) ^ 2 + (j - pj) ^ 2) * S * S <= G.REACH * G.REACH then g.fresh[i .. " " .. j] = true end
			end
		end
	end
	local want = { occ = occ, p = p, stamp = C.ClearStamp(g.map), pi = pi, pj = pj, gone = count(g.hot), seen = count(g.seenAt),
		fresh = count(g.fresh), current = g.heat and g.heat.k }
	local function same(c)
		if not c then return false end
		for k, v in pairs(want) do if c[k] ~= v then return false end end
		return true
	end
	if not (same(g.crown) or same(g.making)) then
		-- made in the Compendium's background work, a slice a frame (T.CrownJob): until it is done the last
		-- one stands
		local m, off = C.Map(g.map), C.Off(g.map)
		local function keep(x, y)
			local cell = G.Cell(m, x, y)
			return cell ~= nil and off[cell] == nil and C.Ground(g.map, x, y, 0) ~= false
		end
		local c = want
		local job = T.CrownJob(p.shape, occ, pi, pj, keep, g.hot, g.seenAt, g.fresh, want.current, UI.OCC_EMPTY)
		g.making = c
		WC.Background(function(stop)
			if g.making ~= c then return true end -- another took its place
			if not job.Step(function() return debugprofilestop() < stop end) then return false end
			c.ways, c.best, c.under, c.unlooked, c.known = job.ways, job.best, job.under, job.unlooked, job.known
			for k in pairs(g.hot) do
				local i, j = k:match("^(%-?%d+) (%-?%d+)$")
				if i and ((i + 0.5) * S - px) ^ 2 + ((j + 0.5) * S - py) ^ 2 <= T.WINDOW ^ 2 then c.centre = "done" end
			end
			g.crown, g.making = c, nil
			return true
		end)
	end
	return g.crown
end
-- the nearest place not reached from the player (by its edge; 0 inside), else the first not reached;
-- the place already gone to wins a tie (standing in two overlapping areas, the guide stays with the
-- one it was taking the player to)
-- the place to go to: of those not reached, the first rank's (its spots, then its areas and Sure,
-- then Weakly, then its open edge's ground), nearest first
local function nearest(g, px, py)
	local best, bd, br
	for i, p in ipairs(g.places) do
		if not g.reached[i] then
			local d, r = px and apart(p, px, py) or i, p.rank or 1
			if not br or r < br or (r == br and (d < bd or (d == bd and i == g.target))) then best, bd, br = i, d, r end
		end
	end
	return best
end
function GD.stop()
	GD.cur = nil
	GD.frame:SetScript("OnUpdate", nil)
	GD.frame:UnregisterAllEvents()
	if WC.Aim.Holds("compendium") then WC.Aim.Release("compendium") end
end
-- a record that says the player reached the thing (REACHED: spoke to it, killed or looted it): found,
-- said once, and the aim let go
function GD.found()
	local g = GD.cur
	if not g then return end
	say(("%s: you're there"):format(g.name))
	GD.stop()
end
-- the guide's state again: what is reached, the place to go to, the arrow
function GD.step(inView)
	local g = GD.cur
	if not g then return end
	if not WC.Aim.Holds("compendium", g.key) then
		-- another page took the aim, or the player let go
		GD.cur = nil
		GD.frame:SetScript("OnUpdate", nil)
		GD.frame:UnregisterAllEvents()
		return
	end
	-- a moving creature's tiers, once made (UI.tiersFor), its places beside its own
	if g.placed and g.placed.moved and not g.tiersIn and UI.tiersFor(g.e, g.map, g.placed) then
		g.tiersIn = true
		for _, p in ipairs(guidePlaces({ spots = {}, areas = {}, sure = g.placed.sure, weak = g.placed.weak })) do g.places[#g.places + 1] = p end
	end
	-- its tiers still being made (in the page's slice): nothing to go to yet, never "all searched"
	if g.placed and g.placed.moved and not g.tiersIn and #g.places == 0 then return end
	if not g.unknownIn then g.unknownIn = GD.unknown(g) end
	local pmap, px, py = player()
	local here = pmap == g.map and px
	-- each area the player stands in, apart (a thing's areas may overlap: standing in two at once,
	-- each is walked out of on its own)
	for i, p in ipairs(g.places) do
		if not g.reached[i] then
			if p.kind == "ground" then
				if p.unknown then
					if here and (px - p.x) ^ 2 + (py - p.y) ^ 2 <= (G.REACH / 2) ^ 2 then g.reached[i] = true end
				elseif C.Whole(g.map)[p.cell] then g.reached[i] = true end
			elseif here then
				local inside = within(p, px, py)
				if p.kind == "spot" then
					if inside then g.reached[i], g.last = true, i end
				elseif inside then
					g.insides[i] = true
				elseif g.insides[i] then
					-- walked out of it without seeing it: searched
					g.insides[i], g.reached[i], g.last = nil, true, i
				end
			end
		end
	end
	-- the hot square gone to, reached
	if g.heat and here and (px - g.heat.x) ^ 2 + (py - g.heat.y) ^ 2 <= T.WINDOW ^ 2 then
		if inView then
			g.seenAt[g.heat.k], g.hot[g.heat.k] = true, nil
		elseif not g.seenAt[g.heat.k] then
			g.hot[g.heat.k] = true
		end
	end
	local i = nearest(g, here and px or nil, here and py or nil)
	if not i then
		-- every place reached: said once, so a press at the thing itself is never silent
		local last = g.last and g.places[g.last]
		if not g.seen then
			say(last and last.kind == "spot" and ("%s: you're there"):format(g.name)
				or ("%s: every place it may stand is searched"):format(g.name))
		end
		return GD.stop()
	end
	-- in an area only while on its map with a place: off it (a battleground, an instance) the areas entered
	-- before stand, and nothing of here is asked
	g.inside = here and g.insides[i] and i or nil
	-- in it with heat: the arrow at its warmest square, else its nearest ground never looked at, the Crown round it
	local c = g.inside and GD.crown(g, g.places[i], px, py)
	local hot = c and (c.best or c.known and c.unlooked)
	if hot then
		local yd = math.floor(math.sqrt(hot.d2) + 0.5)
		if not (g.heat and g.heat.k == hot.k) then
			g.heat = hot
			local m, u = C.Map(g.map), c.under
			local here = u and u.looks >= UI.OCC_EMPTY and ("%d of %d looks"):format(u.there, u.looks) or "never looked at"
			local label
			if hot == c.best then
				say(("%s: here %s; warmest %d of %d, %d yd"):format(g.name, here, hot.there, hot.looks, yd))
				label = ("%s: warmest, %d of %d looks"):format(g.name, hot.there, hot.looks)
			else
				say(("%s: here %s; nearest never looked at, %d yd"):format(g.name, here, yd))
				label = ("%s: never looked at"):format(g.name)
			end
			WC.Aim.Set("compendium", g.key, { { map = g.map, x = hot.x / m.w * 100, y = hot.y / m.h * 100, label = label } }, g.name)
			c.sent = false
		end
		if not c.sent then
			WC.Aim.Crown("compendium", g.key, c.ways, c.centre)
			c.sent = true
		end
		g.target, g.wasInside = i, "heat"
		return
	end
	g.heat = nil
	-- the target's area, when the player stands in it: the arrow gives way, said once per entry
	if g.inside and not g.said[i] then
		g.said[i] = true
		local box = G.ShapeBox(g.places[i].shape)
		say(("%s: you're in its area, %d yd across"):format(g.name, math.floor(math.max(box[3] - box[1], box[4] - box[2]) + 0.5)))
	end
	local inside = g.inside == i
	if i ~= g.target or inside ~= g.wasInside then
		g.target, g.wasInside = i, inside
		point(g, i, here and px or nil, here and py or nil)
	end
end
-- A plate identifies the creature in view. It gives no position for it.
function GD.plate(unit)
	local g = GD.cur
	if not (g and g.npc and R.UnitNpc(unit) == g.npc) then return end
	say(("%s in view"):format(g.name))
	g.seen = true
	GD.step(true)
end
local since = 0
local function tick(_, elapsed)
	since = since + elapsed
	if since < 0.5 then return end
	since = 0
	GD.step()
end
GD.frame:SetScript("OnEvent", function(_, _, unit) GD.plate(unit) end)
-- a guide to sub ({ e, map, placed, name }) or to ground ({ key, map, cell, x, y, name })
function GD.start(sub)
	-- a thing only seen during a holiday is not sent to while none of them is on: it is away
	local when, on
	if sub.e then when, on = FX.during(sub.e) end
	if when and not on then
		if WC.Say then WC.Say(("%s: only during %s, not on now"):format(sub.name or nameOf(sub.e), when)) end
		return
	end
	local places
	if sub.cell then
		places = { { kind = "ground", x = sub.x, y = sub.y, r = 0, cell = sub.cell } }
	else
		places = guidePlaces(sub.placed or placeOf(sub.e, sub.map))
	end
	local moving = not sub.cell and (sub.placed or placeOf(sub.e, sub.map) or {}).moved
	if (#places == 0 and not moving) or not C.Map(sub.map) then return end
	GD.cur = { key = sub.key or keyOf(sub.e), npc = sub.e and sub.e.npc, e = sub.e, map = sub.map, name = sub.name, places = places, reached = {}, insides = {}, said = {}, hot = {}, seenAt = {}, fresh = {},
		since = GetServerTime(), -- a record from before this is not the player reaching it now
		placed = not sub.cell and (sub.placed or placeOf(sub.e, sub.map)) or nil }
	-- held first, so the step that points the arrow finds the guide its own
	WC.Aim.Hold("compendium", GD.cur.key)
	GD.frame:SetScript("OnUpdate", tick)
	if GD.cur.npc then GD.frame:RegisterEvent("NAME_PLATE_UNIT_ADDED") end
	GD.step()
end
C.BookGuide = GD -- the window test walks the player through a guide
C.BookDuring = FX.during -- and reads what a holiday's creature says
-- The Compendium's background work, one job of WC.Background's (its slice the frame's one budget,
-- out of a fight): while the page is shown, its readers, layers and heat map (UI.pageWork, set as
-- the page is built); while it is hidden, ready before the first look (the player, 2026-12-04):
-- once the journal is read, the places of the creatures seen on the player's map are solved, and
-- again for a map the player comes to, and the search's index built. It sleeps while nothing is
-- left; C.BookWork() wakes it.
do
	local warmedMap
	local function background(stop)
		sliceEnd = stop
		frameNo = frameNo + 1
		if page and page:IsVisible() and UI.pageWork then
			UI.pageWork()
			return false -- shown, it works every frame the page is open
		end
		if not C.Ready() then return true end -- the journal's end wakes it (C.OnSeen, below)
		local map = player()
		if map and map ~= warmedMap then
			warmedMap = map
			C.Walk(map)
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
		-- Neither search nor creature locations depend on the other. Alternate
		-- first use of the hidden tab's slice; both keep the same deadline.
		local indexFirst = frameNo % 2 == 0
		if indexFirst then FX.work() end
		resolve()
		solve()
		if not indexFirst then FX.work() end
		local log = C.LoadLog.warm
		if log and not log.ended then log.frames = log.frames + 1 end
		-- Empty queues between claim/item/recipe phases are not a finished index.
		if FX.built and not job and not next(restale) and qHead > qTail and FX.qh > FX.qt then
			if log and not log.ended then
				if C.LoadLog.pendingClaimZones == 0 then
					log.ended = GetTime()
					if WC.StartupMark then WC.StartupMark("Map and index warm", log.map) end
				elseif WC.StartupMark then WC.StartupMark("Map/index awaiting zone data", C.LoadLog.pendingClaimZones) end
			end
			return true
		end
		return false
	end
	function C.BookWork() WC.Background(background) end
	local wake = CreateFrame("Frame")
	wake:RegisterEvent("PLAYER_ENTERING_WORLD")
	wake:RegisterEvent("ZONE_CHANGED_NEW_AREA")
	wake:RegisterEvent("ZONE_CHANGED")
	wake:RegisterEvent("ZONE_CHANGED_INDOORS")
	wake:RegisterEvent("PLAYER_REGEN_ENABLED")
	wake:RegisterEvent("TOOLTIP_DATA_UPDATE")
	wake:RegisterEvent("UNIT_NAME_UPDATE")
	wake:RegisterEvent("NAME_PLATE_UNIT_ADDED")
	wake:SetScript("OnEvent", function(_,event,arg)
		if event=="TOOLTIP_DATA_UPDATE" or event=="UNIT_NAME_UPDATE" or event=="NAME_PLATE_UNIT_ADDED" then
			C.NpcUpdate(event,arg)
		else
			if event=="PLAYER_REGEN_ENABLED" and page and page:IsVisible() then listDirty = true end
			FX.retryZones(); C.BookWork()
		end
	end)
	C.OnSeen(function() if C.Ready() then C.BookWork() end end)
end
-- The search's box: a box of ours over Home's search row (UIParent's, made at load and anchored to
-- the protected window, so the controller's keyboard writes into no box inside a protected frame;
-- Simple Controller: Keyboard names it safe). Cross focuses it, nothing more: the player types with
-- what types into a focused box (the keyboard addon's own key, or the keys). Enter keeps the words,
-- Escape clears them, a click elsewhere or the keyboard addon closing on it keeps them (a focused
-- box keeps the pad's buttons, so it lets go then). Each change of the words searches again
-- (FX.search) and draws Home, the cursor staying on the box; circle then clears them.
FX.box = S.FieldBox("WowCompanionFindBox")
FX.box:SetMaxLetters(60)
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
-- the box lives while its row does: the row gone from the screen (the window closed, another tab
-- or place, the row repainted as another thing) lets it go, the words kept; asked each frame the
-- box is shown (Buying's stood alone over the world when the window closed, 2026-12-05)
FX.box:SetScript("OnUpdate", function()
	local b = FX.boxRow
	if not (b and b:IsVisible() and b.item and b.item.key == "home:find") then FX.done(true) end
end)
if SimpleControllerKeyboard and SimpleControllerKeyboard.OnClosed then
	SimpleControllerKeyboard.OnClosed(function(served) if served == FX.box then FX.done(true) end end)
end
-- circle at Home with words asked: the words cleared, Home's own rows back
function FX.clear()
	FX.search("")
	if page and page:IsVisible() then draw() end
end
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
	box:Over(b, b.name, 36)
	FX.boxRow = b
	FX.typing = true
	box:SetText(FX.want or FX.query)
	box:Show()
	box:SetFocus()
	box:SetCursorPosition(#(FX.want or FX.query))
end



-- A guide command is identified by both its subject and its current action (start or stop).
function GD.intent()
	local ent = nav:Top()
	local g = ent.place.kind == "map" and UI.mapGround
	local r = not g and subjectRow()
	local key = g and ("ground:%d:%d"):format(ent.place.map, g.cell) or r and keyOf(r.e)
	if key then return key, WC.Aim.Holds("compendium", key), r, g end
end
function GD.label()
	local key, held, r, g = GD.intent()
	if key and WC.Aim.Can() and (held or g or #GD.places(r.placed or placeOf(r.e, r.map)) > 0) then return WC.Aim.Words(held) end
end
function GD.toggle()
	local key, held, r, g = GD.intent()
	if not key then return end
	if held then GD.stop() else
		GD.start(r or { key = key, map = nav:Top().place.map, cell = g.cell, x = g.x, y = g.y, name = "Ground never walked" })
	end
end
function UI.updateMapGuide()
	if not (WC.Mouse() and nav:Top().place.kind == "map") then return end
	local label = GD.label()
	UI.mapGuide:SetShown(label ~= nil)
	if label ~= UI.mapGuide.label then
		UI.mapGuide.label = label
		if label then UI.mapGuide:SetLabel(label) end
	end
end

-- Subjects of mouse commands come from the named row or the displayed map,
-- never from a pad cursor. Keep coordinates even for a location with no NPC.
function UI.openSubjectMap(map, r)
	if not (map and C.Map(map)) then return end
	local place = P.map(nav:Top())
	place.map, place.items, place.fromPointer = map, UI.items, true
	if r then
		place.subject = { e = r.e, map = map, key = r.e and keyOf(r.e) or r.key,
			placed = r.placed or (r.e and placeOf(r.e, map)) }
	end
	UI.push(place)
end
function M.openPoint(b)
	local it = b and b.item
	if it and it.placed then UI.openSubjectMap(it.map, it) end
end
function UI.rowMenu(b)
	local it, ent = b.item, nav:Top()
	local map = it and (it.map or it.zone)
	if not (map and C.Map(map)) then return end
	local key, id = it.key, it.e and keyOf(it.e)
	local function current()
		local r = b.item
		if page:IsVisible() and WC.Mouse() and nav:Top() == ent and b:IsVisible() and r and r.key == key
			and (r.map or r.zone) == map and (r.e and keyOf(r.e)) == id then return r end
	end
	MenuUtil.CreateContextMenu(b, function(_, menu)
		menu:CreateButton("Show on map", function()
			local r = current()
			if r then UI.openSubjectMap(map, r) end
		end)
		UI.guideChoice(menu, current)
	end)
end
function UI.guideWords(r)
	if not (r and r.e and WC.Aim.Can()) then return end
	local id, map = keyOf(r.e), r.map
	local held = WC.Aim.Holds("compendium", id)
	if not held and #GD.places(r.placed or placeOf(r.e,map)) == 0 then return end
	return WC.Has("nav","aim") and (held and "Stop guiding" or "Guide me") or WC.Aim.Words(held), id, map, held
end
function UI.guideChoice(menu, current)
	local words,id,map,held = UI.guideWords(current())
	if not words then return end
	menu:CreateButton(words, function()
		local row = current()
		if not (row and row.e and keyOf(row.e)==id and row.map==map and WC.Aim.Can()) then return end
		if held ~= WC.Aim.Holds("compendium",id) then return end
		if held then GD.stop() else GD.start({e=row.e,map=map,placed=row.placed or placeOf(row.e,map),name=nameOf(row.e)}) end
	end)
end
function UI.pageMap()
	local sub = UI.previewSubject
	if sub and sub.map then return sub.map, sub end
end
function UI.updatePreviewTools()
	local kind = nav:Top().place.kind
	-- A hovering row has a read-only preview and its own right-click menu.
	-- Only stable page content has controls across the gutter.
	local show = WC.Mouse() and not UI.hoverAt and kind ~= "map" and kind ~= "chart"
	UI.previewTools:SetShown(show and UI.homeRoom)
	local map = show and UI.pageMap()
	local mapped = map and C.Map(map) and true or false
	local width = UI.preview:GetWidth()
	local heat = show and UI.mini:IsShown() and UI.previewSubject and E.heatKey ~= nil
	local actions = show and (UI.previewChartable or UI.guideWords(UI.previewSubject))
	UI.views:SetShown(actions or heat and width < 70)
	UI.expand:SetShown(mapped and (not UI.homeRoom or width >= 70 or not UI.views:IsShown()) or false)
	local owner = UI.homeRoom and UI.previewTools or UI.trail
	if UI.expand:GetParent() ~= owner then UI.expand:SetParent(owner) end
	UI.expand:ClearAllPoints()
	if UI.homeRoom then UI.expand:SetPoint("RIGHT", UI.previewTools)
	else UI.expand:SetPoint("RIGHT", UI.count, "LEFT", -4, 0) end
	UI.heatControl:SetShown(heat and width >= (actions and 116 or 70) or false)
	UI.heatControl.word:SetText(UI.heat and "Heat on" or "Heat off")
end
function UI.makeMouseControls()
	local function small(parent, label, atlas, tip, click)
		local b = CreateFrame("Button", nil, parent)
		b:SetSize(atlas and 23 or 46, 22)
		local art
		if atlas then
			art = b:CreateTexture(nil, "ARTWORK")
			art:SetSize(16,16); art:SetPoint("CENTER"); art:SetAtlas(atlas)
		else
			art = b:CreateFontString(nil, "OVERLAY", S.FONT.caption)
			art:SetPoint("CENTER"); art:SetText(label); b.word=art
		end
		local function paint(alpha) art:SetAlpha(alpha) end
		paint(0.82)
		b:SetScript("OnEnter",function(self)
			paint(1); GameTooltip:SetOwner(self, "ANCHOR_RIGHT"); GameTooltip:SetText(tip); GameTooltip:Show()
		end)
		b:SetScript("OnLeave",function(self)
			paint(0.82); if GameTooltip:IsOwned(self) then GameTooltip:Hide() end
		end)
		b:SetScript("OnMouseDown",function() paint(0.55) end)
		b:SetScript("OnMouseUp",function(self) paint(self:IsMouseOver() and 1 or 0.82) end)
		b:SetScript("OnClick",click); WC.MarkIgnored(b)
		return b
	end
	UI.previewTools = CreateFrame("Frame",nil,UI.shift)
	UI.previewTools:SetPoint("BOTTOMLEFT", UI.preview, "TOPLEFT")
	UI.previewTools:SetPoint("BOTTOMRIGHT", UI.preview, "TOPRIGHT")
	UI.previewTools:SetHeight(23)
	UI.expand = small(page,nil,"common-icon-zoomin","Expand map",function()
		local map,r = UI.pageMap()
		UI.openSubjectMap(map,r)
	end)
	UI.views = small(UI.previewTools,"View",nil,"Preview options",function(self)
		local ent=nav:Top()
		local map,initial=UI.pageMap()
		local id=initial and initial.e and keyOf(initial.e)
		local function current()
			local m,r=UI.pageMap()
			if page:IsVisible() and WC.Mouse() and ent==nav:Top() and m==map and (r and r.e and keyOf(r.e))==id then return r end
		end
		MenuUtil.CreateContextMenu(self,function(_,menu)
			if UI.previewChartable then
				for i,word in ipairs({"Map","Prices"}) do
					menu:CreateButton(word,function()
						if page:IsVisible() and WC.Mouse() and nav:Top()==ent and UI.previewChartable then UI.previewMap=i==1; drawPreview() end
					end)
				end
			end
			if map and not UI.expand:IsShown() then menu:CreateButton("Expand map",function()
				local r=current(); if r then UI.openSubjectMap(map,r) end
			end) end
			if id and E.heatKey and not UI.heatControl:IsShown() then
				local on = UI.heat
				menu:CreateButton(on and "Hide heat" or "Show heat",function() if current() and E.heatKey and UI.heat==on then UI.toggleHeat() end end)
			end
			UI.guideChoice(menu,current)
		end)
	end)
	UI.views:SetPoint("LEFT")
	UI.heatControl=small(UI.previewTools,"Heat",nil,"Toggle heat map",function()
		if E.heatKey then UI.toggleHeat() end
	end)
	UI.heatControl:SetPoint("RIGHT",-24,0)
	UI.clearFind=small(UI.content,nil,"common-search-clearbutton","Clear search",function()
		if FX.typing then FX.box:SetText("") else FX.clear() end
	end)
	UI.clearFind:Hide()
	-- Keep the secure click target off the scroll rows and page: clip under UIParent
	-- with a combat state driver, positioned in screen coordinates like ErrandsRoute/CounterMouse.
	local clip=CreateFrame("Frame",nil,UIParent)
	clip:SetClipsChildren(true)
	clip:EnableMouse(false)
	local b=CreateFrame("Button",nil,clip,"SecureActionButtonTemplate,SecureHandlerStateTemplate")
	UI.rowPress, UI.rowPressClip = b, clip
	b:SetAttribute("type1","macro"); b:SetAttribute("useOnKeyDown",false); b:RegisterForClicks("LeftButtonUp")
	b:SetAttribute("_onstate-fight", [[if newstate == "combat" then self:SetAttribute("macrotext1", nil); self:Hide() end]])
	if RegisterStateDriver then RegisterStateDriver(b,"fight","[combat] combat; free") end
	b:Hide(); WC.MarkIgnored(b)
	if UI.scroll:GetScript("OnMouseWheel") then
		b:EnableMouseWheel(true)
		b:SetScript("OnMouseWheel",function(_,d) UI.scroll:GetScript("OnMouseWheel")(UI.scroll,d) end)
	end
	local function command(self)
		local row=self.targetRow
		if not InCombatLockdown() and WC.Mouse() and self:IsVisible() and row and row.item and row.item.secure
			and UI.painted[row.stop]==row then return nav:Top(), row.item.secure end
	end
	local function positionRowPress()
		if InCombatLockdown() then return end
		local row=b.targetRow
		if not (row and WC.Mouse() and page and page:IsVisible() and row:IsVisible() and row.item and row.item.secure and UI.painted[row.stop]==row) then
			b.origin=nil; b:Hide(); return
		end
		if UI.scroll.GetRect and row.GetRect then
			local sx,sy,sw,sh=UI.scroll:GetRect()
			local rx,ry,rw,rh=row:GetRect()
			if not (sx and rx) or ry+rh<=sy or ry>=sy+sh then b.origin=nil; b:Hide(); return end
			local k=UI.scroll:GetEffectiveScale()/UIParent:GetEffectiveScale()
			local z,layer=row:GetFrameLevel()+4,UI.scroll:GetFrameStrata()
			if sx~=b.sx or sy~=b.sy or sw~=b.sw or sh~=b.sh or rx~=b.rx or ry~=b.ry or rw~=b.rw or rh~=b.rh or k~=b.k or z~=b.z or layer~=b.layer then
				b.origin=nil
				b.sx,b.sy,b.sw,b.sh,b.rx,b.ry,b.rw,b.rh,b.k,b.z,b.layer=sx,sy,sw,sh,rx,ry,rw,rh,k,z,layer
				clip:SetScale(k); clip:SetFrameStrata(layer); clip:SetFrameLevel(z)
				clip:ClearAllPoints(); clip:SetPoint("BOTTOMLEFT",UIParent,"BOTTOMLEFT",sx,sy); clip:SetSize(sw,sh)
				b:ClearAllPoints(); b:SetPoint("BOTTOMLEFT",clip,"BOTTOMLEFT",rx-sx,ry-sy); b:SetSize(rw,rh)
			end
		end
		b:Show()
	end
	UI.positionRowPress=positionRowPress
	b:SetScript("OnMouseDown",function(self,btn) if btn=="LeftButton" then self.origin,self.cmd=command(self) end end)
	b:SetScript("OnEnter",function(self) if self.targetRow then UI.hover(self.targetRow.stop) end end)
	b:SetScript("OnLeave",function(self) self.origin=nil; UI.hover(nil) end)
	b:SetScript("OnHide",function(self) self.origin=nil end)
	b:SetScript("OnUpdate",positionRowPress)
	UI.scroll:HookScript("OnHide",function() b.origin=nil; if not InCombatLockdown() then b:Hide() end end)
	b:HookScript("PreClick",function(self)
		if InCombatLockdown() then return end
		positionRowPress()
		local ent,cmd=command(self)
		self:SetAttribute("macrotext1",ent and ent==self.origin and cmd==self.cmd and cmd or nil)
		self.origin=nil
	end)
	b:HookScript("PostClick",function(self) if not InCombatLockdown() then self:SetAttribute("macrotext1",nil) end end)
	b:SetPushedTexture([[Interface\Buttons\WHITE8X8]])
	b:GetPushedTexture():SetVertexColor(0,0,0,0.35)
end
function UI.attachRowActions()
	local field,action
	if WC.Mouse() then
		for _,b in pairs(UI.painted) do
			if b.item.box and FX.asked() then field=b elseif b.item.secure then action=b end
		end
	end
	local x=UI.clearFind
	local old=x:GetParent()
	if old.field and old~=field then old.field:SetLens(true) end
	if field then field.field:SetLens(false) end
	if field then
		if old~=field then x:SetParent(field); x:ClearAllPoints(); x:SetPoint("RIGHT",-4,0) end
		x:Show()
	else x:Hide() end
	if InCombatLockdown() then return end
	local press=UI.rowPress
	if action then
		if press.targetRow~=action then press.origin=nil; press.targetRow=action end
		UI.positionRowPress()
	else
		press.origin=nil; press.targetRow=nil; press:Hide()
	end
end

-- the page's frames: the trail in the window's header band (p.host.head, as the tool pages' header:
-- the shared service indicators, the back arrow, the crumbs, the place's name in the title face,
-- the count at the right), the
-- chips' strip at the well's top on a List with a filter, and the body: the rows column on the dark
-- stone, the preview beside it on the light (Home's rows wider, for its tiles; a page too narrow
-- for a map worth reading beside them has the rows alone). Its keys are said by the window's one
-- legend (pad.prompts).
local function build(p)
	page = p
	S.PageRock(p)
	UI.trail = p.host.head
	UI.indicators = S.HeadIndicators(UI.trail, function()
		UI.trailKey = nil
		if nav:Depth() > 0 then drawTrail() end
	end)
	UI.back = CreateFrame("Button", nil, UI.trail)
	UI.back:SetSize(24, 24)
	UI.back:SetPoint("LEFT", UI.trail, "LEFT", PAD + UI.indicators:Room() - 6, 0)
	local lt = UI.back:CreateTexture(nil, "ARTWORK")
	lt:SetAllPoints()
	lt:SetAtlas("common-icon-backarrow")
	lt:SetVertexColor(S.BRONZE_LIT[1], S.BRONZE_LIT[2], S.BRONZE_LIT[3])
	S.Hover(UI.back)
	UI.back:SetScript("OnClick", function() UI.pop() end)
	UI.back:SetScript("OnEnter", function(self)
		local under = nav:Under()
		if not under then return end
		GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
		GameTooltip:SetText(M.name(under.place))
		GameTooltip:Show()
	end)
	UI.back:SetScript("OnLeave", function() GameTooltip:Hide() end)
	UI.count = UI.trail:CreateFontString(nil, "OVERLAY", S.FONT.row)
	UI.count:SetJustifyH("RIGHT")
	UI.count:SetWordWrap(false)
	UI.count:SetPoint("RIGHT", UI.trail, "RIGHT", -S.HEAD_END, S.HeadLine(S.SIZE.row))
	UI.measure = UI.trail:CreateFontString(nil, "OVERLAY", S.FONT.title)
	UI.measure:Hide()
	UI.chipBar = S.Chips(p)
	UI.chipBar:SetPoint("TOPLEFT")
	UI.chipBar:SetPoint("TOPRIGHT")
	UI.body = CreateFrame("Frame", nil, p)
	UI.body:SetPoint("TOPLEFT")
	UI.body:SetPoint("BOTTOMRIGHT")
	-- the slide moves this, inside the body
	UI.shift = CreateFrame("Frame", nil, UI.body)
	UI.shift:SetPoint("TOPLEFT")
	UI.shift:SetPoint("BOTTOMRIGHT")
	UI.dark = S.Well(UI.shift, "you", S.DEEPER, true)
	UI.light = S.Well(UI.shift, "claude", nil, false, { "Top" })
	UI.scroll = CreateFrame("ScrollFrame", nil, UI.shift)
	UI.content = CreateFrame("Frame", nil, UI.scroll)
	UI.content:SetSize(1, 1)
	UI.scroll:SetScrollChild(UI.content)
	UI.scroll:EnableMouseWheel(true)
	UI.scroll:SetScript("OnMouseWheel", function(_, delta)
		UI.setScroll(UI.vscroll - delta * 30)
	end)
	-- rows running on under the list's foot fade into it (at Medium Home's tiles were cut through
	-- with no sign of more)
	UI.fade = CreateFrame("Frame", nil, UI.scroll) -- the scroll's own: gone with it (the Map)
	UI.fade:SetPoint("BOTTOMLEFT", UI.scroll, "BOTTOMLEFT")
	UI.fade:SetPoint("BOTTOMRIGHT", UI.scroll, "BOTTOMRIGHT")
	UI.fade:SetHeight(24)
	UI.fade:SetFrameLevel(UI.scroll:GetFrameLevel() + 10)
	UI.fade.art = UI.fade:CreateTexture(nil, "OVERLAY")
	UI.fade.art:SetTexture([[Interface\Common\ShadowOverlay-Bottom]])
	UI.fade.art:SetAllPoints()
	UI.preview = CreateFrame("Frame", nil, UI.shift)
	-- its lines never run on past the well's foot (at Small they stood over the legend)
	UI.preview:SetClipsChildren(true)
	for i = 1, 8 do
		local f = UI.preview:CreateFontString(nil, "OVERLAY", S.FONT.caption)
		f:SetJustifyH("LEFT")
		f:SetWordWrap(true)
		f:Hide()
		UI.facts[i] = f
	end
	-- the bar while a list has nothing to show yet, and Home's in its status line (UI.paintItem places it)
	UI.bar = S.Progress(UI.shift)
	UI.bar:SetPoint("TOPLEFT", UI.scroll, "TOPLEFT", 10, -60)
	UI.bar:SetPoint("TOPRIGHT", UI.scroll, "TOPRIGHT", -10, -60)
	UI.bar:Hide()
	UI.walkBar = S.Progress(UI.preview) -- the zone's walked share, under Home's map (UI.zoneFacts)
	UI.walkBar:Hide()
	UI.homeBar = S.Progress(UI.content)
	UI.homeBar:SetHeight(STATUS_H - 8)
	UI.homeBar:Hide()
	-- an item's prices over time, in the preview's place or across the page (the Chart)
	UI.chart = WC.Chart(UI.preview)
	UI.chart:SetPoint("TOPLEFT", 2, -2)
	UI.chart:Hide()
	UI.chartHouse = S.Button(UI.chart)
	UI.chartRange = S.Button(UI.chart)
	UI.chartRefresh = S.Button(UI.chart)
	UI.chartRefresh:SetPoint("BOTTOMRIGHT", UI.chart, "TOPRIGHT", -16, 2)
	WC.MarkIgnored(UI.chartRefresh)
	UI.chartRefresh:SetScript("OnClick", function()
		local ent = nav:Top()
		if WC.Mouse() and ent.place.kind == "chart" and MK.visit and MK.visit.ent == ent then
			MK.priceVisit(ent, true); drawPreview()
		end
	end)
	-- Button art extends 16 beyond each hit area; leave 4 between the painted ends.
	UI.chartHouse:SetPoint("BOTTOMLEFT", UI.chart, "TOPLEFT", 16, 2)
	UI.chartRange:SetPoint("LEFT", UI.chartHouse, "RIGHT", 36, 0)
	function UI.chartFilters(ent)
		UI.chartHouse:SetLabel("House: " .. (ent.place.house or MK.house() or "Unknown"))
		UI.chartRange:SetLabel("Range: " .. UI.CHART_RANGES[ent.range or 3][2])
		local q = MK.visit
		UI.chartRefresh:SetShown(q ~= nil)
		UI.chartRefresh:SetLabel("Refresh")
		UI.chartRefresh:SetEnabled(q and not q.wait or false)
		local room = UI.chart:GetWidth() - (q and UI.chartRefresh:GetWidth()+36 or 0)
		local separate = UI.chartHouse:GetWidth() + UI.chartRange:GetWidth() + 68 <= room
		UI.chartRange:SetShown(separate)
		if not separate then UI.chartHouse:SetLabel("Filters") end
	end
	for _, button in ipairs({ UI.chartHouse, UI.chartRange }) do
		WC.MarkIgnored(button)
		button:SetScript("OnClick", function(self)
			local ent = nav:Top()
			if not WC.Mouse() or ent.place.kind ~= "chart" then return end
			MenuUtil.CreateContextMenu(self, function(_, menu)
				local both = not UI.chartRange:IsShown()
				local function pick(house, value)
					if ent ~= nav:Top() or not WC.Mouse() or not UI.chart:IsVisible() then return end
					if house then ent.place.house, ent.read = value, nil else ent.range = value end
					drawPreview()
				end
				if self == UI.chartHouse then
					if both then menu:CreateTitle("House") end
					for _, h in ipairs(MK.houses()) do
						menu:CreateRadio(h, function(value) return (ent.place.house or MK.house()) == value end,
							function(value) pick(true, value) end, h)
					end
				end
				if both or self == UI.chartRange then
					if both then menu:CreateTitle("Range") end
					for i, span in ipairs(UI.CHART_RANGES) do
						menu:CreateRadio(span[2], function(value) return (ent.range or 3) == value end,
							function(value) pick(false, value) end, i)
					end
				end
			end)
		end)
	end
	-- the preview's map, in a bark rim
	UI.mini = CreateFrame("Frame", nil, UI.preview)
	UI.mini:SetPoint("TOPLEFT", 2, -2)
	UI.mini:Hide()
	UI.view = CreateFrame("Frame", nil, UI.mini)
	UI.view:SetAllPoints()
	UI.view:SetClipsChildren(true)
	UI.canvas = CreateFrame("Frame", nil, UI.view)
	UI.canvas:SetSize(1, 1)
	local artFrame = CreateFrame("Frame", nil, UI.canvas)
	artFrame:SetAllPoints()
	UI.art = C.MapArt.New(artFrame)
	UI.fog = CreateFrame("Frame", nil, UI.canvas)
	UI.fog:SetAllPoints()
	UI.fog:SetFrameLevel(artFrame:GetFrameLevel() + 1)
	UI.shapes = CreateFrame("Frame", nil, UI.canvas)
	UI.shapes:SetPoint("TOPLEFT")
	UI.shapes:SetSize(1, 1)
	UI.shapes:SetFrameLevel(artFrame:GetFrameLevel() + 2)
	UI.marks = CreateFrame("Frame", nil, UI.canvas)
	UI.marks:SetAllPoints()
	UI.marks:SetFrameLevel(artFrame:GetFrameLevel() + 3)
	UI.arrow = UI.marks:CreateTexture(nil, "OVERLAY", nil, 7)
	if R.Atlas("UI-WorldMapArrow") then UI.arrow:SetAtlas("UI-WorldMapArrow") else UI.arrow:SetTexture([[Interface\Minimap\MinimapArrow]]) end
	UI.arrow:SetSize(ARROW, ARROW)
	UI.ring = UI.marks:CreateTexture(nil, "OVERLAY", nil, 3)
	UI.ring:SetTexture([[Interface\Minimap\MiniMap-TrackingBorder]])
	UI.ring:Hide()
	local pulse = UI.ring:CreateAnimationGroup()
	local a1 = pulse:CreateAnimation("Alpha")
	a1:SetFromAlpha(1)
	a1:SetToAlpha(0.35)
	a1:SetDuration(0.12)
	a1:SetOrder(1)
	local a2 = pulse:CreateAnimation("Alpha")
	a2:SetFromAlpha(0.35)
	a2:SetToAlpha(1)
	a2:SetDuration(0.18)
	a2:SetOrder(2)
	UI.ring.pulse = pulse
	local rim = CreateFrame("Frame", nil, UI.mini)
	rim:SetAllPoints()
	rim:SetFrameLevel(UI.mini:GetFrameLevel() + 10)
	S.BarkRim(rim, -3, -3, -3, -3)
	WC.MarkIgnored(UI.mini)
	UI.mapTools = CreateFrame("Frame", nil, UI.preview)
	UI.mapTools:SetPoint("BOTTOMLEFT", 4, 0)
	UI.mapTools:SetPoint("BOTTOMRIGHT", -4, 0)
	UI.mapTools:SetHeight(28)
	UI.mapTools:Hide()
	local options = S.Button(UI.mapTools)
	options:SetPoint("LEFT")
	options:SetLabel("Map options")
	WC.MarkIgnored(options)
	options:SetScript("OnClick", function(self)
		local ent, chosen = nav:Top(), UI.mapChosen
		MenuUtil.CreateContextMenu(self, function(_, menu)
			if chosen then
				local id = keyOf(chosen.e)
				menu:CreateButton(nameOf(chosen.e), function() MP.open(ent, id) end)
			end
			menu:CreateButton((chosen or UI.mapGround) and "Fit map to selection" or "Fit map", function()
				if ent == nav:Top() then ent.camera = nil; UI.drawMapPlace(ent) end
			end)
			menu:CreateButton("Find unwalked ground", function() if ent == nav:Top() then UI.mapUnwalked() end end)
		end)
	end)
	UI.mapHeat = S.Button(UI.mapTools)
	UI.mapHeat:SetPoint("LEFT", options, "RIGHT", 8, 0)
	WC.MarkIgnored(UI.mapHeat)
	UI.mapHeat:SetScript("OnClick", UI.toggleHeat)
	UI.mapGuide = S.Button(UI.mapTools)
	UI.mapGuide:SetPoint("RIGHT")
	WC.MarkIgnored(UI.mapGuide)
	UI.mapGuide:HookScript("OnMouseDown", function(self, button)
		if button == "LeftButton" then self.key, self.held = GD.intent() end
	end)
	UI.mapGuide:HookScript("OnLeave", function(self) self.key = nil end)
	UI.mapGuide:SetScript("OnClick", function(self)
		local key, held = GD.intent()
		if key and self.key == key and self.held == held then GD.toggle(); UI.updateMapGuide() end
		self.key = nil
	end)
	UI.makeMouseControls()
	UI.mini:EnableMouse(true)
	UI.mini:EnableMouseWheel(true)
	UI.mini:RegisterForDrag("LeftButton")
	UI.mini:SetScript("OnEnter", function(self)
		if WC.Mouse() and nav:Top().place.kind == "map" then self:SetScript("OnUpdate", MP.update); MP.update() end
	end)
	UI.mini:SetScript("OnLeave", function(self)
		MP.down = nil
		MP.clear()
		if not MP.drag then self:SetScript("OnUpdate", nil) end
	end)
	UI.mini:SetScript("OnHide", MP.stop)
	UI.mini:SetScript("OnMouseWheel", function(_, delta)
		local s, x, y = E.cur, MP.point()
		if not (WC.Mouse() and UI.shownOn and x and s and nav:Top().place.kind == "map") or MP.drag then return end
		local wx, wy = MP.world(x, y)
		local fit = E.fit(s.m, s.layer, s.VW, s.VH)
		local px = math.max(fit, math.min(math.max(fit, 16 * s.layer.layerWidth / s.m.w), s.px * 2 ^ (delta / 3)))
		MP.camera(x, y, wx, wy, px)
	end)
	UI.mini:SetScript("OnMouseDown", function(_, button)
		if button ~= "LeftButton" or nav:Top().place.kind ~= "map" then return end
		local x, y = MP.point()
		MP.down, MP.ent, MP.x = MP.hits(x, y), nav:Top(), nil
		MP.hover(x, y)
	end)
	UI.mini:SetScript("OnDragStart", function(self)
		local x, y = MP.point()
		if not (x and UI.shownOn and nav:Top().place.kind == "map") then return end
		MP.clear()
		MP.down = nil
		local wx, wy = MP.world(x, y)
		MP.drag = { ent = nav:Top(), wx = wx, wy = wy }
		self:SetScript("OnUpdate", MP.update)
	end)
	UI.mini:SetScript("OnDragStop", function(self)
		if MP.drag then MP.update(); MP.stop(self) end
		if self:IsMouseOver() then self:SetScript("OnUpdate", MP.update) end
	end)
	UI.mini:SetScript("OnMouseUp", function(_, button)
		if button ~= "LeftButton" then return end
		local down, ent = MP.down, MP.ent
		MP.down, MP.x = nil, nil
		if not down or MP.drag or ent ~= nav:Top() then return end
		local hits = MP.hits(MP.point())
		if MP.same(down, hits) then MP.click(ent, hits) end
	end)
	-- the page is one stop for Blizzard's cursor, walked by the page's own cursor: the page's
	-- whole body, shown at every place (the rows column hides on the Map and the Chart, and a
	-- hidden current button makes any QUEST_LOG_UPDATE focus the world map: a Lua error and the
	-- controller's cursor suspended, 2026-12-05)
	WC.MarkFocusable(UI.shift)
	-- Blizzard's stays on this one stop, never up onto the tabs
	WC.HoldCursor(UI.shift)
	-- the layout at every size (the design, section 6: rows = clamp(width x 0.55, 240, 340), the
	-- preview the rest, its map the preview's width and the panel's height less its lines' room: a window onto the map's art at the art's own scale both ways, never the art stretched).
	-- Home's rows hold its tiles, so its preview is the narrower side (UI.homeSplit); where there is
	-- no room for one, the rows across the page and no preview (the design, 9.1)
	local function lay()
		local W, H = UI.shift:GetWidth(), UI.shift:GetHeight()
		if W < 10 or H < 10 then return end
		local home = nav:Top().place.kind == "home"
		local LW = home and UI.homeSplit(W) or split(W)
		local kind = nav:Top().place.kind
		-- Fit at least the View hit area and expand icon. If they do not
		-- fit together, give that sliver back to the list; expand lives in the header.
		if WC.Mouse() and kind ~= "map" and kind ~= "chart" and W-LW-S.SEAM-12 < 70 then LW=W end
		local beside = LW < W
		UI.homeRoom = beside
		UI.light:SetShown(beside)
		UI.preview:SetShown(beside)
		UI.dark:ClearAllPoints()
		UI.dark:SetPoint("TOPLEFT", -S.BLEED_X, 0)
		UI.dark:SetPoint("BOTTOMRIGHT", UI.shift, "BOTTOMLEFT", LW + (beside and 0 or S.BLEED_X), -S.BLEED_Y)
		UI.light:ClearAllPoints()
		UI.light:SetPoint("TOPLEFT", LW + S.SEAM, 0)
		UI.light:SetPoint("BOTTOMRIGHT", S.BLEED_X, -S.BLEED_Y)
		UI.scroll:ClearAllPoints()
		UI.scroll:SetPoint("TOPLEFT", 4, -4)
		UI.scroll:SetPoint("BOTTOMRIGHT", UI.shift, "BOTTOMLEFT", LW - 4, 4)
		UI.content:SetWidth(LW - 8)
		UI.preview:ClearAllPoints()
		local toolsH = WC.Mouse() and 24 or 0
		UI.preview:SetPoint("TOPLEFT", LW + S.SEAM + 8, -6 - toolsH)
		UI.preview:SetPoint("BOTTOMRIGHT", -4, 4)
		local PW = W - LW - S.SEAM - 12
		-- the map takes the panel's height less its lines' room (UI.FACTS_ROOM; at three fifths of its
		-- width the panel's lower half stood empty), never taller than the art can fill at its own
		-- shape (a map's art is 3 wide by 2 high: a taller frame showed a whole zone between bands of
		-- bare stone); a panel too low for that keeps the old share
		local MW = math.max(1, PW - 4)
		UI.mini:SetSize(MW, math.max(1, math.min(math.floor(PW * 3 / 5), math.floor(H / 2)), math.min(H - 12 - toolsH - UI.FACTS_ROOM, math.floor(MW * 2 / 3))))
		UI.mapMax = UI.mini:GetHeight()
		local chartMouse = nav:Top().place.kind == "chart" and WC.Mouse()
		UI.chartHouse:SetShown(chartMouse)
		UI.chartRange:SetShown(chartMouse)
		UI.chartRefresh:SetShown(chartMouse and MK.visit ~= nil)
		UI.chart:SetPoint("TOPLEFT", 2, chartMouse and -34 or -2)
		UI.chart:SetSize(UI.mini:GetWidth(), UI.mini:GetHeight())
		if nav:Top().place.kind == "chart" then
			UI.light:Show()
			UI.preview:Show()
			UI.light:ClearAllPoints()
			UI.light:SetPoint("TOPLEFT", -S.BLEED_X, 0)
			UI.light:SetPoint("BOTTOMRIGHT", S.BLEED_X, -S.BLEED_Y)
			UI.preview:ClearAllPoints()
			UI.preview:SetPoint("TOPLEFT", 4, -4)
			UI.preview:SetPoint("BOTTOMRIGHT", -4, 4)
			UI.chart:SetSize(math.max(1, W - 12), math.max(1, H - 48 - (chartMouse and 32 or 0)))
			if chartMouse then UI.chartFilters(nav:Top()) end
		end
		if nav:Top().place.kind == "map" then
			-- the Map: the light stone across the page, the map over it, a two-line band at its foot
			UI.light:ClearAllPoints()
			UI.light:SetPoint("TOPLEFT", -S.BLEED_X, 0)
			UI.light:SetPoint("BOTTOMRIGHT", S.BLEED_X, -S.BLEED_Y)
			UI.preview:ClearAllPoints()
			UI.preview:SetPoint("TOPLEFT", 4, -4)
			UI.preview:SetPoint("BOTTOMRIGHT", -4, 4)
			UI.mini:SetSize(math.max(1, W - 12), math.max(1, H - 48 - (WC.Mouse() and 32 or 0)))
		end
		E.cur = nil
	end
	UI.shift:SetScript("OnSizeChanged", function()
		lay()
		listDirty = true
	end)
	UI.lay = lay
end

-- the game sent a name the page asked for, or the quest log changed: the page again, soon
do
	local soonWaiting
	local function soon()
		if not (page and page:IsVisible()) or soonWaiting then return end
		soonWaiting = true
		C_Timer.After(0.2, function()
			soonWaiting = false
			listDirty = true
			draw()
		end)
	end
	local names = CreateFrame("Frame")
	names:RegisterEvent("ITEM_DATA_LOAD_RESULT")
	names:RegisterEvent("QUEST_DATA_LOAD_RESULT")
	names:RegisterEvent("QUEST_LOG_UPDATE")
	names:SetScript("OnEvent", function(_, event, id, success)
		if event == "ITEM_DATA_LOAD_RESULT" then
			-- an item that came: its index entries and rows again, and the page; one the game cannot
			-- send ends the wait for every asker (askedItems, above)
			if not success then
				if askedItems[id] then askedItems[id] = "failed" end
				return
			end
			FX.arrived(FX.waitItem, id)
			MK.arrived(id)
			if askedItems[id] then soon() end
		elseif event == "QUEST_DATA_LOAD_RESULT" then
			FX.arrived(FX.waitQuest, id)
			if askedQuests[id] then soon() end
		else
			-- the quest log: what a giver's row or a quest's page says may change
			for _, it in ipairs(UI.items) do
				if (it.e and B.QuestsAt(it.e)) or (it.key and it.key:find("^quest:")) then return soon() end
			end
			if nav:Top().place.kind == "thing" then soon() end
		end
	end)
end
WC.Aim.OnChange(function() if page and page:IsVisible() then listDirty = true end end)

-- the tests open a place as a step does: Home, then the List of a door or a filter
C.BookModes = {}
C.BookModes[1] = { set = "nearby", filter = "all" }
for _, k in ipairs(B.KINDS) do C.BookModes[#C.BookModes + 1] = { set = "nearby", filter = k.key } end
C.BookModes[#C.BookModes + 1] = { set = "todo", filter = "all" }
for _, t in ipairs(B.TODO) do C.BookModes[#C.BookModes + 1] = { set = "todo", filter = t.key } end
C.BookModes[#C.BookModes + 1] = { set = "zones" }
C.BookModes[#C.BookModes + 1] = { set = "market", filter = "all" }
C.BookModes[#C.BookModes + 1] = { set = "market", filter = "sold" }
C.BookModes[#C.BookModes + 1] = { set = "market", filter = "every" }
C.BookModes[#C.BookModes + 1] = { set = "haul", filter = "all" }
C.BookModes[#C.BookModes + 1] = { set = "haul", filter = "ever" }
C.BookModes[#C.BookModes + 1] = { home = true }
-- a tool's link to a thing's page (WC.Companion.Open("thing", key, from)): the Compendium's tab,
-- the stack Home, the tool's place, the thing; circle on the thing names the tool's place and goes
-- back to the tool's tab
function C.OpenFrom(from, key)
	nav:Reset()
	nav:Push(P.tool(from))
	nav:Push(P.thing(key))
	UI.restoreScroll = 0
	if WC.Companion.ShowTab then WC.Companion.ShowTab("Compendium") end
	draw()
end
if WC.Companion.Opens then WC.Companion.Opens("thing", function(key, from) C.OpenFrom(from, key) end) end
C.BookPlaces = P -- the window test pushes places (the Chart)
C.BookPlaceOf = function(e, map) return placeOf(e, map) end -- the replay times a place's tiers
C.BookFind = FX
C.BookUI = UI
C.BookM = M
M.SERVICE = SERVICE -- the services' names (Provide.lua's roles)
function C.BookMode(i)
	local m = C.BookModes[i]
	nav:Reset()
	if not m.home then
		local names = { nearby = "Nearby", todo = "To do", zones = "Zones", haul = "Haul", market = "Market" }
		nav:Push(P.list(m.set, nil, names[m.set]))
		nav:Top().filter = m.filter
		nav:Top().order = nil
	end
	UI.restoreScroll = 0
	draw()
end
-- the place shown: a List's set ("nearby" ...), "thing", "home"
function C.BookList()
	local p = nav:Top().place
	return p.set or p.kind
end
function C.BookHolds(e) return B.Holds(e, nav:Top().filter or "all") end
function C.BookTodoFilter() return nav:Top().filter or "all" end
C.BookLevel = function() return nav:Depth() - 1 end
-- a row's words as painting makes them (a row out of view keeps stale words until painted)
function C.BookWords(it) if it.wordsStale then UI.reword(it) end return it.right end

-- Where the page's time goes, by part (WC.Perf spans: python -I tools/perf.py names them)
do
	local W = WC.Perf.Wrap
	-- Keep the page type, not a label per item: one slow draw must identify
	-- the page that drew it, not whichever page is open when the span is read.
	local model, views = M.of, {}
	function M.of(ent)
		local kind = ent.place.set or ent.place.kind
		if not views[kind] then views[kind] = W("Compendium model: " .. kind, model) end
		return views[kind](ent)
	end
	MK.work, MK.list = W("Compendium market read", MK.work), W("Compendium market list", MK.list)
	FX.work, FX.search = W("Compendium find index", FX.work), W("Compendium find", FX.search)
	-- the index's parts: an entry's words read from the game, and their place in the index (the
	-- index's work took 89 ms in one frame in the game, 2026-12-04)
	FX.fields = W("Compendium find fields", FX.fields)
	C.Find.Set = W("Compendium find set", C.Find.Set)
	solve, resolve, heatWork = W("Compendium solve", solve), W("Compendium resolve", resolve), W("Compendium heat", heatWork)
	layRows, drawPreview, drawMap = W("Compendium rows", layRows), W("Compendium preview", drawPreview), W("Compendium preview map", drawMap)
	frame, drawTrail, drawChips = W("Compendium frame", frame), W("Compendium trail", drawTrail), W("Compendium chips", drawChips)
	UI.layShapes, UI.drawMapPlace, UI.drawFog = W("Compendium shapes", UI.layShapes), W("Compendium map place", UI.drawMapPlace), W("Compendium fog", UI.drawFog)
	UI.retext, UI.wordsMoved, UI.choose = W("Compendium retext", UI.retext), W("Compendium words moved", UI.wordsMoved), W("Compendium choose", UI.choose)
	UI.paint = W("Compendium paint", UI.paint)
end
WC.Companion.AddTab("Compendium", function(p)
	build(p) -- while hidden, where making frames costs the cursor nothing
	p.pad = {

		move = function(dx, dy) UI.move(dx, dy) end,
		triangle = function() UI.triangle() end,
		-- R3: the chosen creature's heat map on or off
		stick = function() if E.heatKey then UI.toggleHeat() end end,
		cross = function() UI.cross() end,
		-- a row that is the player's press (it.secure): cross clicks the page's secure button
		crossButton = function()
			local it = nav:Top().place.kind ~= "map" and UI.items[UI.stops[UI.padStop()] or 0]
			return not WC.Mouse() and it and it.secure and UI.armPress(it.secure) or nil
		end,
		square = GD.toggle,
		squareLabel = function()
			if not WC.Mouse() then return GD.label() end
		end,
		first = function() return UI.shift end,
		-- the foot's words: cross names the row it goes into (or its action), circle the place behind
		-- (with the mouse the trail's back arrow and the window's close: `shown`), the chips' Kind
		-- (clicked) too
		prompts = function()
			local out = {}
			if WC.Mouse() then return out end
			if nav:Top().place.kind == "map" then
				if UI.mapChosen then out[1] = { "PAD1", nameOf(UI.mapChosen.e), shown = true } end
				out[#out + 1] = { "PAD2", M.name(nav:Under().place), shown = true }
				out[#out + 1] = { "PAD4", "Unwalked", shown = true }
				if E.heatKey then out[#out + 1] = { "PADRSTICK", UI.heat and "Heat off" or "Heat", shown = true } end
				return out
			end
			if nav:Top().place.kind == "chart" then
				out[1] = { "PAD2", M.name(nav:Under().place), shown = true }
				if MK.visit and not MK.visit.wait then out[#out+1] = { "PAD1", "Refresh" } end
				out[#out+1] = { "DIRPADHORIZONTAL", "Time" }
				out[#out+1] = { "DIRPADVERTICAL", nav:Top().place.house or MK.house() or "House" }
				out[#out+1] = { "PAD4", ("Range: %s"):format(UI.CHART_RANGES[nav:Top().range or 3][2]) }
				return out
			end
			local it = UI.items[UI.stops[UI.padStop()] or 0]
			if it and it.secure then
				out[1] = { "PAD1", it.name }
			elseif it and it.act then
				if not it.box or FX.canType() then out[1] = { "PAD1", it.actWords or "Open" } end
			elseif it and it.go then out[1] = { "PAD1", M.name(it.go) } end
			local under = nav:Under()
			out[#out + 1] = { "PAD2", under and M.name(under.place) or (FX.asked() and "Clear") or "Close",
				shown = under ~= nil or not FX.asked() }
			if UI.model and UI.model.chips then out[#out + 1] = { "DIRPADHORIZONTAL", "Kind", shown = true }
			elseif UI.previewChartable then out[#out + 1] = { "DIRPADHORIZONTAL", UI.previewMap and "Prices" or "Map" } end
			if nav:Top().place.kind ~= "home" then out[#out + 1] = { "PAD4", "Map" } end
			if E.heatKey and UI.mini:IsShown() then out[#out + 1] = { "PADRSTICK", UI.heat and "Heat off" or "Heat" } end
			return out
		end,
	}
	-- circle pops while there is a place under the top; at Home it clears the words asked, else it is
	-- the window's own
	local function setCircle() p.pad.circle = (nav:Depth() > 1 and UI.pop) or (FX.asked() and FX.clear) or nil end
	-- while shown: the arrow and the map's framing as the player moves and turns (E.follow); the page again when a record of what it
	-- shows came, the player's map changed, a row's distance would read differently, places it waits
	-- on were found, or the page was sized; the work in the background's slice (UI.pageWork)
	local since = 0
	local solved, heated = false, false
	-- the page's share of the background (the Compendium's job): every other turn the heat map in
	-- hand first (the shown creature's tiers, occupancy, view, open edge), else after the rest (a
	-- reader busy every frame left the shown creature's tiers none: Bounty Hunter Kolark's page never
	-- drew them in Orgrimmar, 2026-12-05); the shown thing's layers (UI.layWork: what is shown), then
	-- each reader's slice (L: the one owner of what is arriving), the fog's margin, and the stale
	-- places a draw asked for (resolveWanted). What it brought the page draws at its next tick: places
	-- found patch their rows, anything else the list anew, a heat map made its preview
	function UI.pageWork()
		local heatFirst = frameNo % 2 == 0 and heatJob ~= nil
		if heatFirst and heatWork() then heated = true end
		UI.layWork()
		-- Rows waiting for positions get the slice before an unasked search.
		local later
		for _, r in ipairs(L.R) do
			if r.index and UI.model and UI.model.needsPlaces then later = r
			elseif r.work and r.work() then
				if r.places then solved = true else listDirty = true end
			end
		end
		if later then later.work() end
		UI.fogMore()
		if resolveWanted then
			resolveWanted = false
			solved = resolve() or solved
		end
		if not heatFirst and heatWork() then heated = true end
	end
	p:SetScript("OnUpdate", WC.Perf.Wrap("Compendium tick", function(_, elapsed)
		-- its work queued in the background while it is shown (a job's error drops it from the queue)
		C.BookWork()
		setCircle()
		E.follow()
		drawArrow()
		if heated then
			heated = false
			UI.drawShown()
		end
		since = since + elapsed
		if UI.arriving and not C.BookFinding() then since = 0.5 end
		if since < 0.5 then return end
		since = 0
		UI.updateMapGuide()
		resolveWanted = true
		local map, x, y = player()
		local moved = x and (x ~= UI.drawnX or y ~= UI.drawnY) and UI.wordsMoved(map, x, y)
		if listDirty or map ~= UI.drawnMap or UI.arriving or p:GetWidth() ~= UI.drawnW or p:GetHeight() ~= UI.drawnH then
			solved = false
			draw()
			return
		end
		-- places solved and records of things shown, while the things listed stayed: their rows made
		-- again in place (the whole page only when they cannot be)
		if solved or next(touched) then
			solved = false
			if not UI.patch(touched) then return draw() end
			wipe(touched)
		end
		if moved then UI.retext(map, x, y) end
	end))
	p:HookScript("OnHide", function()
		MK.visit = nil
		UI.hoverAt = nil
		UI.rowTip(nil)
		L.W.reset()
		FX.done(true)
		C.BookWork()
	end)
	p:HookScript("OnShow", function()
		C.Read()
		-- a place that depends on where the player stands is sorted again as it is looked at anew
		nav:Top().reorder = true
		UI.lay()
		listDirty = true
		draw()
		setCircle()
	end)
	-- what the Market's reads, the trades and the bags say changes while the page is open (a scan, a
	-- purchase, a post, an auction up or gone, what is carried): a Market list's rows and an item's
	-- page say it, so the page again at the next tick
	local function again() if p:IsVisible() then listDirty = true end end
	local bus = WC.Module("Compendium")
	bus:On("INPUT_MODE", function() if p:IsVisible() then MP.stop(UI.mini); UI.lay(); draw() end end)
	for _, msg in ipairs({ "MARKET_SCAN", "AH_BOUGHT", "AUCTION_POSTED" }) do bus:On(msg, again) end
	local changes = CreateFrame("Frame")
	changes:RegisterEvent("AUCTION_HOUSE_SHOW")
	changes:RegisterEvent("AUCTION_HOUSE_CLOSED")
	changes:RegisterEvent("BAG_UPDATE_DELAYED")
	changes:RegisterEvent("OWNED_AUCTIONS_UPDATED")
	changes:SetScript("OnEvent", function(_, event)
		if event == "AUCTION_HOUSE_CLOSED" then MK.visit = nil end
		again()
	end)
end)

-- What the tab keeps for the session, by name (a memory probe through the strip walks it)
function C.BookStores()
	return { book = book, places = places, stale = stale, heats = heats, queue = queue, queued = queued,
		rowSaid = rowSaid, restale = restale, zoneAt = zoneAt, objectSpots = objectSpots, market = MK, fogs = fogs, pins = pins,
		shadows = shadows, laid = laid, find = FX, ui = UI, ease = E, loading = L, changed = changed, touched = touched,
		askedItems = askedItems, askedQuests = askedQuests, nav = nav, guide = GD }
end
