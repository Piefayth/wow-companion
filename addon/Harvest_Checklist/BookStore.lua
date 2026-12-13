-- The journal's book, claims, solved places and their shared background budget.
local C = HarvestChecklist
local Src, B, T, R = C.Sources, C.Book, C.Places, C.Game
local G, Fmt, FX = C.Grid, C.BookFormat, C.BookIndex
local keyOf, me, nameOf, zoneName, lastMap = Fmt.keyOf, Fmt.me, Fmt.nameOf, Fmt.zoneName, Fmt.lastMap
local player = Fmt.player
local Store = C.BookStore or {
	solves = 0, frameNo = 0, sliceEnd = 0, asked = 0,
	places = {}, stale = {}, heats = {}, restale = {}, queued = {},
	zoneAt = {}, subjectOf = {}, packedMaps = {},
}
C.BookStore = Store

Store.book = Store.book or B.Facts()
Store.catalogue = Store.catalogue or { npcs = {}, objects = {} }
local catalogue = Store.catalogue

-- Catalogue membership is a union. Only the personal fold owns timestamps.
local function membership(e)
	local maps, c = {}, e.claims or {}
	for _, src in ipairs({c.points or {}, c.near or {}, c.died or {}, c.drops and c.drops.maps or {},
		c.drops and c.drops.cells or {}, e.npc and Store.packedMaps[e.npc] or {}}) do
		for map in pairs(src) do maps[map] = 0 end
	end
	for map, t in pairs(e.personal and e.personal.maps or {}) do maps[map] = t end
	local b = Store.baseline(e)
	for map in pairs(b and b.points or {}) do maps[map] = maps[map] or 0 end
	e.maps = maps
end
local function join(kind, id, claim)
	local side = kind == "npc" and "npcs" or "objects"
	local personal, e = Store.book[side][id], catalogue[side][id]
	if not (personal or claim or e or kind == "npc" and Store.packedMaps[id]) then return end
	if not e then
		e = {unseen=true}
		catalogue[side][id] = e
		setmetatable(e, {__index=kind == "npc" and B.blank(id) or B.blank(nil, id)})
	end
	if personal and e.personal ~= personal then
		e.personal, e.unseen = personal, nil
		setmetatable(e, {__index=personal})
	end
	if claim then e.claims = claim end
	membership(e)
	return e
end

Store.rewards = Store.rewards or {}
local function fileRewards(id, q)
	for _, h in pairs(q.handin) do
		for _, list in ipairs({h.rewards or {}, h.choices or {}}) do
			for item in pairs(list) do
				local set = Store.rewards[item] or {}
				Store.rewards[item], set[id] = set, q
			end
		end
	end
end
function Store.rewardsFor(item) return Store.rewards[item] or {} end
function Store.surfaces(e, map, service)
	if not e then return end
	local id = e.npc or -e.object
	local node = e.npc and C.Claims.Flight(e.npc)
	if not (node or C.Facts().interactions[id]) then return end
	local inst, top, left = R.MapOrigin(map)
	local pick = service and FX.pick(service)
	local confirmed = pick and FX.answers(e,pick) == "yes"
	return T.Surfaces(C.Facts(), id, map, inst, R.MapArtID(map),
		pick and (pick.services or pick.surface) or service, top, left, C.Map(map),
		node, node and C.Claims.Npc(e.npc), confirmed)
end
function Store.itemSeen(id, held)
	if FX.byItem[id] or next(Store.rewardsFor(id)) or C.Claims.ItemSeen(id) then return true end
	held = held or WC.LiveValue.Holdings(id)
	if (held.carried.count or 0) > 0 or (held.equipped.count or 0) > 0 or (held.bank.count or 0) > 0 then return true end
	local _, _, _, facts = Src.ItemAvailability(id)
	for _, f in ipairs(facts or {}) do if f.key:match("^observed:") then return true end end
	return false
end
function Store.itemSources(id)
	return FX.byItem[id] or {}, FX.localItemsReady()
end
function Store.services(kind)
	return FX.services[kind] or {}, Store.known()
end
function Store.visits(e,map)
	if not (e and e.npc) then return end
	local claim = e.claims or C.Claims.Npc(e.npc)
	if not (claim and claim.points and claim.points[map]) then return end
	local inst,top,left = R.MapOrigin(map)
	return T.Visits(claim,map,inst,top,left,C.Map(map))
end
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

-- New and stale requests both wait for a result at the current evidence revision.
local places, stale = Store.places, Store.stale -- npc:map -> prepared answer (false: none); dirty answers

