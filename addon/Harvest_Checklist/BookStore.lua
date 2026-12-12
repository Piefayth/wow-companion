-- The journal's book, claims, solved places and their shared background budget.
local C = HarvestChecklist
local Src, B, T, R = C.Sources, C.Book, C.Places, C.Game
local G, Fmt, FX = C.Grid, C.BookFormat, C.BookIndex
local keyOf, me, nameOf, zoneName, lastMap = Fmt.keyOf, Fmt.me, Fmt.nameOf, Fmt.zoneName, Fmt.lastMap
local player = Fmt.player
local Store = C.BookStore or {
	solves = 0, frameNo = 0, sliceEnd = 0, asked = 0,
	places = {}, stale = {}, heats = {}, restale = {}, queued = {},
	zoneAt = {}, subjectOf = {}, objectSpots = {},
}
C.BookStore = Store

Store.book = Store.book or B.Facts()
Store.loading = Store.loading or { W = { awaited = {} }, R = {} }
local L = Store.loading

function Store.OnDirty(fn)
	Store.observer = fn
end
function Store.dirty(...)
	if Store.observer then Store.observer(...) end
end
function Store.watch(activePlace, isVisible, foreground)
	Store.activePlace, Store.isVisible, Store.foreground = activePlace, isVisible, foreground
end
function Store.active()
	return Store.activePlace and Store.activePlace()
end
local function visible()
	return Store.isVisible and Store.isVisible() or false
end

-- A pending first solve returns nil, true. Stale places answer immediately while being refreshed.
local places, stale = Store.places, Store.stale -- npc:map -> prepared answer (false: none); dirty answers

