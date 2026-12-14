-- Export BookStore's ordered destinations. XY is a map percentage. Area
-- coordinates are search targets, never standing or interaction evidence.
-- itemSource returns all spawns and separate instance context. nav.nearest
-- returns the first eligible service spot, its alternatives and pending status.
-- Explicit quest roles take precedence. An unreadable log cannot select a role.
local C = HarvestChecklist
local B = C.Book
local R = C.Game

local Fmt, Store, FX, MK = C.BookFormat, C.BookStore, C.BookIndex, C.BookMarket
local P, List, Map = C.BookPlaces, C.BookListModel, C.BookMap
local Item, Recipe, Zone = C.BookItemModel, C.BookRecipeModel, C.BookZoneModel
local keyOf = Fmt.keyOf

-- the sides a creature serves, as other players' records read its reaction to each (4 neutral and
-- above: it deals with them); nil when none says, or both
local function faction(e)
	local react = e.claims and e.claims.react
	if not react then return nil end
	local a, h = react.A and react.A >= 4, react.H and react.H >= 4
	if a and not h then return "A" end
	if h and not a then return "H" end
	return nil
end

-- A bulk filter can use a packed name without opening a new tooltip. Once
-- the game has named the NPC, that is the label returned to callers.
local function nameOf(e)
	if e.referenceOnly then return Fmt.nameOf(e) end
	local key = keyOf(e)
	if e.unseen and e.npc and e.claims and e.claims.name then return C.NpcLabel(e.npc,e.claims,true) end
	return Store.nameIn(key) or (e.unseen and e.claims and e.claims.name) or P.thingName(key)
end

-- yards from the player to a spot on their continent, nil off it (the builtin nav's world frame)
local function yardsTo(nav, here, s)
	if not here then return nil end
	local c, a, b = nav.world(s.map, s.x, s.y)
	if not (c and c == here[1]) then return nil end
	return math.sqrt((a - here[2]) ^ 2 + (b - here[3]) ^ 2)
end
local function hereOf(nav)
	local c, a, b = nav.here()
	return c and { c, a, b } or nil
end
-- the nav capability's world frame (the builtin's), nil without it
local function worldNav() return WC.Has("nav", "world") and WC.Use("nav") or nil end

