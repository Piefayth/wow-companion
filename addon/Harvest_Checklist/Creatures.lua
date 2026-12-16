-- What Harvest saw of creatures, as the Compendium reads it: where each stood (Places.lua's facts,
-- every record folded in as Checklist.lua hands it over: C.Facts) and what the game calls each
-- (C.NpcName, C.NpcTitle: its tooltip's lines).
local C = HarvestChecklist
local T = C.Places
local R = C.Game -- every read of the game's (Game.lua)

local state = WC.Kept("HarvestChecklist/Creatures")
state.facts = state.facts or T.Facts()
-- what Harvest's records say of where creatures stood: the Compendium's places (T.Places) read them
function C.Facts() return state.facts end
C.Kept("places", state, "facts", T.Facts)
if not state.listening then
	state.listening = true
	C.OnRecord(function(rec, time, _, reach, scope) T.Add(state.facts, rec, time, scope, reach) end, T.RecordKinds(), true)
end

-- Only a tooltip can supply a game name. Packed labels are display fallbacks
-- read separately, never a successful tooltip lookup or a target macro's name.
local index = state.index or { records = {}, instances = {}, waiting = {}, indexed = {},
	revision = 0, scheduled = 0, cursor = 1, remaining = 0, limit = 0 }
state.index = index
index.versions = index.versions or {}
local changes = index.changes or 0
local records, instances, waiting, indexed, versions = index.records, index.instances, index.waiting, index.indexed, index.versions
function C.OnNpcChanged(fn) state.changed = fn end
local refresh
-- Without a handle the game cannot identify a late tooltip. Keep only these
-- incomplete reads in a FIFO; one retry per five seconds, not a sweep.
local function retry()
	local delay=index.due-GetTime()
	if delay>0 then C_Timer.After(delay,retry); return end
	index.due=nil
	local r=index.head
	if r then waiting[r]=true; WC.Background(refresh) end
end
local function read(r)
	local seen=r.revision~=nil
	local n,t,h,complete=R.CreatureIdentity(r.id)
	local changed=n~=r.name or t~=r.title
	if r.handle then instances[r.handle]=nil end
	if h then instances[h]=r end
	r.name,r.title,r.handle,r.revision,r.complete=n,t,h,index.revision,complete
	waiting[r]=nil
	if r==index.head or r.prev then
		if r.prev then r.prev.after=r.after else index.head=r.after end
		if r.after then r.after.prev=r.prev else index.tail=r.prev end
		r.prev,r.after=nil,nil
	end
	if not h and not complete then
		if index.tail then index.tail.after=r else index.head=r end
		r.prev,index.tail=index.tail,r
	end
	if index.head and not index.due then index.due=GetTime()+5; C_Timer.After(5,retry) end
	if seen and changed then
		versions[r.id] = (versions[r.id] or 0) + 2
		changes = changes + 1; index.changes = changes
		if state.changed then state.changed(r.id) end
	end
end
local function record(id)
	local r=records[id]
	if not r then r={id=id}; records[id]=r end
	if r.revision~=index.revision or waiting[r] then read(r) end
	return r
end
-- A general notification has no NPC key. Direct consumers validate on demand.
-- Only an actual text query needs to validate the index: a former nonmatch
-- can now match. Keep its cursor across invalidations and bound the pass to
-- the preexisting subscriptions. Newly indexed rows already read this revision.
function C.NpcIndexReady()
	if index.scheduled~=index.revision then
		index.limit=#indexed; index.remaining=index.limit; index.scheduled=index.revision
		if index.limit>0 then index.cursor=(index.cursor-1)%index.limit+1; WC.Background(refresh) end
	end
	return index.remaining==0
end
refresh=function(deadline)
	repeat
		local r=next(waiting)
		if r then read(r)
		elseif index.remaining>0 then
			r=indexed[index.cursor]; index.cursor=index.cursor%index.limit+1; index.remaining=index.remaining-1
			if r.revision~=index.revision then read(r) end
		else return true end
	until debugprofilestop()>=deadline
end
function C.NpcUpdate(event,arg,searching)
	local r
	if event=="TOOLTIP_DATA_UPDATE" then
		local h=R.TooltipUpdate(arg)
		if h==true then
			index.revision=index.revision+1
			if searching then C.NpcIndexReady() end
			return
		end
		r=instances[h]
	else
		r=records[R.UnitNpc(arg)]
		if event=="NAME_PLATE_UNIT_ADDED" and r and r.complete then return end
	end
	if r and not waiting[r] then waiting[r]=true; WC.Background(refresh) end
end
function C.NpcLabel(id,claim,knownOnly)
	local r=records[id]
	if r or not knownOnly then
		local n=record(id).name
		if n then return n end
	end
	claim=claim or C.Claims.Npc(id)
	return claim and claim.name
end
function C.NpcName(id) return C.NpcLabel(id) or "Creature "..id end
function C.NpcNamed(id) return C.NpcLabel(id) ~= nil end
function C.NpcGameName(id) return record(id).name end
function C.NpcTitle(id) return record(id).title end
-- how many times the game has said every tooltip it sent may have changed (a title read before then is
-- read again when next asked)
function C.NpcRevision() return index.revision end
-- Any NPC tooltip invalidation or materialized change (global or handle/unit-specific).
function C.NpcChangeRevision()
	for r, v in pairs(waiting) do
		if v == true then
			waiting[r] = 1
			versions[r.id] = (versions[r.id] or 0) + 1
			changes = changes + 1; index.changes = changes
		end
	end
	return index.revision + changes
end
-- Per-NPC monotonic version covering initial reads, materialized changes, global
-- tooltip invalidations, and queued handle/unit refreshes without reading.
function C.NpcVersion(id)
	local r = records[id]
	if r and waiting[r] == true then
		waiting[r] = 1
		versions[id] = (versions[id] or 0) + 1
		changes = changes + 1; index.changes = changes
	end
	return index.revision + (versions[id] or 0) + ((r and (r.name ~= nil or r.title ~= nil)) and 1 or 0)
end
-- Search subscribes only rows it indexes, not the rest of the packed bestiary.
function C.NpcFields(id,claim)
	local r=record(id)
	if not r.indexed then r.indexed=true; indexed[#indexed+1]=r end
	claim=claim or C.Claims.Npc(id)
	return r.name or (claim and claim.name), r.title or (claim and claim.title)
end
