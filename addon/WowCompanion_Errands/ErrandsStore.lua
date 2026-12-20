-- Errands store & queries (WowCompanionErrandsDB): single owner of the saved
-- per-character and account-wide errand tables, route records, and ordering.
WC.Errands = WC.Errands or {}
local E = WC.Errands
WC.Saved("WowCompanion_Errands", "WowCompanionErrandsDB")

local function charKey()
	local name, realm = UnitFullName("player")
	return (name or "?") .. "-" .. (realm or GetNormalizedRealmName() or "?")
end
local function store()
	local k = charKey()
	WowCompanionErrandsDB[k] = WowCompanionErrandsDB[k] or { items = {} }
	return WowCompanionErrandsDB[k]
end
local function account()
	WowCompanionErrandsDB.account = WowCompanionErrandsDB.account or { items = {} }
	return WowCompanionErrandsDB.account
end

function E.Ready() return WowCompanionErrandsDB ~= nil end
function E.TrackerHidden() return store().trackerHidden end

function E.MarkRouted(plan)
	local s = store()
	s.routed = s.routed or {}
	s.routed[plan] = true
end
function E.Routed(plan)
	local routed = store().routed
	return routed and routed[plan]
end
-- A route record is the solver's answer (Route.lua: at, legs, sequence, stops, total), kept so a
-- reload need not solve again. ROUTE_FORMAT names that shape: a record of another is the answer of
-- a solver that no longer exists, dropped from every character's routes as the save is met, so the
-- plan is solved again.
local ROUTE_FORMAT = 2
local saved = WC.Module("ErrandsRoutes")
function saved:Enable()
	for _, s in pairs(WowCompanionErrandsDB) do
		for plan, route in pairs(type(s) == "table" and s.routes or {}) do
			if type(route) ~= "table" or route.format ~= ROUTE_FORMAT then s.routes[plan] = nil end
		end
	end
end
function E.SaveRoute(plan, route)
	if route then route.format = ROUTE_FORMAT end
	local s = store()
	s.routes = s.routes or {}
	s.routes[plan] = route
end
function E.RouteRecord(plan)
	local routes = store().routes
	return routes and routes[plan]
end
function E.InvalidatePlan(plan, everyone)
	if not plan then return end
	if everyone then
		for _, s in pairs(WowCompanionErrandsDB) do
			if type(s) == "table" and s.routes then s.routes[plan] = nil end
		end
	else
		E.SaveRoute(plan, nil)
	end
end

-- Read-only membership, character first. Edits and completions change the records
-- in place. Appends grow the total, and a deletion invalidates even if an append
-- restores the old count before the next read.
local combined, character, shared
function E.All()
	local mine, theirs = store().items, account().items
	if character == mine and shared == theirs and combined and #combined == #mine + #theirs then return combined end
	local out = {}
	for i, e in ipairs(mine) do out[i] = e end
	for i, e in ipairs(theirs) do out[#mine + i] = e end
	combined, character, shared = out, mine, theirs
	return out
end
function E.Delete(i)
	combined = nil
	local mine = store().items
	if i <= #mine then return table.remove(mine, i) end
	return table.remove(account().items, i - #mine)
end
function E.Insert(item)
	local db = WowCompanionErrandsDB
	db.next = (db.next or 1) + 1
	item.id = db.next - 1
	local list = item.everyone and account().items or store().items
	list[#list + 1] = item
	return item
end

-- the views' words for a place and a time, each its own colour
E.C_PLACE, E.C_TIME = "|cff8fc8ff", "|cffffd27a"
function E.MinutesText(seconds) return ("%d min"):format(math.max(1, math.floor(seconds / 60 + 0.5))) end

-- Completed history precedes the open itinerary. Authored ordinals never change.
local function stepOrder()
	local positions = {}
	for _, route in pairs(store().routes or {}) do
		for i, id in ipairs(route.sequence) do positions[id] = i end
	end
	return function(a, b)
		if a.doneAt ~= b.doneAt then return (a.doneAt or math.huge) < (b.doneAt or math.huge) end
		local x, y = positions[a.id] or a.step or 0, positions[b.id] or b.step or 0
		if x == y then return a.id < b.id end
		return x < y
	end
end
function E.List()
	local out, planAt, waits = {}, {}, {}
	for _, e in ipairs(E.All()) do
		if e.plan and e.after then waits[e.plan] = e.after end
		if not e.doneAt then
			out[#out + 1] = e
			if e.plan then planAt[e.plan] = math.min(planAt[e.plan] or e.id, e.id) end
		end
	end
	-- a plan's place: after everything it waits on that is still open
	local rank = {}
	local function placeOf(plan, seen)
		if rank[plan] then return rank[plan] end
		local r, before = planAt[plan] or 0, waits[plan]
		if before and planAt[before] and not seen[before] then
			seen[before] = true
			r = math.max(r, placeOf(before, seen) + 0.5)
		end
		rank[plan] = r
		return r
	end
	for plan in pairs(planAt) do placeOf(plan, { [plan] = true }) end
	for plan, r in pairs(rank) do planAt[plan] = r end
	local before = stepOrder()
	table.sort(out, function(a, b)
		if (a.plan ~= nil) ~= (b.plan ~= nil) then return a.plan ~= nil end
		if a.plan and b.plan then
			if a.plan ~= b.plan then return planAt[a.plan] < planAt[b.plan] end
			return before(a, b)
		end
		return a.added > b.added
	end)
	return out
end
function E.Plan(name)
	local steps = {}
	for _, e in ipairs(E.All()) do
		if e.plan == name then steps[#steps + 1] = e end
	end
	table.sort(steps, stepOrder())
	return steps
end
-- "Step 3 of 11": where an errand stands in its plan
function E.StepText(e)
	local list = E.Plan(e.plan)
	for i, x in ipairs(list) do
		if x == e then return ("Step %d of %d"):format(i, #list) end
	end
end
function E.Get(id)
	for _, e in ipairs(E.All()) do if e.id == id then return e end end
end
function E.Following()
	local id = WC.Aim.Key("errands")
	local e = id and E.Get(id)
	return e and e.plan
end

local onChanged
function E.OnChanged(fn) onChanged = fn end
-- Every change to the errands (added, removed, edited, done, their places found again, the plan
-- followed, the tracker shown or hidden) sends ERRANDS_CHANGED. Distance updates send ERRANDS_MEASURED.
function E.Changed()
	if onChanged then WC.Safely("errand pins", onChanged) end
	WC.Send("ERRANDS_CHANGED")
end
-- the tracker hidden or shown again, per character, through reloads
function E.SetTracker(shown)
	store().trackerHidden = not shown or nil
	E.Changed()
end
