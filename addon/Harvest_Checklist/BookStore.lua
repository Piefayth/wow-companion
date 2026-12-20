-- The journal's book, claims, solved places and their shared background budget.
local C = HarvestChecklist
local Src, B, T, R = C.Sources, C.Book, C.Places, C.Game
local G, Fmt, FX = C.Grid, C.BookFormat, C.BookIndex
local keyOf, me, nameOf, zoneName = Fmt.keyOf, Fmt.me, Fmt.nameOf, Fmt.zoneName
local player = Fmt.player
local Store = C.BookStore or {
	solves = 0, frameNo = 0, sliceEnd = 0,
	answers = {}, places = {}, projections = {}, stale = {}, owners = {}, jobs = {},
	zoneAt = {}, subjectOf = {}, claimRev = {},
}
C.BookStore = Store
Store.answers = Store.answers or {}
Store.places = Store.places or {}
Store.projections = Store.projections or {}
Store.claimRev = Store.claimRev or {}

Store.book = Store.book or B.Facts()
Store.catalogue = Store.catalogue or { npcs = {}, objects = {} }
local catalogue = Store.catalogue
local weak = {__mode="v"}
for _,side in pairs(catalogue) do setmetatable(side,weak) end

local empty = {}
-- Observation postings exclude reference points. Discover those at lookup time.
local function records(e, map, maps)
	local c = e.claims
	local a, b, f, g, h
	if c then
		local d = c.drops
		a, b, f = c.points, c.near, c.died
		if d then g, h = d.maps, d.cells end
	end
	local p = e.npc and FX.packedMap(e.npc)
	if not maps then
		return (a and a[map] or b and b[map] or f and f[map] or g and g[map] or h and h[map] or p and p[map]) ~= nil
	end
	if a then for m in pairs(a) do maps[m] = 0 end end
	if b then for m in pairs(b) do maps[m] = 0 end end
	if f then for m in pairs(f) do maps[m] = 0 end end
	if g then for m in pairs(g) do maps[m] = 0 end end
	if h then for m in pairs(h) do maps[m] = 0 end end
	if p then for m in pairs(p) do maps[m] = 0 end end
end
function Store.recorded(e, map)
	return records(e, map) or nil
end
local function membership(e)
	local maps = {}
	records(e, nil, maps)
	for map, t in pairs(e.personal and e.personal.maps or empty) do maps[map] = t end
	e.maps = maps
end
-- Posting lists share catalogue addresses. Reading a row resolves only
-- that address and keeps decoded journal values under the block budget.
local personal = {__index=function(e,field)
	if field=="maps" then membership(e) return rawget(e,field) end
	if field=="claims" or field=="rawClaim" or field=="unseen" or field=="referenceOnly" then return end
	local npc = rawget(e,"npc")
	local row = Store.book[npc and "npcs" or "objects"][npc or rawget(e,"object")]
	if field=="personal" then return row end
	return row and row[field]
end}
function Store.member(kind,id)
	local side = catalogue[kind=="npc" and "npcs" or "objects"]
	if not side[id] then side[id]=setmetatable({[kind]=id},personal) end
	return side[id]
end
-- B.Add advances EntityRev for every personal observation, including object
-- positions. Only positions on the catalogue entry itself need a separate check.
function Store.entryRevision(e)
	local npc = rawget(e, "npc")
	return B.EntityRev(npc and "npc" or "object", npc or e.object), rawget(e, "positionRev")
end
local function join(kind,id,claim)
	local side = kind=="npc" and "npcs" or "objects"
	local e = catalogue[side][id]
	if C.Checkpoint.Has(Store.book[side],id) then
		e = Store.member(kind,id)
		if e.unseen then
			e.maps,e.unseen = nil,nil
			setmetatable(e,personal)
		end
	elseif not e then
		if not claim and not (kind=="npc" and FX.packedMap(id)) then return end
		e = {unseen=true,[kind]=id}
		catalogue[side][id] = e
		setmetatable(e,{__index=kind=="npc" and B.blank(id) or B.blank(nil,id)})
	end
	if claim then e.claims = claim end
	if claim or not rawget(e,"maps") then
		if C.Checkpoint.Has(Store.book[side],id) then C.Checkpoint.Fetch(Store.book[side],id) end
		membership(e)
	end
	return e
end

function Store.observations(id) return C.Checkpoint.Fetch(Store.book.items, id) or empty end
function Store.hasReward(id) return Store.observations(id).rewards ~= nil end
function Store.surfaces(e, map, service)
	if not e then return end
	local id = e.npc or -e.object
	local node = e.npc and C.Claims.Flight(e.npc)
	if not (node or C.Checkpoint.Has(C.Facts().interactions, id)) then return end
	local inst, top, left = R.MapOrigin(map)
	local pick = service and FX.pick(service)
	local confirmed = pick and FX.answers(e,pick) == "yes"
	return T.Surfaces(C.Facts(), id, map, inst, R.MapArtID(map),
		pick and (pick.services or pick.surface) or service, top, left, C.Map(map),
		node, node and C.Claims.Npc(e.npc), confirmed)
end
function Store.itemSeen(id, held)
	if FX.hasPersonalItem(id) or C.Claims.ItemSeen(id) or Src.Listed(id) then return true end
	held = held or WC.LiveValue.Holdings(id)
	if (held.carried.count or 0) > 0 or (held.equipped.count or 0) > 0 or (held.bank.count or 0) > 0 then return true end
	local _, _, _, facts = Src.ItemAvailability(id)
	for _, f in ipairs(facts or {}) do if f.key:match("^observed:") then return true end end
	local loot = Src.Loot()
	return loot and loot.ItemSamples and #loot.ItemSamples(id) > 0 or false
end
function Store.wareIn(vendor, id)
	for _, w in ipairs(vendor and vendor.rows or empty) do
		if w.item == id then return w end
	end
end
function Store.vendors(id, visit)
	for npc, v in pairs(Store.observations(id).vendors or empty) do
		local e = C.Checkpoint.Fetch(Store.book.npcs, npc)
		visit(npc, Store.wareIn(e and e.vendor, id), v)
	end
end
function Store.trainers(id, visit)
	for npc, v in pairs(Store.observations(id).trainers or empty) do
		local e = C.Checkpoint.Fetch(Store.book.npcs, npc)
		visit(npc, Store.wareIn(e and e.trainer, id), v)
	end
end
-- Join dated sightings to the tally for the same source. Only Loot owns the trials.
function Store.personalSources(id)
	local facts, rows, counted = Store.observations(id), {}, {}
	local function add(row)
		row.item, row.source = id, "Harvest"
		rows[#rows + 1] = row
	end
	local loot = Src.Loot()
	for _, sample in ipairs(loot and loot.ItemSamples and loot.ItemSamples(id) or empty) do
		local key = B.LootKey(sample)
		local seen = facts.loot and facts.loot[key]
		local row = {}
		for k, v in pairs(sample) do row[k] = v end
		row.at, row.loot, counted[key] = seen and seen.t, true, true
		add(row)
	end
	for key, r in pairs(facts.loot or empty) do
		if not counted[key] then
			add({type=r.type, npc=r.npc, object=r.object, container=r.container, map=r.map, group=r.group, at=r.t, loot=true})
		end
	end
	Store.vendors(id, function(npc, offer, v)
		add({type="vendor", npc=npc, offer=offer, at=v.t, standing=v.reaction, character=v.by})
	end)
	Store.trainers(id, function(npc, offer, v)
		add({type="trainer", npc=npc, offer=offer, at=v.t, character=v.by})
	end)
	for quest, offers in pairs(facts.rewards or empty) do
		for who, r in pairs(offers) do
			add({type="reward", quest=quest, choice=r.choice, quantity=r.quantity, character=who, at=r.t})
		end
	end
	for who, r in pairs(facts.made or empty) do
		add({type="made", quantity=r.units, character=who, at=r.t})
	end
	for _, r in pairs(facts.variants or empty) do
		local row = {type="variant", suffix=r.suffix, bonus=r.bonus, at=r.t}
		if r.src and r.id then row[r.src == "item" and "container" or r.src] = r.id end
		add(row)
	end
	if facts.opened then add({type="opened", at=facts.opened.t}) end
	table.sort(rows, function(a, b)
		if a.at ~= b.at then return (a.at or 0) > (b.at or 0) end
		if a.type ~= b.type then return a.type < b.type end
		return (a.npc or a.object or a.container or a.quest or 0) < (b.npc or b.object or b.container or b.quest or 0)
	end)
	return rows
end
function Store.services(kind)
	return FX.forService(kind) or {}, Store.mapsReady()
end
local function visitsFor(e,map)
	if not e then return end
	local claim = e.claims or (e.npc and C.Claims.Npc or C.Claims.Object)(e.npc or e.object)
	if not (claim and claim.points and claim.points[map]) then return end
	local inst,top,left = R.MapOrigin(map)
	local m = C.Map(map)
	return T.Visits(claim,map,inst,top,left,m), top, left, m
end
-- The thing's reported positions (Places.lua's T.Visits): its visits whoever asks to guide to it
function Store.visits(e,map)
	return (visitsFor(e,map))
end
Store.loading = Store.loading or { R = {} }
local L = Store.loading
local readers, tasks
do
	local kept = WC.Kept("HarvestChecklist/BookStore")
	kept.readers = kept.readers or setmetatable({}, {__mode="k"})
	kept.tasks = kept.tasks or {}
	readers, tasks = kept.readers, kept.tasks
end
local current
-- Synchronous model reads nest. Scheduled reads restore their owner on
-- each resume, so a suspended model cannot charge the next panel.
function Store.read(reader,fn,...)
	local previous, wants = current, Fmt.getWants()
	current = reader
	if coroutine.running() then
		local result = fn(...)
		current = previous
		if wants ~= Fmt.getWants() then Fmt.setWants(wants) end
		return result
	end
	local ok,result = pcall(fn,...)
	current = previous
	if wants ~= Fmt.getWants() then Fmt.setWants(wants) end
	if not ok then error(result,0) end
	return result
end
function Store.reader() return current end
function Store.dirty(kind,key,...)
	local d = Store.during
	if d then
		if key and (kind=="list" or kind=="place" or kind=="record") then
			d.rows[key] = nil
		elseif kind=="item" or kind=="quest" then
			if d.objects then
				for k in pairs(d.objects) do d.rows[k] = nil end
				wipe(d.objects)
			end
		elseif not key and (kind=="list" or kind=="geometry" or kind=="npc") then
			wipe(d.rows)
			if d.objects then wipe(d.objects) end
		end
	end
	if not next(readers) then return end
	if C.JournalLive() then
		local args = {...}
		C.AfterJournal(function() Store.dirty(kind,key,unpack(args)) end)
		return
	end
	for reader in pairs(readers) do
		reader.notify(kind,key,...)
	end
end
local function visible(test)
	for reader in pairs(readers) do
		if reader.foreground and reader.place and (not test or test(reader.place.place)) then return true end
	end
end

-- Answers live in a strong compact table (cell runs and numbers, no polygons or fills); drawing geometry stays weak-cached.
local EMPTY_LIST = {}
local answers = Store.answers -- kind:entity:map -> { version fields, value = compact answer or false }
local places, projections, stale = setmetatable(Store.places,weak), setmetatable(Store.projections,weak), Store.stale -- weak geometry: npc:map / kind:entity:map; dirty places

local function compactShape(s)
	if not s then return s end
	return { rows = s.rows, step = s.step, j0 = s.j0, j1 = s.j1, n = s.n }