Store.checkpoint = Store.checkpoint or { FORMAT = 1 }
local KEPT = Store.checkpoint
-- whether a creature that moves has no walking ground yet (Places' T.Tiers being made, none carried)
function Store.walksUnknown(p) return p.moved and p.tiers == nil and p.weak == nil end
local heats = Store.heats -- npc:map -> T.Occupancy's answer as last made (false: none), shown while it is made again
-- Explicit head and tail indices avoid Lua's undefined length on sparse queues.
-- A promotion enqueues again. Only the best tier for each key runs.
local atOnce
local SHOWN, NEXT, REST = 1, 2, 3
Store.tiers = Store.tiers or { { h = 1, t = 0 }, { h = 1, t = 0 }, { h = 1, t = 0 } }
local tiers = Store.tiers
local queued = Store.queued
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
	if Store.job then return false end
	for i = 1, tier do
		local l = tiers[i]
		if l.h <= l.t then return false end
	end
	return true
end
local restale = Store.restale           -- npc:map key -> { e, map, key }: a stale place a row shown asks for
-- Project continent coordinates onto their zone when the game supplies its bounds.
local zoneAt = Store.zoneAt -- continent -> { [whole x * 100000 + whole y] -> { map, x, y } or false }
function Store.zoneOf(map, x, y, cache)
	if not (map and map > 0 and x and y) then return nil end
	local wide = Fmt.wide(map)
	if not wide then return nil, wide == nil end
	local key = math.floor(x) * 100000 + math.floor(y)
	cache = cache or zoneAt
	local at = cache[map] or {}
	cache[map] = at
	if at[key] == nil then
		local z = R.MapAt(map, x / 1000, y / 1000)
		if not (z and z.mapID and z.mapType) then return nil, true end
		if z.mapID == map or Fmt.WIDE[z.mapType] then at[key] = false
		else
			local x0, x1, y0, y1 = R.MapRect(z.mapID, map)
			if not (x0 and x1 and y0 and y1 and x1 > x0 and y1 > y0) then return nil, true end
			at[key] = { map = z.mapID, x0 = x0, x1 = x1, y0 = y0, y1 = y1 }
		end
	end
	return at[key] or nil
end
local function onZone(rec)
	return B.OnZone(rec, Store.zoneOf(rec.map, rec.x, rec.y))
end
-- Solves and all readers share the frame deadline. A record during a solve marks it stale again.
C.LoadLog.solves = C.LoadLog.solves or {} -- tier -> { n solved, ms }, most = { key, ms }: the places' cost (work, below)
local function spent() return debugprofilestop() >= Store.sliceEnd end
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
	Store.solves = Store.solves + 1
	local was = places[q.key]
	places[q.key] = p
	-- the same row, potentially different geometry
	if same(was, p) then return false end
	Store.dirty("place", keyOf(q.e))
	return true
end
-- Prepare outlines in the same slice as the solve.
local function prepare(p, paced)
	B.Drawn(p, paced)
	if p.apart then G.Fill(p.apart, paced) end

	return p
end

-- jobs from nextItem() (nil: none left) until the slice is spent; true when one finished new or
-- different (the page is drawn again)
local function work(nextItem)
	local any = false
	while not spent() do
		if not Store.job then
			local q = nextItem()
			if not q then return any end
			local m = C.Map(q.map)
			if m and q.kind then
				-- a place made from points (atOnce), paced as a creature's
				Store.job = { q = q, phase = q.kind }
				Store.job.co = coroutine.create(function() atOnce[q.kind].make(q.e, q.map, m, pace) end)
			elseif m then
				stale[q.key] = nil
				Store.job = { q = q, phase = "solve" }
				Store.job.co = coroutine.create(function()
					local p = T.Places(C.Facts(), q.map, m, q.e.npc, pace)
					-- a mover's re-solve keeps the tiers shown until its own are made (Store.tiersFor): a
					-- new place without them blanked the blue ground at every edge while farming
					-- (Stonelash Flayer, 2026-12-09)
					local was = places[q.key]
					if was and was.moved and p.moved and was.sure ~= nil then p.sure, p.weak = was.sure, was.weak end
					Store.job.phase = "prepare"
					return prepare(p, pace)
				end)
			elseif places[q.key] == nil then
				places[q.key] = false
			end
		end
		if Store.job then
			local t0 = debugprofilestop()
			local ok, p = coroutine.resume(Store.job.co)
			-- what the places cost, by tier, and the longest turn of one (C.LoadLog, for a look through the strip)
			local ms, cost = debugprofilestop() - t0, C.LoadLog.solves
			local t = cost[Store.job.q.tier or 0] or { n = 0, ms = 0 }
			cost[Store.job.q.tier or 0], t.ms = t, t.ms + ms
			cost[Store.job.phase] = (cost[Store.job.phase] or 0) + ms
			if coroutine.status(Store.job.co) == "dead" then t.n = t.n + 1 end
			if ms > (cost.most and cost.most.ms or 0) then cost.most = { key = Store.job.q.key, ms = ms } end
			if not ok then
				Store.job = nil
				geterrorhandler()(p)
			elseif coroutine.status(Store.job.co) == "dead" then
				if Store.job.q.kind then
					Store.dirty("place", keyOf(Store.job.q.e))
					any = true
				elseif store(Store.job.q, p) then
					any = true
				end
				Store.job = nil
			end
		end
	end
	return any
end
-- Ranked jobs share one frame budget. Equal ranks run FIFO. A replacement waits for
-- the current inputs to finish. Changing subjects releases that asker's slots.
Store.RANK = { extent = 1, occupancy = 2, view = 3, keep = 4, tiers = 5, open = 6 }
Store.jobs = Store.jobs or {} -- slot -> { rank, at, askers = { [asker] = true }, run = { id, id2, co }, next = { id, id2, make } }
local subjectOf = Store.subjectOf
-- asker's subject now: the slots asked for any other let go of by it
function Store.asking(asker, subject)
	if subjectOf[asker] == subject then return end
	subjectOf[asker] = subject
	for slot, j in pairs(Store.jobs) do
		j.askers[asker] = nil
		if not next(j.askers) then Store.jobs[slot] = nil end
	end
end
-- slot wanted by asker at rank, made by make() from inputs id, id2
function Store.want(asker, slot, rank, make, id, id2)
	local j = Store.jobs[slot]
	if not j then
		Store.asked = Store.asked + 1
		j = { rank = rank, at = Store.asked, askers = {} }
		Store.jobs[slot] = j
	end
	j.askers[asker] = true
	if j.run and j.run.id == id and j.run.id2 == id2 then
		j.next = nil
	elseif not (j.next and j.next.id == id and j.next.id2 == id2) then
		j.next = { id = id, id2 = id2, make = make }
	end
end
-- the rank of the job that runs next (nil: none)
function Store.firstRank()
	local r
	for _, j in pairs(Store.jobs) do
		if not r or j.rank < r then r = j.rank end
	end
	return r
end
-- the inputs slot is asked for after the job it runs (nil: none)
function Store.wantedNext(slot)
	local j = Store.jobs[slot]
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
	Store.want("map", "occupancy:" .. key, Store.RANK.occupancy, function()
		heats[key] = T.Occupancy(C.Facts(), hk.map, m, hk.npc, pace) or false
	end, key)
	return heats[key] or nil
end
-- a slice of the first-ranked job, none once the frame's slice is spent; true when one finished
local function heatWork(asker)
	if spent() then return false end
	local slot, j
	for s, o in pairs(Store.jobs) do
		if (not asker or o.askers[asker]) and (not j or o.rank < j.rank or (o.rank == j.rank and o.at < j.at)) then slot, j = s, o end
	end
	if not j then return false end
	if not j.run then
		j.run, j.next = { id = j.next.id, id2 = j.next.id2, co = coroutine.create(j.next.make) }, nil
	end
	local ok, err = coroutine.resume(j.run.co)
	if not ok then
		Store.jobs[slot] = nil
		geterrorhandler()(err)
		return false
	end
	if coroutine.status(j.run.co) ~= "dead" then return false end
	j.run = nil
	if not j.next then Store.jobs[slot] = nil end
	return true
end
-- an object's spots on a map, made again only when its points there grew
local objectSpots = Store.objectSpots -- object:map -> { n, place }
-- Killers stood within spell range (40 yd plus the measured 2.3 yd tolerance).
-- A seen creature only borrows claims for missing window positions.
Store.DIED = 42.3
-- NPC labels validate on demand after a general tooltip update; other indexed names are static here.
function Store.nameIn(key)
	local id=tonumber(key:match("^npc:(%d+)$"))
	if id and FX.ix.entries[key] then return C.NpcLabel(id,Store.book.npcs[id] and Store.book.npcs[id].claims) end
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
	Store.zoneRetry = Store.zoneRetry or { blocked = {}, waiting = {}, subscriptions = {} }
	local retry = Store.zoneRetry
	local blocked, subscriptions = retry.blocked, retry.subscriptions
	C.LoadLog.pendingClaimZones = C.LoadLog.pendingClaimZones or 0
	local function arm()
		if retry.timer or retry.running or not next(retry.waiting) then return end
		retry.timer = true
		C_Timer.After(5, function() retry.timer = nil; Store.retryZones() end)
	end
	function Store.applyClaim(kind, id, raw, previous, pause)
		local deps
		local function need(key, m, x, y)
			deps = deps or {}
			deps[key] = blocked[key] or deps[key] or {map=m, x=x, y=y, users={}, order={}}
		end
		local function wide(map)
			if not (blocked[map] or deps and deps[map]) then
				local w = Fmt.wide(map)
				if w ~= nil then return w end
			end
			need(map,map)
		end
		local function zone(map,x,y)
			local key = map..":"..x..":"..y
			if not (blocked[key] or deps and deps[key]) then
				local z, missing = Store.zoneOf(map,x,y)
				if not missing then return z end
			end
			need(key,map,x,y)
		end
		local view = projected(raw,wide,zone,pause)
		if previous and subscriptions[previous.entry] ~= previous then return end
		local existing = (kind == "npc" and Store.book.npcs or Store.book.objects)[id]
		local e = B.Claim(Store.book,kind,id,view)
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
			Store.others[e] = nil
			for _, kept in pairs(Store.claimPlaces) do kept[key], kept[key..":seen"] = nil, nil end
			Store.dirty("list", key)
			-- An unseen ordinary creature has neither a search row nor a quick pick.
			-- Remove an old membership too if a replacement is no longer searchable.
			searchable = searchable or FX.ix.entries[key] or FX.ans[e] ~= nil
			if searchable then FX.built = false end
		end
		if searchable then FX.mark(e) end
		arm()
		return e
	end
	function Store.retryZones()
		if retry.running or not next(retry.waiting) then return end
		local batch, refresh = retry.waiting, {}
		retry.waiting, retry.running = {}, true
		local stop, published
		local function pause() if debugprofilestop() >= stop then coroutine.yield() end end
		local job = coroutine.create(function()
			for k,d in pairs(batch) do
				if blocked[k] == d then
					local missing
					if d.x then missing = select(2, Store.zoneOf(d.map,d.x,d.y))
					else missing = Fmt.wide(d.map) == nil end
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
				if subscriptions[e] == sub and Store.applyClaim(sub.kind,sub.id,sub.raw,sub,pause) then published = true end
				pause()
			end
		end)
		WC.Background(function(deadline)
			stop = deadline
			local ok, err = coroutine.resume(job)
			if not ok then retry.running=nil; error(err) end
			if coroutine.status(job) ~= "dead" then return false end
			retry.running=nil; arm()
			if published then Store.wake() end
			return true
		end)
	end
end
-- Deduplicate claim points to one per four-yard square before making pins.
Store.others = Store.others or {}
Store.OTHERS_YD = 4
function Store.othersAt(e, map)
	local kept = Store.others[e] or {}
	local was = kept[map]
	if was then return was end
	local out, seen = {}, {}
	local c, m = e.claims, C.Map(map)
	if c and m then
		local pts = {}
		for _, field in ipairs({ "points", "near", "died" }) do
			for _, p in ipairs(c[field] and c[field][map] or {}) do pts[#pts + 1] = p end
		end
		for _, cell in ipairs(c.drops and c.drops.cells[map] or {}) do pts[#pts + 1] = Store.cellMiddle(cell) end
		for _, p in ipairs(pts) do
			local x, y = p.x / 1000 * m.w, p.y / 1000 * m.h
			local sq = math.floor(x / Store.OTHERS_YD) .. ":" .. math.floor(y / Store.OTHERS_YD)
			if not seen[sq] then
				seen[sq] = true
				out[#out + 1] = { x = x, y = y }
			end
		end
	end
	if m then Store.others[e], kept[map] = kept, out end
	return out
end
-- a cell of Drop Tables' grid's middle, thousandths of the map
function Store.cellMiddle(cell) return { x = (cell.x0 + cell.x1) / 2, y = (cell.y0 + cell.y1) / 2 } end
-- Bound the cache to recently visited maps. Keeping every zone used 33 MB in replay.
Store.claimPlaces, Store.claimMaps, Store.CLAIM_MAPS = Store.claimPlaces or {}, Store.claimMaps or {}, 4
function Store.claimPlace(e, map, m, pace)
	local maps = Store.claimMaps
	if maps[1] ~= map then
		for i = #maps, 1, -1 do
			if maps[i] == map then table.remove(maps, i) end
		end
		table.insert(maps, 1, map)
		while #maps > Store.CLAIM_MAPS do Store.claimPlaces[table.remove(maps)] = nil end
	end
	local kept = Store.claimPlaces[map] or {}
	Store.claimPlaces[map] = kept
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
		local shapes = { G.Discs(pts, Store.DIED) }
		for _, cell in ipairs(cells or {}) do
			shapes[#shapes + 1] = G.BoxShape(cell.x0 / 1000 * m.w, cell.y0 / 1000 * m.h, cell.x1 / 1000 * m.w, cell.y1 / 1000 * m.h)
			local mid = Store.cellMiddle(cell)
			pts[#pts + 1] = { x = mid.x / 1000 * m.w, y = mid.y / 1000 * m.h }
		end
		local u = #shapes > 1 and G.Union(shapes, pace) or shapes[1]
		-- its ground is drawn as where its killers stood and its cells' middles (faint dots: their
		-- records' facts), never a shape traced round the discs (an edge and an inside of a hundred
		-- discs made each frame of the map's ease 15 ms on the real journal, 3 ms without); the shape
		-- answers how far and whether inside (apart and drawn false: nothing traced)
		if u then
			place = { spots = {}, areas = { { shape = u, x = pts[1].x, y = pts[1].y, r = Store.DIED } }, claimed = true,
				killed = flat(pts), apart = false, drawn = false }
		end
	end
	kept[key] = place
	return place or nil
end
-- Object and claim positions share the solver queue. false means solved with no place.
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
			local kept = Store.claimPlaces[map]
			local was = kept and kept[keyOf(e) .. (e.unseen and "" or ":seen")]
			-- asked of the kept: its map the latest asked of (Store.claimPlace keeps the last few)
			if was ~= nil then Store.claimPlace(e, map, C.Map(map)) end
			return was
		end,
		make = function(e, map, m, paced) Store.claimPlace(e, map, m, paced) end,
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
-- a seen thing's place p on map, else where others opened its window there (Store.claimPlace) when p
-- holds no spot (p meanwhile: never waited on, its row's words come when it is made)
function Store.orClaimed(e, map, p)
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
	return Store.orClaimed(e, map, p or nil)
end
-- Revisit stale answers requested since the last draw.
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
if not Store.onRecord then C.OnRecord(function(...) return Store.onRecord(...) end, B.RECORD_KINDS) end
function Store.onRecord(rec, time, character)
	rec = onZone(rec)
	local side, id = B.Add(Store.book, rec, time, character)
	if not side then return end
	if side == "map" then return Store.dirty("map", id) end
	local key = side .. ":" .. id
	local e = side == "npc" and Store.book.npcs[id] or side == "object" and Store.book.objects[id] or nil -- a quest's: its page alone
	if e then
		FX.mark(e, true)
		-- a hit's row made ahead says what it said then: made again at the draw
		for _, l in ipairs(FX.top or {}) do if l.e == e then l.base = nil end end
		if C.Ready() then Store.wake() end
	end
	Store.dirty("record", key, e, rec.kind, time)
end

function L.reader(key, definition, position)
	local reader = L[key]
	if reader then wipe(reader) else
		reader = {}
		L[key] = reader
		table.insert(L.R, position or #L.R + 1, reader)
	end
	for k, v in pairs(definition) do reader[k] = v end
end
-- Standalone catalogues don't wait on the journal.
local function ofBook(ent)
	return ent.place.set ~= "market" and ent.place.set ~= "spells" and ent.place.kind ~= "chart"
end
local function ofItem(ent) return L.ways and L.ways.itemOf(ent.place) ~= nil end
C.ReadWatched(function() return visible() and ofBook(Store.active()) end)
L.reader("journal", { words = "Reading your journal",
	pending = function(ent) return ofBook(ent) and not FX.localItemsReady() end,
	progress = function()
		if not C.Ready() then return C.ReadProgress() end
		return FX.localItemProgress()
	end,
	work = function() return Store.localItemWork() end })
L.reader("claims", { words = "Reading players' records",
	pending = function(ent) return ofBook(ent) and not ofItem(ent) and C.Ready() and not FX.claimsDone end,
	progress = function() return FX.claims.n, FX.claims.total end, work = function() return Store.claimWork() end })
-- our own navigation's client tables (WowCompanion_Travel, load on demand): a zone's dungeon entrances
-- and flight nodes' names wait on them; loaded as background work, out of a fight, never in a draw
L.reader("travel", { words = "Reading the travel tables",
	pending = function(ent) return (ent.place.set == "zone" or ent.place.kind == "thing") and C.Sources.TravelWaits() end,
	progress = function() return 0, 1 end,
	work = function(ent)
		local place = ent.place
		return (place.set == "zone" or place.kind == "thing") and C.Sources.LoadTravel()
	end })
L.reader("index", { index = true, words = "Building the search",
	pending = function(ent) return ent.place.kind == "home" and FX.asked() and FX.claimsDone and not FX.built end,
	-- (the item and recipe names' catalogue first, one step of it: its names come from an iterator of
	-- no known length); the words asked are answered from what is built before more is built
	progress = function() return (FX.namesDone and 1 or 0) + FX.qh - 1, 1 + FX.qt end,
	work = function() Store.searchWork() FX.work(spent, pace) end })
-- whether the place of a key asked (placeOf's) is found: a creature's solved, or one made at once
local function found(k)
	if places[k] ~= nil then return true end
	local kind = k:match("^(%a+):")
	if not atOnce[kind] then return false end
	local side, id, map = k:match("^%a+:(%a+):(%d+):(%d+)$")
	local e = side == "npc" and Store.book.npcs[tonumber(id)] or Store.book.objects[tonumber(id)]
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
		if Store.finding() then got = resolve() or got end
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
	local ent = Store.active()
	if not ent then return end
	local lead
	for _, r in ipairs(L.R) do
		if r.pending(ent) then
			lead = r
			break
		end
	end
	if not lead then
		L.W.reset()
		return nil
	end
	-- the bar is the leader's own share, never back while it leads; a new leader is a new status,
	-- its words and its own share. (The readers' shares averaged held the bar still: a reader done
	-- left the average, the rest's share fell under what was shown, and "never back" froze the bar
	-- until they caught up, the player's "progress bars freeze", 2026-12-05.)
	local d, t = lead.progress(lead, ent)
	local f = (d and t and t > 0) and math.max(0, math.min(1, d / t)) or 0
	if L.W.lead == lead then f = math.max(f, L.W.shown or 0) end
	L.W.lead, L.W.shown = lead, f
	return lead.words, math.floor(f * 1000), 1000, ("%d%%"):format(math.floor(f * 100))
end
C.LoadLog.waits = C.LoadLog.waits or {}
function L.W.log(on)
	if on and not L.W.began then
		L.W.began = { reason = (L.W.state()), list = Store.active().place.id, began = GetTime() }
	elseif not on and L.W.began then
		local w = L.W.began
		w.ended, L.W.began = GetTime(), nil
		local log = C.LoadLog.waits
		log[#log + 1] = w
		if #log > 20 then table.remove(log, 1) end
	end
end
-- whether something the page shows is still arriving: any reader the place shown waits on
function Store.finding()
	local ent = Store.active()
	if not ent then return end
	for _, r in ipairs(L.R) do
		if r.pending(ent) then return true end
	end
	return false
end
-- an entry by its key ("npc:ID", "object:ID")
function Store.entryOf(key)
	local side, id = key:match("^(%a+):(%d+)$")
	id = tonumber(id)
	if side == "npc" then return Store.book.npcs[id] end
	if side == "object" then return Store.book.objects[id] end
end
-- Index local entries that sell, teach or gave items in one sliced pass after a checkpoint restore,
-- without waiting on global claim lists, quick-pick answers, or search indexing.
function Store.localItemWork()
	local li = FX.localItems
	if li.done or not C.Ready() then return false end
	if not li.list then
		local list = {}
		for _, set in ipairs({ Store.book.npcs, Store.book.objects }) do
			for _, e in pairs(set) do
				if e.vendor or e.trainer or (e.gave and next(e.gave)) then
					list[#list + 1] = e
				end
			end
		end
		li.list, li.i = list, 0
		if #list == 0 then
			li.done, li.list = true, nil
			Store.dirty("list")
			return true
		end
	end
	repeat
		li.i = li.i + 1
		FX.fileItems(li.list[li.i])
	until li.i >= #li.list or spent()
	if li.i >= #li.list then
		li.done, li.list = true, nil
		Store.dirty("list")
		return true
	end
	return false
end

L.reader("zones", { words = "Counting the zones",
	pending = function(ent) return ent.place.set == "zones" and C.Ready() and FX.claimsDone and not FX.zonesCaught end,
	progress = function() return FX.counts.di, #FX.counts.due end,
	work = function(ent) return ent.place.set == "zones" and FX.countWork(spent) end })
-- Publish provenance changes too: an identical spelling can newly be targetable.
function Store.npcChanged(id)
	local e=Store.book.npcs[id]
	if not e then return end
	Store.dirty("list", keyOf(e))
	FX.recount(e)
	if FX.searchable(e) or FX.ans[e]~=nil then
		FX.mark(e)
		FX.built=false
		Store.wake()
	end
end

C.OnNpcChanged(Store.npcChanged)
C.Kept("book", function() return Store.book end, function(b)
	Store.book = b
	FX.reset()
end, true)
-- Restore stale answers immediately. Later packs hold shapes finished after the checkpoint.
-- Only apply packs newer than that checkpoint, for this journal, client build and format.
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
-- Exclude source lives and regenerable fills and outlines while packing.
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
-- Packing gets a separate slice and survives a change of subject.
function Store.keep(key)
	Store.want("keep", "keep:" .. key, Store.RANK.keep, function()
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
	if Store.job and Store.job.q.key == key then
		local q = Store.job.q
		Store.job = nil
		if places[key] == nil then enqueue(q.e, map, key, q.tier) end
	end
	if places[key] ~= nil then
		stale[key] = true
	end
	Store.dirty("evidence", id, map)
end
local CLAIM_KINDS = { "npc", "object" }
-- Index restored records before applying claims. Pause while a checkpoint holds the book.
FX.claims = FX.claims or { lists = {}, mi = 0, kind = 1, at = 1, n = 0, total = 0 }
-- Direct addresses can read a packed record while the worldwide index is still building.
function Store.entry(kind, id)
	local e = (kind == "npc" and Store.book.npcs or Store.book.objects)[id]
	if (not e or not e.claims) and C.Ready() and not C.Holding("book") then
		local claim = (kind == "npc" and C.Claims.Npc or C.Claims.Object)(id)
		if claim then return Store.applyClaim(kind, id, claim) end
	end
	return e
end
function Store.claimWork()
	if FX.claimsDone then return false end
	if not C.Ready() or C.Holding("book") then return false end
	local c, start = FX.claims, debugprofilestop()
	if not c.marks then
		c.marks = {}
		for _, set in ipairs({ Store.book.npcs, Store.book.objects }) do for _, e in pairs(set) do c.marks[#c.marks + 1] = e end end
		c.total = c.total + #c.marks
	elseif #c.lists < #CLAIM_KINDS then
		local ids = C.Claims.Ids(CLAIM_KINDS[#c.lists + 1])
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
			local ids, kind = c.lists[c.kind], CLAIM_KINDS[c.kind]
			if c.at > #ids then
				c.kind, c.at = c.kind + 1, 1
			else
				local id = ids[c.at]
				c.at, c.n = c.at + 1, c.n + 1
				local claim = (kind == "npc" and C.Claims.Npc or C.Claims.Object)(id)
				local e = claim and Store.applyClaim(kind, id, claim)
				if e and FX.ans[e] == false then FX.answersOf(e) end
			end
		until c.kind > #c.lists or spent()
		if c.kind > #c.lists then
			FX.claimsDone, c.lists = true, {}
			Store.dirty("list")
		end
	end
	C.LoadLog.claimsMS = (C.LoadLog.claimsMS or 0) + debugprofilestop() - start
	FX.claimsPlaced()
	return FX.claimsDone
end
-- whether the book's things are all known: the journal read and other players' records applied (a list,
-- a count or a section of the book's says nothing it would take back before then)
function Store.known() return C.Ready() and FX.claimsDone end
function Store.standingWith(npc)
	local e = npc and Store.book.npcs[npc]
	return e and B.ReactionOf(e, me()) or nil
end
-- Score partial indexes too. Keep only the best hits in a bounded heap.
function Store.searchWork()
	local job = FX.job
	if not job or not C.NpcIndexReady() then return false end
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
		local e = Store.entryOf(key)
		local item = not e and tonumber(key:match("^item:(%d+)$"))
		local recipe = not e and tonumber(key:match("^recipe:(%d+)$"))
		if (item or recipe) and FX.ix.entries[key] then
			-- An item or recipe matched by name has no place of its own.
			local hit = F.Score(FX.ix, job.m, key)
			job.hits[key], job.n = hit, job.n + 1
			FX.keep(job.heap, { key = key, item = item, recipe = recipe, hit = hit, best = hit.best or 0, whole = hit.whole or 0, exact = hit.exact or false,
				name = Store.nameIn(key) })
		elseif e and FX.ix.entries[key] then
			local hit = F.Score(FX.ix, job.m, key)
			job.hits[key], job.n = hit, job.n + 1
			local here = pmap and e.maps[pmap]
			local placed = here and placeOf(e, pmap)
			local at = not here and lastMap(e)
			FX.keep(job.heap, { key = key, e = e, hit = hit, here = here, best = hit.best or 0, whole = hit.whole or 0,
				exact = hit.exact or false, dist = placed and B.Distance(placed, px, py) or nil,
				away = (not here) and (at and zoneName(at) or "no place") or nil, name = Store.nameIn(key) or nameOf(e) })
		end
	end
	if job.i <= #keys then return false end
	if not job.spellsDone and C.Spells.HasAny() then
		if spent() then return false end
		job.spells = job.spells or coroutine.wrap(function() return FX.spellSearch(job, pace) end)
		job.spellsDone = job.spells()
		if not job.spellsDone or spent() then return false end
	end
	-- the hits' rows made a slice at a time, what they say wherever the player stands (Fmt.thingBase,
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
		if l.spell then
			job.hits[l.key] = l
		elseif l.e then
			l.base, l.why = Fmt.thingBase(l.e), FX.why(l.e, l.hit)
			if not l.here then l.base.at, l.base.atWords = Fmt.lastSeen(l.e) end
		end
	end
	if job.r <= #top then return false end
	-- the hits shown, and the page drawn for them, in a frame of their own: after a last slice of
	-- scoring the same frame ran over the room (8.7 ms at "g" on the real journal, 2026-12-05)
	job.scored = job.scored or Store.frameNo
	if job.scored == Store.frameNo then return false end
	FX.job, FX.query, FX.hits, FX.n, FX.top = nil, job.text, job.hits, job.n, top
	if WC.StartupMark and FX.n > 0 then
		WC.StartupMark("Search first answered", FX.n)
		if FX.built then WC.StartupMark("Search answered", FX.n) end
	end
	-- asked again for a new order: taken anew from these (the cursor kept on its thing), never
	-- by the reorder flag, which would ask again
	if job.rerank then Store.dirty("rerank") end
	return true
end
-- Typed input gets first use of a slice.
L.reader("matches", { words = "Finding matches", pending = function(ent) return FX.job ~= nil and FX.built and ent.place.kind == "home" end,
	progress = function()
		local j = FX.job
		if not j or not j.m then return 0, 0 end
		return j.i - 1 + (j.spellAt or 0), #j.m.keys + FX.spells().total
	end, work = function() return Store.searchWork() end }, 1)
-- Bin presence and sample weight separately. Confidence is looks / (looks + OCC_EMPTY).
-- Only show empty squares within two nameplate reaches of the drawn ground.
Store.VIEWS_KEPT = 4
Store.viewsOn = Store.viewsOn or {}
function Store.holdViews(a)
	local on = Store.viewsOn
	for i = #on, 1, -1 do
		if on[i] == a then table.remove(on, i) end
	end
	table.insert(on, 1, a)
	while #on > Store.VIEWS_KEPT do
		local gone = table.remove(on)
		gone.views, gone.open = nil, nil
	end
end
function Store.occView(a, d, pace)
	local OCC_BINS, OCC_EMPTY = Fmt.OCC_BINS, Fmt.OCC_EMPTY
	Store.holdViews(a)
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
-- A weak edge is open where adjacent walkable ground has too few looks.
-- Yield while waiting for terrain. Sides run west, east, north, south.
Store.OPEN = { { -1, 0 }, { 1, 0 }, { 0, -1 }, { 0, 1 } } -- the four sides, west east north south
function Store.openEdge(a, d, map, pace)
	assert(pace, "Store.openEdge asks the walking maps: it needs a pace")
	Store.holdViews(a)
	a.open = a.open or {}
	local open = a.open -- (as occView's views)
	if open[d] ~= nil then return open[d] or nil end
	local m = C.Map(map)
	if not m then return nil end
	local S, enough, W = a.step, Fmt.OCC_EMPTY, math.ceil(m.w / a.step)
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
				for side, dv in ipairs(Store.OPEN) do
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
-- Compute walking tiers only on demand. Share the result with the next revision until it settles.
function Store.tiersFor(e, map, placed, asker)
	-- (a place restored without its lives, Store.keep, makes none: its re-solve brings them)
	if not (placed and placed.moved and placed.movers and e and e.npc) then return true end
	if placed.tiers ~= nil then return true end
	local slot = "tiers:" .. e.npc .. ":" .. map
	local function put(p, t)
		p.sure, p.weak = t and t.sure, t and t.weak
		p.drawn, p.placeAt = nil, nil -- its ground drawn and its words, again with them
		p.extent, p.heat = nil, nil -- its one shape (Store.extentFor) and its heat map's view, again with them
	end
	Store.want(asker, slot, Store.RANK.tiers, function()
		local m = C.Map(map)
		-- its parts done of its parts (the map's bar: the progress bar): T.Tiers', and two more, its shapes filled
		local job = Store.jobs[slot]
		local t = m and T.Tiers(C.Facts(), map, m, e.npc, placed.movers, pace, function(done, total) job.parts = { done, total + 2 } end)
		for k, s in ipairs({ t and t.sure or false, t and t.weak or false }) do
			if s then G.Fill(s, pace) end
			if job.parts then job.parts[1] = job.parts[2] - 2 + k end
		end
		put(placed, t)
		placed.tiers = t ~= nil -- made (its tiers are placed.sure and placed.weak)
		-- the newer place asked meanwhile: shown with these until its own are made (tiers nil)
		local latest = Store.wantedNext(slot)
		if latest and latest.tiers == nil then put(latest, t) end
		Store.keep(e.npc .. ":" .. map)
	end, placed)
	-- known as it is asked, so the bar counts them from the start (made known only as it ran, the bar
	-- stood at three quarters through all of it, 2026-12-10)
	local job = Store.jobs[slot]
	if not job.parts then job.parts = { 0, T.TiersParts(C.Facts(), map, placed.movers) + 2 } end
	return nil
end
-- Keep the previous extent of this subject and look while the new shape is computed.
function Store.extentFor(sub, placed, w, asker)
	placed.extent = placed.extent or {}
	local kept = placed.extent[w.name]
	local key = "extent:" .. keyOf(sub.e) .. ":" .. sub.map .. ":" .. w.name
	if kept ~= nil then
		Store.extentShown = { key = key, v = kept }
		return kept
	end
	-- meanwhile the last made for the same thing and look stays drawn (each re-solve while farming
	-- made a new place, and its shape blanked for up to 10 s, 2026-12-09)
	local last = Store.extentShown
	last = last and last.key == key and last.v or nil
	local X = C.Extent
	Store.want(asker, key, Store.RANK.extent, function()
		local drawn = B.Drawn(placed, pace)
		local others = w.others and not placed.claimed and Store.othersAt(sub.e, sub.map) or nil
		local s = drawn and X.Extent(drawn, placed.spots, others and #others > 0 and others or nil, pace) or nil
		if s and w.close then s = X.Close(s, w.close, pace) end
		if s then G.Fill(s, pace) end
		placed.extent[w.name] = s and { shape = s } or false
		if sub.e.npc then Store.keep(sub.e.npc .. ":" .. sub.map) end
	end, placed)
	return last
end
Store.placeOf, Store.prepare, Store.spent, Store.pace = placeOf, prepare, spent, pace
Store.heatOf = heatOf
local W = WC.Perf.Wrap
Store.solve, Store.resolve, Store.heatWork = W("Compendium solve", solve), W("Compendium resolve", resolve), W("Compendium heat", heatWork)
do
	Store.during = Store.during or { list = {}, i = 0 } -- the player's map's things whose holidays are asked ahead, and the last asked
	local function prefetch()
		local map = player()
		if map and map ~= Store.warmedMap then
			Store.warmedMap = map
			C.Walk(map)
			local n = 0
			Store.during = { list = {}, i = 0 }
			if C.Map(map) then
				for _, set in ipairs({ Store.book.npcs, Store.book.objects }) do
					for _, e in pairs(set) do
						if e.maps[map] then
							Store.during.list[#Store.during.list + 1] = e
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
		while Store.during.i < #Store.during.list and not spent() do
			Store.during.i = Store.during.i + 1
			Fmt.during(Store.during.list[Store.during.i])
		end
		local log = C.LoadLog.warm
		if log and not log.ended and drained(NEXT) then
			log.ended = GetTime()
			if WC.StartupMark then WC.StartupMark("Zone places found", log.map) end
		end
		-- the rest, once the places shown and likely next are found: a slice of the book's creatures
		-- queued a turn (records go on adding entries meanwhile: what the list missed is asked when shown)
		if not drained(NEXT) or (Store.sweep and Store.sweep.done) then return end
		if not Store.sweep then
			Store.sweep = { list = {}, i = 0 }
			for _, e in pairs(Store.book.npcs) do Store.sweep.list[#Store.sweep.list + 1] = e end
			return
		end
		while Store.sweep.i < #Store.sweep.list and not spent() do
			Store.sweep.i = Store.sweep.i + 1
			local e = Store.sweep.list[Store.sweep.i]
			for m in pairs(e.maps) do
				local key = e.npc .. ":" .. m
				if places[key] == nil and C.Map(m) then enqueue(e, m, key, REST) end
			end
		end
		if Store.sweep.i >= #Store.sweep.list then Store.sweep.done, Store.sweep.list = true, nil end
	end
	-- whether everything is warm: other players' records on their zones, the search's index, every
	-- place found and the player's map's holidays asked
	local function warm()
		return FX.claimsPlaced() and FX.built and Store.sweep and Store.sweep.done and drained(REST) and Store.during.i >= #Store.during.list and FX.counted()
	end
	function Store.background(stop)
		-- Search shares the frame with the visible page. Leave half the
		-- normal slice for its status and the rest of the update handlers.
		Store.sliceEnd = FX.job and math.min(stop, debugprofilestop() + WC.SLICE / 2) or stop
		Store.frameNo = Store.frameNo + 1
		-- An open panel requests the same geometry jobs as the map tab. Give those jobs
		-- their slice before unrelated indexes and queued place solves can spend it. In a fight only
		-- the page shown works (its work alone, nothing fetched): the rest waits for the fight's end
		local tab = visible()
		local fight = WC.InCombat()
		if not tab and not fight and C.Ready() and next(Store.jobs) then heatWork("panel") end
		if C.Ready() and not fight then Store.localItemWork() end
		if tab then
			if C.Ready() and not fight then prefetch() end
			Store.foreground()
			return false -- shown, it works every frame the page is open
		end
		if fight then return true end -- the fight's end wakes it
		if L.ways then
			local _, pending = L.ways.work()
			if pending then return false end
		end
		if not C.Ready() then return true end -- the journal's end wakes it (C.OnSeen, below)
		if next(restale) then resolve() end
		if not drained(SHOWN) then solve() end
		if next(Store.jobs) then heatWork() end
		prefetch()
		local log = C.LoadLog.warm
		if log and not log.ended then log.frames = log.frames + 1 end
		Store.claimWork()
		FX.countWork(spent)
		-- the likely next places and the search's index take the slice's first use in turn (neither
		-- starves the other: the player may look at either first); the rest's places after the index
		if drained(NEXT) or Store.frameNo % 2 == 0 then FX.work(spent, pace) end
		Store.solve()
		FX.work(spent, pace)
		if next(Store.jobs) or next(restale) then return false end
		if warm() then
			if WC.StartupMark then WC.StartupMark("Compendium warm") end
			return true
		end
		if FX.claimsDone and C.LoadLog.pendingClaimZones > 0 and FX.built and drained(REST) and Store.sweep and Store.sweep.done and Store.during.i >= #Store.during.list and FX.counted() then
			if WC.StartupMark then WC.StartupMark("Compendium awaiting zone data", C.LoadLog.pendingClaimZones) end
			return true
		end
		return false
	end
	-- the player's direction while the page shown waits on something (its status shown): the slice's
	-- first use, before other addons' work behind (the Counter's catalogue took more of the slices than
	-- all of the Compendium's in the 20 s after a reload, tools/load_all.py, 2026-12-09)
	Store.runBackground = Store.runBackground or function(stop) return Store.background(stop) end
	function Store.wake()
		local shown = visible()
		if not C.Ready() and C.Read then C.Read() end
		local urgent = (C.Ready() and shown and Store.finding())
			or (L.ways and L.ways.urgent())
			or nil
		WC.Background(Store.runBackground, nil, urgent, shown)
	end
	if not Store.listening then
		Store.listening = true
		C.OnSeen(function() if C.Ready() then Store.wake() end end)
	end
	WC.KeptEvents("HarvestChecklist/BookStore", {
		"PLAYER_ENTERING_WORLD", "ZONE_CHANGED_NEW_AREA", "ZONE_CHANGED", "ZONE_CHANGED_INDOORS",
		"ITEM_DATA_LOAD_RESULT", "QUEST_DATA_LOAD_RESULT",
		"PLAYER_REGEN_ENABLED", "TOOLTIP_DATA_UPDATE", "UNIT_NAME_UPDATE", "NAME_PLATE_UNIT_ADDED",
	}, function(_, event, arg, success)
		if event == "ITEM_DATA_LOAD_RESULT" then
			if not success then
				if Fmt.askedItems[arg] then Fmt.askedItems[arg] = "failed" end
				return
			end
			if FX.arrived(FX.waitItem, arg) then Store.wake() end
			Store.dirty("item", arg)
		elseif event == "QUEST_DATA_LOAD_RESULT" then
			if FX.arrived(FX.waitQuest, arg) then Store.wake() end
			if Fmt.askedQuests[arg] then Store.dirty("quest") end
		elseif event == "TOOLTIP_DATA_UPDATE" or event == "UNIT_NAME_UPDATE" or event == "NAME_PLATE_UNIT_ADDED" then
			C.NpcUpdate(event, arg, FX.asked())
		else
			Store.retryZones()
			Store.wake()
		end
	end)
end