Store.checkpoint = Store.checkpoint or { FORMAT = 4 }
local KEPT = Store.checkpoint
-- whether a creature that moves has no walking ground yet (Places' T.Tiers being made, none carried)
function Store.walksUnknown(p) return p.moved and p.tiers == nil and p.weak == nil end
local heats = Store.heats -- npc:map -> T.Occupancy's answer as last made (false: none), shown while it is made again
-- Explicit head and tail indices avoid Lua's undefined length on sparse queues.
-- A promotion enqueues again. Only the best tier for each key runs.
local atOnce
local FOCUS, ROW, SHOWN, NEXT, REST = 1, 2, 3, 4, 5
Store.tiers = Store.tiers or {}
for i = 1, REST do Store.tiers[i] = Store.tiers[i] or {h=1, t=0} end
local tiers = Store.tiers
local queued = Store.queued
local function enqueue(e, map, key, tier, kind)
	local running = Store.job and Store.job.q
	if running and running.key == key then running.tier = math.min(running.tier, tier) return end
	local was = queued[key]
	if was and was <= tier then return end
	queued[key] = tier
	local l = tiers[tier]
	l.t = l.t + 1
	l[l.t] = { e = e, map = map, key = key, tier = tier, kind = kind }
end
-- whether a tier and every one before it are empty, the place in hand solved
local function drained(tier)
	if Store.job and Store.job.q.tier <= tier then return false end
	for i = 1, tier do
		local l = tiers[i]
		if l.h <= l.t then return false end
	end
	return true
end
local restale = Store.restale           -- npc:map key -> { e, map, key }: a stale place a row shown asks for
-- Project continent coordinates onto their zone when the game supplies its bounds.
local zoneAt = Store.zoneAt -- continent -> recorded x -> recorded y -> zone or false
function Store.zoneOf(map, x, y, cache)
	if not (map and map > 0 and x and y) then return nil end
	local wide = Fmt.wide(map)
	if not wide then return nil, wide == nil end
	cache = cache or zoneAt
	cache[map] = cache[map] or {}
	local at = cache[map][x] or {}
	cache[map][x] = at
	if at[y] == nil then
		local z = R.MapAt(map, x / 1000, y / 1000)
		if not (z and z.mapID and z.mapType) then return nil, true end
		if z.mapID == map or Fmt.WIDE[z.mapType] then at[y] = false
		else
			local x0, x1, y0, y1 = R.MapRect(z.mapID, map)
			if not (x0 and x1 and y0 and y1 and x1 > x0 and y1 > y0) then return nil, true end
			at[y] = { map = z.mapID, x0 = x0, x1 = x1, y0 = y0, y1 = y1 }
		end
	end
	return at[y] or nil
end
local function onZone(rec)
	return B.OnZone(rec, Store.zoneOf(rec.map, rec.x, rec.y))
end
-- Solves and all readers share the frame deadline. A record during a solve marks it stale again.
C.LoadLog.solves = C.LoadLog.solves or {} -- tier -> { n solved, ms }, most = { key, ms }: the places' cost (work, below)
local function groundAt(map, x, y)
	while true do
		local ground, pending = C.Ground(map, x, y, Store.sliceEnd)
		if not pending then return ground end
		coroutine.yield()
	end
end
T.Floor(groundAt)
local function spent() return debugprofilestop() >= Store.sliceEnd end
local function pace()
	if spent() then coroutine.yield() end
end
-- Publish every completed revision, including an unchanged answer after pending.
local function store(q, p)
	if #p.spots == 0 and #p.areas == 0 and not p.moved and not p.measured_motion then p = false end
	Store.solves = Store.solves + 1
	places[q.key] = p
	Store.keep(q.key)
	Store.dirty("place", keyOf(q.e))
end
-- Prepare outlines in the same slice as the solve.
local function prepare(p, paced)
	B.Drawn(p, paced)
	if p.apart then G.Fill(p.apart, paced) end
	return p
end

-- Only the owner resumes work and commits the returned publisher. Superseding a
-- request retires its suspended stack. Shared readers keep the slot alive.
Store.RANK = { spells = -1, item = 0, extent = 1, occupancy = 2, view = 3, tiers = 4, open = 5, keep = 6 }
Store.jobs = {}
local jobs = Store.jobs
local subjectOf = Store.subjectOf
function Store.asking(asker, subject)
	if subjectOf[asker] == subject then return end
	subjectOf[asker] = subject
	for slot, j in pairs(jobs) do
		j.askers[asker] = nil
		if not next(j.askers) then jobs[slot] = nil end
	end
end
function Store.want(asker, slot, rank, make, id, id2, valid)
	local j = jobs[slot]
	if not j or j.id ~= id or j.id2 ~= id2 or j.valid and not j.valid() then
		Store.asked = Store.asked + 1
		j = { rank = rank, at = Store.asked, askers = j and j.askers or {},
			id = id, id2 = id2, valid = valid, co = coroutine.create(make) }
		jobs[slot] = j
	end
	j.askers[asker] = true
	return j
end
function Store.pending(slot) return jobs[slot] ~= nil end
function Store.eachJob(asker, visit)
	for slot, j in pairs(jobs) do
		if j.askers[asker] then visit(slot, j.parts) end
	end
end
local function advance(j)
	if j.valid and not j.valid() then return true, false end
	local ok, publish = coroutine.resume(j.co)
	if not ok then
		C.LoadLog.jobError = tostring(publish)
		Store.dirty("list")
		WC.Problem("Compendium calculation failed: " .. tostring(publish))
		return true, false
	end
	if coroutine.status(j.co) ~= "dead" then return false end
	if j.valid and not j.valid() then return true, false end
	if publish then publish(j.askers) end
	return true, true
end
local function heatWork(asker)
	if spent() then return false end
	local slot, j
	for s, o in pairs(jobs) do
		if (not asker or o.askers[asker]) and (not j or o.rank < j.rank or (o.rank == j.rank and o.at < j.at)) then slot, j = s, o end
	end
	if not j then return false end
	local done, current = advance(j)
	if done and jobs[slot] == j then
		jobs[slot] = nil
		if not current then Store.dirty("list") end
	end
	return done
end

-- FIFO within each tier. A shown request can interrupt a suspended cold solve.
local function work(nextItem, limit)
	local any = false
	while not spent() do
		local j = Store.job
		if j and j.q.tier > (limit or REST) then
			local q = j.q
			j, Store.job = nil, nil
			enqueue(q.e, q.map, q.key, q.tier, q.kind)
		end
		if not j then
			local q = nextItem()
			if not q then break end
			q.tier = q.tier or SHOWN
			local e, map, key = q.e, q.map, q.key
			local m, facts, claim, personal = C.Map(map), C.Facts(), e.claims, e.personal
			if not m then L.W.awaited[key] = nil; break end
			local rev = T.EvidenceRev(facts, e.npc, map)
			local n = e.positionRev
			j = { q = q, valid = function()
				return facts == C.Facts() and rev == T.EvidenceRev(facts, e.npc, map)
					and e.claims == claim and e.personal == personal and n == e.positionRev
			end }
			j.co = coroutine.create(function()
				if q.kind then return atOnce[q.kind].make(e, map, m, pace) end
				local p = T.Places(facts, map, m, e.npc, pace)
				p.revision = rev
				-- Do not carry a previous life's ground across an evidence change.
				prepare(p, pace)
				return function()
					stale[key] = nil
					store(q, p)
				end
			end)
			Store.job = j
		end
		local done, current = advance(j)
		if done then
			Store.job = nil
			local q = j.q
			if current then
				if q.kind then Store.dirty("place", keyOf(q.e)) end
				any = true
			else
				L.W.awaited[q.key] = nil
				Store.dirty("list")
			end
		end
	end
	return any
end
local function heatOf(hk)
	local key = hk.npc .. ":" .. hk.map
	local kept, fresh = T.OccupancyKept(C.Facts(), hk.map, hk.npc)
	if fresh then
		heats[key] = kept or false
		return kept
	end
	local m = C.Map(hk.map)
	if not m then return heats[key] or nil end
	local facts = C.Facts()
	if not facts.paths[hk.map] then return end
	local count = #facts.paths[hk.map].x
	local rev = T.EvidenceRev(facts, hk.npc, hk.map)
	Store.want("map", "occupancy:" .. key, Store.RANK.occupancy, function()
		local answer = T.Occupancy(facts, hk.map, m, hk.npc, pace) or false
		return function() heats[key] = answer end
	end, facts, rev, function() return facts == C.Facts() and count == #facts.paths[hk.map].x and rev == T.EvidenceRev(facts, hk.npc, hk.map) end)
	return heats[key] or nil
end
-- Killers stood within spell range plus the measured tolerance.
Store.DIED = 42.3
-- NPC labels validate on demand after a general tooltip update; other indexed names are static here.
function Store.nameIn(key)
	local id=tonumber(key:match("^npc:(%d+)$"))
	if id and catalogue.npcs[id] then return C.NpcLabel(id,catalogue.npcs[id].claims) or C.Claims.BaselineName("npc", id) end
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
		if pause and (kind == "npc" and C.Claims.Npc or C.Claims.Object)(id) ~= raw then return end
		if previous and subscriptions[previous.entry] ~= previous then return end
		local existing = (kind == "npc" and catalogue.npcs or catalogue.objects)[id]
		local e = join(kind, id, view)
		e.rawClaim = raw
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
			e.located = nil
			Store.dirty("list", key)
			-- Remove an old membership too if a replacement is no longer searchable.
			searchable = searchable or FX.ix.entries[key] or FX.ans[e] ~= nil
			if searchable then FX.built = false end
		end
		if searchable then FX.mark(e) else FX.file(e) end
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
-- A multi-zone request must be able to settle all its maps together.
-- Cache each map on its entry for this claim generation.
-- Openings, observations and failed uses remain separate even at identical XY.
local function makeClaimPlace(e, map, m, pace)
	local c = e.claims or {}
	local function yd(pts)
		local out = {}
		for i, p in ipairs(pts or {}) do out[i] = {x=p.x*m.w/1000, y=p.y*m.h/1000} end
		return out
	end
	local opened, crowd = e.points and e.points[map], c.points and c.points[map]
	local died, cells = c.died and c.died[map], c.drops and c.drops.cells[map]
	local near, approached = c.near and c.near[map], e.approached and e.approached[map]
	local place = {spots={}, areas={}, claimed=not (opened or approached), failed=e.failed and e.failed[map]}
	if opened or crowd then
		place.spots = B.ObjectSpots(yd(opened or crowd), T.WINDOW, pace)
		place.rank, place.source = opened and 1 or 2, opened and "direct_window" or "eg_window"
	end
	local shapes = {}
	local function discs(list, radius)
		if not list then return end
		local pts = yd(list)
		shapes[#shapes+1] = G.Discs(pts,radius)
	end
	discs(approached, T.WINDOW)
	discs(near, T.WINDOW)
	discs(died, Store.DIED)
	for _, cell in ipairs(cells or {}) do
		shapes[#shapes+1] = G.BoxShape(cell.x0*m.w/1000, cell.y0*m.h/1000, cell.x1*m.w/1000, cell.y1*m.h/1000)
		pace()
	end
	local shape = G.Union(shapes, pace)
	if shape then
		G.Fill(shape,pace)
		local source = approached and "approach" or near and "eg_near" or died and "eg_died" or "drop_cells"
		local area = {spots={}, areas={{shape=shape}}, rank=4, source=source, claimed=not approached,
			observations=true, apart=shape, drawn=shape, failed=place.failed}
		if place.rank then place.habitat = area else place = area end
	end
	return function()
		e.located = e.located or {}
		e.located[map] = {rev=e.positionRev, claim=e.claims, place=place.rank and place or false}
	end
end
atOnce = {
	packed = {
		have = function(e,map)
			local a = e.ground and e.ground[map]
			if a and a.facts == C.Facts() and a.pack == C.Fused.Lookup(e.npc,map) and a.rev == T.EvidenceRev(C.Facts(),e.npc,map) then return a.place end
		end,
		make = function(e,map,m,paced)
			local pack = C.Fused.Lookup(e.npc,map)
			local shape = C.Fused.Ground(e.npc,map,C.Facts(),m,paced)
			local p = shape and {spots={}, areas={{shape=shape}}, rank=4, source="fused", packed=true} or false
			return function()
				e.ground = e.ground or {}
				e.ground[map] = {pack=pack, facts=C.Facts(), rev=T.EvidenceRev(C.Facts(),e.npc,map), place=p}
			end
		end,
	},
	claim = {
		have = function(e, map)
			local kept = e.located and e.located[map]
			if kept and kept.rev == e.positionRev and e.claims==kept.claim then return kept.place end
		end,
		make = makeClaimPlace,
	},
}
local function priority(e)
	local top = Store.active()
	return top and top.place.key == keyOf(e) and FOCUS or SHOWN
end
function Store.prioritize(sub, rows)
	local function promote(it, tier)
		local e, map = it and it.e, it and it.map
		if not (e and map and (e.npc or e.object)) then return end
		for _,kind in ipairs({"claim","packed",false}) do
			local key = kind and kind .. ":" .. keyOf(e) .. ":" .. map or e.npc and e.npc .. ":" .. map
			if queued[key] or Store.job and Store.job.q.key == key then enqueue(e, map, key, tier, kind or nil) end
		end
	end
	promote(sub, FOCUS)
	for _, row in pairs(rows) do promote(row.entry, ROW) end
end
local function made(kind, e, map)
	local key = kind .. ":" .. keyOf(e) .. ":" .. map
	L.W.awaited[key] = true
	local got = atOnce[kind].have(e, map)
	if got ~= nil then return got or nil end
	enqueue(e, map, key, priority(e), kind)
	return nil, true
end
function Store.baseline(e)
	return (e.npc and C.Claims.BaselineNpc or C.Claims.BaselineObject)(e.npc or e.object)
end
function Store.reference(map, pts)
	local m = C.Map(map)
	if not (m and pts and pts[1]) then return end
	local spots = {}
	for i,p in ipairs(pts) do spots[i] = {x=p.x*m.w/1000, y=p.y*m.h/1000} end
	return {spots=spots, areas={}, rank=5, source="baseline_unverified", reference=true}
end

-- Resolve only after the personal solve has published. Packed headers can
-- contribute stations or estimates without inflating a single heat grid.
local function placeOf(e,map)
	local m = map and C.Map(map)
	if not m then
		local b = Store.baseline(e)
		local c = e.claims or {}
		if b and b.points[map] and not (T.HasLiveEvidence(C.Facts(),map,e.npc) or c.points and c.points[map]
			or e.points and e.points[map] or C.Fused.Lookup(e.npc,map)) then
			return {spots={},areas={},reference=true,rank=5,source="baseline_unverified"}
		end
		return
	end
	local live
	if e.npc and T.EvidenceRev(C.Facts(),e.npc,map) > 0 then
		local key = e.npc .. ":" .. map
		live = KEPT.read(e,map,key)
		L.W.awaited[key] = true
		if live == nil then
			enqueue(e,map,key,priority(e))
			return nil,true
		elseif stale[key] then
			restale[key] = {e=e,map=map,key=key}
			return nil,true
		end
	end
	local header = e.npc and C.Fused.Header(e.npc,map)
	local movement = header and header.meta.motion
	local patrol = movement=="speed" or movement=="displacement"
	local motion = live and live.moved or patrol
	local function pins(list,rank,source,other)
		return {spots=list, areas={}, rank=rank, source=source, claimed=other,
			conflict=live and live.conflict or header and header.meta.conflict,
			measured_motion=live and live.measured_motion or patrol or movement=="tick"}
	end
	local function packed(rank)
		local spots = C.Fused.PinsInYards(header.pins,m)
		for _,p in ipairs(spots) do p.r, p.support = header.meta.radius, header.meta.support end
		return pins(spots,rank,header.meta.origin,header.source=="shipped" and e.unseen)
	end
	local first = live and live.spots[1]
	if first and first.direct and not motion then
		local windows = {}
		for _,p in ipairs(live.spots) do if p.direct then windows[#windows+1] = p end end
		return pins(windows,1,"direct_window")
	end
	local still = header and header.stationary and header.pins[1] and not motion
	if still and header.meta.origin == "station" then return packed(1) end
	local claim, pending
	local c = e.claims or {}
	if e.points and e.points[map] or e.approached and e.approached[map] or c.near and c.near[map] or c.points and c.points[map] or c.died and c.died[map] or c.drops and c.drops.cells[map] then
		claim,pending = made("claim",e,map)
		if pending then return nil,true end
		if claim and claim.rank <= 2 then
			if not motion then return claim end
			claim = claim.habitat
		end
	end
	if first and not motion then return pins(live.spots,3,"range") end
	if still and not (live and live.measured_motion) then return packed(3) end
	if live and live.moved and first then
		live.rank, live.source = first.direct and 1 or 3, first.source
		return live
	end
	if header then
		local ground, waiting = made("packed",e,map)
		if waiting then return nil,true end
		if ground then
			ground.measured_motion = motion or movement=="tick" or live and live.measured_motion
			ground.conflict = header.meta.conflict or live and live.conflict
			-- New packs can identify a simultaneous stationary sibling independently.
			if patrol and header.stationary and header.pins[1] then
				local sibling = packed(3)
				sibling.areas, sibling.packed = ground.areas, true
				return sibling
			end
			return ground
		end
	end
	if live and (live.moved or live.areas[1]) then
		live.rank, live.source = 4, live.measured_motion and "measured_motion" or live.conflict and "conflict" or "range"
		return live
	end
	if claim then return claim end
	local ref = Store.baseline(e)
	if ref then return Store.reference(map,ref.points[map]) end
end

-- Explicit map, current zone, evidence, recency and stable map ID.
function Store.locations(e, requested)
	local here = player()
	local rows = {}
	for map,t in pairs(e.maps) do
		local p, pending = placeOf(e,map)
		rows[#rows+1] = {map=map, placed=p, pending=pending, rank=p and p.rank or pending and 0 or 6,
			t=t or 0, wide=Fmt.isWide(map), priority=map==requested and 1 or map==here and 2 or 3}
	end
	table.sort(rows,function(a,b)
		if (a.priority==1) ~= (b.priority==1) then return a.priority==1 end
		if (a.rank==6) ~= (b.rank==6) then return b.rank==6 end
		if a.priority ~= b.priority then return a.priority < b.priority end
		if a.rank ~= b.rank then return a.rank < b.rank end
		if a.wide ~= b.wide then return not a.wide end
		if a.t ~= b.t then return a.t > b.t end
		return a.map < b.map
	end)
	return rows
end
-- Filter by service before assigning a contact. A window must support
-- exactly one of the selected spots. Ambiguous contacts confer no floor.
local function owned(list, spots, map)
	if not list then return end
	local _,top,left = R.MapOrigin(map)
	local m = C.Map(map)
	local out = {}
	for _,s in ipairs(list) do
		local w = s.window or s
		local x = s.mapX and s.mapX*m.w/1000 or left and left-w.y
		local y = s.mapY and s.mapY*m.h/1000 or top and top-w.x
		local match
		if x and y then
			for _,p in ipairs(spots) do
				if (p.x-x)^2+(p.y-y)^2 <= (T.WINDOW+(p.r or 0))^2 then
					if match then match=nil; break end
					match=p
				end
			end
		end
		if match then
			local bySpot = out[match] or {}
			out[match], bySpot[#bySpot+1] = bySpot, s
		end
	end
	if next(out) then return out end
end

-- Resolve a requested service against all siblings before measuring distance.
function Store.forService(e,map,p,service)
	if not (service and e and p and p.spots[2]) or p.reference or p.contacts then return p end
	local matches = owned(Store.surfaces(e,map,service),p.spots,map)
	if not matches then return p end
	local spots = {}
	for _,s in ipairs(p.spots) do if matches[s] then spots[#spots+1] = s end end
	return {spots=spots,areas={},rank=p.rank,source=p.source,claimed=p.claimed,contacts=matches,
		conflict=p.conflict,measured_motion=p.measured_motion}
end

-- Yards in the selected frame. ShapeNear supplies an actual supported
-- boundary, and the first occupied cell works even without a player fix.
function Store.anchors(p,map,e,service)
	local here,x,y = player()
	if not map or here ~= map then x,y = nil,nil end
	p = Store.forService(e,map,p,service)
	local list, surfaces, visits = {}
	if e and not p.reference and p.spots[1] then
		surfaces = p.contacts or owned(Store.surfaces(e,map,service),p.spots,map)
		visits = owned(Store.visits(e,map),p.spots,map)
	end
	local function add(spot,shape,rank)
		local a,b,d
		if shape then a,b,d = B.Ground(shape,x,y)
		else
			a,b = spot.x,spot.y
			if x then d = math.max(0,math.sqrt((a-x)^2+(b-y)^2)-(spot.r or 0)) end
		end
		list[#list+1] = {x=a,y=b,yards=d,spot=spot,shape=shape,rank=rank,
			kind=spot and "spot" or "area", r=spot and spot.r or 0,
			surfaces=surfaces and surfaces[spot], visits=visits and visits[spot]}
	end
	for _,s in ipairs(p.spots) do add(s,nil,1) end
	for _,a in ipairs(B.Apart(p)) do add(nil,a.shape,2) end
	if p.sure then add(nil,p.sure,2) end
	if p.weak then add(nil,p.weak,p.sure and 3 or 2) end
	table.sort(list,function(a,b)
		if a.rank ~= b.rank then return a.rank < b.rank end
		if a.yards ~= b.yards then return a.yards < b.yards end
		if a.x ~= b.x then return a.x < b.x end
		return a.y < b.y
	end)
	return list
end
function Store.anchor(p,map)
	return p and Store.anchors(p,map)[1]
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
local function solve(limit)
	return work(function()
		for tier, l in ipairs(tiers) do
			if limit and tier > limit then break end
			while l.h <= l.t do
				local q = l[l.h]
				l[l.h] = nil
				l.h = l.h + 1
				if queued[q.key] == q.tier then
					queued[q.key] = nil
					if q.kind then
						if atOnce[q.kind].have(q.e, q.map) == nil then return q end
					elseif KEPT.read(q.e, q.map, q.key) == nil then return q end
				end
			end
			l.h, l.t = 1, 0
		end
		return nil
	end, limit)
end
if not Store.onRecord then C.OnRecord(function(...) return Store.onRecord(...) end, B.RECORD_KINDS) end
function Store.onRecord(rec, time, character)
	rec = onZone(rec)
	local side, id, bosses = B.Add(Store.book, rec, time, character)
	if rec.kind == "handin" and side then fileRewards(rec.quest, Store.book.quests[rec.quest]) end
	if (C.Ready() or FX.namesDone or FX.namesJob) and (rec.kind == "recipes" or rec.kind == "craft" or rec.kind == "trainer" or rec.kind == "handin" or rec.kind == "vendor" or rec.kind == "loot") then
		if rec.kind ~= "loot" and rec.kind ~= "vendor" then FX.catalog = nil end
		FX.indexRecord(rec)
		if C.Ready() then
			Store.dirty("list")
			Store.wake()
		end
	end
	if bosses then
		for _, npc in ipairs(bosses) do
			if npc ~= id then FX.mark(join("npc", npc), true) end
		end
	end
	if not side then return end
	if side == "map" then return Store.dirty("map", id) end
	local key = side .. ":" .. id
	local e = (side == "npc" or side == "object") and join(side, id)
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
-- Direct pages read their own claims by ID.
local function directPage(ent)
	return ent.place.kind == "thing" or L.ways and L.ways.itemOf(ent.place)
end
C.ReadWatched(function() return visible() and ofBook(Store.active()) end)
L.reader("journal", { words = "Reading your journal",
	pending = function(ent) return ofBook(ent) and not FX.localItemsReady() end,
	progress = function()
		if not C.Ready() then return C.ReadProgress() end
		return 0, 1
	end })
L.reader("claims", { words = "Reading players' records",
	pending = function(ent) return ofBook(ent) and not directPage(ent) and C.Ready() and not FX.claimsDone end,
	progress = function()
		if not FX.claims then return 0, 1 end
		return FX.claims.n, FX.claims.total
	end })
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
	progress = function() return (FX.namesDone and 1 or 0) + FX.qh - 1, 1 + FX.qt end })
-- whether the place of a key asked (placeOf's) is found: a creature's solved, or one made at once
local function found(k)
	if places[k] ~= nil then return not stale[k] end
	local kind = k:match("^(%a+):")
	if not atOnce[kind] then return false end
	local side, id, map = k:match("^%a+:(%a+):(%d+):(%d+)$")
	local e = side == "npc" and catalogue.npcs[tonumber(id)] or catalogue.objects[tonumber(id)]
	return e ~= nil and atOnce[kind].have(e, tonumber(map)) ~= nil
end
L.reader("places", { words = "Finding where things stand",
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
})
-- a wait ends: nothing left arriving, the page hidden, or another place shown (a wait is the page's:
-- shown again, it starts anew from what is true then, never held at the last wait's share)
function L.W.reset()
	L.W.shown, L.W.lead, L.W.awaited = nil, nil, {}
end
-- A redraw can replace a claim with a personal spot while the journal loads.
function L.W.at(ent)
	if L.W.place ~= ent then
		L.W.place = ent
		L.W.reset()
	else
		wipe(L.W.awaited)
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
	if side == "npc" or side == "object" then return Store.entry(side, id) end
end
-- Replay files observations as they arrive. A restore needs just one sliced pass.
function Store.localItemWork()
	local li = FX.localItems
	if li.done or not C.Ready() or spent() then return false end
	if not li.run then
		li.run = coroutine.wrap(function()
			if C.LoadLog.read.restored then
				for id, q in pairs(Store.book.quests) do fileRewards(id, q) pace() end
				for kind, set in pairs({ npc = Store.book.npcs, object = Store.book.objects }) do
					for id in pairs(set) do
						FX.mark(join(kind, id))
						pace()
					end
				end
			end
			li.done, li.run = true, nil
			FX.catalog = nil
			if FX.namesDone or FX.namesJob then
				FX.syncLocalItems()
				FX.syncSpells()
			end
			Store.dirty("list")
			return true
		end)
	end
	return li.run()
end

L.reader("zones", { words = "Counting the zones",
	pending = function(ent) return ent.place.set == "zones" and C.Ready() and FX.claimsDone and not FX.zonesCaught end,
	progress = function() return FX.counts.di, #FX.counts.due end,
	work = function(ent) return ent.place.set == "zones" and FX.countWork(spent) end })
-- Publish provenance changes too: an identical spelling can newly be targetable.
function Store.npcChanged(id)
	local e=catalogue.npcs[id]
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
C.Kept("book", Store, "book")

-- Solved places are derived from the fold. Keep one independent blob per answer.
function KEPT.places()
	local db = HarvestChecklistDB
	local _, _, install = Src.HarvestChunks()
	local k = db.later
	if not (type(k) == "table" and k.format == KEPT.FORMAT and k.install == install and k.build == R.Build() and type(k.places) == "table") then
		k = { format = KEPT.FORMAT, install = install, build = R.Build(), places = {} }
		db.later = k
	end
	return k.places
end

-- Warmers and direct requests must consult the same saved answer before solving.
function KEPT.read(e, map, key)
	local p = places[key]
	if p ~= nil or not (C.LoadLog.read and C.LoadLog.read.restored) then return p end
	local cache = KEPT.places()
	if not cache[key] then return end
	local ok, answer = pcall(R.Unpack, cache[key])
	if not (ok and type(answer) == "table" and answer.spots and answer.areas) then cache[key] = nil return end
	places[key] = answer
	stale[key] = answer.revision ~= T.EvidenceRev(C.Facts(), e.npc, map)
		or answer.moved and answer.tiers == nil or nil
	return answer
end

-- Keep the displayed extent ready to paint. Omit source lives and the intermediate shapes’ draw lists.
function KEPT.pack(p)
	local function bare(t)
		local out = {}
		for k, v in pairs(t) do
			if k ~= "movers" and k ~= "fill" and k ~= "outline" then out[k] = v end
		end
		return out
	end
	local out = bare(p)
	for _, k in ipairs({ "sure", "weak", "apart", "drawn" }) do
		if type(p[k]) == "table" then out[k] = bare(p[k]) end
	end
	for _, k in ipairs({ "areas", "areasApart" }) do
		if p[k] then
			out[k] = {}
			for i, area in ipairs(p[k]) do
				local a = bare(area)
				if a.shape then a.shape = bare(a.shape) end
				out[k][i] = a
			end
		end
	end
	return R.Pack(out)
end
function Store.keep(key)
	Store.want("keep", "keep:" .. key, Store.RANK.keep, function()
		local p = places[key]
		if p then
			local ok, packed = pcall(KEPT.pack, p)
			KEPT.places()[key] = ok and packed or nil
			if not ok then C.LoadLog.placeError = tostring(packed) end
		end
	end, places[key])
end
function T.PassDirty(map) Store.dirty("evidence", nil, map) end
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
local function claims()
	local current = C.Claims.Generation()
	local old = FX.claims
	if old and old.generation == current then return old end
	if old then
		FX.namesDone, FX.namesJob, FX.built, FX.zonesCaught = nil, nil, false, false
		FX.claimsDone, FX.claimsMarked = nil, nil
		Store.others = {}
	end
	local c = {generation=current, n=0, total=0}
	c.run = coroutine.wrap(function()
		C.Fused.Each(function(id, map)
			local maps = Store.packedMaps[id] or {}
			Store.packedMaps[id], maps[map] = maps, true
			pace()
		end)
		for id in pairs(Store.packedMaps) do
			FX.mark(join("npc",id))
			pace()
		end
		if old then
			for _, e in ipairs(FX.filed) do
				if e.rawClaim then Store.entry(e.npc and "npc" or "object", e.npc or e.object, pace) end
				pace()
			end
		end
		for _, kind in ipairs({"npc", "object"}) do
			local ids = C.Claims.Ids(kind, pace)
			c.total = c.total + #ids
			for _, id in ipairs(ids) do
				local e = Store.entry(kind, id, pace)
				if e then FX.answersOf(e) end
				c.n = c.n + 1
				pace()
			end
		end
		return true
	end)
	FX.claims = c
	return c
end
function Store.entry(kind, id, pause)
	local e = join(kind, id)
	local claim = (kind == "npc" and C.Claims.Npc or C.Claims.Object)(id)
	if e and e.rawClaim == claim then return e, C.Ready() end
	if claim and (e and e.personal or C.Claims.Present(claim)) then
		e = Store.applyClaim(kind, id, claim, nil, pause)
	elseif e and e.rawClaim then
		e.rawClaim, e.claims = nil, nil
		if e.unseen and not Store.packedMaps[e.npc] then
			e.maps = {}
			local set = kind == "npc" and catalogue.npcs or catalogue.objects
			set[id] = nil
		end
		FX.mark(e)
		if e.unseen and not Store.packedMaps[e.npc] then e = nil else membership(e) end
	end
	-- A reference can open a page without joining the observation catalogue.
	if not e and not pause and C.Claims.BaselineName(kind, id) then
		e = kind == "npc" and B.blank(id) or B.blank(nil, id)
		e.unseen, e.referenceOnly, e.claims = true, true, claim
		membership(e)
	end
	return e, C.Ready()
end
function Store.claimWork()
	local c = claims()
	if FX.claimsDone or spent() then return false end
	local start = debugprofilestop()
	if c.run() and c.generation == C.Claims.Generation() then
		FX.claimsDone, c.run = true, nil
		Store.dirty("list")
	end
	C.LoadLog.claimsMS = (C.LoadLog.claimsMS or 0) + debugprofilestop() - start
	FX.claimsPlaced()
	return FX.claimsDone
end
-- whether the book's things are all known: the journal read and other players' records applied (a list,
-- a count or a section of the book's says nothing it would take back before then)
function Store.known() return FX.localItemsReady() and FX.claimsDone and FX.claims.generation == C.Claims.Generation() end
function Store.standingWith(npc)
	local e = npc and catalogue.npcs[npc]
	return e and B.ReactionOf(e, me()) or nil
end
-- Score partial indexes too. Keep only the best hits in a bounded heap.
function Store.searchWork()
	local job = FX.job
	if not job then return false end
	local F = C.Find
	if not job.m then
		if spent() then return false end
		job.index = FX.ix
		job.m = F.Match(job.index, job.text)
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
		local quest = not e and tonumber(key:match("^quest:(%d+)$"))
		if (item or recipe or quest) and FX.ix.entries[key] then
			-- Name hits have no position of their own.
			local hit = F.Score(FX.ix, job.m, key)
			if hit then
				job.hits[key], job.n = hit, job.n + 1
				FX.keep(job.heap, { key = key, item = item, recipe = recipe, quest = quest, hit = hit, best = hit.best or 0, whole = hit.whole or 0, exact = hit.exact or false,
					name = Store.nameIn(key) })
			end
		elseif e and FX.ix.entries[key] then
			local hit = F.Score(FX.ix, job.m, key)
			if hit then
				job.hits[key], job.n = hit, job.n + 1
				local here = pmap and e.maps[pmap]
				local placed = here and placeOf(e, pmap)
				local at = not here and lastMap(e)
				FX.keep(job.heap, { key = key, e = e, hit = hit, here = here, best = hit.best or 0, whole = hit.whole or 0,
					exact = hit.exact or false, dist = placed and B.Distance(placed, px, py) or nil,
					away = (not here) and (at and zoneName(at) or "no place") or nil, name = Store.nameIn(key) or nameOf(e) })
			end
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
		end
	end
	if job.r <= #top then return false end
	-- the hits shown, and the page drawn for them, in a frame of their own: after a last slice of
	-- scoring the same frame ran over the room (8.7 ms at "g" on the real journal, 2026-12-05)
	job.scored = job.scored or Store.frameNo
	if job.scored == Store.frameNo then return false end
	if job.index ~= FX.ix or job.catalog and (job.catalog ~= FX.spells() or job.live ~= job.catalog.live) then
		FX.job, FX.regrow = nil, true
		return false
	end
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
	end }, 1)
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
		if g == nil then g = groundAt(map, (i + 0.5) * S, (j + 0.5) * S) end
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
-- Compute walking tiers on demand for this revision only.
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
		local job = jobs[slot]
		local t = m and T.Tiers(C.Facts(), map, m, e.npc, placed.movers, pace, function(done, total) job.parts = { done, total + 2 } end)
		for k, s in ipairs({ t and t.sure or false, t and t.weak or false }) do
			if s then G.Fill(s, pace) end
			if job.parts then job.parts[1] = job.parts[2] - 2 + k end
		end
		return function()
			put(placed, t)
			placed.tiers = t ~= nil
			Store.keep(e.npc .. ":" .. map)
		end
	end, placed, nil, function() return places[e.npc .. ":" .. map] == placed end)
	-- known as it is asked, so the bar counts them from the start (made known only as it ran, the bar
	-- stood at three quarters through all of it, 2026-12-10)
	local job = Store.jobs[slot]
	if not job.parts then job.parts = { 0, T.TiersParts(C.Facts(), map, placed.movers) + 2 } end
	return nil
end
-- Keep the previous extent for this subject while its replacement is computed.
function Store.extentFor(sub, placed, asker)
	local kept = placed.extent
	local key = "extent:" .. keyOf(sub.e) .. ":" .. sub.map
	if kept ~= nil then
		Store.extentShown = { key = key, v = kept }
		return kept
	end
	-- meanwhile the last made for the same thing stays drawn (each re-solve while farming
	-- made a new place, and its shape blanked for up to 10 s, 2026-12-09)
	local last = Store.extentShown
	last = last and last.key == key and last.v or nil
	local X = C.Extent
	Store.want(asker, key, Store.RANK.extent, function()
		local drawn = B.Drawn(placed, pace)
		local s = drawn and X.Extent(drawn, placed.spots, nil, pace) or nil
		if s then s = X.Close(s, 6, pace) end -- close gaps within a 24 yard disc (six 4 yard cells)
		if s then G.Fill(s, pace) end
		return function()
			placed.extent = s and { shape = s } or false
			if sub.e.npc then Store.keep(sub.e.npc .. ":" .. sub.map) end
		end
	end, placed, placed.tiers, function() return not sub.e.npc or placed.claimed or places[sub.e.npc .. ":" .. sub.map] == placed end)
	return last
end
Store.placeOf, Store.prepare, Store.spent, Store.pace = placeOf, prepare, spent, pace
Store.heatOf = heatOf
local W = WC.Perf.Wrap
Store.solve, Store.resolve, Store.heatWork = W("Compendium solve", solve), W("Compendium resolve", resolve), W("Compendium heat", heatWork)
do
	Store.during = Store.during or { i = 0 }
	local function prefetch()
		local map = player()
		if map and map ~= Store.warmedMap then
			Store.warmedMap, Store.during = map, { i = 0 }
			C.Walk(map)
			C.LoadLog.warm = { map = map, began = GetTime(), places = 0, frames = 0 }
		end
		local d, list = Store.during, FX.byMap[map]
		if list and C.Map(map) then
			while d.i < #list and not spent() do
				d.i = d.i + 1
				local e = list[d.i]
				if e.maps[map] then
					Fmt.during(e)
					local kind = T.EvidenceRev(C.Facts(),e.npc,map)==0 and "claim" or nil
					local key = kind and (kind .. ":" .. keyOf(e) .. ":" .. map) or (e.npc .. ":" .. map)
					if kind or places[key] == nil then
						enqueue(e, map, key, NEXT, kind)
						C.LoadLog.warm.places = C.LoadLog.warm.places + 1
					end
				end
			end
		end
		local log = C.LoadLog.warm
		if log and not log.ended and Store.known() and d.i >= #(list or {}) and drained(NEXT) then
			log.ended = GetTime()
			if WC.StartupMark then WC.StartupMark("Zone places found", log.map) end
		end
		-- Distant personal entries come last. The filing order is already dense.
		if not Store.known() or not drained(NEXT) then return end
		local sweep = Store.sweep or { i = 0 }
		Store.sweep = sweep
		while sweep.i < #FX.filed and not spent() do
			sweep.i = sweep.i + 1
			local e = FX.filed[sweep.i]
			if e.npc and e.personal then
				for m in pairs(e.personal.maps) do
					local key = e.npc .. ":" .. m
					if places[key] == nil and T.EvidenceRev(C.Facts(),e.npc,m)>0 and C.Map(m) then enqueue(e, m, key, REST) end
				end
			end
		end
		sweep.done = sweep.i == #FX.filed
	end
	-- whether everything is warm: other players' records on their zones, the search's index, every
	-- place found and the player's map's holidays asked
	local function warm()
		return FX.claimsPlaced() and FX.built and Store.sweep and Store.sweep.done and drained(REST) and Store.during.i >= #(FX.byMap[Store.warmedMap] or {}) and FX.counted()
	end
	function Store.background(stop)
		-- Search shares the remaining frame with its viewport.
		local now = debugprofilestop()
		Store.sliceEnd = (FX.job or jobs.spells) and (now + stop) / 2 or stop
		Store.frameNo = Store.frameNo + 1
		local tab, fight = visible(), WC.InCombat()
		local top = tab and Store.active()
		if tab then Store.foreground() end
		if fight and jobs.spells then heatWork("spells") end
		if not fight then
			if heatWork() then Store.dirty("geometry") end
			if top and top.place.kind == "home" and Store.searchWork() then Store.dirty("list") end
			for tier = FOCUS, SHOWN do
				if not drained(tier) then Store.solve(tier) end
				if spent() then break end
			end
			if next(restale) and not spent() then resolve() end
		end
		if top then
			for _, reader in ipairs(L.R) do
				if spent() then break end
				if reader.work and reader.pending(top) and reader.work(top) then Store.dirty("list") end
			end
		end
		if fight then return not tab end
		if spent() then return false end
		-- Leave the rest of a cold direct page's slice to the journal. Its
		-- inverse indexes are filed on replay or once after checkpoint restore.
		local direct = top and directPage(top)
		if direct and not C.Ready() then return false end
		if FX.asked() and not direct then FX.work(spent, pace) end
		if not C.Ready() then
			if tab then
				Store.claimWork()
				if not spent() then prefetch() end
				if not spent() then Store.solve(NEXT) end
			end
			return not tab and not next(jobs) and drained(SHOWN)
		end
		if Store.localItemWork() and direct then return false end
		if not spent() then prefetch() end
		local log = C.LoadLog.warm
		if log and not log.ended then log.frames = log.frames + 1 end
		Store.claimWork()
		if FX.countWork(spent) and tab then Store.dirty("list") end
		if not spent() then Store.solve() end
		if not spent() then FX.work(spent, pace) end
		if not spent() and FX.built and top and top.place.kind == "home" and not FX.asked() then
			local c = FX.spells()
			if not c.ready then
				Store.want("home", "spellCount", Store.RANK.keep, function()
					FX.collect(c, pace)
					return function() Store.dirty("list") end
				end, c, nil, function() return c == FX.spells() end)
			end
		end
		if tab or next(jobs) or next(restale) then return false end
		if warm() then
			if WC.StartupMark then WC.StartupMark("Compendium warm") end
			return true
		end
		if FX.claimsDone and C.LoadLog.pendingClaimZones > 0 and FX.built and drained(REST) and Store.sweep and Store.sweep.done and Store.during.i >= #(FX.byMap[Store.warmedMap] or {}) and FX.counted() then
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
		local urgent = shown and Store.finding() or next(jobs) ~= nil
		WC.Background(Store.runBackground, nil, urgent, shown)
	end
	if not Store.listening then
		Store.listening = true
		C.OnSeen(function() if C.Ready() then Store.wake() end end)
	end
	WC.KeptEvents("HarvestChecklist/BookStore", {
		"PLAYER_ENTERING_WORLD", "ZONE_CHANGED_NEW_AREA", "ZONE_CHANGED", "ZONE_CHANGED_INDOORS",
		"ITEM_DATA_LOAD_RESULT", "QUEST_DATA_LOAD_RESULT", "SPELLS_CHANGED",
		"PLAYER_REGEN_ENABLED", "TOOLTIP_DATA_UPDATE", "UNIT_NAME_UPDATE", "NAME_PLATE_UNIT_ADDED",
	}, function(_, event, arg, success)
		if event == "SPELLS_CHANGED" then
			FX.catalog = nil
			FX.syncSpells()
			Store.dirty("list")
			Store.wake()
		elseif event == "ITEM_DATA_LOAD_RESULT" then
			arg = R.Arrived("item", arg, success)
			if not arg then return end
			local woke = FX.arrived(FX.waitItem, arg)
			if FX.indexItemArrived(arg) or woke then Store.wake() end
			Store.dirty("item", arg)
		elseif event == "QUEST_DATA_LOAD_RESULT" then
			arg = R.Arrived("quest", arg, success)
			if not arg then return end
			if FX.arrived(FX.waitQuest, arg) then Store.wake() end
			if Fmt.askedQuests[arg] then Store.dirty("quest") end
		elseif event == "TOOLTIP_DATA_UPDATE" or event == "UNIT_NAME_UPDATE" or event == "NAME_PLATE_UNIT_ADDED" then
			C.NpcUpdate(event, arg, FX.asked())
		else
			R.Resume()
			Src.Resume()
			Store.retryZones()
			Store.wake()
		end
	end)
end