end
local function compactSpots(spots)
	if not (spots and spots[1]) then return EMPTY_LIST end
	local out = {}
	for i = 1, #spots do
		local s = spots[i]
		out[i] = { x = s.x, y = s.y, r = s.r, direct = s.direct, source = s.source, support = s.support or (s.windows and #s.windows) }
	end
	return out
end
local function compactAreas(areas)
	if not (areas and areas[1]) then return EMPTY_LIST end
	local out = {}
	for i = 1, #areas do
		local a = areas[i]
		out[i] = { shape = compactShape(a.shape), source = a.source }
	end
	return out
end
local function compactPlace(p)
	if not p then return false end
	return {
		spots = compactSpots(p.spots),
		areas = compactAreas(p.areas),
		moved = p.moved,
		measured_motion = p.measured_motion,
		conflict = p.conflict,
		atOnce = p.atOnce,
		last = p.last,
		revision = p.revision,
		tiers = p.tiers,
		tierTag = p.tierTag,
		sure = compactShape(p.sure),
		weak = compactShape(p.weak),
	}
end
local function savePlaceAnswer(key, p)
	local id, map = key:match("^(%d+):(%d+)$")
	if not id then return end
	local facts = C.Facts()
	local rev = p and p.revision or T.EvidenceRev(facts, tonumber(id), tonumber(map))
	answers["place:npc:" .. key] = { facts = facts, rev = rev, value = compactPlace(p) }
end

local KEPT = {base=1,tiers=2,extent=1,heat=2,passes=2,exposure=1,regions=1,looks=1,runs=1}
Store.checkpoint = KEPT
-- whether a creature that moves has no walking ground yet (Places' T.Tiers being made, none carried)
function Store.walksUnknown(p) return p.moved and p.tiers == nil and p.weak == nil end
local atOnce
local jobs,owners = Store.jobs, setmetatable(Store.owners,{__mode="k"})
function Store.eachAsker(slot, fn)
	local j = jobs[slot]
	if not j then return end
	for who in pairs(j.askers) do fn(who) end
end
local inPress = false
function Store.setSliceEnd(stop) Store.sliceEnd = stop end
function Store.sliceLeft() return inPress and Store.sliceEnd > debugprofilestop() end
function Store.press(fn, ...)
	local prevEnd, prevPress = Store.sliceEnd, inPress
	Store.sliceEnd, inPress = debugprofilestop() + WC.SLICE, true
	local ok, result = pcall(fn, ...)
	Store.sliceEnd, inPress = prevEnd, prevPress
	if not ok then error(result, 0) end
	return result
end
function Store.step(slot)
	local j = jobs[slot]
	if not j or not Store.sliceLeft() then return false end
	local prev = Store.sliceEnd
	local done = WC.Step(j, prev)
	Store.sliceEnd = prev
	return done
end
Store.stats = Store.stats or {completed=0,cancelled=0,decoded=0,reused=0,raw=0,changes=0,patches=0}
local stats = Store.stats
function Store.countPatch() stats.patches = stats.patches + 1 end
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
		if z == false then at[y] = false
		elseif not (z and z.mapID and z.mapType) then return nil, true
		elseif z.mapID == map or Fmt.WIDE[z.mapType] then at[y] = false
		else
			local x0, x1, y0, y1 = R.MapRect(z.mapID, map)
			if x0 == false then at[y] = false
			elseif not (x0 and x1 and y0 and y1 and x1 > x0 and y1 > y0) then return nil, true
			else at[y] = { map = z.mapID, x0 = x0, x1 = x1, y0 = y0, y1 = y1 } end
		end
	end
	return at[y] or nil
end
local function onZone(rec)
	return B.OnZone(rec, Store.zoneOf(rec.map, rec.x, rec.y))
end
-- Solves and all readers share the frame deadline. A record during a solve marks it stale again.
local function groundAt(map, x, y)
	while true do
		local ground, pending = C.Ground(map, x, y, Store.sliceEnd)
		if not pending then return ground end
		coroutine.yield()
	end
end
T.Floor(groundAt)
T.Fetch(function(t,key,pause) return C.Checkpoint.Fetch(t,key,pause) end,
	function(t,key) C.Checkpoint.Missing(t,key) end)
T.LooksKept(function(map,m,pause) return Store.checkpoint.readLooks(map,m,pause) end,
	function(map,m,final,cells) Store.checkpoint.keepLooks(map,m,final,cells) end)
T.Packed(function(npc,map,facts)
	return C.Fused.PackedThrough(C.Fused.Header(npc,map),facts)
end)
local function spent() return debugprofilestop() >= Store.sliceEnd end
local function pace(cold)
	if cold and inPress then coroutine.yield() end
	if spent() then coroutine.yield() end
end
function Store.placeRevision() return Store.solves end
-- Publish every completed revision, including an unchanged answer after pending.
local function store(q, p)
	if #p.spots == 0 and #p.areas == 0 and not p.moved and not p.measured_motion then p = false end
	Store.solves = Store.solves + 1
	places[q.key] = p
	savePlaceAnswer(q.key, p)
	if q.map and q.map == Store.warmedMap and p then Store.retainProduct("zone", q.key, p) end
	Store.keep(q.key,"base")
	Store.dirty("place", keyOf(q.e))
end
-- Prepare outlines in the same slice as the solve.
local function prepare(p, paced)
	B.Drawn(p, paced)
	if p.apart then G.Fill(p.apart, paced) end
	return p
end

-- The current owners determine priority, including after a replacement.
local fill,pin
Store.RANK = {spells=0,item=0,extent=0,occupancy=0,view=0,tiers=0,open=0,keep=3,zone=3}
local function owner(name)
	local o = owners[name]
	if not o then
		o = {epoch=0,keys={}}
		owners[name] = o
	end
	return o
end
local function retire(j)
	WC.Schedule(j,nil)
	jobs[j.key] = nil
	for name in pairs(j.askers) do owners[name].keys[j.key] = nil end
end
-- place solves waiting for their inputs (enqueue, resumePlaces): attach leaves them parked
local parkedPlaces = Store.parkedPlaces or {}
Store.parkedPlaces = parkedPlaces
-- An asker's tier for a job (a nil name: an anonymous demand), then the job run at the best tier wanted,
-- or cancelled when nothing wants it.
local function attach(name,j,tier)
	if name == nil then
		if tier and (not j.demand or tier < j.demand) then j.demand = tier end
	else
		local o = owner(name)
		o.keys[j.key], j.askers[name] = tier, tier and o.epoch
	end
	local best = j.demand
	for who in pairs(j.askers) do
		local rank = owners[who].keys[j.key]
		if not best or rank < best then best = rank end
	end
	if best then
		j.combat = best==0
		if not parkedPlaces[j] then WC.Schedule(j,best) end
	else
		stats.cancelled = stats.cancelled+1
		parkedPlaces[j] = nil
		WC.Schedule(j,nil)
		jobs[j.key] = nil
	end
end
function Store.asking(name,subject)
	local o = owner(name)
	if subject and o.subject == subject then return end
	o.epoch, o.subject = o.epoch+1,subject
	for key in pairs(o.keys) do
		local j = jobs[key]
		o.keys[key], j.askers[name] = nil, nil
		attach(nil,j,nil)
	end
	if o.hold and o.tier<=1 then for _,b in pairs(o.hold) do pin(b,-1) end end
	o.hold,o.list,o.wanted,o.products = nil,nil,nil,nil
end
local function resumeSpot()
	local resume = Store.saved
	if resume then
		Store.saved = nil
		WC.Schedule({key="saved spot",step=resume},0)
	end
end
function Store.awaitSpot(resume) Store.saved = resume end
local function advance(stop,j)
	Store.sliceEnd = stop
	local ok,publish = true
	if not j.valid or j.valid() then
		local previous, wants = current, nil
		local reader = j.reader
		local awaited = reader and reader.awaited
		current = reader
		if j.wants then
			wants = Fmt.swapWants(j.wants)
			if reader then reader.awaited = j.awaited end
		elseif reader then
			wants = Fmt.getWants()
		end
		ok,publish = coroutine.resume(j.co)
		current = previous
		if reader then
			j.wants, j.awaited = Fmt.getWants(), reader.awaited
			Fmt.setWants(wants)
			reader.awaited = awaited
		elseif j.wants then
			Fmt.setWants(wants)
		end
		if publish == "park" then
			j.parked = true
			WC.Schedule(j, nil)
			return false
		end
		if publish == "frame" then j.frame = WC.WorkStats.frames end
		if ok and coroutine.status(j.co) ~= "dead" then return false end
	end
	if jobs[j.key] ~= j then return true end
	retire(j)
	if not ok then
		C.Failed(j.label or j.key, j.co, publish)
		if j.place then
			local subject = j.key:sub(7)
			stale[subject] = nil
			for reader in pairs(readers) do
				if reader.awaited then reader.awaited[subject] = nil end
			end
			Store.dirty("list")
		end
		if j.onError then j.onError(publish) end
	elseif j.valid and not j.valid() then
		stats.cancelled = stats.cancelled+1
		Store.dirty("list")
	else
		stats.completed = stats.completed+1
		local changed = not publish or publish(j.askers) ~= false
		if changed and j.askers.map and not j.place then Store.dirty("geometry") end
	end
	if j.key:match("^read:") then
		for who,epoch in pairs(j.askers) do
			if owners[who].epoch==epoch then fill(who) end
		end
	end
	if j.place then
		local subject = j.key:sub(7)
		local product = places[subject] or projections[subject]
		if product then
			for name, epoch in pairs(j.askers) do
				if owners[name] and owners[name].epoch == epoch then Store.retainProduct(name,subject,product) end
			end
		end
		if j.askers.zone then
			local w = jobs.warm
			if w and w.parked and w.waitingSlot == j.key then
				w.parked, w.waitingSlot = nil, nil
				attach("zone", w, Store.RANK.zone)
			end
		end
	end
	if j.askers.saved then resumeSpot() end
	return true
end
function Store.reuse(asker,slot,tier,id,id2)
	local j = jobs[slot]
	if j and j.id == id and j.id2 == id2 and (not j.valid or j.valid()) then
		attach(asker,j,tier)
		return j
	end
end
function Store.want(asker,slot,tier,make,id,id2,valid)
	local j = jobs[slot]
	if not j or j.id ~= id or j.id2 ~= id2 or j.valid and not j.valid() then
		if j then
			WC.Schedule(j,nil)
			stats.cancelled = stats.cancelled+1
		end
		j = {key=slot,step=advance,co=coroutine.create(make),id=id,id2=id2,valid=valid,
			askers=j and j.askers or {},demand=j and j.demand or nil}
		jobs[slot] = j
	end
	attach(asker,j,tier)
	return j
end
function Store.pending(slot) return jobs[slot] ~= nil end
function Store.eachJob(asker,visit)
	for slot in pairs(owner(asker).keys) do visit(slot,jobs[slot].parts) end
end
function Store.heatWork(asker)
	local key = next(asker and owner(asker).keys or jobs)
	if key and not spent() then return WC.Step(jobs[key],Store.sliceEnd) end
end

-- Only immutable inputs live here. Personal facts, player distances, tooltip
-- responses and navigation state are read at presentation time.
local blocks = setmetatable({}, {__mode="v"})
local function address(p)
	return p.key or p.id
end
local function cached(p, generation)
	local b = blocks[address(p)]
	if b and b.generation == generation then
		if b.side ~= "spell" then return b end
		local src = Src.Spells() or {}
		if b.db==src.shipped and b.mine==src.mine then return b end
	end
end
function Store.block(p)
	local key = address(p)
	local generation = C.Claims.Generation()
	local b = cached(p, generation)
	if b then stats.reused = stats.reused+1; return b end
	local side,id = key:match("^(%a+):(%d+)$")
	id = tonumber(id)
	local cl = C.Claims
	b = {key=key,side=side,id=id,generation=generation}
	if side == "item" then
		b.asks = cl.QuestsAsking(id)
	elseif side == "quest" then
		b.quest,b.hidden = cl.Quest(id),cl.HiddenQuest(id)
	elseif side == "spell" then
		local src = Src.Spells() or {}
		b.db,b.mine = src.shipped,src.mine
		b.casters,b.items,b.talents = C.Spells.CastersOf(id),C.Spells.ItemsOf(id),C.Spells.TalentsOf(id)
	end
	blocks[key],stats.decoded = b,stats.decoded+1
	return b
end
-- A viewport is diffed in reading order. The retained block is shared by
-- all current consumers, including a click between two dispatches.
function pin(b,delta)
	if b.side=="item" then return FX.pinItem(b.id, delta) end
	local set = b.side=="npc" and Store.book.npcs
		or b.side=="object" and Store.book.objects or b.side=="quest" and Store.book.quests
	if set then C.Checkpoint.Pin(set,b.id,delta) end
end
local function hold(o,key,b)
	if o.tier<=1 and not o.hold[key] then pin(b,1) end
	o.hold[key] = b
end
function fill(name,active)
	local o = owners[name]
	if o.next > #o.list then return end
	local generation = C.Claims.Generation()
	if not active then
		active = 0
		for slot in pairs(o.keys) do if slot:match("^read:") then active=active+1 end end
	end
	while o.next<=#o.list and active<16 do
		local p = o.list[o.next]
		o.next = o.next+1
		local key = address(p)
		local slot = "read:"..key
		if not o.wanted[slot] then
			o.wanted[slot] = true
			local b = cached(p, generation)
			if b then hold(o,key,b)
			else
				active = active+1
				Store.want(name,slot,o.tier,function()
					local value = Store.block(p)
					local id = value.id
					if value.side=="npc" or value.side=="object" then
						value.entry = Store.entry(value.side,id)
					elseif value.side=="quest" then
						value.parties = FX.posting("byQuest",id,pace)
					elseif value.side=="item" then
						value.sources = Store.observations(id)
					end
					return function(readers)
						for who,epoch in pairs(readers) do
							local target = owners[who]
							if target.epoch == epoch then hold(target,key,value) end
						end
					end
				end,generation)
			end
		end
	end
end
function Store.follow(name,tier,list)
	local o = owner(name)
	if o.hold and o.tier~=tier then
		if o.tier<=1 then for _,b in pairs(o.hold) do pin(b,-1) end end
		o.hold = nil
	end
	o.epoch,o.tier,o.list = o.epoch+1,tier,list
	o.next,o.wanted = 1,{}
	o.hold = o.hold or {}
	fill(name,0)
	for key,b in pairs(o.hold) do
		if not o.wanted["read:"..key] then
			if tier<=1 then pin(b,-1) end
			o.hold[key] = nil
		end
	end
	for slot in pairs(o.keys) do if not o.wanted[slot] then attach(name,jobs[slot],nil) end end
end
-- the places last visited, newest first (made at load: a press never grows Store's own table)
Store.mru = Store.mru or {}
function Store.visit(p)
	local mru = Store.mru
	for i,v in ipairs(mru) do if address(v)==address(p) then table.remove(mru,i) break end end
	table.insert(mru,1,{key=address(p)})
	mru[17] = nil
	Store.follow("visited",2,mru)
end
function Store.focus(p)
	Store.asking("focus",p and address(p))
	Store.follow("focus",0,p and {p} or {})
end
function Store.retainProduct(asker,key,value)
	if not asker or asker == "saved" or not value then return end
	local o = owner(asker)
	o.products = o.products or {}
	o.products[key] = value
end
local claimRev = Store.claimRev
local function claimVersion(e)
	return claimRev[keyOf(e)] or 0
end
-- the parked solves run once the journal is read (C.OnSeen), never polled
local function resumePlaces()
	if not (next(parkedPlaces) and C.Ready()) then return end
	for j in pairs(parkedPlaces) do
		parkedPlaces[j] = nil
		if jobs[j.key] == j then attach(nil, j, nil) end
	end
end
local function enqueue(e,map,key,asker,kind,facts)
	local slot = "place:" .. key
	facts = facts or C.Facts()
	local tier = asker == "zone" and Store.RANK.zone or 0
	local j = Store.reuse(asker,slot,tier,e,facts)
	if not j then
		j = Store.want(asker,slot,tier,function()
			local m = C.Map(map)
			if not m then return end
			local gen,n,cRev = C.Claims.Generation(),e.positionRev,claimVersion(e)
			if kind == "claim" or kind == "habitat" then
				local publish = atOnce[kind].make(e,map,m,pace)
				return function()
					if gen == C.Claims.Generation() and n == e.positionRev and cRev == claimVersion(e) then publish() end
					Store.dirty("place",keyOf(e))
				end
			end
			local rev = T.EvidenceRev(facts,e.npc,map)
			if kind then
				local publish = atOnce[kind].make(e,map,m,pace)
				return function()
					publish(rev)
					Store.dirty("place",keyOf(e))
				end
			end
			if KEPT.read(e,map,key,pace) ~= nil and not stale[key] then
				return function() Store.dirty("place",keyOf(e)) end
			end
			local p = T.Places(facts,map,m,e.npc,pace,KEPT.readParts(key,"regions",pace))
			p.revision = rev
			prepare(p,pace)
			return function()
				stale[key] = rev ~= T.EvidenceRev(facts,e.npc,map) or nil
				store({key=key,e=e,map=map},p)
				KEPT.keepRegions(key,p.regions)
			end
		end,e,facts,function() return facts == C.Facts() and not C.JournalRejected() end)
	end
	j.place = true
	j.live = j.live or C.Ready() and tier==0 and stale[key] or nil
	if asker then owner(asker).lastPlace = slot end
	-- A place is solved from the journal's facts and the thing's own claims (read by its ID, never
	-- changed by the bulk pass: Store.entry). Until the journal is read its solve would work on facts
	-- about to change, and as the open page's work it would take every frame from that read. It waits,
	-- parked, and runs when the journal is in (resumePlaces).
	if not C.Ready() then
		parkedPlaces[j] = true
		WC.Schedule(j, nil)
	end
	return j
end
local function heatOf(hk)
	local map,id,f = hk.map,hk.npc,C.Facts()
	local kept,fresh = T.OccupancyKept(f,map,id)
	if fresh then return kept end
	local m = C.Map(map)
	if not m or not f.paths[map] then return end
	local rev,touched = f.pathRev[map],f.touched[id]
	Store.want("map","occupancy:"..id..":"..map,Store.RANK.occupancy,function()
		T.Occupancy(f,map,m,id,pace)
	end,f,rev,function()
		return f==C.Facts() and not C.JournalRejected() and rev==f.pathRev[map] and touched==f.touched[id]
	end)
end
-- Killers stood within spell range plus the measured tolerance.
Store.DIED = 42.3
-- NPC labels validate on demand after a general tooltip update; other indexed names are static here.
function Store.nameIn(key)
	local id=tonumber(key:match("^npc:(%d+)$"))
	if id and catalogue.npcs[id] then return Fmt.nameOf(catalogue.npcs[id]) end
	local ent = FX.entry(key)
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
			put("drops", setmetatable({cells = group(d.cells, true)}, {__index = d}))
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
	function Store.projectMap(map,list,pause)
		local wide = Fmt.wide(map)
		if wide==nil then
			local d = blocked[map]
			if not d then
				d = {map=map,users={},order={}}
				blocked[map],retry.waiting[map] = d,d
			end
			if not d.lists then
				d.lists={}
				C.LoadLog.pendingClaimZones=C.LoadLog.pendingClaimZones+1
				Store.claimsMarked=false
			end
			d.lists[list]=true
			arm()
		elseif wide then
			C.Claims.Postings(list,function(kind,id) Store.entry(kind,id,pause) end,pause)
		end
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
		local oldRaw = existing and existing.rawClaim
		local e = join(kind, id, view)
		e.rawClaim = raw
		local old = subscriptions[e]
		if old then
			for key,d in pairs(old.deps) do
				d.users[e] = nil
				if not (deps and deps[key]) and not d.lists and not next(d.users) and blocked[key] == d then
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
		elseif sub and not old then C.LoadLog.pendingClaimZones = C.LoadLog.pendingClaimZones + 1; Store.claimsMarked=false end
		subscriptions[e] = sub
		if previous or deps or view~=raw then FX.projectMaps(e) end
		if previous or (oldRaw and oldRaw ~= raw) then
			local k = keyOf(e)
			claimRev[k] = (claimRev[k] or 0) + 1
		end
		if existing then
			Store.others[e] = nil
			Store.dirty("list",keyOf(e))
			FX.mark(e)
		end
		arm()
		return e
	end
	function Store.retryZones()
		if retry.running or not next(retry.waiting) then return end
		local batch, refresh, generation = retry.waiting, {}, C.Claims.Generation()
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
						if d.lists then
							for list in pairs(d.lists) do Store.projectMap(d.map,list,pause) end
							C.LoadLog.pendingClaimZones=C.LoadLog.pendingClaimZones-1
							published=true
						end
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
		WC.Schedule({key="claim zones",step=function(deadline)
			if generation~=C.Claims.Generation() then retry.running=nil; arm(); return true end
			stop = deadline
			local ok, err = coroutine.resume(job)
			if not ok then retry.running=nil; error(WC.Stacked(job, err), 0) end
			if coroutine.status(job) ~= "dead" then return false end
			retry.running=nil; arm()
			if published or Store.claimsPlaced() then Store.dirty("list"); Store.wake() end
			return true
		end},3)
	end
end
-- Deduplicate claim points to one per four-yard square before making pins.
Store.others = Store.others or setmetatable({},{__mode="k"})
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
-- A stationary window and a roaming habitat are different products.
-- Only the latter needs the filled outline displayed by BookLayers.
local function yards(m, pts)
	local out = {}
	for i, p in ipairs(pts) do out[i] = {x=p.x*m.w/1000, y=p.y*m.h/1000} end
	return out
end
local function windows(e, map)
	return e.points and e.points[map] or e.claims and e.claims.points and e.claims.points[map]
end
local function observations(e, map)
	local c = e.claims
	return e.approached and e.approached[map] or c and (c.near and c.near[map]
		or c.died and c.died[map] or c.drops and c.drops.cells[map])
end
local function makeWindows(e, map, m, pace)
	local points = windows(e,map)
	if not points then return end
	local opened = e.points and e.points[map]
	return {spots=B.ObjectSpots(yards(m,points), T.WINDOW, pace), areas=EMPTY_LIST,
		claimed=not (opened or e.approached and e.approached[map]), failed=e.failed and e.failed[map],
		rank=opened and 1 or 2, source=opened and "direct_window" or "eg_window"}
end
local function makeHabitat(e, map, m, pace)
	local c = e.claims or {}
	local died, cells = c.died and c.died[map], c.drops and c.drops.cells[map]
	local near, approached = c.near and c.near[map], e.approached and e.approached[map]
	local shapes = {}
	local function discs(list, radius)
		if not list then return end
		shapes[#shapes+1] = G.Discs(yards(m,list),radius)
	end
	discs(approached, T.WINDOW)
	discs(near, T.WINDOW)
	discs(died, Store.DIED)
	for _, cell in ipairs(cells or {}) do
		shapes[#shapes+1] = G.BoxShape(cell.x0*m.w/1000, cell.y0*m.h/1000, cell.x1*m.w/1000, cell.y1*m.h/1000)
		pace()
	end
	local shape = #shapes>0 and G.Union(shapes, pace)
	if shape then
		G.Fill(shape, pace)
		local source = approached and "approach" or near and "eg_near" or died and "eg_died" or "drop_cells"
		local claimed, failed = not approached, e.failed and e.failed[map]
		local geom = {spots=EMPTY_LIST, areas={{shape=shape}}, rank=4, source=source, claimed=claimed,
			observations=true, apart=shape, drawn=shape, failed=failed}
		local ans = {spots=EMPTY_LIST, areas={{shape=compactShape(shape)}}, rank=4, source=source, claimed=claimed,
			observations=true, failed=failed}
		return ans, geom
	end
end
local function freshClaim(rec, e, ek, facts, gen)
	return rec.facts == (facts or C.Facts()) and rec.gen == (gen or C.Claims.Generation())
		and rec.rev == e.positionRev and rec.claimRev == (claimRev[ek or keyOf(e)] or 0)
end
atOnce = {
	packed = {
		have = function(e, map, wantGeom, key, _, facts)
			key = key or ("packed:" .. keyOf(e) .. ":" .. map)
			local a = wantGeom and projections[key] or answers[key]
			if not a then return nil end
			facts = facts or C.Facts()
			local fresh = a.facts == facts and a.pack == C.Fused.Lookup(e.npc, map) and a.rev == T.EvidenceRev(facts, e.npc, map)
			return wantGeom and a.place or a.value, not fresh, wantGeom and a or nil
		end,
		make = function(e, map, m, paced)
			local pack = C.Fused.Lookup(e.npc, map)
			local facts = C.Facts()
			local shape = C.Fused.Ground(e.npc, map, facts, m, paced)
			local geom = shape and { spots = EMPTY_LIST, areas = { { shape = shape } }, rank = 4, source = "fused", packed = true } or false
			local ans = shape and { spots = EMPTY_LIST, areas = { { shape = compactShape(shape) } }, rank = 4, source = "fused", packed = true } or false
			local key = "packed:" .. keyOf(e) .. ":" .. map
			return function(rev)
				answers[key] = { pack = pack, facts = facts, rev = rev, value = ans }
				local rec = { pack = pack, facts = facts, rev = rev, place = geom }
				projections[key] = rec
				if map == Store.warmedMap then Store.retainProduct("zone", key, rec) end
				return rec
			end
		end,
	},
	claim = {
		have = function(e, map, _, key, ek, facts, gen, pts)
			ek = ek or keyOf(e)
			key = key or ("claim:" .. ek .. ":" .. map)
			local kept = answers[key]
			if kept then return kept.value, not freshClaim(kept, e, ek, facts, gen) end
			pts = pts or windows(e, map)
			-- Only an isolated point is an immediate answer. Mixed evidence
			-- publishes through the same job as a multi-window claim.
			if pts and #pts == 1 and not observations(e, map) then
				local rec = atOnce.claim.make(e, map, C.Map(map))()
				return rec.value, false
			end
		end,
		make = function(e, map, m, pace)
			local place = makeWindows(e, map, m, pace)
			local ek = keyOf(e)
			local facts, gen, rev, cRev = C.Facts(), C.Claims.Generation(), e.positionRev, claimRev[ek] or 0
			local key = "claim:" .. ek .. ":" .. map
			return function()
				local rec = { facts = facts, gen = gen, rev = rev, claimRev = cRev, value = place or false }
				answers[key] = rec
				return rec
			end
		end,
	},
	habitat = {
		have = function(e, map, wantGeom, key, ek, facts, gen)
			ek = ek or keyOf(e)
			key = key or ("habitat:" .. ek .. ":" .. map)
			local kept = wantGeom and projections[key] or answers[key]
			if kept then return wantGeom and kept.place or kept.value, not freshClaim(kept, e, ek, facts, gen), wantGeom and kept or nil end
		end,
		make = function(e, map, m, pace)
			local ans, geom = makeHabitat(e, map, m, pace)
			local ek = keyOf(e)
			local facts, gen, rev, cRev = C.Facts(), C.Claims.Generation(), e.positionRev, claimRev[ek] or 0
			local key = "habitat:" .. ek .. ":" .. map
			return function()
				answers[key] = { facts = facts, gen = gen, rev = rev, claimRev = cRev, value = ans or false }
				local rec = { facts = facts, gen = gen, rev = rev, claimRev = cRev, place = geom or false }
				projections[key] = rec
				if map == Store.warmedMap then Store.retainProduct("zone", key, rec) end
				return rec
			end
		end,
	},
}
local function request(e,map,key,asker,kind,queue,facts)
	if not queue and not asker then return end
	if type(asker)=="table" and asker.awaited then asker.awaited[key] = true end
	return enqueue(e,map,key,asker,kind,facts)
end
local function made(kind, e, map, asker, wantGeom, queue, facts, gen, pts)
	local ek = keyOf(e)
	local key = kind .. ":" .. ek .. ":" .. map
	local got, isStale, rec = atOnce[kind].have(e, map, wantGeom, key, ek, facts, gen, pts)
	if got ~= nil then
		if wantGeom and rec then
			Store.retainProduct(asker, key, rec)
			if map == Store.warmedMap then Store.retainProduct("zone", key, rec) end
		end
		if isStale then request(e,map,key,asker,kind,queue,facts) end
		return got or nil, nil, isStale or nil
	end
	request(e,map,key,asker,kind,queue,facts)
	return nil, true
end
-- A list can show distance to a reference without adding it to e.maps.
function Store.located(e,map)
	if not map then return false end
	if e.maps[map] then return true end
	local b = C.Claims.Baseline(e)
	return b and b.points[map] ~= nil
end
function Store.reference(map, pts)
	local m = C.Map(map)
	if not (m and pts and pts[1]) then return end
	local spots = {}
	for i,p in ipairs(pts) do spots[i] = {x=p.x*m.w/1000, y=p.y*m.h/1000} end
	return {spots=spots, areas={}, rank=5, source="baseline_unverified", reference=true}
end

local function makePins(live, header, patrol, movement, list, rank, source, other)
	return {spots=list, areas=EMPTY_LIST, rank=rank, source=source, claimed=other,
		conflict=live and live.conflict or header and header.meta.conflict,
		measured_motion=live and live.measured_motion or patrol or movement=="tick"}
end
local function makePacked(live, header, patrol, movement, e, m, rank)
	local spots = C.Fused.PinsInYards(header.pins,m)
	for _,p in ipairs(spots) do p.r, p.support = header.meta.radius, header.meta.support end
	return makePins(live,header,patrol,movement,spots,rank,header.meta.origin,header.source=="shipped" and e.unseen)
end
-- A thing's place on a map: place, pending, stale. Pending only while nothing has answered yet;
-- an answer whose inputs (facts, evidence, claims) have since changed is still the place, stale,
-- while its refresh runs (stale-while-revalidate): a place once known stays known.
local function resolvePlace(e,map,asker,wantGeom,queue,facts,gen)
	local m = map and C.Map(map)
	if rawget(e,"referenceOnly") then
		local ref = C.Claims.Baseline(e)
		if not (ref and ref.points[map]) then return end
		if not m then return {spots=EMPTY_LIST,areas=EMPTY_LIST,reference=true,rank=5,source="baseline_unverified"} end
		return Store.reference(map,ref.points[map])
	end
	facts = facts or C.Facts()
	if not m then
		local b = C.Claims.Baseline(e)
		local c = e.claims or {}
		if b and b.points[map] and not (T.HasLiveEvidence(facts,map,e.npc) or c.points and c.points[map]
			or e.points and e.points[map] or C.Fused.Lookup(e.npc,map)) then
			return {spots=EMPTY_LIST,areas=EMPTY_LIST,reference=true,rank=5,source="baseline_unverified"}
		end
		return
	end
	local live, staleResult
	local rev = e.npc and T.EvidenceRev(facts, e.npc, map) or 0
	if rev > 0 then
		local key = e.npc .. ":" .. map
		local ansRec = answers["place:npc:" .. key]
		local isStale = stale[key] or not (ansRec and ansRec.facts == facts and ansRec.rev == rev)
		if wantGeom then
			local geom = places[key]
			if geom == nil then
				request(e,map,key,asker,nil,queue,facts)
				return nil,true
			end
			Store.retainProduct(asker,key,geom)
			if map == Store.warmedMap and geom then Store.retainProduct("zone",key,geom) end
			live = geom
			if isStale then request(e,map,key,asker,nil,queue,facts); staleResult = true end
		else
			if not ansRec then
				request(e,map,key,asker,nil,queue,facts)
				return nil,true
			end
			live = ansRec.value
			if isStale then request(e,map,key,asker,nil,queue,facts); staleResult = true end
		end
	end
	local header = e.npc and C.Fused.Header(e.npc,map)
	local movement = header and header.meta.motion
	local patrol = movement=="speed" or movement=="displacement"
	local motion = live and live.moved or patrol
	local first = live and live.spots[1]
	if first and first.direct and not motion then
		local windows = {}
		for _,p in ipairs(live.spots) do if p.direct then windows[#windows+1] = p end end
		return makePins(live,header,patrol,movement,windows,1,"direct_window"), nil, staleResult
	end
	local still = header and header.stationary and header.pins[1] and not motion
	if still and header.meta.origin == "station" then return makePacked(live,header,patrol,movement,e,m,1), nil, staleResult end
	local claim, pending, cStale
	local pts = not motion and windows(e, map)
	if pts then
		claim,pending,cStale = made("claim",e,map,asker,wantGeom,queue,facts,gen,pts)
		return claim, pending, cStale or staleResult
	end
	if observations(e, map) then
		claim,pending,cStale = made("habitat",e,map,asker,wantGeom,queue,facts,gen)
		if pending then return nil,true end
		if cStale then staleResult = true end
	end
	if first and not motion then return makePins(live,header,patrol,movement,live.spots,3,"range"), nil, staleResult end
	if still and not (live and live.measured_motion) then return makePacked(live,header,patrol,movement,e,m,3), nil, staleResult end
	if live and live.moved and first then
		live.rank, live.source = first.direct and 1 or 3, first.source
		return live, nil, staleResult
	end
	if header then
		local ground, waiting, pStale = made("packed",e,map,asker,wantGeom,queue,facts,gen)
		if waiting then return nil,true end
		if pStale then staleResult = true end
		if ground then
			-- New packs can identify a simultaneous stationary sibling independently.
			if patrol and header.stationary and header.pins[1] then
				local sibling = makePacked(live,header,patrol,movement,e,m,3)
				sibling.areas, sibling.packed = ground.areas, true
				return sibling, nil, staleResult
			end
			return {
				spots = ground.spots, areas = ground.areas, rank = ground.rank,
				source = ground.source, packed = true,
				measured_motion = motion or movement=="tick" or live and live.measured_motion,
				conflict = header.meta.conflict or live and live.conflict,
			}, nil, staleResult
		end
	end
	if live and (live.moved or live.areas[1]) then
		live.rank, live.source = 4, live.measured_motion and "measured_motion" or live.conflict and "conflict" or "range"
		return live, nil, staleResult
	end
	if claim then return claim, nil, staleResult end
	local ref = C.Claims.Baseline(e)
	if ref then return Store.reference(map,ref.points[map]), nil, staleResult end
	return nil, nil, staleResult
end

function Store.placeOf(e,map,asker)
	return resolvePlace(e,map,asker or current,false,true)
end
function Store.geometryOf(e,map,asker)
	return resolvePlace(e,map,asker or current,true,true)
end
function Store.peekPlace(e,map)
	return resolvePlace(e,map,nil,false,false)
end

local function earlier(a,b)
	if (a.rank==6) ~= (b.rank==6) then return b.rank==6 end
	if a.here ~= b.here then return a.here end
	if a.rank ~= b.rank then return a.rank < b.rank end
	if a.wide ~= b.wide then return not a.wide end
	if a.t ~= b.t then return a.t > b.t end
	return a.map < b.map
end
local function zoneMatches(map, zoneLower)
	return not zoneLower or zoneName(map):lower():find(zoneLower, 1, true) ~= nil
end
local function singleCandidateMap(e, requested, points, zoneLower)
	if requested then
		if (e.maps[requested] or points[requested]) and zoneMatches(requested, zoneLower) then return requested, false end
		return nil, false
	end
	local only
	for map in pairs(e.maps) do
		if zoneMatches(map, zoneLower) then
			if only then return only, true end
			only = map
		end
	end
	for map in pairs(points) do
		if not e.maps[map] and zoneMatches(map, zoneLower) then
			if only then return only, true end
			only = map
		end
	end
	return only, false
end
local function considerMap(e, map, here, asker, rows, best, queue, facts, gen)
	local p, pending = resolvePlace(e, map, asker, false, queue, facts, gen)
	local row = { map = map, placed = p, pending = pending, rank = p and p.rank or pending and 0 or 6,
		t = e.maps[map] or 0, wide = Fmt.isWide(map), here = map == here }
	if rows then
		rows[#rows + 1] = row
		return best
	end
	if not best or earlier(row, best) then return row end
	return best
end
-- Filter before resolution. A pending map ranks first within its priority
-- class until its evidence settles.
local function selectMaps(e,requested,zone,asker,rows,queue)
	local here = R.PlayerMap()
	local ref = C.Claims.Baseline(e)
	local points = ref and ref.points or empty
	local zoneLower = zone and zone:lower() or nil
	if not rows then
		local only, more = singleCandidateMap(e, requested, points, zoneLower)
		if not only then return nil end
		if not more then return { map = only, t = e.maps[only] or 0, wide = Fmt.isWide(only), here = only == here } end
	end
	local facts, gen = C.Facts(), C.Claims.Generation()
	local best
	if requested then
		if (e.maps[requested] or points[requested]) and (not zoneLower or zoneMatches(requested, zoneLower)) then
			best = considerMap(e, requested, here, asker, rows, best, queue, facts, gen)
		end
	else
		for map in pairs(e.maps) do
			if not zoneLower or zoneMatches(map, zoneLower) then best = considerMap(e, map, here, asker, rows, best, queue, facts, gen) end
		end
		for map in pairs(points) do
			if not e.maps[map] and (not zoneLower or zoneMatches(map, zoneLower)) then best = considerMap(e, map, here, asker, rows, best, queue, facts, gen) end
		end
	end
	if rows then
		if #rows > 1 then table.sort(rows,earlier) end
		return rows, ref
	end
	return best
end
function Store.locations(e,requested,asker,zone)
	return selectMaps(e,requested,zone,asker or current,{},true)
end
function Store.lastMap(e,asker)
	local row = selectMaps(e,nil,nil,asker or current,nil,true)
	return row and row.map
end
function Store.bestLocation(e,asker)
	local who = asker or current
	return selectMaps(e,nil,nil,who,nil,who ~= nil)
end
-- Filter by service before assigning a contact. A window must support
-- exactly one of the selected spots. Ambiguous contacts confer no floor.
local function owned(list, spots, map, top, left, m)
	if not list then return end
	if not top then _,top,left = R.MapOrigin(map) end
	m = m or C.Map(map)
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

local function compareAnchor(a, b)
	if a.rank ~= b.rank then return a.rank < b.rank end
	if a.yards ~= b.yards then return a.yards < b.yards end
	if a.x ~= b.x then return a.x < b.x end
	return a.y < b.y
end
-- whether p has any anchor (Store.anchors(p) not empty), with no list made: a spot, an area
-- (B.Apart keeps every area when there is no spot), or ground it may be on
function Store.anchored(p)
	return p ~= nil and (p.spots[1] or p.areas[1] or p.sure or p.weak) ~= nil
end
-- Yards in the selected frame. B.Ground supplies the nearest supported
-- boundary point for a player fix, or the first occupied cell without one.
function Store.anchors(p,map,e,service)
	local x, y
	if map and R.PlayerMap() == map then x, y = Fmt.playerPlace(map) end
	if service and e and p and p.spots[2] then p = Store.forService(e,map,p,service) end
	local list, surfaces, visits = {}
	if e and not p.reference and p.spots[1] then
		local v, top, left, m
		if e.npc then
			v, top, left, m = visitsFor(e,map)
			if v then visits = owned(v,p.spots,map,top,left,m) end
		end
		if p.contacts then
			surfaces = p.contacts
		else
			local s = Store.surfaces(e,map,service)
			if s then surfaces = owned(s,p.spots,map,top,left,m) end
		end
	end
	local ref = p.reference
	for _,s in ipairs(p.spots) do
		local a,b,d = s.x,s.y
		if x then d = math.max(0,math.sqrt((a-x)^2+(b-y)^2)-(s.r or 0)) end
		list[#list+1] = {x=a,y=b,yards=d,spot=s,rank=1,kind=ref and "reference" or "spot",r=s.r or 0,
			surfaces=surfaces and surfaces[s], visits=visits and visits[s]}
	end
	if p.areas[1] then
		for _,ar in ipairs(B.Apart(p)) do
			local a,b,d = B.Ground(ar.shape,x,y)
			list[#list+1] = {x=a,y=b,yards=d,shape=ar.shape,rank=2,kind=ref and "reference" or "area",r=0}
		end
	end
	if p.sure then
		local a,b,d = B.Ground(p.sure,x,y)
		list[#list+1] = {x=a,y=b,yards=d,shape=p.sure,rank=2,kind=ref and "reference" or "area",r=0}
	end
	if p.weak then
		local a,b,d = B.Ground(p.weak,x,y)
		list[#list+1] = {x=a,y=b,yards=d,shape=p.weak,rank=p.sure and 3 or 2,kind=ref and "reference" or "area",r=0}
	end
	if #list > 1 then table.sort(list, compareAnchor) end
	return list
end
function Store.anchor(p,map)
	return p and Store.anchors(p,map)[1]
end

-- Synchronous consumers can spend their own remaining budget on place dependencies.
function Store.resolve(j)
	if j then return WC.Step(j,Store.sliceEnd) end
	return Store.solve()
end
function Store.solve()
	local batch,done = {},false
	for _,j in pairs(jobs) do if j.place then batch[#batch+1] = j end end
	for _,j in ipairs(batch) do
		if spent() then break end
		if jobs[j.key]==j and Store.resolve(j) then done = true end
	end
	return done
end
if not Store.onRecord then C.OnRecord(function(...) return Store.onRecord(...) end, B.RecordKinds(), true) end
function Store.onRecord(rec, time, character)
	stats.raw = stats.raw+1
	rec = onZone(rec)
	local sight = rec.kind=="unit" or rec.kind=="edge" or rec.kind=="kill" or rec.kind=="vignette"
	local npc = sight and (rec.npc or rec.id)
	local prior = npc and catalogue.npcs[npc]
	local row = npc and Store.book.npcs[npc]
	local a = row and (not rec.map or row.maps[rec.map]) and (not C.Ready() or prior and not prior.unseen) and row
	local l = a and a.level
	local lo,hi = l and l.lo,l and l.hi
	local class,reaction,them,ctype,uclass,pvp,attack
	if a then
		class,reaction,them,ctype,uclass,pvp,attack = a.class,a.reaction,a.them,a.ctype,a.uclass,a.pvp,a.attack
	end
	local changed = C.Ready() and not sight and {} or nil
	local side,id,bosses = B.Add(Store.book,rec,time,character,changed)
	if side=="npc" and a then
		if not C.Ready() then return end
		if rec.map then prior.maps[rec.map] = a.maps[rec.map] end
		if rec.kind=="kill" or class~=a.class or reaction~=a.reaction or them~=a.them or ctype~=a.ctype
			or uclass~=a.uclass or pvp~=a.pvp or attack~=a.attack or a.level and (lo~=a.level.lo or hi~=a.level.hi) then
			FX.recount(prior)
			Store.dirty("record",keyOf(prior),prior,rec.kind,time)
		end
		return
	end
	if bosses then
		for _, npc in ipairs(bosses) do
			if npc ~= id then
				FX.project(Store.book.npcs[npc])
				if C.Ready() then local e=join("npc",npc); membership(e); FX.mark(e) end
			end
		end
	end
	local entity = side=="npc" or side=="object"
	if entity then FX.project(Store.book[side.."s"][id]) end
	-- Historical folds never open a runtime list. Publish the complete
	-- prefix once, then deliver each live change directly to its readers.
	if not C.Ready() then return end
	local e = entity and join(side, id)
	if e then
		membership(e)
		FX.mark(e)
		Store.wake()
	end
	local spells = rec.kind=="trainer" or rec.kind=="recipes" or rec.kind=="craft" or rec.kind=="learned"
	if spells then FX.syncSpells() end
	if spells or changed and next(changed) then
		if changed then FX.indexItems(changed) end
		Store.dirty("list")
		Store.wake()
	end
	if not side then return end
	if side == "map" then return Store.dirty("map", id) end
	local key = side .. ":" .. id
	Store.dirty("record", key, e, rec.kind, time)
end

local workLoaders = {}
local STAGE_ORDER = {
	identity = 1, journal = 2, claims = 3, travel = 4, model = 5,
	index = 6, matches = 7, ways = 8, places = 9, zones = 10,
	market = 11, spells = 12, map = 13,
}
function L.reader(key, definition)
	local reader = L[key]
	if reader then wipe(reader) else
		reader = {}
		L[key] = reader
		L.R[#L.R + 1] = reader
	end
	for k, v in pairs(definition) do reader[k] = v end
	reader.key = key
	reader.order = STAGE_ORDER[key] or 99
	table.sort(L.R, function(a, b) return (a.order or 99) < (b.order or 99) end)
	local w = {}
	for i = 1, #L.R do if L.R[i].work then w[#w + 1] = L.R[i] end end
	workLoaders = w
end
function Store.registerLoader(key, definition) return L.reader(key, definition) end
function Store.journalProgress() return L.journal.progress() end
-- Standalone catalogues don't wait on the journal.
local function ofBook(ent)
	return ent.place.set ~= "market" and ent.place.set ~= "spells" and ent.place.kind ~= "chart"
end
L.reader("identity", { words = "Checking your journal",
	forPlace = ofBook,
	pending = function(ent) return C.JournalHashing() and ofBook(ent) end,
	progress = function() return C.ReadProgress() end })
L.reader("journal", { words = "Reading your journal",
	forPlace = ofBook,
	pending = function(ent) return not C.Ready() and ofBook(ent) end,
	progress = function() return C.ReadProgress() end })
local CLAIMS_SET = { nearby = true, zone = true, zones = true, pick = true, profession = true, services = true }
local function needsClaims(ent)
	local p = ent and ent.place
	if not p then return false end
	return p.kind == "home" or (p.kind == "list" and (CLAIMS_SET[p.set] or B.TASKS[p.set] ~= nil))
end
L.reader("claims", { words = "Checking map coverage",
	forPlace = needsClaims,
	pending = function(ent) return not Store.mapsReady() and C.Ready() and needsClaims(ent) and not Store.claimsFailed() end,
	progress = function()
		local c = Store.claims
		if not c then return 0, 1 end
		local pending = C.LoadLog.pendingClaimZones or 0
		if Store.claimsDone then
			if pending > 0 then return c.done or 0, (c.done or 0) + pending end
			return 1, 1
		end
		return c.done or 0, (c.total or 0) + pending
	end })
-- our own navigation's client tables (WowCompanion_Travel, load on demand): a zone's dungeon entrances
-- and flight nodes' names wait on them; loaded as background work, out of a fight, never in a draw
L.reader("travel", { words = "Reading the travel tables",
	forPlace = function(ent) return ent.place.set == "zone" or ent.place.kind == "thing" end,
	pending = function(ent) return C.Sources.TravelWaits() and (ent.place.set == "zone" or ent.place.kind == "thing") end,
	progress = function() return 0, 0 end,
	work = function(ent)
		local place = ent.place
		return (place.set == "zone" or place.kind == "thing") and C.Sources.LoadTravel()
	end })
L.reader("model", { words = "Reading records",
	forPlace = function(_, reader) return reader.model ~= nil end,
	pending = function(_, reader) return Store.pending(reader.model) end,
	progress = function() return 0, 0 end })
L.reader("index", { words = "Building the search",
	forPlace = function(ent, reader) return ent.place.kind == "home" and FX.asked(reader and reader.search) end,
	pending = function(ent, reader) return ent.place.kind == "home" and FX.asked(reader and reader.search) and not FX.isBuilt() end,
	progress = function() return FX.indexProgress() end })
-- whether the place of a key asked (placeOf's) is found: a creature's solved, or one made at once
local function found(k)
	local ansPlace = answers["place:npc:" .. k]
	if ansPlace ~= nil then
		if stale[k] or ansPlace.facts ~= C.Facts() then return false end
		local id, map = k:match("^(%d+):(%d+)$")
		return id ~= nil and ansPlace.rev == T.EvidenceRev(C.Facts(), tonumber(id), tonumber(map))
	end
	if answers[k] == nil then return false end
	local kind, side, id, map = k:match("^(%a+):(%a+):(%d+):(%d+)$")
	if not (kind and atOnce[kind]) then return false end
	local e = Store.entry(side, tonumber(id))
	if not e then return false end
	local got, isStale = atOnce[kind].have(e, tonumber(map))
	return got ~= nil and not isStale
end
L.reader("places", { words = "Finding where things stand",
	forPlace = function(ent) return ofBook(ent) and ent.place.set ~= "zones" end,
	pending = function(_, reader)
		for k in pairs(reader.awaited) do
			if not found(k) then return true end
		end
		return false
	end,
	-- how far: of every place this wait has asked for, those found
	progress = function(_, _, reader)
		local n, d = 0, 0
		local tracked = reader.wait and reader.wait.places
		if tracked then
			for k in pairs(tracked) do
				if found(k) then
					n, d = n + 1, d + 1
				elseif reader.awaited[k] then
					n = n + 1
				end
			end
		end
		for k in pairs(reader.awaited) do
			if not (tracked and tracked[k]) then
				n = n + 1
				if found(k) then d = d + 1 end
			end
		end
		return d, n
	end,
})
C.LoadLog.waits = C.LoadLog.waits or {}
function Store.mount(notify,stage,foreground)
	local W = {stage=stage,foreground=foreground,awaited={},revision=0}
	function W.notify(kind,...)
		if kind=="list" and W ~= current then W.revision = W.revision + 1 end
		if notify then notify(kind,...) end
	end
	readers[W] = true
	function W.reset(keepWait)
		W.model = nil
		W.awaited = {}
		if not keepWait then W.wait = nil end
	end
	function W.close()
		Store.asking(W,nil)
		if W.search then FX.unregisterSearch(W.search) end
		owners[W],readers[W] = nil,nil
		W.request,W.ways,W.spell,W.place = nil,nil,nil,nil
		W.search,W.lastSpells,W.nearby,W.wait = nil,nil,nil,nil
		W.awaited = {}
	end
	function W.state()
		local ent = W.place
		if not ent then W.wait = nil; return nil end
		local w = W.wait
		if w and w.place ~= ent then w, W.wait = nil, nil end
		local minOrder = w and w.lead and (w.lead.order or 99) or 0
		local firstIdx, lead, leadIdx
		for i = 1, #L.R do
			local r = L.R[i]
			if (not r.forPlace or r.forPlace(ent, W)) and r.pending(ent, W) then
				if not firstIdx then firstIdx = i end
				if (r.order or 99) >= minOrder then lead, leadIdx = r, i; break end
			end
		end
		if not firstIdx then
			W.wait = nil
			return nil
		end
		if not w then
			w = { place = ent, places = {}, base = 0, high = 0 }
			W.wait = w
		end
		for k in pairs(W.awaited) do w.places[k] = true end
		-- Never move backwards in STAGE_ORDER during one wait: once places has
		-- started, interleaving model rebuilds stay inside the places wait.
		lead = lead or w.lead or L.R[firstIdx]
		if w.lead and lead ~= w.lead then w.base = w.high end
		w.lead = lead
		local d, t = lead.progress(lead, ent, W)
		if lead.key == "places" and t and t > 0 then t = t + 1 end
		local measured = t ~= nil and t > 0
		local share = measured and math.max(0, math.min(1, (d or 0) / t)) or 0
		local rem = 1
		local leadOrder = lead.order or 99
		local claimsNeed = needsClaims(ent) and not Store.mapsReady() and not Store.claimsFailed()
		for i = (leadIdx or firstIdx) + 1, #L.R do
			local r = L.R[i]
			if (r.order or 99) > leadOrder and (not r.forPlace or r.forPlace(ent, W)) then
				if r.pending(ent, W)
					or (r.key == "claims" and claimsNeed)
					or (r.key == "zones" and not FX.isZonesCaught())
					or (r.key == "places" and (not C.Ready() or claimsNeed))
					or (r.key == "matches" and (W.search or FX).job ~= nil) then
					rem = rem + 1
				end
			end
		end
		local f = w.base + (1 - w.base) * (share / rem)
		if f < w.high then f = w.high end
		if f >= 1 then f = 0.999 end
		w.high = f
		local words = type(lead.words) == "function" and lead.words(ent, W) or lead.words
		local showMeasured = measured or w.high > 0
		local said = showMeasured and ("%d%%"):format(math.floor(f * 100)) or ""
		return words, math.floor(f * 1000), showMeasured and 1000 or 0, said, 1, 1, showMeasured
	end
	function W.log(on)
		if on and not W.began then
			W.began = { reason = (W.state()), list = W.place.place.id, began = GetTime() }
		elseif not on and W.began then
			local w = W.began
			w.ended, W.began = GetTime(), nil
			local log = C.LoadLog.waits
			log[#log + 1] = w
			if #log > 20 then table.remove(log, 1) end
		end
	end
	return W
end
function Store.finding(reader)
	if reader then
		if not reader.place then return false end
		for _,r in ipairs(L.R) do
			if r.pending(reader.place,reader) then return true end
		end
		return false
	end
	for r in pairs(readers) do
		if r.foreground and Store.finding(r) then return true end
	end
	return false
end
-- an entry by its key ("npc:ID", "object:ID")
function Store.entryOf(key)
	local side, id = key:match("^(%a+):(%d+)$")
	id = tonumber(id)
	if side == "npc" or side == "object" then
		local dir = Store.book[side == "npc" and "npcs" or "objects"]
		if C.Checkpoint.Has(dir, id) then C.Checkpoint.Fetch(dir, id) end
		return Store.entry(side, id)
	end
end
local function needsCounts(place)
	return place.set=="zones" or place.set=="zone" and place.arg=="none"
end
L.reader("zones", { words = "Counting the zones",
	forPlace = function(ent) return needsCounts(ent.place) end,
	pending = function(ent) return needsCounts(ent.place) and Store.mapsReady() and not FX.isZonesCaught() end,
	progress = function() return FX.countProgress() end,
	work = function() return FX.countWork(spent, pace, Store.claimsDone) end })
-- Creatures already invalidated tooltip consumers when the update arrived.
function Store.npcChanged(id)
	if not id then
		FX.clearAnswers()
		if Store.during then wipe(Store.during.rows) end
		return
	end
	local e=Store.entry("npc",id)
	if not e then return end
	Store.dirty("list", keyOf(e))
	if FX.markNpcChanged(e) then Store.wake() end
end

C.OnNpcChanged(Store.npcChanged)
local function resetBook()
	for _,side in pairs(catalogue) do
		for id,e in pairs(side) do
			e.unseen = true
			setmetatable(e,{__index=e.npc and B.blank(id) or B.blank(nil,id)})
			membership(e)
		end
	end
	wipe(answers)
	wipe(places)
	wipe(projections)
	wipe(stale)
	for _, o in pairs(owners) do o.products = nil end
	Store.during = nil
	FX.resetPostings()
	return B.Facts()
end
C.Kept("book", Store, "book",resetBook)
C.OnReset("later", function() HarvestChecklistDB.later = nil end)

-- The checkpoint identifies the journal. Each derived layer has its own
-- version so a change to passes leaves unrelated geometry usable.
local K = C.Checkpoint
local function layers(key)
	local db = HarvestChecklistDB
	local _,_,install,manifest = Src.HarvestChunks()
	local gen = manifest and manifest.generation
	local k = db.later
	if type(k)~="table" or k.format~=K.FORMAT or k.install~=install or k.generation~=gen
		or k.build~=R.Build() or type(k.places)~="table" then
		k = {format=K.FORMAT,install=install,generation=gen,build=R.Build(),places={}}
		db.later = k
	end
	return type(k.places[key])=="table" and k.places[key] or {},k.places
end
local function looksTag(m)
	return ("%d:%.17g:%.17g:%.17g:%.17g"):format(KEPT.looks,m.w,m.h,G.SHAPE,G.REACH)
end
local function version(key,layer,p)
	if layer=="looks" then return looksTag(p) end
	local id,map = key:match("^(%w+):(%d+)$")
	id,map = tonumber(id),tonumber(map)
	local m,f = C.Map(map),C.Facts()
	if not m then return end
	local tag = ("%d:%d:%.17g:%.17g:%s"):format(KEPT[layer],KEPT.base,m.w,m.h,tostring(R.MapArtID(map)))
	-- Passes, exposure, regions and runs validate their own journal coverage.
	if layer=="passes" or layer=="exposure" then return tag end
	if layer=="regions" then return tag..":"..G.SHAPE..":"..G.STEP end
	if layer=="runs" then return ("%s:%.17g:%.17g:%.17g:%.17g"):format(tag,G.SHAPE,G.REACH,G.SETTING,T.PLATE) end
	tag = tag..":"..T.EvidenceRev(f,id,map)
	if layer=="base" then return tag end
	if layer~="tiers" then tag=tag..":"..tostring(p.tiers) end
	if layer=="heat" or p.moved then
		tag = tag..":"..KEPT.tiers..":"..(f.touched[id] or 0)..":"..(f.pathRev[map] or 0)
	end
	return tag
end
function Store.heatView(key,p)
	if p and p.heat~=nil and p.heatTag==version(key,"heat",p) then return p.heat end
end
function Store.setHeat(key,p,v)
	if p then p.heat,p.heatTag = v,version(key,"heat",p) end
end
local function readLayer(row,key,layer,pause,p)
	if pause then pause() end
	local blob = row[layer]
	if not blob then return end
	local ok,answer,_,cut = pcall(K.Decode,layer,key,blob)
	local before = C.JournalCut()
	-- one generation's prefix through cut never changes (layers() keeps one generation's)
	if ok and type(answer)=="table" and cut and before and cut<=before
		and answer.tag==version(key,layer,p) then return answer.value end
	row[layer] = nil
end
local function encodeLayer(layer,key,tag,value)
	local cut = C.JournalCut()
	local blob = K.Encode(layer,key,{tag=tag,value=value},cut,0)
	pace()
	return function()
		local row,all = layers(key)
		row[layer],all[key] = blob,row
	end
end
function KEPT.resume(key,base,facts,map,count,pause)
	if not (count and C.Ready() and C.ReadRestored()) then return end
	local species = readLayer(layers(key),key,"passes",pause)
	if species and species.cursor<=count then
		local address = base.source..":"..map
		local grid = readLayer(layers(address),address,"exposure",pause)
		if grid then return C.Fused.Resume(base,grid,species,facts,pause) end
	end
end
-- The immutable exposure rows identify the map replay. Reuse its encoded
-- block while sibling views still hold those rows.
local encoded = setmetatable({}, {__mode="k"})
function KEPT.passesFor(key,base,view,facts,map)
	if not C.Ready() or not view or view.cursor==0 then return end
	local seq = T.Pass(facts,map,view.cursor).seq
	local before = C.JournalCut()
	if not seq or not before or seq>before then return end
	local tag = version(key,"passes")
	Store.want("keep","passes:"..key,Store.RANK.keep,function()
		local address = base.source..":"..map
		local grid,species = C.Fused.PassDelta(base,view,facts,pace)
		local stamp = version(address,"exposure")
		local exposure = encoded[view.E]
		if not exposure or exposure.address~=address or exposure.tag~=stamp
			or exposure.cursor~=grid.cursor or exposure.pack~=grid.pack then
			exposure = {address=address,tag=stamp,cursor=grid.cursor,pack=grid.pack,
				write=encodeLayer("exposure",address,stamp,grid)}
			encoded[view.E] = exposure
		end
		local sightings = encodeLayer("passes",key,tag,species)
		return function() exposure.write() sightings() end
	end,base,view.cursor,function() return C.Facts()==facts and tag==version(key,"passes") end)
end
-- A sighting can invalidate the final place while leaving other lives and stretches intact.
function KEPT.readParts(key,layer,pause)
	if not (C.Ready() and C.ReadRestored()) then return end
	return readLayer(layers(key),key,layer,pause)
end
function KEPT.keepParts(key,layer,parts)
	local _,root = C.JournalCut()
	local facts,tag = C.Facts(),root and version(key,layer)
	if not tag then return end
	Store.want("keep","keep:"..layer..":"..key,Store.RANK.keep,function()
		return encodeLayer(layer,key,tag,parts)
	end,parts,tag,function() return facts==C.Facts() and tag==version(key,layer) end)
end
function KEPT.keepRegions(key,regions)
	local kept,cut = {},C.JournalCut()
	for life,r in pairs(regions) do
		if r.seq and cut and r.seq<=cut then kept[life] = r end
	end
	if next(kept) then KEPT.keepParts(key,"regions",kept) end
end
-- A map's look counts (Places' looksAt): the journal's points 1..final counted, tagged with what they
-- were counted under (the map's size, the squares and the reach) and the journal cut they came from.
function KEPT.readLooks(map,m,pause)
	if not (C.Ready() and C.ReadRestored()) then return end
	local key = "looks:"..map
	return readLayer(layers(key),key,"looks",pause,m)
end
function KEPT.keepLooks(map,m,final,cells)
	local _,root = C.JournalCut()
	if not root then return end
	local key,tag = "looks:"..map,looksTag(m)
	Store.want("keep","keep:looks:"..map,Store.RANK.keep,function()
		return encodeLayer("looks",key,tag,{final=final,cells=cells})
	end,cells,final)
end
function KEPT.read(e,map,key,pause)
	local p = places[key]
	if p~=nil or not (C.Ready() and C.ReadRestored()) then return p end
	local row = layers(key)
	p = readLayer(row,key,"base",pause)
	if p then
		if p.moved then
			local t = readLayer(row,key,"tiers",pause,p)
			if t then p.tiers,p.sure,p.weak,p.tierTag = t.tiers,t.sure,t.weak,version(key,"tiers",p) end
		end
		p.extent = readLayer(row,key,"extent",pause,p)
		Store.setHeat(key,p,readLayer(row,key,"heat",pause,p))
		prepare(p,pause)
	end
	if p~=nil and (not p or p.revision==T.EvidenceRev(C.Facts(),e.npc,map)) then
		places[key],stale[key] = p,nil
		savePlaceAnswer(key, p)
		if map == Store.warmedMap and p then Store.retainProduct("zone", key, p) end
		return p
	end
end

local function product(p,layer)
	if not p then return false end
	if layer=="tiers" then return {tiers=p.tiers,sure=compactShape(p.sure),weak=compactShape(p.weak)} end
	if layer~="base" then return p[layer] end
	local out = {spots=p.spots,areas={},revision=p.revision,moved=p.moved,measured_motion=p.measured_motion,
		conflict=p.conflict,atOnce=p.atOnce,last=p.last,apart=compactShape(p.apart)}
	for i,area in ipairs(p.areas) do
		local a = {}
		for k,v in pairs(area) do a[k]=v end
		a.shape = compactShape(a.shape)
		out.areas[i] = a
	end
	return out
end
function Store.keep(key,layer)
	local p = places[key]
	if p==nil or stale[key] or not C.Ready() then return end
	local id,map = key:match("^(%d+):(%d+)$")
	local _, root = C.JournalCut()
	if not root or C.JournalLiveDir("places.rev", key) then return end
	if layer~="base" and (C.JournalLiveDir("places.touched", tonumber(id))
		or C.JournalLiveDir("places.pathRev", tonumber(map))) then return end
	local tag = version(key,layer,p)
	if not tag then return end
	Store.want("keep","keep:"..layer..":"..key,Store.RANK.keep,function()
		return encodeLayer(layer,key,tag,product(p,layer))
	end,p,tag,function()
		return places[key]==p and not stale[key] and tag==version(key,layer,p)
	end)
end
T.OnPassDirty(function(map) Store.dirty("evidence", nil, map) end)
-- An unlinked range admitting a single direct window cannot change
-- that window's support, contact, service, or rank. The journal and
-- spatial revision have already advanced. Linked lives can add siblings.
local function admitsWindow(p,event,map)
	if not p or not event or event.direct or p.moved or p.conflict or p.measured_motion
		or p.areas[1] or #p.spots~=1 or not p.spots[1].direct then return end
	local m = C.Map(map)
	if not m then return end
	local eps = math.sqrt(m.w*m.w+m.h*m.h)/20000
	local rd = event.rd and eps*10 or 0
	return C.Fused.Admits(p.spots[1],{x=event.x*m.w/1000,y=event.y*m.h/1000,
		lo=math.max(0,event.lo-rd),hi=event.hi+rd},eps)
end
T.OnPlaceDirty(function(id, map, event, life)
	local key = id .. ":" .. map
	local ans = answers["place:npc:" .. key]
	stats.changes = stats.changes+1
	if not life and not stale[key] and ans and ans.facts == C.Facts() and admitsWindow(ans.value,event,map) then
		ans.rev = T.EvidenceRev(C.Facts(), id, map)
		return
	end
	if Store.during and Store.warmedMap==map then Store.during.rows["npc:"..id] = nil end
	if ans ~= nil then
		stale[key] = true
	end
	Store.dirty("evidence", id, map)
end)
local function currentPacks(c)
	local mine,shipped = C.Fused.Packs()
	return c and c.generation==C.Claims.Generation() and c.mine==mine and c.shipped==shipped
end
local function claimState()
	local old = Store.claims
	if currentPacks(old) then return old end
	if old then
		Store.claimsDone, Store.claimsMarked, Store.warmMarked = nil, nil, nil
		Store.others = setmetatable({},{__mode="k"})
		local retry = Store.zoneRetry
		wipe(retry.blocked)
		wipe(retry.waiting)
		wipe(retry.subscriptions)
		C.LoadLog.pendingClaimZones = 0
		for _,side in pairs(catalogue) do wipe(side) end
		for k in pairs(answers) do
			if not k:match("^place:") then answers[k] = nil end
		end
		wipe(projections)
		wipe(claimRev)
		for _, o in pairs(owners) do
			if o.products then
				for k in pairs(o.products) do
					if places[k] == nil then o.products[k] = nil end
				end
			end
		end
		Store.during = nil
	end
	FX.resetForClaims(old ~= nil, Store.search)
	local c = {generation=C.Claims.Generation(), done=0, total=1}
	c.mine,c.shipped = C.Fused.Packs()
	c.run = coroutine.create(function()
		local packed = C.Fused.Index(c.mine,c.shipped,pace)
		if not currentPacks(c) then return end
		FX.setPackedMaps(packed)
		Store.during = nil
		local total = 1
		for _ in pairs(packed) do total = total + 1 end
		local indexes = C.Claims.Indexes()
		for _,pack in ipairs(indexes) do
			for _ in pairs(pack.byMap) do total = total + 1 end
		end
		c.done, c.total = 1, total
		for id,maps in pairs(packed) do
			FX.projectMaps({npc=id,maps=maps})
			c.done = c.done + 1
			pace()
		end
		-- Narrow postings are final. Only continent points require a
		-- live client projection, including deferred map-type answers.
		for _,pack in ipairs(indexes) do
			for map,list in pairs(pack.byMap) do
				Store.projectMap(map,list,pace)
				c.done = c.done + 1
				pace()
			end
		end
		return true
	end)
	Store.claims = c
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
		local k = keyOf(e)
		claimRev[k] = (claimRev[k] or 0) + 1
		if e.unseen and not FX.packedMap(e.npc) then
			e.maps = {}
			local set = kind == "npc" and catalogue.npcs or catalogue.objects
			set[id] = nil
		end
		FX.mark(e)
		if e.unseen and not FX.packedMap(e.npc) then e = nil else membership(e) end
	end
	-- A reference can open a page without joining the observation catalogue.
	if not e and not pause and C.Claims.BaselineName(kind, id) then
		e = kind == "npc" and B.blank(id) or B.blank(nil, id)
		e.unseen, e.referenceOnly, e.claims = true, true, claim
		membership(e)
	end
	return e, C.Ready()
end
FX.install(Store.entry)
-- Browse reference candidates without filing them in the live service index.
function Store.serviceList(key)
	local p = FX.pick(key)
	local seen = FX.forService(p and p.sells and "vendor" or key) or {}
	local reference = C.Claims.Generation().reference
	local refs = reference and reference.services[key]
	if not refs then return seen end
	local list = {}
	for i,e in ipairs(seen) do list[i] = e end
	C.Claims.Postings(refs,function(kind,id)
		local e = Store.entry(kind,id)
		if e and not seen[e] then list[#list+1] = e end
	end)
	return list
end

-- whether every claim is applied and on its zone (none waiting on the game's maps, the zone retry queue)
function Store.claimsPlaced()
	if not Store.claimsMarked and Store.claimsDone and C.LoadLog.pendingClaimZones == 0 then
		Store.claimsMarked = true
		if WC.StartupMark then WC.StartupMark("Pack claims ready") end
	end
	return Store.claimsMarked == true
end
function Store.claimsReady() return Store.claimsDone == true end
function Store.claimWork()
	local c = claimState()
	if Store.claimsDone or c.failed or spent() then return false end
	local start = debugprofilestop()
	local ok, done = coroutine.resume(c.run)
	C.LoadLog.claimsMS = (C.LoadLog.claimsMS or 0) + debugprofilestop() - start
	if not ok then
		C.Failed("claims", c.run, done)
		c.run, c.failed = nil, true
		Store.dirty("list")
		return false
	end
	if done and currentPacks(c) then
		Store.claimsDone, c.run = true, nil
		Store.dirty("list")
	end
	Store.claimsPlaced()
	return Store.claimsDone
end
-- whether the book's things are all known: the journal read and other players' records applied (a list,
-- a count or a section of the book's says nothing it would take back before then)
function Store.known() return C.Ready() and Store.claimsDone and currentPacks(Store.claims) end
function Store.mapsReady() return Store.known() and Store.claimsPlaced() end
function Store.claimsFailed() return Store.claims and Store.claims.failed and true or false end
function Store.standingWith(npc)
	local e = npc and Store.entry("npc",npc)
	return e and B.ReactionOf(e, me()) or nil
end
local function localizedHits(prefix,visit,pause)
	local function matches(label)
		for _,word in ipairs(C.Find.Words(label)) do
			if word:sub(1,#prefix)==prefix then return true end
		end
	end
	for _,pack in ipairs(C.Claims.Indexes()) do
		for line,text in pairs(pack.professions) do
			if matches(R.SkillLineName(line)) then C.Claims.Postings(text,visit,pause) end
			pause()
		end
		for map,text in pairs(pack.byMap) do
			if Fmt.wide(map)==false and matches(zoneName(map)) then C.Claims.Postings(text,visit,pause) end
			pause()
		end
	end
end
local function score(j,key)
	local F, entry = C.Find, FX.entry(key)
	if j.hits[key] then
		j.hits[key], j.rows[key], j.n, j.rebuild = nil, nil, j.n-1, true
	end
	local kind,id = key:match("^(%a+):(%d+)$")
	local thing = kind=="npc" or kind=="object"
	local e = thing and Store.entryOf(key)
	local name = (thing or kind=="quest") and (C.Claims.PackedName(kind,tonumber(id)) or C.Claims.BaselineName(kind,tonumber(id)))
	if not entry then
		if e then
			local fields=FX.fields(e)
			if name and fields.name[1]~=name then fields.name[#fields.name+1]=name end
			entry = F.Entry(fields)
		elseif kind=="quest" and name then entry = F.Entry({name={name}}) end
	end
	if not entry or not F.Matches(entry,j.m.qs) then return end
	local hit = FX.score(j.m,key,entry)
	local row = {key=key, hit=hit, best=hit.best, whole=hit.whole, exact=hit.exact, name=Store.nameIn(key) or name}
	if thing then
		if not e then return end
		local map,x,y = player()
		local here = Store.located(e,map)
		local at = not here and Store.bestLocation(e)
		row.here, row.e, row.name = here,e,row.name or nameOf(e)
		row.dist = here and B.Distance(Store.peekPlace(e,map),x,y) or nil
		row.away = not here and (at and zoneName(at.map) or nil) or nil
	else
		row[kind] = tonumber(id)
		if kind=="quest" then row.name = Fmt.questName(row.quest) end
	end
	j.rows[key],j.hits[key],j.n = row,hit,j.n+1
	if not j.rebuild then FX.keep(j.heap,row) end
end
local function stageSearchFor(s, j, top, pace)
	local stage = L.matches and L.matches.stage
	if not stage then return end
	local out
	for reader in pairs(readers) do
		if reader.stage and (reader.search or FX) == s then
			local pub = stage(reader, s, j, top, pace)
			if pub then
				out = out or {}
				out[#out + 1] = pub
			end
		end
	end
	if out then
		return function()
			for _, pub in ipairs(out) do pub() end
		end
	end
end
function Store.searchWork(s)
	s = s or FX
	local j = s.job
	if not j then return false end
	if not j.run then
		j.run = coroutine.create(function()
			if not j.m then
				C.LoadLog.lookups = (C.LoadLog.lookups or 0)+1
				j.m = FX.match(j.text,pace,C.Claims.Indexes(true),localizedHits)
				for key in pairs(j.pending) do table.insert(j.m.keys,key) end
			elseif j.rerank then
				for key in pairs(j.hits) do
					table.insert(j.m.keys,key)
					pace()
				end
			end
			local top, publish
			repeat
				while j.i <= #j.m.keys do
					local key = j.m.keys[j.i]
					j.pending[key],j.i = nil,j.i+1
					score(j,key)
					pace()
				end
				if j.rebuild then
					j.heap = {after=s.pages[#s.pages]}
					for _,row in pairs(j.rows) do FX.keep(j.heap,row); pace() end
					j.rebuild = nil
				end
				top = {after=j.heap.after,count=j.heap.count}
				for i,r in ipairs(j.heap) do top[i] = r end
				table.sort(top,C.Find.Before)
				publish = stageSearchFor(s,j,top,pace)
				if Store.sliceEnd < math.huge then coroutine.yield("frame") end
			until j.i > #j.m.keys
			if s.job ~= j then return end
			s.job,s.query,s.hits,s.n,s.top = nil,j.text,j.hits,j.n,top
			if publish then publish() end
			j.run,j.m.keys,j.i = nil,{},1
			if j.rerank then Store.dirty("rerank"); j.rerank = nil end
			return true
		end)
	end
	local previous, wants = current, Fmt.getWants()
	local ok, done = coroutine.resume(j.run)
	current = previous
	Fmt.setWants(wants)
	if not ok then
		local co = j.run
		j.run = nil
		error(WC.Stacked(co, done), 0)
	end
	return done
end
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
	if not (placed and placed.moved and e and e.npc) then return true end
	local key = e.npc .. ":" .. map
	local slot = "tiers:" .. key
	local f,tag = C.Facts(),version(key,"tiers",placed)
	if placed.tiers~=nil and placed.tierTag==tag then return true end
	local function put(p, t)
		p.sure, p.weak = t and t.sure, t and t.weak
		p.drawn, p.placeAt = nil, nil -- its ground drawn and its words, again with them
		p.extent, p.heat = nil, nil -- its one shape (Store.extentFor) and its heat map's view, again with them
	end
	if placed.tiers~=nil then
		put(placed,nil)
		placed.tiers = nil
	end
	Store.want(asker, slot, Store.RANK.tiers, function()
		local m = C.Map(map)
		-- its parts done of its parts (the map's bar: the progress bar): T.Tiers', and two more, its shapes filled
		local job = jobs[slot]
		local movers = placed.movers
		if not movers then
			movers = {}
			for i=1,T.LifeCount(f,e.npc) do
				local life = T.LifeAt(f,e.npc,i,pace)
				if life and life.map==map and life.moving then movers[#movers+1]=life end
				pace()
			end
		end
		local function progress(done, total) job.parts = { done, total + 2 } end
		local function readRuns() return KEPT.readParts(key,"runs",pace) end
		local t = m and T.Tiers(f, map, m, e.npc, movers, pace, progress, C.JournalCut(), readRuns)
		for k, s in ipairs({ t and t.sure or false, t and t.weak or false }) do
			if s and places[key] == placed then G.Fill(s, pace) end
			if job.parts then job.parts[1] = job.parts[2] - 2 + k end
		end
		return function()
			local live = places[key]
			if live and live.revision == placed.revision then
				put(live, t)
				live.tiers, live.tierTag = t ~= nil, tag
				Store.keep(key, "tiers")
			end
			if t and t.runs then KEPT.keepParts(key,"runs",t.runs) end
			local rec = answers["place:npc:" .. key]
			local ans = rec and rec.facts == f and rec.value
			if ans and ans.revision == placed.revision then
				ans.tiers, ans.tierTag = t ~= nil, tag
				ans.sure, ans.weak = compactShape(t and t.sure), compactShape(t and t.weak)
				ans.placeAt = nil
			end
			Store.dirty("place",keyOf(e))
		end
	end, placed, tag, function()
		local rec = answers["place:npc:" .. key]
		return f==C.Facts() and (places[key]==placed or (rec and rec.value==placed)) and tag==version(key,"tiers",placed)
	end)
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
			if sub.e.npc then Store.keep(sub.e.npc .. ":" .. sub.map,"extent") end
		end
	end, placed, placed.tiers, function() return not sub.e.npc or placed.claimed or places[sub.e.npc .. ":" .. sub.map] == placed end)
	return last
end
Store.prepare, Store.spent, Store.pace = prepare, spent, pace
Store.heatOf = heatOf
do
	local function task(key,tier,work,interactive)
		local n = tasks[key] or {key=key}
		tasks[key] = n
		function n.step(stop)
			Store.sliceEnd = stop
			return work(n)
		end
		return function(needed)
			if needed and (WC.Scheduled(n, tier) or not needed()) then return end
			n.combat = tier==0 or interactive and interactive()
			if tier>1 and C.ReadPublished()==WC.WorkStats.frames then
				n.frame=WC.WorkStats.frames
			end
			WC.Schedule(n,tier)
		end
	end
	local recent
	recent = task("recent",2,function()
		local chat = WC.Use("chatLinks")
		local items = {}
		for _,e in ipairs(chat and chat.recent and chat.recent("item",recent) or {}) do
			local id = e.data:match("^item:(%d+)")
			if id then items[#items+1] = {key="item:"..id} end
		end
		Store.follow("recent",2,items)
		return true
	end)
	local function home(p) return p.kind=="home" end
	local search = task("find",0,function(n)
		n.frame = WC.WorkStats.frames
		local pending
		FX.eachSearch(function(s)
			if s.job and (s~=FX or visible(home)) then
				if Store.searchWork(s) == true then Store.dirty("model") end
				pending = pending or s.job
			end
		end)
		return not pending
	end)
	local function searchDue(s) return s.job and (s~=FX or visible(home)) end
	function Store.search()
		if FX.eachSearch(searchDue) then return search() end
	end
	local function hasViewportWork()
		local w = workLoaders
		for reader in pairs(readers) do
			local top = reader.place
			if reader.foreground and top then
				for i = 1, #w do
					if w[i].pending(top, reader) then return true end
				end
			end
		end
		return false
	end
	Store.viewport = task("viewport",0,function()
		if not visible() then return true end
		Store.frameNo = WC.WorkStats.frames
		local w = workLoaders
		local more = false
		for reader in pairs(readers) do
			local top = reader.place
			if reader.foreground and top then
				for i = 1, #w do
					if spent() then more = true; break end
					local r = w[i]
					if r.pending(top,reader) then
						if r.work(top) then Store.dirty("list")
						elseif r.pending(top,reader) then more = true end
					end
				end
				if not spent() then reader.foreground() end
			end
		end
		return not more
	end)
	Store.zoneWarmers = Store.zoneWarmers or {}
	function Store.registerZoneWarm(name, fn)
		for _, entry in ipairs(Store.zoneWarmers) do
			if entry.name == name then entry.fn = fn; return end
		end
		Store.zoneWarmers[#Store.zoneWarmers + 1] = { name = name, fn = fn }
	end
	Store.zoneWarmListeners = Store.zoneWarmListeners or {}
	function Store.onZoneWarmed(name, fn)
		for _, entry in ipairs(Store.zoneWarmListeners) do
			if entry.name == name then entry.fn = fn; return end
		end
		Store.zoneWarmListeners[#Store.zoneWarmListeners + 1] = { name = name, fn = fn }
	end
	function Store.zoneWarmed()
		return not not (Store.during and Store.during.warmed)
	end
	-- Pin preallocation uses the completed warm pass, independent of later
	-- list invalidations. Displayed places still resolve against live facts.
	function Store.eachWarmedPlace(fn)
		local d = Store.during
		if not (d and d.warmed) then return end
		for _, row in ipairs(d.warmed) do fn(row.e, row.placed, row.atlas) end
	end
	local function cacheRow(d, e, map, p, x, y)
		if not x then
			local here, px, py = player()
			if here == map then x, y = px, py end
		end
		local key = keyOf(e)
		local row = { key = key, e = e, map = map, claim = e.claims, rev = e.positionRev, name = nameOf(e), placed = p,
			x = x, y = y, dist = p and x and B.Distance(p, x, y) or nil }
		d.rows[key] = row
		if e.object then
			d.objects = d.objects or {}
			d.objects[key] = true
		end
		return row
	end
	function Store.localRow(e,map,x,y)
		local d = map==Store.warmedMap and Store.during
		local key = keyOf(e)
		local row = d and d.rows[key]
		if not row or row.e~=e or row.claim~=e.claims or row.rev~=e.positionRev then
			local p,pending,stale = resolvePlace(e,map,current,false,true)
			if pending and d then resolvePlace(e,map,"zone",true,true) end
			-- only a fresh answer is kept for the zone; a stale one is shown and asked again
			if d and not (pending or stale) then
				row = cacheRow(d, e, map, p, x, y)
			else
				row = {key=key,e=e,map=map,claim=e.claims,rev=e.positionRev,name=nameOf(e),placed=p,pending=pending,
					x=x,y=y,dist=not pending and p and x and B.Distance(p,x,y) or nil}
			end
		elseif row.x~=x or row.y~=y then
			row.x,row.y,row.dist = x,y,row.placed and x and B.Distance(row.placed,x,y) or nil
		end
		return row
	end
	local function warmPlace(e, map, d)
		local key = keyOf(e)
		local row = d.rows[key]
		if row and row.e == e and row.claim == e.claims and row.rev == e.positionRev then return row end
		local o, waited = owner("zone"), {}
		while Store.during == d and Store.warmedMap == map and C.Ready() and Store.mapsReady() do
			o.lastPlace = nil
			local _, pending, stale = resolvePlace(e, map, "zone", true, true)
			if not (pending or stale) then
				return cacheRow(d, e, map, resolvePlace(e, map, nil, false, false))
			end
			local slot = o.lastPlace
			if not slot or not jobs[slot] or waited[slot] then return end
			waited[slot] = true
			local w = jobs.warm
			if not w then return end
			w.waitingSlot = slot
			coroutine.yield("park")
		end
	end
	function Store.warmPace()
		if spent() then coroutine.yield("frame") end
	end
	local function prewarmZone()
		local map, d = Store.warmedMap, Store.during
		if not (map and d and not d.warmed and C.Ready() and Store.mapsReady() and C.Map(map)) then return end
		local existing = jobs.warm
		if existing and existing.id == d and existing.id2 == map and existing.parked and jobs[existing.waitingSlot] then return end
		if Store.reuse("zone", "warm", Store.RANK.zone, d, map) then return end
		local j = Store.want("zone", "warm", Store.RANK.zone, function()
			local warmPace = Store.warmPace
			C.Checkpoint.Slice(warmPace)
			local entries = FX.posting("byMap", map, warmPace)
			if entries then Store.retainProduct("zone", "byMap:" .. map, entries) end
			-- Warm services before the remaining zone entries.
			for _, warmer in ipairs(Store.zoneWarmers) do
				warmer.fn(map, function(e) warmPlace(e, map, d) end)
				warmPace()
			end
			local warmed = {}
			for _, e in ipairs(entries or {}) do
				warmPace()
				local row = e.maps[map] and warmPlace(e, map, d)
				if row and row.placed then
					local p = row.placed
					if not p.reference and p.spots and p.spots[1] then row.atlas = Fmt.entryAtlas(e) end
					warmed[#warmed + 1] = row
				end
			end
			C.Checkpoint.Slice(nil)
			return function()
				if Store.during == d and Store.warmedMap == map then
					d.warmed = warmed
					if WC.StartupMark then WC.StartupMark("Zone places found", map) end
					for _, l in ipairs(Store.zoneWarmListeners) do l.fn(map) end
				end
			end
		end, d, map, function()
			return Store.during == d and Store.warmedMap == map and C.Ready() and Store.mapsReady()
		end)
		j.label = "warm:" .. tostring(map)
		j.frame = WC.WorkStats.frames
	end
	local function currentMap()
		local map = R.PlayerMap()
		if map ~= Store.warmedMap or not Store.during or Store.during.ready ~= C.Ready() then
			Store.warmedMap,Store.during = map,{rows={},ready=C.Ready()}
			Store.asking("zone", map)
			if visible() and map then C.Walk(map) end
			C.LoadLog.warm = {map=map,began=GetTime(),frames=0}
		end
	end
	local function markWarm()
		if not Store.warmMarked and WC.StartupMark and Store.claimsPlaced() and FX.isBuilt() then
			Store.warmMarked = true
			WC.StartupMark("Compendium warm")
		end
	end
	local index = task("index",3,function(n)
		if not FX.searching() then n.frame = WC.WorkStats.frames end
		Store.claimsPlaced()
		local result = FX.work(spent, pace, Store.claimsDone)
		if result == "frame" then n.frame = WC.WorkStats.frames return end
		if result then Store.dirty("rerank"); Store.dirty("list") end
		markWarm()
		Store.search()
		return FX.indexIdle()
	end,FX.searching)
	local counts = task("counts",3,function()
		if FX.countWork(spent, pace, Store.claimsDone) and visible(needsCounts) then Store.dirty("list") end
		return FX.counted()
	end)
	local claims = task("claims",3,function()
		Store.claimWork()
		currentMap()
		index()
		if Store.known() then
			C.LoadLog.warm.ended = GetTime()
			markWarm()
			prewarmZone()
		end
		return Store.claimsDone or (Store.claims and Store.claims.failed)
	end,visible)
	FX.subscribe(Store.search)
	function Store.wakeViewport()
		Store.viewport(hasViewportWork)
	end
	function Store.wake()
		local ready = C.Ready()
		if not ready then C.Read(); claimState(); ready = C.Ready() end
		Store.search()
		currentMap()
		if FX.searching() and not FX.isNamesDone() then index() end
		if ready then
			local known = Store.known()
			if not known and not (Store.claims and Store.claims.failed) then claims() end
			if known then
				local d = Store.during
				if d and not d.warmed and Store.claimsPlaced() then prewarmZone() end
				if FX.needsWork() then index() end
				if (not FX.isZonesCaught() or not FX.counted()) and visible(needsCounts) and Store.claimsPlaced() then counts() end
			end
		end
	end
	Store.recent = recent
	if not Store.listening then
		Store.listening = true
		C.OnSeen(function()
			if not C.Ready() then return end
			resumePlaces()
			local root = FX.root()
			if Store.published ~= root then
				Store.published = root
				T.JournalPublished(C.Facts())
				B.TouchGen()
				FX.resetPostings()
				Store.dirty("list")
			else
				Store.dirty("geometry")
			end
			resumeSpot()
			Store.wakeViewport()
			Store.wake()
		end)
	end
	Store.bus = Store.bus or WC.Module("HarvestChecklist/BookStore")
	Store.bus:On("MARKET_SCAN", function()
		FX.syncMarket()
		Store.dirty("list")
		Store.wake()
	end)
	Store.bus:On("ITEM_ARRIVED", function(ids)
		local woke = false
		for id, ok in pairs(ids or {}) do
			if ok then
				Fmt.arrived("items", id)
				R.Arrived("item", id, true)
				woke = FX.itemArrived(id) or woke
				Store.dirty("item", id)
			end
		end
		if woke then Store.wake() end
	end)
	WC.KeptEvents("HarvestChecklist/BookStore", {
		"PLAYER_ENTERING_WORLD", "ZONE_CHANGED_NEW_AREA", "ZONE_CHANGED", "ZONE_CHANGED_INDOORS",
		"QUEST_DATA_LOAD_RESULT", "SPELLS_CHANGED",
		"PLAYER_REGEN_ENABLED", "TOOLTIP_DATA_UPDATE", "UNIT_NAME_UPDATE", "NAME_PLATE_UNIT_ADDED",
	}, function(_, event, arg, success)
		if event == "SPELLS_CHANGED" then
			FX.syncSpells()
			Store.dirty("list")
			Store.wake()
		elseif event == "QUEST_DATA_LOAD_RESULT" then
			arg = R.Arrived("quest", arg, success)
			if not arg then return end
			Fmt.arrived("quests", arg)
			if FX.questArrived(arg) then Store.wake() end
			Store.dirty("quest", arg)
		elseif event == "TOOLTIP_DATA_UPDATE" or event == "UNIT_NAME_UPDATE" or event == "NAME_PLATE_UNIT_ADDED" then
			local rev = C.NpcRevision()
			C.NpcUpdate(event, arg, FX.searching())
			if C.NpcRevision() ~= rev then Store.dirty("npc") end
		else
			if event=="PLAYER_ENTERING_WORLD" then recent() end
			R.Resume()
			Src.Resume()
			Store.retryZones()
			Store.wake()
		end
	end)
end
