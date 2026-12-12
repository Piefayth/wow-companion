-- Compendium core state, search index (FX), place solver queue, navigation places (P),
-- loading tracker (L), and background worker (C.BookWork). Loaded unconditionally so
-- Provide.lua works independently of the UI tab mounting.
local C = HarvestChecklist
local Src = C.Sources
local B, T, G, R = C.Book, C.Places, C.Grid, C.Game
local S = WC.Style
local bs = C.BookState or {
	listDirty = true, frameNo = 0, sliceEnd = 0, asked = 0, resolveWanted = false,
	places = {}, stale = {}, heats = {}, changed = {}, touched = {}, rowSaid = {}, restale = {},
	queued = {}, zoneAt = {}, subjectOf = {}, objectSpots = {}, askedItems = {}, askedQuests = {},
}
C.BookState = bs

local ART = {
	-- a quest's marks (Style.QUEST): to take, to hand in, under way, done
	quest = S.QUEST.offered, ready = S.QUEST.ready, log = S.QUEST.log, done = S.QUEST.done,
	mark = "communities-icon-notification", -- the game's own unread dot (the Communities list's): a visit would read more
}

local SERVICE = bs.SERVICE or {}
for key, label in pairs({ banker = "Banker", taxiNode = "Flight master", binder = "Innkeeper", mailInfo = "Mailbox",
	auctioneer = "Auctioneer", stableMaster = "Stable master", battleMaster = "Battlemaster", guildBanker = "Guild bank",
	registrar = "Guild registrar", petitionVendor = "Charters", guildTabardVendor = "Guild tabards",
	talentMaster = "Talents", spiritHealer = "Spirit healer", areaSpiritHealer = "Spirit healer",
	transmogrifier = "Transmogrifier", characterBanker = "Banker", accountBanker = "Warband bank",
	blackMarketAuctioneer = "Black market" }) do SERVICE[key] = label end
-- the records that say the player reached a thing: the aim at it lets go
local REACHED = { dialog = true, vendor = true, trainer = true, offer = true, handin = true, kill = true, loot = true }

local TRAINER = { general = 0, profession = 2, pet = 3 }
local NODE_WORDS = { [182] = "Herb", [186] = "Ore" }
local CLASS = { elite = "elite", rare = "rare", rareelite = "rare elite", worldboss = "boss", minus = "weak" }
bs.TRAINER, bs.NODE_WORDS, bs.CLASS = TRAINER, NODE_WORDS, CLASS
bs.ART = ART
bs.SERVICE = SERVICE
bs.MK = bs.MK or { summary = {}, qi = 1, made = {} }
bs.M = bs.M or {}
bs.UI = bs.UI or { rowPool = {}, headPool = {}, facts = {}, items = {}, stops = {}, sel = 1,
	ROW_LEAD = 40, ROW_TAIL = 28, ROW_GAP = 8, ROW_PAD = 8, ROW_UNDER = 2,
	HEAD_OPEN = 22 }

