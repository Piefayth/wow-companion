-- What Harvest saw of creatures, as the Compendium reads it: where each stood (Places.lua's facts,
-- every record folded in as Checklist.lua hands it over: C.Facts) and what the game calls each
-- (C.NpcName, C.NpcTitle: its tooltip's lines).
local C = HarvestChecklist
local T = C.Places
local R = C.Game -- every read of the game's (Game.lua)

local facts = T.Facts()
-- the maps' sizes T.When measures a holiday's chances in (Checklist.lua's, false for none)
T.Sizes(C.Map)
-- the walking maps' ground for the solver's tiers (Places' T.Floor): false only where they say none,
-- nil while its tile is read (a millisecond of reading a call)
T.Floor(function(map, x, y) return C.Ground(map, x, y, 1) end)
-- what Harvest's records say of where creatures stood: the Compendium's places (T.Places) read them
function C.Facts() return facts end
-- kept by the journal's checkpoint (Checkpoint.lua)
C.Kept("places", function() return { facts = T.Kept(facts), serial = T.Serial() } end,
	function(p) facts = p.facts; T.RestoreSerial(p.serial) end)
C.OnRecord(function(rec, time, _, reach, scope, events) T.Add(facts, rec, time, scope, reach, events) end, T.KINDS)

-- Only a tooltip can supply a game name. Packed labels are display fallbacks
-- read separately, never a successful tooltip lookup or a target macro's name.
local records, instances, waiting = {}, {}, {}
local indexed, revision, scheduled, cursor, remaining, limit = {}, 0, 0, 1, 0, 0
local refresh
-- Without a handle the game cannot identify a late tooltip. Keep only these
-- incomplete reads in a FIFO; one retry per five seconds, not a sweep.
local head, tail, due
local function retry()
	local delay=due-GetTime()
	if delay>0 then C_Timer.After(delay,retry); return end
	due=nil
	local r=head
	if r then waiting[r]=true; WC.Background(refresh) end
end
local function read(r)
	local seen=r.revision~=nil
	local n,t,h,complete=R.CreatureIdentity(r.id)
	local changed=n~=r.name or t~=r.title
	if r.handle then instances[r.handle]=nil end
	if h then instances[h]=r end
	r.name,r.title,r.handle,r.revision,r.complete=n,t,h,revision,complete
	waiting[r]=nil
	if r==head or r.prev then
		if r.prev then r.prev.after=r.after else head=r.after end
		if r.after then r.after.prev=r.prev else tail=r.prev end
		r.prev,r.after=nil,nil
	end
	if not h and not complete then
		if tail then tail.after=r else head=r end
		r.prev,tail=tail,r
	end
	if head and not due then due=GetTime()+5; C_Timer.After(5,retry) end
	if seen and changed then C.NpcChanged(r.id) end
end
local function record(id)
	local r=records[id]
	if not r then r={id=id}; records[id]=r end
	if r.revision~=revision or waiting[r] then read(r) end
	return r
end
-- A general notification has no NPC key. Direct consumers validate on demand.
-- Only an actual text query needs to validate the index: a former nonmatch
-- can now match. Keep its cursor across invalidations and bound the pass to
-- the preexisting subscriptions. Newly indexed rows already read this revision.
function C.NpcIndexReady()
	if scheduled~=revision then
		limit=#indexed; remaining=limit; scheduled=revision
		if limit>0 then cursor=(cursor-1)%limit+1; WC.Background(refresh) end
	end
	return remaining==0
end
refresh=function(deadline)
	repeat
		local r=next(waiting)
		if r then read(r)
		elseif remaining>0 then
			r=indexed[cursor]; cursor=cursor%limit+1; remaining=remaining-1
			if r.revision~=revision then read(r) end
		else return true end
	until debugprofilestop()>=deadline
end
function C.NpcUpdate(event,arg)
	local r
	if event=="TOOLTIP_DATA_UPDATE" then
		local h=R.TooltipUpdate(arg)
		if h==true then
			revision=revision+1
			if C.BookFind.asked() then C.NpcIndexReady() end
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
function C.NpcRevision() return revision end
-- Search subscribes only rows it indexes, not the rest of the packed bestiary.
function C.NpcFields(id,claim)
	local r=record(id)
	if not r.indexed then r.indexed=true; indexed[#indexed+1]=r end
	claim=claim or C.Claims.Npc(id)
	return r.name or (claim and claim.name), r.title or (claim and claim.title)
end