local function candidates(e, service, requested, zone, owner)
	local out = {spots={}, instances={},pending=not C.Ready() or nil}
	local nav = worldNav()
	local here = nav and hereOf(nav)
	for _,row in ipairs(Store.locations(e,requested,owner,zone)) do
		local map,p = row.map,row.placed
		local name = Fmt.zoneName(map)
		if e.personal and e.personal.maps[map] then out.personal = out.personal or name end
		if Store.recorded(e,map) then out.recorded = out.recorded or name end
		if row.pending then
			out.incomplete = true
			if not out.spots[1] then out.pending = true end
		end
		if p then
			local m = C.Map(map)
			if p.moved and not Store.tiersFor(e,map,p,owner or "provider") then
				out.incomplete = true
				if not out.spots[1] and not p.spots[1] then out.pending = true end
			end
			for _,a in ipairs(Store.anchors(p,map,e,service)) do
				local spot = a.spot
				local kind = a.kind
				local point = {map=map, zone=name, npc=e.npc, object=e.object, service=service,
					locationKind=kind, source=not spot and p.moved and "measured_motion" or spot and spot.source or p.source, rank=spot and p.rank or 4,
					precision=p.reference and "unverified" or not spot and "search" or p.rank==3 and "estimated" or "window",
					radiusYards=spot and spot.r, support=spot and (spot.support or spot.windows and #spot.windows),
					conflict=p.conflict, measured_motion=p.measured_motion,
					surfaces=a.surfaces, visits=a.visits, x=a.x/m.w*100, y=a.y/m.h*100}
				point.yards = a.yards or nav and yardsTo(nav,here,point)
				out.spots[#out.spots+1] = point
			end
		end
	end
	local b = Store.baseline(e)
	for _,area in ipairs(b and b.instances or {}) do
		out.instances[#out.instances+1] = {locationKind="instance", area=area,
			name=Fmt.instanceName(area), source="baseline_unverified"}
	end
	if out.pending or out.incomplete then Store.wake() end
	out.locationKind = out.pending and "pending" or out.spots[1] and out.spots[1].locationKind
		or out.instances[1] and "instance" or "absent"
	return out
end
local function source(kind,id,service)
	local e,ready = Store.entry(kind,id)
	if not e then
		if not ready then
			Store.wake()
			return {pending=true,locationKind="pending",spawns={}}
		end
		return {locationKind="absent",spawns={}}
	end
	local result = candidates(e,service)
	result.name, result.faction = nameOf(e), faction(e)
	result.spawns, result.spots = result.spots,nil
	return result
end

local itemSource = {
	npc = function(id,service) return source("npc",id,service) end,
	object = function(id,service) return source("object",id,service) end,
	sources = function(item)
		local ci = C.Claims.Item(item) or {}
		local out = C.BookEntityModel.lootSamples(item, nil, ci)
		local function add(row) out[#out + 1] = row end
		local function vendor(npc, v, source)
			for _, w in ipairs(v and v.rows or {}) do
				if w.item == item then add({ type = "vendor", npc = npc, offer = w, source = source, at = v.time, standing = v.reaction, character = v.by }) end
			end
		end
		local sources,ready = Store.itemSources(item)
		if not ready then Store.wake() end
		for _, e in ipairs(sources) do
			if e.npc then vendor(e.npc, e.vendor, "Harvest") end
		end
		for _, npc in ipairs(ci.vendors or {}) do
			local v = C.Claims.Vendor(npc)
			if v then vendor(npc, v, C.Claims.Source(v.build, "vendors")) end
		end
		for quest, rec in pairs(Store.rewardsFor(item)) do
			for who, handin in pairs(rec.handin) do
				for _, field in ipairs({ "rewards", "choices" }) do
					local qty = handin[field] and handin[field][item]
					if qty then add({ type = "reward", quest = quest, choice = field == "choices", quantity = qty,
						character = who, at = handin.t, source = "Harvest reward window" }) end
				end
			end
		end
		for _, m in ipairs(Recipe.makeWays(item)) do
			if m.witness then
				m.type, m.source = "recipe", m.witness
				add(m)
			end
		end
		return #out > 0 and out or nil,ready
	end,
	npcName = function(id) return C.NpcLabel(id) or Fmt.referenceName("npc",id) end,
}
WC.Provide("itemSource", "Compendium", itemSource, { rank = 10 })

-- the needs nav.nearest's kinds name (the Compendium's FX.PICKS by key), and the kinds asked of
-- the book's lists
local NEED = { auction = "auction", bank = "bank", mailbox = "mailbox", flight = "flight", innkeeper = "inn",
	stable = "stable", repair = "repair", class = "class" }
local LIST = { vendor = "vendor", trainer = "trainer" }
-- whether trainer e teaches a profession's skill line, as other players' lessons record it
local function teaches(e, line)
	local t = e.npc and C.Claims.Trainer(e.npc)
	for _, w in ipairs(t and t.rows or {}) do
		if w.skill == line then return true end
	end
	return false
end
local function answers(e, kind, line)
	if NEED[kind] then return FX.answers(e, FX.pick(NEED[kind])) == "yes" end
	if not LIST[kind] or not B.Holds(e, LIST[kind]) then return false end
	return line == nil or teaches(e, line)
end

-- a thing's words for find: its name, title, roles and zones
local function rolesOf(e)
	local out = {}
	for _, w in ipairs(B.Services(e)) do out[#out + 1] = (Fmt.SERVICE[w] or w):lower() end
	if B.Holds(e, "vendor") then out[#out + 1] = "vendor" end
	if B.Holds(e, "trainer") then out[#out + 1] = "trainer" end
	if B.Fact(e, "repair") or B.Claimed(e, "repair") then out[#out + 1] = "repair" end
	local t = e.npc and C.Claims.Trainer(e.npc)
	local lines = {}
	for _, w in ipairs(t and t.rows or {}) do
		if w.skill and w.skill > 0 and not lines[w.skill] then
			lines[w.skill] = true
			out[#out + 1] = "trainer:" .. w.skill
		end
	end
	return out
end
local function has(text, part) return part == nil or (text or ""):lower():find(part:lower(), 1, true) ~= nil end
local function hasAny(list, part)
	if part == nil then return true end
	for _, t in ipairs(list) do if has(t, part) then return true end end
	return false
end
local function zoneName(map)
	local info = R.MapInfo(map)
	return info and info.name or nil
end

WC.Provide("nav", "Compendium", {
	-- A spot must match its exact centre. A named subject with one
	-- standing destination may instead be resolved anew, centre and
	-- contact together. Never move a height onto the old coordinates.
	spotApproach = function(pin, named)
		Store.asking("saved",pin)
		if not C.Ready() then return false,Store.awaitSpot end
		local e = Store.entry(pin.npc and "npc" or "object", pin.npc or pin.object)
		if not e then return end
		local p,pending = Store.placeOf(e,pin.map,"saved")
		if pending then return false,Store.awaitSpot end
		if not p or p.reference then return end
		local m, match = C.Map(pin.map)
		local anchors = Store.anchors(p, pin.map, e, pin.service)
		for _, a in ipairs(anchors) do
			if a.spot and a.x/m.w*100 == pin.x and a.y/m.h*100 == pin.y then
				if match then return end
				match = a
			end
		end
		if match then return match.surfaces, match.visits end
		local only = anchors[1]
		if named and only and not anchors[2] and only.spot and only.surfaces then
			return only.surfaces, only.visits, {x=only.x/m.w*100, y=only.y/m.h*100}
		end
	end,
	-- This character's actual flight-master charts, once the journal is read.
	-- Never substitute another character's chart or a world-map taxi icon.
	flightCharts = function()
		if not C.Ready() then return false end
		local charts = {}
		for id,chart in pairs(Store.book.flights[Fmt.me()] or {}) do
			if id>0 and chart.node and chart.t then charts[#charts+1] = chart end
		end
		return charts
	end,
	nearest = function(kind, line)
		local list, pending = {}, not Store.mapsReady()
		if pending then Store.wake(); return nil,list,true end
		local function consider(e)
			if not answers(e,kind,line) then return end
			local result = candidates(e,NEED[kind] or kind)
			pending = pending or result.pending or result.incomplete
			for _,s in ipairs(result.spots) do
				if s.locationKind=="spot" and (not s.surfaces or next(s.surfaces)) then
					s.name = nameOf(e)
					list[#list+1] = s
				end
			end
		end
		for _,e in ipairs(Store.services(NEED[kind] or kind)) do consider(e) end
		table.sort(list,function(a,b)
			if a.yards ~= b.yards then return (a.yards or math.huge) < (b.yards or math.huge) end
			if a.map ~= b.map then return a.map < b.map end
			if a.x ~= b.x then return a.x < b.x end
			return a.y < b.y
		end)
		if pending then return nil,{},true end
		return list[1],list,false
	end,
	find = function(q)
		local kind = q.kind or "npc"
		local mine = R.PlayerFaction() == "Horde" and "H" or "A"
		local found, seen = {}, {}
		if not C.Ready() then Store.wake(); return found,true end
		local function take(e, title,role,relation)
			if not e or seen[keyOf(e)] then return end
			seen[keyOf(e)] = true
			local side = faction(e)
			if side and side ~= mine and not q.any then return end
			local result = candidates(e,kind~="quest" and q.role or nil,nil,q.zone)
			local best = result.pending and {locationKind="pending",pending=true} or result.spots[1]
			if not best then
				for _,inst in ipairs(result.instances) do
					if has(inst.name,q.zone) then best = {locationKind="instance",source=inst.source,zone=inst.name}; break end
				end
			end
			if best then
				best.kind, best.id, best.name = e.npc and "npc" or "object", e.npc or e.object, nameOf(e)
				best.title, best.instances = title,result.instances
				best.role,best.relation = role,relation
				found[#found+1] = best
			end
		end
		if kind=="quest" then
			local checked = {}
			local function quest(id)
				if checked[id] then return end
				checked[id]=true
				local title = Fmt.questName(id)
				if not has(title,q.name) then return end
				local role = q.role
				if not role then
					local log = R.OnQuest(id)
					if log==nil then return end
					role = log and "ends" or "starts"
				end
				for _,edge in ipairs(Zone.parties(id,role=="ends" and "enders" or "givers")) do
					local t=edge.entity
					take(Store.entry(t.npc and "npc" or "object",t.npc or t.object),role.." "..title,role,edge.source)
				end
			end
			for id in C.Checkpoint.Keys(FX.personal.byQuest) do if type(id)=="number" then quest(id) end end
			local eg = C.Sources.EGLink()
			for id in pairs(eg and eg.quest or {}) do
				if has(C.Claims.PackedName("quest",id),q.name) then quest(id) end
			end
			for id in C.Claims.BaselineIds("quest") do
				if has(C.Claims.BaselineName("quest",id),q.name) then quest(id) end
			end
		else
			local function check(id)
				local e = Store.entry(kind,id)
				if not e or not hasAny(rolesOf(e),q.role) then return end
				if not (has(nameOf(e),q.name) or has(C.Claims.PackedName(kind,id),q.name)) then return end
				local title = e.npc and (C.NpcTitle(id) or (e.claims and e.claims.title))
				if has(title,q.title) then take(e,title) end
			end
			for id in C.Checkpoint.Keys(Store.book[kind.."s"]) do check(id) end
			for _,pack in ipairs(C.Claims.Indexes()) do
				C.Claims.Postings(pack.members[kind],function(_,id)
					if has(C.Claims.PackedName(kind,id),q.name) or has(C.Claims.BaselineName(kind,id),q.name) then check(id) end
				end)
			end
			if q.name and q.name~="" and not q.title and not q.role then
				for id in C.Claims.BaselineIds(kind) do
					if has(C.Claims.BaselineName(kind,id),q.name) then check(id) end
				end
			end
		end
		table.sort(found, function(a, b)
			if a.relation~=b.relation then return a.relation=="personal" end
			if not not a.pending~=not not b.pending then return a.pending end
			if (a.yards ~= nil) ~= (b.yards ~= nil) then return a.yards ~= nil end
			return (a.yards or 0) < (b.yards or 0) or (a.yards == b.yards and a.id < b.id)
		end)
		for i = #found, (q.max or 8) + 1, -1 do found[i] = nil end
		return found,found[1] and found[1].pending or false
	end,
}, { rank = 10 })

-- Shared map art capability for Core's WC.MapView (ErrandsRoute, Chat side panel).
WC.Provide("mapArt", "Compendium", {
	new = function(parent) return C.MapArt and C.MapArt.New(parent) or nil end,
	look = function() return C.MapArt and C.MapArt.LOOK or nil end,
	size = function(map) return C.Map and C.Map(map) or nil end,
	paintDensity = C.MapArt.PaintDensity,
}, { rank = 10 })

-- Structured Compendium read-only summary for Core/Agent panels (Harvest vs Claims kept apart).
local function creatureSummary(id)
	local e,ready = Store.entry("npc", id)
	if not e then
		if not ready then Store.wake() end
		return {id=id,spots={},pending=not ready,locationKind=ready and "absent" or "pending"}
	end
	local result = candidates(e)
	local spots = result.spots
	local function offers(kind, claim, dataset)
		local out = {}
		for _, list in ipairs({ e[kind] or false, claim or false }) do
			for _, row in ipairs(list and list.rows or {}) do
				local r = {}
				for k, v in pairs(row) do r[k] = v end
				r.claimed = list == claim
				r.source = r.claimed and C.Claims.Source(row.build or list.build, dataset) or "Harvest"
				r.standing, r.at, r.character = list.reaction, list.time, list.by
				out[#out + 1] = r
			end
		end
		return out
	end
	local quests, seenQ = {}, {}
	local function addQ(qid, role, cl)
		local key = role..":"..qid
		if seenQ[key] then return end
		seenQ[key] = true
		quests[#quests + 1] = { id = qid, role = role, claimed = cl,
			title = P.thingName("quest:" .. qid) or ("Quest " .. qid) }
	end
	for qid in pairs(e.offers or {}) do
		if B.Gives(e,qid) then addQ(qid,"offer",false) end
		if B.Takes(e,qid) then addQ(qid,"take",false) end
	end
	for qid in pairs(e.handins or {}) do addQ(qid, "take", false) end
	for qid in pairs(e.claims and e.claims.offers or {}) do addQ(qid, "offer", true) end
	for qid in pairs(e.claims and e.claims.takes or {}) do addQ(qid, "take", true) end
	local svcs = {}
	for _, w in ipairs(B.Services(e)) do
		svcs[#svcs + 1] = (Fmt.SERVICE[w]) or w
	end
	if B.Fact(e, "repair") or B.Claimed(e, "repair") then svcs[#svcs + 1] = "Repair" end
	local c = e.claims
	local dt = c and c.drops
	local encounters, encKills, instPlace, encSpots = {}, 0, nil, {}
	if C.Claims and C.Claims.BossEncounters then
		for _, eid in ipairs(C.Claims.BossEncounters(id)) do
			local enc = C.Claims.Encounter and C.Claims.Encounter(eid)
			if enc then
				local inst = enc.map and C.Claims.Instance and C.Claims.Instance(enc.map)
				local pname = inst and inst.name or nil
				if not instPlace and pname then instPlace = pname end
				if (enc.kills or 0) > encKills then encKills = enc.kills end
				for _, sp in ipairs(Fmt.pullSpots(enc)) do encSpots[#encSpots + 1] = sp end
				encounters[#encounters + 1] = {
					id = eid, name = Fmt.encounterName(eid),
					map = enc.map, instance = pname, kills = enc.kills, pulls = enc.pulls, runs = enc.runs,
				}
			end
		end
	end
	local egWindows = 0
	if C.Claims and C.Claims.LootOf then
		for _, key in ipairs(C.Claims.LootOf("npc", id)) do
			local l = C.Claims.Loot(key)
			if l and not l.spell and (l.windows or 0) > 0 then egWindows = egWindows + l.windows end
		end
	end
	local claimedLevel = (c and c.lo and { lo = c.lo, hi = c.hi or c.lo })
		or (dt and dt.lo and { lo = dt.lo, hi = dt.hi or dt.lo }) or nil
	local claimedKills = (dt and (dt.kills or 0) > 0 and dt.kills) or (encKills > 0 and encKills) or nil
	local claimedWindows = (egWindows > 0 and egWindows) or (dt and (dt.opened or 0) > 0 and dt.opened) or nil
	local claimedPlace = instPlace or result.recorded
	-- a boss's places are its encounters' pull spots, others' records beside Harvest's own spots
	local claimedSpots = #encSpots > 0 and encSpots or nil
	local claimed = (claimedLevel or claimedKills or claimedWindows or claimedPlace or claimedSpots) and {
		level = claimedLevel, kills = claimedKills, windows = claimedWindows, place = claimedPlace, spots = claimedSpots,
	} or nil
	-- where it is, said one way (Fmt.placeWords): Harvest's spots, else its encounters' pulls
	local placeSpots = not result.pending and (spots[1] and spots or claimedSpots)
	return {
		kind = "npc", id = id, key = "npc:" .. id,
		where = not result.pending and (Fmt.placeWords(placeSpots) or Fmt.context(e) or result.personal or claimedPlace) or nil,
		locationKind=result.locationKind, instances=result.instances, pending=result.pending,
		away = placeSpots and placeSpots[1] and placeSpots[1].yards or nil,
		name = nameOf(e) or C.NpcLabel(id) or ("NPC " .. id),
		title = C.NpcTitle and (C.NpcTitle(id) or (e.claims and e.claims.title)) or nil,
		word = B.Word(e),
		atlas = Fmt.entryAtlas(e),
		unseen = e.unseen == true,
		level = e.level,
		class = e.class,
		kills = C.Ready() and e.kills or nil,
		corpses = C.Ready() and e.corpses or nil,
		place = result.personal,
		claimed = claimed,
		encounters = encounters,
		services = svcs,
		spots = spots,
		wares = offers("vendor", C.Claims.Vendor(id), "vendors"),
		lessons = offers("trainer", C.Claims.Trainer(id), "trainers"),
		quests = quests,
		drops = C.BookEntityModel.lootSamples(nil, id),
		baseline_unverified = C.BookEntityModel.reference(e),
	}
end

local function objectSummary(id)
	local e,ready = Store.entry("object", id)
	if not e then
		if not ready then Store.wake() end
		return {id=id,spots={},pending=not ready,locationKind=ready and "absent" or "pending"}
	end
	local result = candidates(e)
	local spots = result.spots
	local gave = {}
	for iid, n in pairs(e.gave or {}) do gave[#gave + 1] = { item = iid, count = n } end
	table.sort(gave, function(a, b2) return a.count > b2.count end)
	return {
		kind = "object", id = id, key = "object:" .. id,
		locationKind=result.locationKind, instances=result.instances, pending=result.pending,
		where=not result.pending and (Fmt.placeWords(spots) or Fmt.context(e)) or nil,
		baseline_unverified = C.BookEntityModel.reference(e),
		name = nameOf(e) or ("Object " .. id),
		word = B.Word(e),
		unseen = e.unseen == true,
		opened = C.Ready() and e.opened or nil,
		gather = e.gather,
		spots = spots,
		gave = gave,
	}
end

local function parties(id,field,role,list,target,ref)
	for _,edge in ipairs(Zone.parties(id,field)) do
		local t = edge.entity
		local kind,eid = t.npc and "npc" or "object",t.npc or t.object
		local e = Store.entry(kind,eid)
		local name = e and nameOf(e) or (kind .. " " .. eid)
		local answer = e and candidates(e)
		local points = answer and answer.spots or {}
		if answer then
			if answer.pending then target[edge.source]=true end
			for _,i in ipairs(answer.instances) do target.instances[#target.instances+1] = i end
		end
		list[#list+1] = {kind=kind,id=eid,name=name,spot=#points==1 and points[1] or nil,
			relation=edge.source,claimed=edge.source=="players",unseen=not e or e.unseen==true,
			key=keyOf(t),partyID=eid,yards=points[1] and points[1].yards,points=points}
	end
	table.sort(list,Zone.byParty)
	for _,party in ipairs(list) do
		for _,spot in ipairs(party.points) do
			spot.name,spot.kind,spot.id,spot.role = party.name,party.kind,party.id,role
			spot.relation = party.relation
			target.spots[#target.spots+1] = spot
		end
		party.points = nil
	end
	for _,t in ipairs(ref and ref[field] or {}) do
		local kind,eid = t.npc and "npc" or "object",t.npc or t.object
		if eid then
			list[#list+1] = {kind=kind,id=eid,name=P.thingName(keyOf(t)).." · "..C.Claims.REFERENCE,
				relation="baseline_unverified",reference=true}
		end
	end
	local first = target.spots[1]
	target.pending = not C.Ready() or target.personal or target.players and (not first or first.relation~="personal")
	target.personal,target.players = nil,nil
	target.locationKind = target.pending and "pending" or first and first.locationKind
		or target.instances[1] and "instance" or "absent"
end

local function questSummary(id)
	local instructions, description = Zone.questText(id)
	local givers, turnins = {}, {}
	local starts, ends = {spots={}, instances={}}, {spots={}, instances={}}
	local ref = Zone.reference(id)
	local who, offers = C.Sources.CharacterID(), {}
	local q = C.Claims.Quest(id)
	for _,e in ipairs(FX.byQuest[id] or {}) do
		local state = e.offers[id] and e.offers[id][who]
		if state then offers[#offers+1] = {kind=e.npc and "npc" or "object",id=e.npc or e.object,state=state,at=e.offerAt[id][who]} end
	end
	parties(id,"givers","starts",givers,starts,ref)
	parties(id,"enders","ends",turnins,ends,ref)
	return {
		kind = "quest", id = id, key = "quest:" .. id, baseline_unverified = ref,
		instructions = instructions, description = description,
		name = R.QuestTitle(id) or (P.thingName("quest:" .. id)) or ("Quest " .. id),
		givers = givers, turnins = turnins, starts=starts, ends=ends, offers = offers,
		prev = q and q.prev, next = q and q.next, source = q and C.Claims.Source(q.build, "quests.enUS"),
		alsoDone = C.Claims.AlsoDone(id), inLog = R.OnQuest(id), completed = R.QuestDone(id), currentOffer = R.CurrentOffer(id),
	}
end

local function zoneSummary(mapID)
	local count,seenCount
	if Store.mapsReady() then
		count,seenCount = 0,0
		for _,e in ipairs(FX.byMap[mapID] or {}) do
			if e.maps[mapID] then
				count = count+1
				if e.personal and e.personal.maps[mapID] then seenCount = seenCount+1 end
			end
		end
	else
		Store.wake()
	end
	local walked = C.WalkedShare and C.WalkedShare(mapID) or nil
	return {
		kind = "zone", id = mapID, map = mapID, key = "zone:" .. mapID,
		name = zoneName(mapID) or ("Zone " .. mapID),
		known = count, seen = seenCount, pending=count==nil, walked = walked,
	}
end

-- Place geometry is expressed in the same map and yard coordinates the tab draws.
local function thingMap(kind, id, requested, service)
	local e = Store.entry(kind, id)
	local result = { marks = {}, areas = {}, name = e and nameOf(e) }
	local function loading(words, done, total)
		result.loading = { words = words, done = done, total = total }
		Store.wake()
	end
	if not C.Ready() then
		loading("Reading your journal", C.ReadProgress())
		C.Read()
	end
	if not e then return result end
	local map = requested or Fmt.lastMap(e)
	local m = map and C.Map(map)
	if not m then return result end
	result.map = map
	Store.asking("panel",keyOf(e)..":"..map)
	local placed,pending = Store.placeOf(e,map,"panel")
	placed = Store.forService(e,map,placed,service)
	if pending then loading("Finding where it stands")
	elseif placed then
		local layers = { marks = {} }
		Map.placeLayers({ e = e, map = map, placed = placed }, layers, "panel")
		for i, pin in ipairs(layers.marks) do
			result.marks[i] = { x = pin.x / m.w * 100, y = pin.y / m.h * 100, atlas = pin.atlas,
				lit = pin.lit, other = pin.other, locationKind=pin.locationKind, key = "spot:" .. i, label = result.name }
		end
		if layers.fused then
			result.areas[#result.areas + 1] = {
				mw = m.w, mh = m.h,
				fused = layers.fused,
				fusedDim = layers.fusedDim,
				outline = layers.fused.outline and layers.fused.outline.outline,
				edgeColor = layers.fusedEdge,
				noEdge = not layers.fusedEdge,
			}
		end
		for _, layer in ipairs(layers.shapes) do
			result.areas[#result.areas + 1] = { mw = m.w, mh = m.h, fill = layer.shape.fill, outline = layer.shape.outline,
				fillColor = layer.fill, edgeColor = layer.edge, noEdge = not layer.edge }
		end
		local choice = candidates(e,service,map,nil,"panel")
		result.place = not choice.pending and choice.spots[1] or nil
		if result.place then
			result.place.name = result.name
			result.legend = WC.LiveValue.LocationLabel(result.place.locationKind)
		end
		if layers.waiting then loading((placed and placed.moved) and "Finding where it walks" or "Finding its ground") end
	end
	return result
end

-- Minimal standings and faction-payout join (Harvest/Character.lua's rep records + live C_Reputation + EG Link turn_ins/creatures.rep).
local function standingsSummary(factionId)
	local b = Store.book
	local reps = b and b.reps or {}
	local function forOne(fid)
		local harvest = {}
		for char, per in pairs(reps) do
			if per[fid] then harvest[char] = per[fid] end
		end
		local live = R.FactionStanding and R.FactionStanding(fid) or nil
		if not live and not next(harvest) then return nil end
		return { faction = fid, name = (live and live.name) or R.FactionName(fid), live = live, harvest = harvest }
	end
	if factionId then return forOne(factionId) end
	local seen, out = {}, {}
	for _, per in pairs(reps) do
		for fid in pairs(per) do
			if not seen[fid] then
				seen[fid] = true
				out[fid] = forOne(fid)
			end
		end
	end
	return out
end

local function factionSummary(factionId)
	local st = standingsSummary(factionId)
	local fr = C.Claims and C.Claims.FactionRep and C.Claims.FactionRep(factionId)
	if not (st or fr) then return nil end
	local quests, creatures = {}, {}
	for _, qid in ipairs(fr and fr.quests or {}) do
		local ti = C.Claims.TurnIn and C.Claims.TurnIn(qid)
		quests[#quests + 1] = { quest = qid, obs = ti and ti.obs or {}, rewards = ti and ti.rewards or {} }
	end
	for _, nid in ipairs(fr and fr.creatures or {}) do
		local cp = C.Claims.CreaturePay and C.Claims.CreaturePay(nid)
		creatures[#creatures + 1] = { npc = nid, rep = cp and cp.rep or {} }
	end
	return { kind = "faction", id = factionId, key = "faction:" .. factionId,
		name = (st and st.name) or R.FactionName(factionId) or ("Faction " .. factionId),
		standing = st, quests = quests, creatures = creatures }
end

local function encounterSummary(id)
	local enc = C.Claims.Encounter(id)
	if not enc then return nil end
	local inst = enc.map and C.Claims.Instance(enc.map)
	return {
		kind = "encounter", id = id, key = "encounter:" .. id,
		name = Fmt.encounterName(id),
		map = enc.map,
		place = inst and inst.name or nil,
		kills = enc.kills or 0,
		pulls = enc.pulls or 0,
		runs = enc.runs or 0,
		bosses = enc.bosses,
		spots = Fmt.pullSpots(enc),
		where = Fmt.placeWords(Fmt.pullSpots(enc)) or (inst and inst.name) or nil,
	}
end

local function instanceSummary(mapId)
	local inst = C.Claims and C.Claims.Instance and C.Claims.Instance(mapId)
	if not inst then return nil end
	return {
		kind = "instance", id = mapId, key = "instance:" .. mapId,
		name = inst.name or ("Instance " .. mapId),
		encounters = inst.encounters or {},
	}
end

WC.Provide("compendium", "Compendium", {
	context = C.Game.Context,
	map = thingMap,
	thing = function(kind, id)
		local num = tonumber(id)
		if kind == "npc" and num then return creatureSummary(num) end
		if kind == "object" and num then return objectSummary(num) end
		if kind == "quest" and num then return questSummary(num) end
		if kind == "zone" and num then return zoneSummary(num) end
		if kind == "faction" and num then return factionSummary(num) end
		if kind == "encounter" and num then return encounterSummary(num) end
		if kind == "instance" and num then return instanceSummary(num) end
		if kind == "spell" and num then
			local tip = C.BookSpellModel.tip(num)
			return { kind = "spell", id = num, key = "spell:" .. num, name = tip[1].left, icon = tip.icon, tip = tip }
		end
		if kind == "item" and num then
			local sources,ready = itemSource.sources(num)
			sources = sources or {}
			local ways = {}
			for _, row in ipairs(sources) do ways[row.type == "vendor" and "sell" or row.type] = true end
			for _, e in ipairs(Store.itemSources(num)) do
				if e.gave and e.gave[num] then ways[e.npc and "drop" or "open"] = true end
			end
			return {
				kind = "item", id = num, key = "item:" .. num,
				name = R.ItemName(num) or C.Claims.ItemName(num) or ("Item " .. num),
				icon = R.ItemIcon(num),
				sources = sources, pending=not ready, baseline_unverified = Item.reference(num, ways),
			}
		end
		return nil
	end,
	zone = function(mapID) return tonumber(mapID) and zoneSummary(tonumber(mapID)) or nil end,
	zoneName = zoneName,
	questName = function(id) return tonumber(id) and Fmt.questTitle(tonumber(id)) or nil end,
	bankState = MK.bankState,
	travel = function(map)
		map = tonumber(map)
		if not map then return nil end
		if C.Sources.TravelWaits() then C.Sources.LoadTravel() end
		local facts = Zone.travelOn(map)
		facts.pending = not C.Ready() or C.Sources.TravelWaits()
		facts.walked = C.WalkedShare and C.WalkedShare(map)
		facts.hostiles = {}
		for _, e in ipairs(FX.byMap[map] or {}) do
			if e.npc and e.personal and e.personal.maps[map] and B.Standing(e) == "hostile" then
				facts.hostiles[#facts.hostiles + 1] = { npc = e.npc, lastSeen = e.maps[map] }
			end
		end
		return facts
	end,
	standings = standingsSummary,
	faction = function(id) return tonumber(id) and factionSummary(tonumber(id)) or nil end,
}, { rank = 10 })

-- Shared WC.Pages provider: renders Compendium's own places (things, zones, lists,
-- Home, price charts) in the shared page language so the Chat side panel browses the exact same
-- hyperlinked application pages as the Compendium tab.
if WC.Pages and WC.Pages.Register then
	local S = WC.Style
	local LIST_TITLES = {
		nearby = "Nearby", recent = "Recent", todo = "To do", zones = "Zones",
		recipes = "Professions", spells = "Spells", market = "Market", haul = "Haul",
	}
	local CHART_SPANS = {
		{ key = "24h", name = "24h", sec = 86400 },
		{ key = "7d",  name = "7d",  sec = 7 * 86400 },
		{ key = "30d", name = "30d", sec = 30 * 86400 },
		{ key = "all", name = "All", sec = nil },
	}
	local function spanSecOf(key)
		for _, sp in ipairs(CHART_SPANS) do if sp.key == key then return sp.sec end end
		return 7 * 86400
	end

	local function placeFromParsed(parsed)
		if parsed.kind == "thing" then
			return P.thing(parsed.sub == "item" and parsed.itemID and ("item:" .. parsed.itemID) or parsed.raw, parsed.link)
		end
		if parsed.kind == "zone" then
			local z = parsed.arg
			local title = type(z) == "number" and (zoneName(z) or ("Zone " .. z)) or "Place not recorded"
			return P.list("zone", z, title)
		end
		if parsed.kind == "home" then return P.home() end
		if parsed.kind == "chart" then return P.chart(parsed.arg, parsed.sub) end
		if parsed.kind == "list" then
			local set, arg = parsed.sub, parsed.arg
			if set == "haul" and arg then
				local z = tonumber(arg)
				return P.list("haulhere", z or arg, z and ((zoneName(z) or ("Zone " .. z)) .. ": your haul") or "Haul")
			end
			if set == "pick" then
				local pk = FX.pick(arg)
				return P.list("pick", arg, pk and pk.name or tostring(arg or "Pick"))
			end
			if set == "recipes" and arg then
				local line = tonumber(arg)
				return P.list("recipes", line or arg, (line and R.SkillLineName and R.SkillLineName(line)) or "Professions")
			end
			if set == "profession" and arg then
				local line = tonumber(arg)
				local name = line and R.SkillLineName and R.SkillLineName(line)
				return P.list("profession", line or arg, name and (name .. " trainers") or "Trainers")
			end
			if set == "zonequests" and arg then
				local z = tonumber(arg)
				return P.list("zonequests", z or arg, z and ((zoneName(z) or ("Zone " .. z)) .. ": quests") or "Quests")
			end
			return P.list(set, arg, LIST_TITLES[set] or set)
		end
		return nil
	end

	local function spotFromBookRow(r)
		if r.e then
			local answer = candidates(r.e,r.service,r.map,nil,"panel")
			local sp = not answer.pending and answer.spots[1]
			if sp then sp.name = r.name or nameOf(r.e); return sp end
		elseif r.placed and r.map then
			local s,m = Store.anchor(r.placed,r.map),C.Map(r.map)
			if s and m then return {map=r.map, x=s.x/m.w*100, y=s.y/m.h*100, name=r.name,
				locationKind=s.kind, yards=s.yards, source=r.placed.source} end
		end
		return nil
	end

	local function attachVisuals(page, parsed, ctx, model)
		local kind, sub, arg = parsed.kind, parsed.sub, parsed.arg
		local num = parsed.itemID or tonumber(arg)
		if kind == "thing" and sub == "item" and num then
			local link = (ctx and ctx.link) or parsed.link or (R.ItemLink and R.ItemLink(num)) or ("item:" .. num)
			local tipLines = S and S.ItemTip and S.ItemTip(link)
			if tipLines and #tipLines > 0 then
				page.tip = { link = link, lines = tipLines }
				if ((ctx and ctx.link) or parsed.link) and tipLines[1] and tipLines[1].left then
					page.title = tipLines[1].left
				end
			end
		elseif kind == "thing" and (sub == "npc" or sub == "object") and num then
			local view = thingMap(sub, num)
			if view.map then page.map, page.placeSpot = view, view.place end
			if view.loading then
				page.hasLive, page.waiting = true, true
				if not view.map then page.lines[#page.lines + 1] = { loading = view.loading } end
			elseif #view.marks == 0 and #view.areas == 0 then
				-- where others' records put it when Harvest has no spot to draw (a boss's encounters' pulls)
				local e = Store.entry(sub,num)
				local where = e and Fmt.context(e)
				page.lines[#page.lines + 1] = where and { text = "Location", value = where }
					or { text = "Location", value = "No location recorded", kind = "dim" }
			end
		elseif kind == "thing" and sub == "quest" and num then
			local q = questSummary(num)
			if q.inLog==nil then return false end
			local choices = q.inLog and q.ends or q.starts
			local first = choices.spots[1]
			if choices.pending then page.waiting,page.hasLive=true,true; return end
			if first and first.locationKind~="spot" then
				page.map = thingMap(first.kind,first.id,first.map)
				page.placeSpot = first
				page.lines[#page.lines+1] = {text="Location",value=Fmt.placeWords(choices.spots)}
			elseif first then
				page.placeSpot = first
				local marks = {}
				for i, sp in ipairs(choices.spots) do
					if sp.map == first.map and sp.locationKind=="spot" then
						marks[#marks + 1] = { x = sp.x, y = sp.y, atlas = sp.role == "ends" and WC.Style.QUEST.ready or WC.Style.QUEST.offered,
							lit = i == 1, label = sp.name, key = "qspot:" .. i }
					end
				end
				page.map = { map = first.map, marks = marks }
			elseif choices.instances[1] then
				page.lines[#page.lines+1] = {text="Location",value="Inside " .. choices.instances[1].name .. " · " .. C.Claims.REFERENCE}
			end
		elseif kind == "zone" and num then
			local z = zoneSummary(num)
			local mapSpec = { map = num, marks = {} }
			local loading
			if z.pending or page.waiting or (model and model.claimsPending) then
				local words, done, total = "Finding where things stand", 0, 1
				if C.Ready and not C.Ready() then
					words = "Reading your journal"
					if C.ReadProgress then done, total = C.ReadProgress() end
				elseif not FX.claimsDone then
					words = "Checking map coverage"
				end
				loading = { words = words, done = done, total = math.max(1, total or 1) }
				mapSpec.loading = loading
			end
			page.map = mapSpec
			if z then
				page.lines[#page.lines + 1] = { kind = "head", text = "ZONE" }
				if z.walked then
					page.lines[#page.lines + 1] = { text = "Walked", value = ("%d%%"):format(math.floor(z.walked * 100 + 0.5)), progress = z.walked }
				end
				if not z.pending then
					page.lines[#page.lines + 1] = { text = "Known", value = S.Count(z.known) }
					page.lines[#page.lines + 1] = { text = "Seen by you", value = S.Count(z.seen) }
				end
			end
			if loading then
				page.lines[#page.lines + 1] = { loading = loading }
			end
		end
		return false
	end

	local function bookPage(model, parsed, place, ctx)
		local title = P.name(place)
		if title == "?" and parsed.kind == "thing" then
			local num = tonumber(parsed.arg)
			if parsed.sub == "npc" and num then
				title = (C.NpcLabel and C.NpcLabel(num)) or ("Creature " .. num)
			elseif parsed.sub == "object" and num then
				local cl = C.Claims and C.Claims.Object and C.Claims.Object(num)
				title = (cl and cl.name) or ("Object " .. num)
			end
		end
		local page = {
			address = parsed.raw,
			title = title,
			tab = "Compendium",
			lines = {},
			items = {},
			hasLive = (model.waiting == true) or (model.claimsPending == true),
			waiting = model.waiting == true,
		}
		if model.chips and #model.chips > 1 then
			page.views = model.chips
			page.viewKey = model.chip or model.chips[1].key
		end
		attachVisuals(page, parsed, ctx, model)
		local pendingLabel = nil
		local filled = 0
		local part = ctx and ctx.part
		local include = not part
		for i, r in ipairs(model.items or {}) do
			if place.set == "spells" and #page.items == FX.SHOWN then
				page.items[#page.items+1] = WC.Row.Command { key = "spell-search", name = "Search all spells",
					action = { words = "Search", fn = function() C.OpenPlace(nil, place) end } }
				break
			end
			if r.heading then
				include = not part or part == (r.part or r.key)
				pendingLabel = include and r.heading:upper() or nil
			elseif include and r.kind ~= "field" then
				if r.resolve and (place.set == "spells" or filled < 40) then
					filled = filled + 1
					r = List.resolve(r)
				end
				if r.tip and parsed.sub == "spell" then
					page.tip = { link = parsed.raw, lines = r.tip }
					pendingLabel = nil
				elseif r.bars then
					local labels = { "Night (00–06)", "Morning (06–12)", "Afternoon (12–18)", "Evening (18–24)" }
					local wroteHead = false
					for b = 1, 4 do
						if (r.bars[b] or 0) > 0 then
							if pendingLabel and not wroteHead then
								page.lines[#page.lines + 1] = { kind = "head", text = pendingLabel }
								pendingLabel, wroteHead = nil, true
							end
							page.lines[#page.lines + 1] = { text = labels[b], value = S.Count(r.bars[b]) }
						end
					end
				elseif r.note and r.note ~= "" then
					if pendingLabel then page.lines[#page.lines + 1] = { kind = "head", text = pendingLabel }; pendingLabel = nil end
					if r.pending then
						page.hasLive, page.waiting = true, true
						local load = { words = r.note }
						if r.pending == "journal" then
							load.done, load.total = Store.loading.journal.progress()
							if not C.Ready() then C.Read() end
						end
						page.lines[#page.lines + 1] = { loading = load }
					else
						page.lines[#page.lines + 1] = { text = r.note, kind = "dim" }
					end
				elseif r.name and r.name ~= "" then
					local row = setmetatable({ kind = WC.Row.Kind(r, place.id) }, { __index = r })
					row.detail = r.under
					if (not r.right or r.right == "") and r.cols then row.right = table.concat(r.cols, "  ") end
					if r.atlas then row.icon, row.atlas = r.atlas, true end
					if r.mark == true then row.mark = S.GOLD end
					row.spot = spotFromBookRow(r)
					if row.spot then
						row.secondary = WC.Aim.Guide("Compendium", row.spot)
						if parsed.sub~="quest" then page.placeSpot = page.placeSpot or row.spot end
					end
					if pendingLabel then row.label, pendingLabel = pendingLabel, nil end
					page.items[#page.items + 1] = row
				end
			end
		end
		if page.waiting or page.hasLive then
			if page.waiting and #page.lines == 0 and not (page.map and page.map.loading) then
				page.lines[1] = { loading = { words = "Reading records" } }
			end
			Store.wake()
		end
		return page
	end

	local entries = setmetatable({}, { __mode = "k" })
	local function row(parsed,prefix,step)
		local kind,id = parsed.sub,parsed.itemID or tonumber(parsed.arg)
		local r = {kind="door", key=(prefix or "")..parsed.raw, dest=WC.Row.To(parsed.raw), atlas=true, icon="poi-town"}
		if parsed.kind=="zone" and id then
			r.name = zoneName(id)
			local walked = C.WalkedShare and C.WalkedShare(id)
			r.right = walked and ("%d%%"):format(math.floor(walked*100+0.5))
			r.pending = not C.Ready()
		elseif parsed.kind~="thing" or not id then
			r.name = LIST_TITLES[parsed.sub or parsed.kind]
		elseif kind=="item" then
			r.name = parsed.link and R.ItemLinkName(parsed.link) or WC.ItemName(id) or C.Claims.ItemName(id)
			r.icon,r.atlas = WC.ItemIcon(id),false
			if step then
				local lv = WC.LiveValue.Read({kind="bag_count",id=id,need=step.need or 1})
				r.done = lv.done==true
				r.state = lv.status=="unavailable" and {words="Inventory unavailable",tone="dim"}
					or {words=r.done and "Done" or "Collect",tone=r.done and "normal" or "gold",count=lv.value}
			else
				local market = WC.Use("market")
				local m = market and market.item and market.item(id)
				local held = WC.LiveValue.Held(id)
				local bags = held and held.bags
				r.right = m and m.floor and S.Money(m.floor) or bags and bags>0 and S.Count(bags) or ""
			end
		elseif kind=="quest" then
			local lv = WC.LiveValue.Read({kind="quest",id=id})
			r.name,r.right,r.icon = Fmt.questTitle(id) or lv.label,lv.value,lv.mark or S.QUEST.offered
			r.done,r.state = lv.done==true,step and {words=lv.value,tone=lv.tone}
			local on = R.OnQuest(id)
			local role = step and step.role
			if role then on = role=="ends" end
			if on~=nil then
				local choice = {spots={},instances={}}
				parties(id,on and "enders" or "givers",on and "ends" or "starts",{},choice)
				r.pending,r.spot = choice.pending,not choice.pending and choice.spots[1] or nil
			end
		elseif kind=="npc" or kind=="object" then
			local e = Store.entry(kind,id)
			local answer = e and candidates(e,step and step.service,step and step.map)
			r.name = e and nameOf(e) or P.thingName(parsed.raw)
			r.icon = e and Fmt.entryAtlas(e) or (kind=="object" and "vignetteloot" or "vignettekill")
			r.pending = not C.Ready() or answer and answer.pending
			r.spot = not r.pending and answer and answer.spots[1] or nil
			if r.spot then r.spot.name = r.name end
			r.detail = r.spot and zoneName(r.spot.map) or not r.pending and e and Fmt.context(e) or nil
			r.right = WC.LiveValue.Distance(r.spot)
			r.rightSample = r.spot and not WC.LiveValue.LocationLabel(r.spot.locationKind) and S.YARD_SAMPLE or nil
		elseif kind=="recipe" or kind=="spell" then
			r.name,r.icon,r.atlas = R.SpellName(id),R.SpellIcon(id),false
			r.done = R.SpellKnown(id)
			r.right = r.done and "Known" or ""
			if step then r.state = {words=r.done and "Done" or r.done==false and "Learn" or "Unknown"} end
		else
			r.name = P.thingName(parsed.raw)
			if kind=="encounter" then
				local enc = C.Claims.Encounter(id)
				local inst = enc and enc.map and C.Claims.Instance(enc.map)
				r.icon,r.detail = "vignettekill",inst and inst.name
				r.right = enc and enc.kills and enc.kills>0 and S.Count(enc.kills).." kills" or ""
			end
		end
		r.available = not r.pending and r.name~=nil
		r.name = step and step.label or r.name or parsed.raw
		if r.pending then Store.wake() end
		r.secondary = WC.Aim.Guide("Compendium",r.spot)
		return r
	end

	WC.Pages.Register("compendium", {
		row = row,
		tab = "Compendium",
		build = function(parsed, ctx)
			local place = placeFromParsed(parsed)
			if not place then return nil end
			local owner = ctx and ctx.owner
			local ent = owner and entries[owner]
			if not ent or ent.address ~= parsed.raw then
				ent = { address = parsed.raw }
				if owner then entries[owner] = ent end
			end
			ent.place, ent.filter = place, ctx and ctx.viewKey
			if owner then Item.retainWays(owner, place) end
			local model = owner and List.prepare(ent,nil,"panelPage") or List.of(ent)
			if not model then return end
			if model.loading then return {title=parsed.raw,items={},lines={{loading={words="Reading records"}}},waiting=true,hasLive=true} end
			ent.order, ent.query, ent.shownRows = model.order, model.query, model.shownRows
			return bookPage(model, parsed, place, ctx)
		end,
		canTab = function()
			local Comp = C.Sources.Companion()
			return Comp ~= nil and (Comp.CanOpen and (Comp.CanOpen("compendium") or Comp.CanOpen("thing")) or Comp.ShowTab ~= nil)
		end,
		openTab = function(parsed, from)
			local Comp = C.Sources.Companion()
			if not Comp then return false end
			local place = placeFromParsed(parsed)
			if place and Comp.CanOpen and Comp.CanOpen("compendium", place) then
				Comp.Open("compendium", place, from)
				return true
			end
			local thingKey = parsed.sub == "item" and parsed.itemID and ("item:" .. parsed.itemID) or parsed.raw
			if parsed.kind == "thing" and Comp.CanOpen and Comp.CanOpen("thing", thingKey) then
				Comp.Open("thing", thingKey, from)
				return true
			end
			if Comp.ShowTab then Comp.ShowTab("Compendium"); return true end
			return false
		end,
	})

	WC.Pages.Register("chart", {
		tab = "Compendium",
		build = function(parsed, ctx)
			local id = parsed.arg
			local house = parsed.sub
			local mk = WC.Has("market", "item") and WC.Use("market")
			local reads = mk and mk.history and mk.history(id, house) or {}
			local m = mk and mk.item and mk.item(id, house)
			local spanKey = (ctx and ctx.viewKey) or "7d"
			local lines = mk and mk.lines and mk.lines(id, house) or {}
			local items = {
				{ kind = "door", key = "chart:item:" .. id, label = "ITEM", name = WC.ItemName(id) or ("Item " .. id),
					icon = R.ItemIcon(id), dest = WC.Row.To("item:" .. id) },
			}
			local Comp = C.Sources.Companion()
			if Comp and Comp.CanOpen and Comp.CanOpen("buy", id) then
				items[#items + 1] = { kind = "door", key = "chart:buy:" .. id, name = "View listings",
					detail = "Counter", dest = WC.Row.To("counter:buy:" .. id) }
			end
			return {
				address = parsed.raw,
				title = (WC.ItemName(id) or ("Item " .. id)) .. " Prices",
				tab = "Compendium",
				views = CHART_SPANS,
				viewKey = spanKey,
				chart = { reads = reads, line = m and m.normal or nil, span = spanSecOf(spanKey), words = "none" },
				lines = lines,
				items = items,
				hasLive = true,
			}
		end,
		canTab = function()
			local Comp = C.Sources.Companion()
			return Comp ~= nil and (Comp.CanOpen and (Comp.CanOpen("chart") or Comp.CanOpen("thing")) or Comp.ShowTab ~= nil)
		end,
		openTab = function(parsed, from)
			local Comp = C.Sources.Companion()
			if not Comp then return false end
			if Comp.CanOpen and Comp.CanOpen("chart", { item = parsed.arg, house = parsed.sub }) then
				Comp.Open("chart", { item = parsed.arg, house = parsed.sub }, from)
				return true
			end
			if Comp.CanOpen and Comp.CanOpen("thing", "item:" .. parsed.arg) then
				Comp.Open("thing", "item:" .. parsed.arg, from)
				return true
			end
			if Comp.ShowTab then Comp.ShowTab("Compendium"); return true end
			return false
		end,
	})
end