bs.book = bs.book or B.Facts()
local changed = bs.changed          -- entry key -> true: changed since the details were drawn
-- entry key -> true: a record or a place of it since the page was drawn, while the things it holds
-- stayed: the rows of it are made again in place (UI.patch), never the whole page (a crowd's live
-- records drew the whole list every half second, 40 ms a draw in the game, 2026-12-04)
local touched = bs.touched
local function keyOf(e) return (e.npc and "npc:" .. e.npc) or "object:" .. e.object end
-- Find: the search's index (Find.lua), kept in the background from login, and the door's state
-- (its functions are below the row rules)
-- the wait (L.W) and the readers (L.R): below, with the places' reader
local L = bs.L or { W = { awaited = {} }, R = {} }
local FX = bs.FX or { zonesCaught = false, ix = C.Find.New(), dirty = {}, q = {}, qh = 1, qt = 0, built = false, waitItem = {}, waitQuest = {},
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
local places, stale = bs.places, bs.stale -- npc:map -> prepared answer (false: none); dirty answers
-- What the map made of a place after the checkpoint took the places (below, "solved"), kept on its own
-- over it (KEPT.later): see there
bs.checkpoint = bs.checkpoint or { FORMAT = 1 }
local KEPT = bs.checkpoint
-- whether a creature that moves has no walking ground yet (Places' T.Tiers being made, none carried)
function bs.walksUnknown(p) return p.moved and p.tiers == nil and p.weak == nil end
local heats = bs.heats -- npc:map -> T.Occupancy's answer as last made (false: none), shown while it is made again
-- The queue of places never solved, in tiers each emptied before the next (the player, 2026-12-09: "the
-- whole app is lazy loaded but prefetched"): SHOWN, what the page shown asked for (placeOf); NEXT, the
-- likely next, the things of the map the player is on (Nearby, To do and Home's tiles are of it), asked
-- as they come to it; REST, the rest of the book, swept in once the others are empty. Each tier is two
-- counters, head and tail (never a length asked of a table with holes: Lua 5.1's # of one emptied from
-- its head can be 0, which dropped what was left, the critique's third round). queued[key] is the best
-- tier a key waits in: asked in a better one it is queued there too, and passed over where it was.
local atOnce
local SHOWN, NEXT, REST = 1, 2, 3
bs.tiers = bs.tiers or { { h = 1, t = 0 }, { h = 1, t = 0 }, { h = 1, t = 0 } }
local tiers = bs.tiers
local queued = bs.queued
local function enqueue(e, map, key, tier, kind)
	local was = queued[key]
	if was and was <= tier then return end
	queued[key] = tier
	local l = tiers[tier]
	l.t = l.t + 1
	l[l.t] = { e = e, map = map, key = key, tier = tier, kind = kind }
end
-- whether a tier and every one before it are empty, the place in hand solved
local function drained(tier)
	if bs.job then return false end
	for i = 1, tier do
		local l = tiers[i]
		if l.h <= l.t then return false end
	end
	return true
end

-- A record redraws the list only when what a row of it would say changed (the critique's fifth
-- round: 9,980 of 10,434 unit records of a listed creature changed nothing its row says, and each
-- drew the whole list): rowSaid holds each entry's rows' words as last drawn, and a record of an
-- entry is asked for its rows' words again (rowSaying, below the row rules); a place of it shown
-- goes stale and is solved again at the next tick, and draws only when it came out different.
local rowSaid = bs.rowSaid           -- entry key -> its rows' words as last drawn
local restale = bs.restale           -- npc:map key -> { e, map, key }: a stale place a row shown asks for
-- A record written while the game gave a continent (or the world) as the player's map is put on
-- the zone the game puts at its point (C_Map.GetMapInfoAtPosition, its place on it by the zone's
-- rectangle on the continent, GetMapRectOnMap): no continent is a zone something was seen in (the
-- critique's sixth round: 48 entries had "Kalimdor" as a second zone, 2 a heading of it). One the
-- game names no zone at stays on its continent.
local WIDE = { [Enum.UIMapType.Cosmic] = true, [Enum.UIMapType.World] = true, [Enum.UIMapType.Continent] = true }
local zoneAt = bs.zoneAt -- continent -> { [whole x * 100000 + whole y] -> { map, x, y } or false }
-- Only complete map answers are reusable. nil type, ownership or rectangle means
-- pending; false means WoW actually returned this map (or another wide map).
FX.wideMap = FX.wideMap or {}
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
	local key = math.floor(x) * 100000 + math.floor(y)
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
C.LoadLog.solves = C.LoadLog.solves or {} -- tier -> { n solved, ms }, most = { key, ms }: the places' cost (work, below)
local function spent() return debugprofilestop() >= bs.sliceEnd end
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
	places[q.key] = p
	-- the same row, potentially different geometry
	if same(was, p) then return false end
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
		if not bs.job then
			local q = nextItem()
			if not q then return any end
			local m = C.Map(q.map)
			if m and q.kind then
				-- a place made from points (atOnce), paced as a creature's
				bs.job = { q = q, phase = q.kind }
				bs.job.co = coroutine.create(function() atOnce[q.kind].make(q.e, q.map, m, pace) end)
			elseif m then
				stale[q.key] = nil
				bs.job = { q = q, phase = "solve" }
				bs.job.co = coroutine.create(function()
					local p = T.Places(C.Facts(), q.map, m, q.e.npc, pace)
					-- a mover's re-solve keeps the tiers shown until its own are made (UI.tiersFor): a
					-- new place without them blanked the blue ground at every edge while farming
					-- (Stonelash Flayer, 2026-12-09)
					local was = places[q.key]
					if was and was.moved and p.moved and was.sure ~= nil then p.sure, p.weak = was.sure, was.weak end
					bs.job.phase = "prepare"
					return prepare(p, pace)
				end)
			elseif places[q.key] == nil then
				places[q.key] = false
			end
		end
		if bs.job then
			local t0 = debugprofilestop()
			local ok, p = coroutine.resume(bs.job.co)
			-- what the places cost, by tier, and the longest turn of one (C.LoadLog, for a look through the strip)
			local ms, cost = debugprofilestop() - t0, C.LoadLog.solves
			local t = cost[bs.job.q.tier or 0] or { n = 0, ms = 0 }
			cost[bs.job.q.tier or 0], t.ms = t, t.ms + ms
			cost[bs.job.phase] = (cost[bs.job.phase] or 0) + ms
			if coroutine.status(bs.job.co) == "dead" then t.n = t.n + 1 end
			if ms > (cost.most and cost.most.ms or 0) then cost.most = { key = bs.job.q.key, ms = ms } end
			if not ok then
				bs.job = nil
				geterrorhandler()(p)
			elseif coroutine.status(bs.job.co) == "dead" then
				if bs.job.q.kind then
					changed[keyOf(bs.job.q.e)], touched[keyOf(bs.job.q.e)], any = true, true, true
				elseif store(bs.job.q, p) then
					any = true
				end
				bs.job = nil
			end
		end
	end
	return any
end
-- The map's background jobs, one queue with one rule (heatWork runs them in what is left of the
-- frame's slice after the page's tick). A job is a slot (its kind and subject: "tiers:npc:map") made
-- from inputs (its id: the place, the occupancy and ground); each job's body keeps its own answer.
-- The slot of the first rank runs (equal ranks: the one asked first): the shown thing's shape, its
-- creature's tiers, its occupancy (the heat map: how often it was there when each square was looked
-- at), the heat map's view of it, its open edge. A lower slot is parked while a higher one runs, never
-- dropped. A slot asked again with the inputs it runs on goes on; with new ones they wait as its next,
-- made once it ends: a running job is never restarted (each edge while farming re-solved the tiers'
-- place and the blue landed only in lulls, 2026-12-09). A slot is kept while an asker (the map, the
-- guide) still shows its subject; one no asker shows any more is let go.
bs.RANK = { extent = 1, occupancy = 2, view = 3, keep = 4, tiers = 5, open = 6 }
bs.jobs = bs.jobs or {} -- slot -> { rank, at, askers = { [asker] = true }, run = { id, id2, co }, next = { id, id2, make } }
local subjectOf = bs.subjectOf
-- asker's subject now: the slots asked for any other let go of by it
function bs.asking(asker, subject)
	if subjectOf[asker] == subject then return end
	subjectOf[asker] = subject
	for slot, j in pairs(bs.jobs) do
		j.askers[asker] = nil
		if not next(j.askers) then bs.jobs[slot] = nil end
	end
end
-- slot wanted by asker at rank, made by make() from inputs id, id2
function bs.want(asker, slot, rank, make, id, id2)
	local j = bs.jobs[slot]
	if not j then
		bs.asked = bs.asked + 1
		j = { rank = rank, at = bs.asked, askers = {} }
		bs.jobs[slot] = j
	end
	j.askers[asker] = true
	if j.run and j.run.id == id and j.run.id2 == id2 then
		j.next = nil
	elseif not (j.next and j.next.id == id and j.next.id2 == id2) then
		j.next = { id = id, id2 = id2, make = make }
	end
end
-- the rank of the job that runs next (nil: none)
function bs.firstRank()
	local r
	for _, j in pairs(bs.jobs) do
		if not r or j.rank < r then r = j.rank end
	end
	return r
end
-- the inputs slot is asked for after the job it runs (nil: none)
function bs.wantedNext(slot)
	local j = bs.jobs[slot]
	return j and j.next and j.next.id
end
local function heatOf(hk)
	local key = hk.npc .. ":" .. hk.map
	local kept, fresh = T.OccupancyKept(C.Facts(), hk.map, hk.npc)
	if fresh then
		heats[key] = kept or false
		return kept
	end
	local m = C.Map(hk.map)
	if not m then return nil end
	bs.want("map", "occupancy:" .. key, bs.RANK.occupancy, function()
		heats[key] = T.Occupancy(C.Facts(), hk.map, m, hk.npc, pace) or false
	end, key)
	return heats[key] or nil
end
-- a slice of the first-ranked job, none once the frame's slice is spent; true when one finished
local function heatWork(asker)
	if spent() then return false end
	local slot, j
	for s, o in pairs(bs.jobs) do
		if (not asker or o.askers[asker]) and (not j or o.rank < j.rank or (o.rank == j.rank and o.at < j.at)) then slot, j = s, o end
	end
	if not j then return false end
	if not j.run then
		j.run, j.next = { id = j.next.id, id2 = j.next.id2, co = coroutine.create(j.next.make) }, nil
	end
	local t0 = debugprofilestop()
	local ok, err = coroutine.resume(j.run.co)
	HW = HW or {}
	HW[slot] = (HW[slot] or 0) + debugprofilestop() - t0
	if not ok then
		bs.jobs[slot] = nil
		geterrorhandler()(err)
		return false
	end
	if coroutine.status(j.run.co) ~= "dead" then return false end
	j.run = nil
	if not j.next then bs.jobs[slot] = nil end
	return true
end
-- the stale places rows of the list shown asked for (restale, above), the old place answering meanwhile
-- an object's spots on a map, made again only when its points there grew
local objectSpots = bs.objectSpots -- object:map -> { n, place }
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
	if id and FX.ix.entries[key] then return C.NpcLabel(id,bs.book.npcs[id] and bs.book.npcs[id].claims) end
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
	-- point, even if thousands of entries use it. No settled-entry scan. A probe's users (d.users,
	-- entry -> its subscription) are refreshed in the order they came (d.order): a set keyed by entries
	-- walks in their addresses' order, another each session.
	FX.zoneRetry = FX.zoneRetry or { blocked = {}, waiting = {}, subscriptions = {} }
	local retry = FX.zoneRetry
	local blocked, subscriptions = retry.blocked, retry.subscriptions
	C.LoadLog.pendingClaimZones = C.LoadLog.pendingClaimZones or 0
	local function arm()
		if retry.timer or retry.running or not next(retry.waiting) then return end
		retry.timer = true
		C_Timer.After(5, function() retry.timer = nil; FX.retryZones() end)
	end
	function FX.applyClaim(kind, id, raw, previous, pause)
		local deps
		local function need(key, m, x, y)
			deps = deps or {}
			deps[key] = blocked[key] or deps[key] or {map=m, x=x, y=y, users={}, order={}}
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
		local existing = (kind == "npc" and bs.book.npcs or bs.book.objects)[id]
		local e = B.Claim(bs.book,kind,id,view)
		FX.file(e)
		local old = subscriptions[e]
		if old then
			for key,d in pairs(old.deps) do
				d.users[e] = nil
				if not (deps and deps[key]) and not next(d.users) and blocked[key] == d then
					retry.waiting[key], blocked[key] = nil, nil
				end
			end
		end
		local sub
		if deps then
			sub = {entry=e, kind=kind, id=id, raw=raw, deps=deps}
			for key,d in pairs(deps) do
				if blocked[key] then d = blocked[key]; deps[key] = d
				else blocked[key], retry.waiting[key] = d, d end
				if d.users[e] == nil then d.order[#d.order + 1] = e end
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
			changed[key], bs.listDirty = true, true
			-- An unseen ordinary creature has neither a search row nor a quick pick.
			-- Remove an old membership too if a replacement is no longer searchable.
			searchable = searchable or FX.ix.entries[key] or FX.ans[e] ~= nil
			if searchable then FX.built = false end
		end
		if searchable then FX.mark(e) end
		arm()
		return e
	end
	function FX.retryZones()
		if retry.running or not next(retry.waiting) then return end
		local batch, refresh = retry.waiting, {}
		retry.waiting, retry.running = {}, true
		local stop, published
		local function pause() if debugprofilestop() >= stop then coroutine.yield() end end
		local job = coroutine.create(function()
			for k,d in pairs(batch) do
				if blocked[k] == d then
					local missing
					if d.x then missing = select(2, FX.zoneOf(d.map,d.x,d.y))
					else missing = FX.wide(d.map) == nil end
					if missing then retry.waiting[k] = d
					else
						blocked[k] = nil
						for _, e in ipairs(d.order) do
							local sub = d.users[e]
							if sub then
								if refresh[e] == nil then refresh[#refresh + 1] = e end
								refresh[e] = sub
							end
							pause()
						end
					end
				end
				pause()
			end
			for _, e in ipairs(refresh) do
				local sub = refresh[e]
				if subscriptions[e] == sub and FX.applyClaim(sub.kind,sub.id,sub.raw,sub,pause) then published = true end
				pause()
			end
		end)
		WC.Background(function(deadline)
			stop = deadline
			local ok, err = coroutine.resume(job)
			if not ok then retry.running=nil; error(err) end
			if coroutine.status(job) ~= "dead" then return false end
			retry.running=nil; arm()
			if published then C.BookWork() end
			return true
		end)
	end
end
-- where other players' records put entry e on map (where they stood at it, walked up to it, or saw
-- it die), in yards, one a square of FX.OTHERS_YD (their points are thousandths of the map, 1 to 4
-- yd; a guard's hundreds of kills in one street one mark each made every frame of the map's ease
-- lay them all); made once an entry and map. For a thing we saw: hints beside its places, faint
FX.others = FX.others or {}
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
FX.claimPlaces, FX.claimMaps, FX.CLAIM_MAPS = FX.claimPlaces or {}, FX.claimMaps or {}, 4
function FX.claimPlace(e, map, m, pace)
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
		place = { spots = B.ObjectSpots(yd(at), T.WINDOW, pace), areas = {}, claimed = true }
	elseif e.unseen and (died or cells) then
		local pts = yd(died or {})
		local shapes = { G.Discs(pts, FX.DIED) }
		for _, cell in ipairs(cells or {}) do
			shapes[#shapes + 1] = G.BoxShape(cell.x0 / 1000 * m.w, cell.y0 / 1000 * m.h, cell.x1 / 1000 * m.w, cell.y1 / 1000 * m.h)
			local mid = FX.cellMiddle(cell)
			pts[#pts + 1] = { x = mid.x / 1000 * m.w, y = mid.y / 1000 * m.h }
		end
		local u = #shapes > 1 and G.Union(shapes, pace) or shapes[1]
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
-- The places made from points, never in a draw (Home's first draw made every one of its map's at
-- once, a frame of 39 ms, tools/load_all.py, 2026-12-09): asked, one not made is queued as a
-- creature's is (placeOf says it is pending) and made in the solver's slices (work). Each kind:
-- have(e, map), its place (false: none), nil while not made; make(e, map, m, pace) makes it. An object's own spots (made
-- again when its points there grew), and where other players' records put a thing (FX.claimPlace,
-- its maps' few kept).
atOnce = {
	object = {
		have = function(e, map)
			local was = objectSpots[e.object .. ":" .. map]
			if was and was.n == #e.points[map] then return was.place end
		end,
		make = function(e, map, m, paced)
			local pts = e.points[map]
			local yd = {}
			for i, p in ipairs(pts) do yd[i] = { x = p.x / 1000 * m.w, y = p.y / 1000 * m.h } end
			objectSpots[e.object .. ":" .. map] = { n = #pts, place = { spots = B.ObjectSpots(yd, T.WINDOW, paced), areas = {} } }
		end,
	},
	claim = {
		have = function(e, map)
			local kept = FX.claimPlaces[map]
			local was = kept and kept[keyOf(e) .. (e.unseen and "" or ":seen")]
			-- asked of the kept: its map the latest asked of (FX.claimPlace keeps the last few)
			if was ~= nil then FX.claimPlace(e, map, C.Map(map)) end
			return was
		end,
		make = function(e, map, m, paced) FX.claimPlace(e, map, m, paced) end,
	},
}
-- (waited: the page shown waits on it, L.W.awaited)
local function made(kind, e, map, waited)
	local key = kind .. ":" .. keyOf(e) .. ":" .. map
	if waited then L.W.awaited[key] = true end
	local got = atOnce[kind].have(e, map)
	if got ~= nil then return got or nil end
	enqueue(e, map, key, SHOWN, kind)
	return nil, true
end
-- a seen thing's place p on map, else where others opened its window there (FX.claimPlace) when p
-- holds no spot (p meanwhile: never waited on, its row's words come when it is made)
function FX.orClaimed(e, map, p)
	if p and #p.spots > 0 then return p end
	if not e.claims then return p, false end
	local claim, pending = made("claim", e, map, not p)
	return claim or p, not p and pending
end
local function placeOf(e, map)
	local m = map and C.Map(map)
	if not m then return nil end
	if e.unseen or (e.object and not e.points[map]) then return made("claim", e, map, true) end
	if e.object then return made("object", e, map, true) end
	local key = e.npc .. ":" .. map
	local p = places[key]
	-- every place the page shown asks for, found or not: its wait's share is of all of them
	L.W.awaited[key] = true
	if p == nil then
		enqueue(e, map, key, SHOWN)
		return nil, true
	elseif stale[key] then
		-- found before, and a record of it since: the old place answers while it is found again
		restale[key] = { e = e, map = map, key = key }
	end
	return FX.orClaimed(e, map, p or nil)
end
-- the stale places asked for, a slice of solving (once a draw: resolveWanted, which the background's
-- next turn takes); true when one finished
local function resolve()
	return work(function()
		for key, q in pairs(restale) do
			restale[key] = nil
			if stale[key] then return q end
		end
		return nil
	end)
end
-- the queue of places never solved, best tier first, a slice of solving a frame; true when one finished
local function solve()
	return work(function()
		for _, l in ipairs(tiers) do
			while l.h <= l.t do
				local q = l[l.h]
				l[l.h] = nil
				l.h = l.h + 1
				if queued[q.key] == q.tier then
					queued[q.key] = nil
					if q.kind then
						if atOnce[q.kind].have(q.e, q.map) == nil then return q end
					elseif places[q.key] == nil then return q end
				end
			end
			l.h, l.t = 1, 0
		end
		return nil
	end)
end
C.BookSolves = C.BookSolves or 0 -- places solved in all (the window test counts them while records churn)

-- The places (Nav.lua's stack holds them): { id, kind = "home" | "list" | "thing" | "map", ... }. A
-- list's set: "nearby" (the player's map's things), "todo", "zones", "zone" (arg: its map, or
-- "none": what the journal holds with no map on record), "pick" (arg: a need's key, FX.PICKS),
-- "section" (arg: a thing's key and a section's label, "npc:7|Sells"). A
-- thing's key: "npc:ID", "object:ID" (an entry of Book's), "item:ID", "quest:ID". The Map: the set
-- of the place it was opened from (from: that entry).
local P = bs.P or {}
function P.home() return { id = "home", kind = "home" } end
function P.list(set, arg, name) return { id = "list:" .. set .. ":" .. tostring(arg or ""), kind = "list", set = set, arg = arg, name = name } end
local records = { npc = true, object = true, quest = true, item = true, recipe = true }
function P.thing(key)
	local subject = key:match("^([^:]+):%d+$")
	return { id = "thing:" .. key, kind = "thing", key = key, record = records[subject] }
end
function P.map(from) return { id = "map:" .. from.place.id, kind = "map", from = from } end
-- an item's prices over time, given the whole page (the window design, 2.2)
function P.chart(id, house) return { id = "chart:" .. id, kind = "chart", item = id, house = house } end
local nav = bs.nav or WC.Nav.New(P.home())
C.BookNav = nav -- the window test walks the stack


-- A record of a thing: its rows say something else, or a list shown may hold it anew, or its page is
-- shown: the page drawn again (at the next tick); its place stale (solved again when a row asks);
-- the search's index again for it; an aim at it let go when a record made since the aim says the player
-- reached it
if not bs.onRecord then C.OnRecord(function(...) return bs.onRecord(...) end, B.RECORD_KINDS) end
function bs.onRecord(rec, time, character)
	rec = onZone(rec)
	local side, id = B.Add(bs.book, rec, time, character)
	if not side then return end
	-- what a map showed of itself: its zone's list, when shown, made again
	if side == "map" then
		local place = nav:Top().place
		if place.set == "zone" and place.arg == id then bs.listDirty = true end
		return
	end
	local key = side .. ":" .. id
	changed[key] = true
	local e = side == "npc" and bs.book.npcs[id] or side == "object" and bs.book.objects[id] or nil -- a quest's: its page alone
	if e then
		FX.mark(e, true)
		-- a hit's row made ahead says what it said then: made again at the draw
		for _, l in ipairs(FX.top or {}) do if l.e == e then l.base = nil end end
		if C.Ready() then C.BookWork() end
		-- a row shown says something else for it, or a list shown may hold it now (rowSaying: what its
		-- row would say in the place shown, nil where that place holds no row of it)
		local said, saying = rowSaid[key], bs.rowSaying and bs.rowSaying(e) or nil
		if said ~= saying then
			-- a row of it says something else: that row made again in place; a thing new to the list
			-- shown, or gone from it: the list made again
			if said ~= nil and saying ~= nil then touched[key] = true else bs.listDirty = true end
		end
	end
	-- only a record made since the guide began: the journal's read hands on old records too (a trainer's
	-- window from days ago ended a guide to Lumak 400 yd away as the read reached it, 2026-12-06)
	local g = C.BookGuide and C.BookGuide.cur
	if REACHED[rec.kind] and g and g.key == key and time and time >= g.since then C.BookGuide.found() end
end

-- The wait (the player, 2026-12-04: "the loading process providing no feedback hurts"; then "why
-- is there both 'reading the marketplace' and 'finding where things stand'?"; 2026-12-09: readiness per
-- thing, "double loading bars that wait on multiple states" never): one owner of what is still
-- arriving. Every background reader a page can wait on is registered here once (L.reader: its words,
-- whether the place shown waits on it, how far it is), and the page says ONE status from them: the
-- first in this order the place shown waits on, its words over its own bar (never going back while it
-- leads; a reader waits only on work it can do, never on another's). The readers: the journal (its
-- bytes read of the whole, Checklist's reader), other players' records
-- (applied, of all), the travel tables, the search's index (entries indexed of those queued, while
-- the search is asked), the places (found of those the place shown asked for, L.W.awaited), the
-- market (MK's, BookMarket.lua). C.LoadLog.waits keeps the last 20 waits (what, when, how long), for
-- a look through the strip.
function L.reader(key, definition, position)
	local reader = L[key]
	if reader then wipe(reader) else
		reader = {}
		L[key] = reader
		table.insert(L.R, position or #L.R + 1, reader)
	end
	for k, v in pairs(definition) do reader[k] = v end
end
-- a place made of the book's things (every one but the Market's and a price chart)
local function ofBook(ent) return not (ent.place.set == "market" or ent.place.kind == "chart") end
local function ofItem(ent) return bs.M.itemOf ~= nil and bs.M.itemOf(ent.place) ~= nil end
-- the journal's read (and the book's part of the checkpoint, which the claims wait on) is the player's
-- direction while a place of the book's is shown
C.ReadWatched(function() return bs.page and bs.page:IsVisible() and ofBook(nav:Top()) or false end)
L.reader("journal", { words = "Reading your journal",
	pending = function(ent) return ofBook(ent) and not FX.localItemsReady() end,
	progress = function()
		if not C.Ready() then return C.ReadProgress() end
		return FX.localItemProgress()
	end,
	work = function() return FX.localItemWork() end })
L.reader("claims", { words = "Reading players' records",
	pending = function(ent) return ofBook(ent) and not ofItem(ent) and C.Ready() and not FX.claimsDone end,
	progress = function() return FX.claims.n, FX.claims.total end, work = function() return FX.claimWork() end })
-- our own navigation's client tables (WowCompanion_Travel, load on demand): a zone's dungeon entrances
-- and flight nodes' names wait on them; loaded as background work, out of a fight, never in a draw
L.reader("travel", { words = "Reading the travel tables",
	pending = function(ent) return (ent.place.set == "zone" or ent.place.kind == "thing") and C.Sources.TravelWaits() end,
	progress = function() return 0, 1 end,
	work = function()
		local place = nav:Top().place
		return (place.set == "zone" or place.kind == "thing") and C.Sources.LoadTravel()
	end })
L.reader("index", { index = true, words = "Building the search",
	pending = function(ent) return ent.place.kind == "home" and FX.asked() and FX.claimsDone and not FX.built end,
	-- (the item and recipe names' catalogue first, one step of it: its names come from an iterator of
	-- no known length); the words asked are answered from what is built before more is built
	progress = function() return (FX.namesDone and 1 or 0) + FX.qh - 1, 1 + FX.qt end,
	work = function() FX.searchWork() FX.work() end })
-- whether the place of a key asked (placeOf's) is found: a creature's solved, or one made at once
local function found(k)
	if places[k] ~= nil then return true end
	local kind = k:match("^(%a+):")
	if not atOnce[kind] then return false end
	local side, id, map = k:match("^%a+:(%a+):(%d+):(%d+)$")
	local e = side == "npc" and bs.book.npcs[tonumber(id)] or bs.book.objects[tonumber(id)]
	return e ~= nil and atOnce[kind].have(e, tonumber(map)) ~= nil
end
L.reader("places", { words = "Finding where things stand",
	-- a place the place shown asked for (placeOf) and never found; one found and asked again answers
	-- as it was meanwhile (a crowd's records keep places stale: it is never waited on)
	pending = function()
		for k in pairs(L.W.awaited) do
			if not found(k) then return true end
		end
		return false
	end,
	-- how far: of every place this wait has asked for, those found
	progress = function()
		local n, d = 0, 0
		for k in pairs(L.W.awaited) do
			n = n + 1
			if found(k) then d = d + 1 end
		end
		return d, n
	end,
	-- (never before the journal is read: a place solved from part of it is solved again)
	work = function()
		if not C.Ready() then return false end
		local got = solve()
		if C.BookFinding() then got = resolve() or got end
		return got
	end })
-- a wait ends: nothing left arriving, the page hidden, or another place shown (a wait is the page's:
-- shown again, it starts anew from what is true then, never held at the last wait's share)
function L.W.reset()
	L.W.shown, L.W.lead, L.W.awaited = nil, nil, {}
end
-- the place drawn: a wait of its own when it is not the one waited for
function L.W.at(ent)
	if L.W.place ~= ent then
		L.W.place = ent
		L.W.reset()
	end
end
-- the status: its words, how far (0 to 1000 of 1000), and that as words; nil with nothing arriving
function L.W.state()
	local ent = nav:Top()
	local lead
	for _, r in ipairs(L.R) do
		if r.pending(ent) then
			lead = r
			break
		end
	end
	if not lead then
		L.W.shown, L.W.lead, L.W.awaited = nil, nil, {}
		return nil
	end
	-- the bar is the leader's own share, never back while it leads; a new leader is a new status,
	-- its words and its own share. (The readers' shares averaged held the bar still: a reader done
	-- left the average, the rest's share fell under what was shown, and "never back" froze the bar
	-- until they caught up, the player's "progress bars freeze", 2026-12-05.)
	local d, t = lead.progress(lead)
	local f = (d and t and t > 0) and math.max(0, math.min(1, d / t)) or 0
	if L.W.lead == lead then f = math.max(f, L.W.shown or 0) end
	L.W.lead, L.W.shown = lead, f
	return lead.words, math.floor(f * 1000), 1000, ("%d%%"):format(math.floor(f * 100))
end
C.BookWait = L.W.state
C.BookReaders = L.R -- the window test holds readers back to finish them in every order
C.LoadLog.waits = C.LoadLog.waits or {}
function L.W.log(on)
	if on and not L.W.began then
		L.W.began = { reason = (L.W.state()), list = nav:Top().place.id, began = GetTime() }
	elseif not on and L.W.began then
		local w = L.W.began
		w.ended, L.W.began = GetTime(), nil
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
function C.BookFacts() return bs.book end
-- the names the page asked the game for: an answer for one of them redraws the page. An item is
-- asked for once by whoever wants it first (a row, the index, the item's page): true while the game
-- may still send it, "failed" once the game has said it cannot (ITEM_DATA_LOAD_RESULT, false), which
-- ends the wait for every asker: nothing asks for it again and nothing is drawn or indexed again for
-- it (cleared at its answer, the index's waiting entry asked for it again and was answered again,
-- the window shut too)
local askedItems, askedQuests = bs.askedItems, bs.askedQuests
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

local me = Src.CharacterID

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
local money = WC.Style.Money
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
	if side == "npc" then return bs.book.npcs[id] end
	if side == "object" then return bs.book.objects[id] end
end

-- The book's entries by the maps they hold (Home's counts and a map's list walk a map's things, never the
-- whole book: Home's draw walked every entry, 10 ms, tools/load_all.py, 2026-12-09), and how many entries
-- there are. Filed as they are marked (every record's entry, every entry of a restored book: the claims'
-- reader) and as a claim is applied; a map an entry left stays filed (its readers ask e.maps). Each is a
-- list in the order filed (walked with ipairs) and a set of the same entries (on[e]): a set keyed by
-- entries alone walks in their addresses' order, another each session, and the places its walkers ask
-- for are solved in the order asked (the window test showed a different wait from run to run)
-- The same entries by the items they sell, teach or gave (an item's page's ways to get it walked every
-- vendor's and trainer's rows of the book, 15 ms of each push into an item's page, 2026-12-09): an
-- item's list holds every entry that ever named it, its readers ask the entry's own rows.
FX.byMap, FX.byItem = FX.byMap or {}, FX.byItem or {}
FX.byQuest, FX.filed = FX.byQuest or {}, FX.filed or {}
FX.itemRevision = FX.itemRevision or {}
FX.localItems = FX.localItems or { done = true, list = nil, i = 0 }
local function add(list, e)
	if list[e] then return end
	list[#list + 1], list[e] = e, true
end
local function fileUnder(index, id, e)
	local of = index[id]
	if not of then of = {} index[id] = of end
	add(of, e)
end
local function fileItem(id, e, forceRev)
	local of = FX.byItem[id]
	if not of then of = {} FX.byItem[id] = of end
	local added = not of[e]
	if added then of[#of + 1], of[e] = e, true end
	if added or forceRev then FX.itemRevision[id] = (FX.itemRevision[id] or 0) + 1 end
end
function FX.fileItems(e, forceRev)
	for _, w in ipairs(e.vendor and e.vendor.rows or {}) do if w.item then fileItem(w.item, e, forceRev) end end
	for _, w in ipairs(e.trainer and e.trainer.rows or {}) do if w.item then fileItem(w.item, e, forceRev) end end
	for id in pairs(e.gave or {}) do fileItem(id, e, forceRev) end
end
function FX.localItemsReady()
	return C.Ready() == true and FX.localItems.done == true
end
function FX.localItemProgress()
	local li = FX.localItems
	if li.done then return 1, 1 end
	if not li.list or #li.list == 0 then return 0, 1 end
	return math.min(li.i, #li.list - 1), #li.list
end
-- Index local entries that sell, teach or gave items in one sliced pass after a checkpoint restore,
-- without waiting on global claim lists, quick-pick answers, or search indexing.
function FX.localItemWork()
	local li = FX.localItems
	if li.done or not C.Ready() then return false end
	if not li.list then
		local list = {}
		for _, set in ipairs({ bs.book.npcs, bs.book.objects }) do
			for _, e in pairs(set) do
				if e.vendor or e.trainer or (e.gave and next(e.gave)) then
					list[#list + 1] = e
				end
			end
		end
		li.list, li.i = list, 0
		if #list == 0 then
			li.done, li.list, bs.listDirty = true, nil, true
			return true
		end
	end
	repeat
		li.i = li.i + 1
		FX.fileItems(li.list[li.i])
	until li.i >= #li.list or spent()
	if li.i >= #li.list then
		li.done, li.list, bs.listDirty = true, nil, true
		return true
	end
	return false
end
function FX.file(e, fromRecord)
	add(FX.filed, e)
	for m in pairs(e.maps) do fileUnder(FX.byMap, m, e) end
	FX.fileItems(e, fromRecord)
	for _, quests in pairs({ e.offers, e.handins, e.claims and e.claims.offers, e.claims and e.claims.takes }) do
		for id in pairs(quests) do fileUnder(FX.byQuest, id, e) end
	end
	FX.recount(e)
end

-- The Zones list's counts: each map's things (a thing in every zone it was seen in, a continent only
-- for a thing seen on nothing narrower) and how many of them have something still to learn (B.Gaps),
-- and the things with no map on record, kept as entries are filed (every record's, every claim's) and
-- as a creature's title comes, never walked whole at a press (Zones walked every entry and asked each
-- its gaps, 80 ms a press, tools/book_replay.py, 2026-12-09). An entry filed is counted again in the
-- background (FX.countWork) or by the next count asked (FX.zoneCounts), whichever comes first; one whose
-- count hinged on what the game had not said when it was counted is counted again at every ask until
-- it does: a map whose kind the game had not sent (FX.wide nil), a creature whose mark turns on its
-- title once the game has since said every tooltip may have changed (C.NpcRevision).
bs.zoneCounts = bs.zoneCounts or { n = {}, marks = {}, none = 0, of = {}, due = {}, di = 0, unsure = {} }
local zc = bs.zoneCounts
function FX.recount(e)
	add(zc.due, e)
end
-- e's count taken out
local function uncount(e)
	local c = zc.of[e]
	if not c then return end
	for _, m in ipairs(c.maps) do
		zc.n[m] = zc.n[m] - 1
		if c.mark then zc.marks[m] = zc.marks[m] - 1 end
		if zc.n[m] == 0 then zc.n[m], zc.marks[m] = nil, nil end
	end
	if c.none then zc.none = zc.none - 1 end
	zc.of[e], zc.unsure[e] = nil, nil
end
-- e counted as it stands; whether any count changed
local function count(e)
	local was = zc.of[e]
	uncount(e)
	if not B.Holds(e, "all") then return was ~= nil end
	local narrow, any, unsure = false, false, false
	for map in pairs(e.maps) do
		any = true
		local w = FX.wide(map)
		if w == nil then unsure = true end
		if not w then narrow = true end
	end
	-- its mark: B.Gaps reads the title only as whether there is one, so the title is asked only when
	-- the answer turns on it
	local mark, rev = #B.Gaps(e, true) > 0, nil
	if mark ~= (#B.Gaps(e, nil) > 0) then
		mark, rev = #gapsOf(e) > 0, C.NpcRevision()
	end
	local c = { maps = {}, mark = mark, none = not any, wide = unsure, rev = rev }
	for map in pairs(e.maps) do
		if not narrow or not isWide(map) then
			c.maps[#c.maps + 1] = map
			zc.n[map] = (zc.n[map] or 0) + 1
			zc.marks[map] = (zc.marks[map] or 0) + (mark and 1 or 0)
		end
	end
	if c.none then zc.none = zc.none + 1 end
	zc.of[e] = c
	if unsure or rev then zc.unsure[e] = true end
	if not was or was.mark ~= mark or was.none ~= c.none or #was.maps ~= #c.maps then return true end
	for i, m in ipairs(c.maps) do if was.maps[i] ~= m then return true end end
	return false
end
-- the entries filed since counted, counted (while stop() says go on); whether any count changed
local function countDue(stop)
	local changed = false
	while zc.di < #zc.due do
		if stop and stop() then return changed end
		zc.di = zc.di + 1
		local e = zc.due[zc.di]
		zc.due[e] = nil
		changed = count(e) or changed
	end
	zc.due, zc.di = {}, 0
	return changed
end
-- the background's share (a slice of the frame's): whether a count changed, or the counts first
-- caught up after a reload (FX.zonesCaught, below)
function FX.countWork()
	local changed = countDue(spent)
	if not FX.zonesCaught and C.Ready() and FX.claimsDone and zc.di >= #zc.due then
		FX.zonesCaught = true
		return true
	end
	return changed
end
function FX.counted() return zc.di >= #zc.due end
-- the counts as they stand: { n = { [map] = things }, marks = { [map] = things marked }, none = things
-- with no map on record }
function FX.zoneCounts()
	local rev = C.NpcRevision()
	for e in pairs(zc.unsure) do
		local c = zc.of[e]
		if c.wide or c.rev ~= rev then FX.recount(e) end
	end
	countDue()
	return zc
end
-- After a reload every entry is filed again (the journal's read, the claims' marking), and the counts
-- are made a slice at a time once the claims are applied: Zones waits on them that once (FX.zonesCaught)
-- rather than counting the book in one press; after that its counts are made by the time it asks
L.reader("zones", { words = "Counting the zones",
	pending = function(ent) return ent.place.set == "zones" and C.Ready() and FX.claimsDone and not FX.zonesCaught end,
	progress = function() return zc.di, #zc.due end,
	-- counted here only while Zones is shown (drawn again when a count changed, its rows kept in their
	-- order): the shown page's other work comes first (a creature's shape drew 5 frames later after a
	-- reload while the book was counted behind it, tools/test_map_look.py); else in the background
	-- while the page is hidden (C.BookWork), or as Zones asks (FX.zoneCounts)
	work = function() return nav:Top().place.set == "zones" and FX.countWork() end })
-- entry e to be indexed again, in the background (and its answers to the needs asked again)
function FX.mark(e, fromRecord)
	FX.file(e, fromRecord)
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
	local e=bs.book.npcs[id]
	if not e then return end
	changed[keyOf(e)],bs.listDirty=true,true
	FX.recount(e)
	if FX.searchable(e) or FX.ans[e]~=nil then
		FX.mark(e)
		FX.built=false
		C.BookWork()
	end
end
-- The book kept by the journal's checkpoint (Checkpoint.lua), written and restored before any claim is
-- applied (FX.claimWork applies them all after the read, none while it is written, and marks every
-- entry first): a part waited on, so written first (Checklist.lua).
C.Kept("book", function() return bs.book end, function(b)
	bs.book = b
	FX.ans, FX.nearestMemo, FX.byMap, FX.byItem, FX.byQuest, FX.filed = {}, nil, {}, {}, {}, {}
	FX.itemRevision, FX.localItems = {}, { done = false, list = nil, i = 0 }
	zc.n, zc.marks, zc.none, zc.of, zc.due, zc.di, zc.unsure, FX.zonesCaught = {}, {}, 0, {}, {}, 0, {}, false
end, true)
-- The places solved, kept too (the player, 2026-12-09: Nearby once worked right off a reload, from a
-- baked seed's places; solved anew, the zone's took 5 s of the slices, Nearby settled 43 s after it):
-- each restored stale, so it answers at once and is solved again when a row asks (placeOf), as a place
-- a record made stale is. A place is its creature's facts on a map of the game's size, solved by this
-- code: the facts the checkpoint holds with it, the build its own, and the code's changes the solve
-- again. Written as it stands when its turn comes (the places solved by then, the page's and its zone's).
-- What the map makes of the place it shows comes after that, seconds of slices for a mover (its shape,
-- where it walks, its heat map's view), so a part written early in a session never held it, and after
-- every reload the map drew another look until it was made again (the player, 2026-12-09: "the old
-- layout for the shapes every time I /reload"). So a place the map has made them for is kept again on
-- its own as each is made (bs.keep: HarvestChecklistDB.later, one pack a place, its seq), restored over
-- the part, and dropped once a checkpoint holds it (a part taken after it was kept, written whole).
-- Kept for one journal (Harvest's install), the game's build (the map sizes) and FORMAT (a place's
-- shape: raised with it, the old ones dropped).
function KEPT.later()
	local db = HarvestChecklistDB
	if type(db) ~= "table" then return nil end
	local _, _, install = Src.HarvestChunks()
	local k = db.later
	if not (type(k) == "table" and k.format == KEPT.FORMAT and k.install == install and k.build == R.Build() and type(k.places) == "table") then
		k = { format = KEPT.FORMAT, install = install, build = R.Build(), n = 0, places = {} }
		db.later = k
	end
	return k
end
-- A place kept: what is drawn of it, never the lives it was solved from (p.movers, its facts' own: 1.5 MB
-- of a farmed mover's 1.9, Stonelash Flayer, 2026-12-09), which its re-solve brings back (a restored
-- place without them makes no tiers: UI.tiersFor), nor the edges and fills Grid keeps on the shapes the
-- look picked does not draw (made again if they are drawn: the tiers' Sure alone 215 KB of the rest);
-- its one shape's kept (p.extent), drawn at once after a reload. Each left out of the pack while it is
-- made, and put back.
function KEPT.pack(p)
	local out = { { p, "movers", p.movers } }
	local function bare(sh)
		if type(sh) == "table" then
			out[#out + 1], out[#out + 2] = { sh, "fill", sh.fill }, { sh, "outline", sh.outline }
		end
	end
	bare(p.sure); bare(p.weak); bare(p.apart); bare(p.drawn)
	for _, a in ipairs(p.areas or {}) do bare(a.shape) end
	for _, a in ipairs(p.areasApart or {}) do bare(a.shape) end
	for _, o in ipairs(out) do o[1][o[2]] = nil end
	local packed = R.Pack(p)
	-- (back in reverse: a shape held twice, its second entry saw it already bare)
	for i = #out, 1, -1 do out[i][1][out[i][2]] = out[i][3] end
	return packed
end
-- place key kept, the map having made something of it (BookMap.lua, as each job ends): a job of its own
-- in the map's queue (one pack, the turn of a frame's slice it begins; packed in the job that made it,
-- it came on top of that job's slice), its own asker's (kept whatever the map shows next), packing the
-- place as it stands when it runs
function bs.keep(key)
	bs.want("keep", "keep:" .. key, bs.RANK.keep, function()
		local later, p = KEPT.later(), places[key]
		if not (later and p) then return end
		later.n = later.n + 1
		later.places[key] = { n = later.n, p = KEPT.pack(p) }
	end, places[key])
end
C.Kept("solved", function()
	local later = KEPT.later()
	KEPT.taken = later and later.n
	return places
end, function(kept)
	for key, p in pairs(kept) do
		if places[key] == nil then places[key] = p end
		stale[key] = true
	end
	local later = KEPT.later()
	for key, e in pairs(later and later.places or {}) do
		local p = R.Unpack(e.p)
		if type(p) == "table" then
			places[key], stale[key] = p, true
		else
			later.places[key] = nil -- a pack that will not read: the part's place answers
		end
	end
end, nil, function()
	-- written: what the part took is the checkpoint's now
	local later = KEPT.later()
	for key, e in pairs(later and KEPT.taken and later.places or {}) do
		if e.n <= KEPT.taken then later.places[key] = nil end
	end
end)
function T.PlaceDirty(id, map)
	local key = id .. ":" .. map
	if bs.job and bs.job.q.key == key then
		local q = bs.job.q
		bs.job = nil
		if places[key] == nil then enqueue(q.e, map, key, q.tier) end
	end
	if places[key] ~= nil then
		stale[key] = true
	end
	-- A new sighting for the currently shown fused entry can leave legacy circles unchanged (same(was, p)),
	-- so always wake a redraw of the displayed fused map when its evidence revision advances.
	local sub = bs.E and bs.E.sub
	if sub and sub.e and sub.e.npc == id and sub.map == map and bs.UI and bs.UI.isFusedEntry and bs.UI.isFusedEntry(sub.e, map) then
		bs.UI.heated = true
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
	local D = e.npc and Src.Loot()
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
-- Other players' claims (Claims.lua) beside the book's entries, a slice a frame: every creature and
-- object a source knows, an entry made unseen for one Harvest never recorded, each marked for the index
-- (every entry a record made was marked by its record), a kind's IDs listed in a frame of their own
-- (both kinds' at once as pairs, with every entry marked again after, were frames of 9 and 18 ms as the
-- journal read ended, tools/load_all.py, 2026-12-05). The book's entries come first, listed in a frame
-- and then marked for the index with what needs each answers (FX.answersOf), a slice at a time (the
-- player's 25,000 marked in one go were a frame of 14 ms, 2026-12-09; their answers asked by Home's
-- first draw one of 100 ms): a checkpoint's restored book was never marked by its records. Each claim
-- applied has its answers made too. Never while the journal's checkpoint is written (the book holds
-- still). FX.claims: the entries listed and the next, the kinds' IDs listed, the kind and ID in hand,
-- and how many of all are done (the claims' reader's bar). True once all are.
FX.claims = FX.claims or { lists = {}, mi = 0, kind = 1, at = 1, n = 0, total = 0 }
-- Direct addresses can read a packed record while the worldwide index is still building.
function FX.entry(kind, id)
	local e = (kind == "npc" and bs.book.npcs or bs.book.objects)[id]
	if (not e or not e.claims) and C.Ready() and not C.Holding("book") then
		local claim = (kind == "npc" and C.Claims.Npc or C.Claims.Object)(id)
		if claim then return FX.applyClaim(kind, id, claim) end
	end
	return e
end
function FX.claimWork()
	if FX.claimsDone then return false end
	if not C.Ready() or C.Holding("book") then return false end
	local c, start = FX.claims, debugprofilestop()
	if not c.marks then
		c.marks = {}
		for _, set in ipairs({ bs.book.npcs, bs.book.objects }) do for _, e in pairs(set) do c.marks[#c.marks + 1] = e end end
		c.total = c.total + #c.marks
	elseif #c.lists < #FX.CLAIM_KINDS then
		local ids = C.Claims.Ids(FX.CLAIM_KINDS[#c.lists + 1])
		c.lists[#c.lists + 1], c.total = ids, c.total + #ids
	elseif c.mi < #c.marks then
		-- (one at least a call, however little of the slice is left: each call goes on)
		repeat
			c.mi, c.n = c.mi + 1, c.n + 1
			local e = c.marks[c.mi]
			FX.mark(e)
			FX.answersOf(e)
		until c.mi >= #c.marks or spent()
		if c.mi >= #c.marks then c.marks = {} end
	else
		repeat
			local ids, kind = c.lists[c.kind], FX.CLAIM_KINDS[c.kind]
			if c.at > #ids then
				c.kind, c.at = c.kind + 1, 1
			else
				local id = ids[c.at]
				c.at, c.n = c.at + 1, c.n + 1
				local claim = (kind == "npc" and C.Claims.Npc or C.Claims.Object)(id)
				local e = claim and FX.applyClaim(kind, id, claim)
				if e and FX.ans[e] == false then FX.answersOf(e) end
			end
		until c.kind > #c.lists or spent()
		if c.kind > #c.lists then
			FX.claimsDone, c.lists = true, {}
			bs.listDirty = true
		end
	end
	C.LoadLog.claimsMS = (C.LoadLog.claimsMS or 0) + debugprofilestop() - start
	FX.claimsPlaced()
	return FX.claimsDone
end
-- whether every claim is applied and on its zone (none waiting on the game's maps, FX.retryZones)
function FX.claimsPlaced()
	if not FX.claimsMarked and FX.claimsDone and C.LoadLog.pendingClaimZones == 0 then
		FX.claimsMarked = true
		if WC.StartupMark then WC.StartupMark("Pack claims ready") end
	end
	return FX.claimsMarked == true
end
-- The index's share of the frame's slice: the item and recipe names' catalogue, then the entries
-- marked, one at a time, until the slice is spent; built once every entry was indexed after the
-- claims were applied. Words asked meanwhile are answered from what is indexed so far (the player,
-- 2026-12-09: "search never partially works"), and asked again whenever the index grew and the last
-- answer is done (FX.regrow); the first answer of the whole index takes its order anew (settleOrder).
function FX.work()
	if not FX.claimsDone then return end
	FX.claimsPlaced()
	if not FX.namesDone then
		FX.namesJob = FX.namesJob or coroutine.wrap(function()
			return C.Find.Catalogue(C.Claims.ItemIds(pace), C.Recipes, C.Sources.ItemNames(), pace)
		end)
		local start = debugprofilestop()
		local ix = FX.namesJob()
		C.LoadLog.namesMS = (C.LoadLog.namesMS or 0) + debugprofilestop() - start
		if not ix then return end
		FX.ix, FX.namesDone, FX.namesJob, FX.regrow = ix, true, nil, true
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
		if e and FX.searchable(e) then FX.indexSet(FX.ix, key, FX.fields(e))
		elseif e then C.Find.Remove(FX.ix, key) end
		if e then FX.answersOf(e) end
		-- (a built index kept as records come asks nothing again: their rows are patched in place)
		if start then FX.regrow = true end
	end
	if start then C.LoadLog.entriesMS = (C.LoadLog.entriesMS or 0) + debugprofilestop() - start end
	local built = false
	if FX.qh > FX.qt then
		FX.q, FX.qh, FX.qt = {}, 1, 0
		built = not FX.built
		FX.built = true
		if built then
			FX.settleOrder = FX.asked() or nil
			if WC.StartupMark then WC.StartupMark("Search index built") end
		end
	end
	if FX.regrow and not FX.job then
		FX.regrow = nil
		local text = FX.want or FX.query
		if text and text ~= "" then
			FX.want = nil
			FX.search(text)
			if FX.job and FX.settleOrder then FX.job.rerank, FX.settleOrder = true, nil end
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
	bs.listDirty = true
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
FX.ans = FX.ans or {}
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
		local D = Src.Loot()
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


-- Shared state & pure helpers exposed on C.BookState for BookMarket, BookModels, BookMap, BookGuide, BookTab
bs.FX, bs.P, bs.L, bs.nav = FX, P, L, nav
bs.keyOf, bs.placeOf, bs.spent, bs.pace, bs.prepare = keyOf, placeOf, spent, pace, prepare
bs.heatOf, bs.heatWork, bs.resolve, bs.solve = heatOf, heatWork, resolve, solve
bs.itemName, bs.questTitle, bs.me, bs.questsOf, bs.best = itemName, questTitle, me, questsOf, best
bs.nameOf, bs.zoneName, bs.isWide, bs.lastMap, bs.player = nameOf, zoneName, isWide, lastMap, player
bs.yards, bs.day, bs.money, bs.pct, bs.join, bs.plural = yards, day, money, pct, join, plural
bs.levels, bs.whereWords, bs.wares, bs.titleOf, bs.gapsOf = levels, whereWords, wares, titleOf, gapsOf
bs.questState, bs.questCounts, bs.quests, bs.says, bs.todosOf = questState, questCounts, quests, says, todosOf
bs.ICONS, bs.QUEST_WORDS, bs.QUEST_ORDER = ICONS, QUEST_WORDS, QUEST_ORDER

C.BookPlaces = P
C.BookPlaceOf = function(e, map) return placeOf(e, map) end
C.BookFind = FX
C.BookDuring = FX.during

-- The Compendium's background work, one job of WC.Background's (its slice the frame's one budget,
-- out of a fight), lazy but prefetched (the player, 2026-12-09): what the page shown waits on first,
-- then what is likely next, then the rest. The places of the map the player comes to are queued as
-- likely next (Nearby, To do and Home's tiles are of it), with whether each was seen only during a
-- holiday (FX.during: To do's rows say it; its first ask on a town's holiday creatures, all made as To
-- do opened, was most of that press, 2026-12-09), and once the places shown and likely next are found
-- the rest of the book's are swept in, a slice of entries a turn. While the page is shown,
-- its readers, layers and heat map (UI.pageWork, set as the page is built: the readers it waits on
-- first); while it is hidden, other players' records (every list holds them), the likely next places
-- and the search's index in turn, then the rest's places, ready before the first look (the player,
-- 2026-12-04).
-- It sleeps while nothing is left; C.BookWork() wakes it.
do
	bs.during = bs.during or { list = {}, i = 0 } -- the player's map's things whose holidays are asked ahead, and the last asked
	local function prefetch()
		local map = player()
		if map and map ~= bs.warmedMap then
			bs.warmedMap = map
			C.Walk(map)
			local n = 0
			bs.during = { list = {}, i = 0 }
			if C.Map(map) then
				for _, set in ipairs({ bs.book.npcs, bs.book.objects }) do
					for _, e in pairs(set) do
						if e.maps[map] then
							bs.during.list[#bs.during.list + 1] = e
							local kind = (e.unseen or (e.object and not e.points[map])) and "claim" or e.object and "object" or nil
							local key = kind and (kind .. ":" .. keyOf(e) .. ":" .. map) or (e.npc .. ":" .. map)
							if kind or places[key] == nil then
								enqueue(e, map, key, NEXT, kind)
								n = n + 1
							end
						end
					end
				end
			end
			-- what a map's places cost to find in the background (C.LoadLog, for a look through the strip)
			C.LoadLog.warm = { map = map, began = GetTime(), places = n, frames = 0 }
		end
		while bs.during.i < #bs.during.list and not spent() do
			bs.during.i = bs.during.i + 1
			FX.during(bs.during.list[bs.during.i])
		end
		local log = C.LoadLog.warm
		if log and not log.ended and drained(NEXT) then
			log.ended = GetTime()
			if WC.StartupMark then WC.StartupMark("Zone places found", log.map) end
		end
		-- the rest, once the places shown and likely next are found: a slice of the book's creatures
		-- queued a turn (records go on adding entries meanwhile: what the list missed is asked when shown)
		if not drained(NEXT) or (bs.sweep and bs.sweep.done) then return end
		if not bs.sweep then
			bs.sweep = { list = {}, i = 0 }
			for _, e in pairs(bs.book.npcs) do bs.sweep.list[#bs.sweep.list + 1] = e end
			return
		end
		while bs.sweep.i < #bs.sweep.list and not spent() do
			bs.sweep.i = bs.sweep.i + 1
			local e = bs.sweep.list[bs.sweep.i]
			for m in pairs(e.maps) do
				local key = e.npc .. ":" .. m
				if places[key] == nil and C.Map(m) then enqueue(e, m, key, REST) end
			end
		end
		if bs.sweep.i >= #bs.sweep.list then bs.sweep.done, bs.sweep.list = true, nil end
	end
	-- whether everything is warm: other players' records on their zones, the search's index, every
	-- place found and the player's map's holidays asked
	local function warm()
		return FX.claimsPlaced() and FX.built and bs.sweep and bs.sweep.done and drained(REST) and bs.during.i >= #bs.during.list and FX.counted()
	end
	function bs.background(stop)
		bs.sliceEnd = stop
		bs.frameNo = bs.frameNo + 1
		-- An open panel requests the same geometry jobs as the map tab. Give those jobs
		-- their slice before unrelated indexes and queued place solves can spend it. In a fight only
		-- the page shown works (its work alone, nothing fetched): the rest waits for the fight's end
		local tab = bs.page and bs.page:IsVisible() and bs.UI.pageWork
		local fight = WC.InCombat()
		if not tab and not fight and C.Ready() and next(bs.jobs) then heatWork("panel") end
		if C.Ready() and not fight then FX.localItemWork() end
		if tab then
			if C.Ready() and not fight then prefetch() end
			bs.UI.pageWork()
			return false -- shown, it works every frame the page is open
		end
		if fight then return true end -- the fight's end wakes it
		if C.BookM and C.BookM.waysWork then
			local _, pending = C.BookM.waysWork()
			if pending then return false end
		end
		if not C.Ready() then return true end -- the journal's end wakes it (C.OnSeen, below)
		if next(restale) then resolve() end
		if not drained(SHOWN) then solve() end
		if next(bs.jobs) then heatWork() end
		prefetch()
		local log = C.LoadLog.warm
		if log and not log.ended then log.frames = log.frames + 1 end
		FX.claimWork()
		FX.countWork()
		-- the likely next places and the search's index take the slice's first use in turn (neither
		-- starves the other: the player may look at either first); the rest's places after the index
		if drained(NEXT) or bs.frameNo % 2 == 0 then FX.work() end
		bs.solve()
		FX.work()
		if next(bs.jobs) or next(restale) then return false end
		if warm() then
			if WC.StartupMark then WC.StartupMark("Compendium warm") end
			return true
		end
		if FX.claimsDone and C.LoadLog.pendingClaimZones > 0 and FX.built and drained(REST) and bs.sweep and bs.sweep.done and bs.during.i >= #bs.during.list and FX.counted() then
			if WC.StartupMark then WC.StartupMark("Compendium awaiting zone data", C.LoadLog.pendingClaimZones) end
			return true
		end
		return false
	end
	-- the player's direction while the page shown waits on something (its status shown): the slice's
	-- first use, before other addons' work behind (the Counter's catalogue took more of the slices than
	-- all of the Compendium's in the 20 s after a reload, tools/load_all.py, 2026-12-09)
	bs.runBackground = bs.runBackground or function(stop) return bs.background(stop) end
	function C.BookWork()
		local shown = bs.page and bs.page:IsVisible() or false
		if not C.Ready() and C.Read then C.Read() end
		local urgent = (C.Ready() and shown and C.BookFinding())
			or (C.BookM and C.BookM.waysPending and C.BookM.waysPending())
			or nil
		WC.Background(bs.runBackground, nil, urgent, shown)
	end
	if not bs.wake then
		bs.wake = CreateFrame("Frame")
		C.OnSeen(function() if C.Ready() then C.BookWork() end end)
	end
	local wake = bs.wake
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
		else FX.retryZones(); C.BookWork() end
	end)
end


-- What the tab keeps for the session, by name (a memory probe through the strip walks it)
function C.BookStores()
	return { book = bs.book, places = places, stale = bs.stale, heats = bs.heats, tiers = tiers, queued = queued,
		rowSaid = bs.rowSaid, restale = restale, zoneAt = zoneAt, objectSpots = objectSpots, market = bs.MK,
		fogs = bs.fogs, pins = bs.pins, shadows = bs.shadows, laid = bs.laid, find = bs.FX, ui = bs.UI, ease = bs.E,
		loading = bs.L, changed = bs.changed, touched = bs.touched, askedItems = bs.askedItems, askedQuests = bs.askedQuests,
		nav = bs.nav, guide = bs.GD }
end

do
	local W = WC.Perf.Wrap
	FX.indexSet = W("Compendium find set", function(...) return C.Find.Set(...) end)
	FX.work, FX.search = W("Compendium find index", FX.work), W("Compendium find", FX.search)
	FX.fields = W("Compendium find fields", FX.fields)
	bs.solve, bs.resolve, bs.heatWork = W("Compendium solve", bs.solve), W("Compendium resolve", bs.resolve), W("Compendium heat", bs.heatWork)
end
