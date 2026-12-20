local C = HarvestChecklist
local Store = C.BookStore
local E, laid, UI = WowCompanionCompendium.BookMap.E, WowCompanionCompendium.BookMap.laid, WowCompanionCompendium.BookUI
-- every map view a list draws (Nearby's and To do's previews, each row chosen in turn): no
-- pin of a thing that moves, in the set's pins or the chosen thing's; and the panel's drawing of a mover's
-- place (Provide's compendium.map) its ground alone. The problems, and how many movers were seen chosen
VIEWS = function()
	local problems, movers = {}, 0
	local function problem(...) problems[#problems + 1] = string.format(...) end
	local function check(where)
		local sub = E.sub
		if not sub then return end
		local moving = {}
		for _, it in ipairs(sub.set or {}) do
			if it.e and it.placed and it.placed.moved then moving[it.e] = true end
		end
		if sub.e and sub.placed and sub.placed.moved then
			moving[sub.e] = true
			movers = movers + 1
		end
		for _, k in ipairs(E.marks or {}) do
			if k.e and moving[k.e] then return problem("%s: a pin of a thing that moves", where) end
		end
	end
	for i, mode in ipairs(WowCompanionCompendium.BookModes) do
		if mode.set == "nearby" or mode.set == "todo" then
			WowCompanionCompendium.BookMode(i)
			SETTLE(1 / 60, 120, true)
			for k = 1, #WowCompanionCompendium.BookList.stops() do
				WowCompanionCompendium.BookList.choose(k)
				SETTLE(1 / 60, 120, true)
				check(("%s %s, row %d"):format(mode.set, tostring(mode.filter), k))
			end
		end
	end
	-- the panel's map of creature 7 (Provide's compendium.map, the same layers as the Compendium's): its
	-- ground, no pin
	local view
	for _ = 1, LIMIT_PANEL do
		view = PROVIDED.compendium.map("npc", 7, MAP)
		if not view.loading then break end
		TICK(1 / 60, true)
	end
	if view.loading then problem("the panel's map of creature 7 still working after %d frames", LIMIT_PANEL)
	elseif #view.areas == 0 then problem("the panel's map: creature 7's ground not drawn")
	elseif #view.marks > 0 then problem("the panel's map: %d pins of a thing that moves", #view.marks) end
	return problems, movers
end
-- the page of key opened (the heat map on), frames until what it should draw is drawn or limit: the
-- frames each took, and the problems
local function watch(key, hasShape, hasHeat, limit, reloaded, within)
	local out = { problems = {} }
	local function problem(...) out.problems[#out.problems + 1] = string.format(...) end
	WowCompanionCompendium.BookMap.setHeat(true)
	WowCompanionCompendium.BookUI.push(C.BookPlaces.thing(key))
	local ones = setmetatable({}, { __mode = "k" })
	local answered, silent
	for i = 1, limit do
		TICK(1 / 60, true)
		if E.one then ones[E.one.shape] = true end
		local shape, heat, other = false, false, false
		for _, l in ipairs(laid.pool) do
			if l.on and l.kind == "fill" then
				if ones[l.key] then shape = true else other = true end
			elseif l.on and l.kind == "heat" then heat = true end
		end
		if other then problem("%s, frame %d: another look's inside drawn (areas or tiers), not the shape", key, i) end
		for _, k in ipairs(E.marks or {}) do
			if k.other and E.sub and k.e == E.sub.e then problem("%s, frame %d: a star drawn (a kill or others' record)", key, i) break end
		end
		if E.sub and E.sub.placed and not answered then
			answered = i
			-- the place restored as the last session left it: its shape and where it walks kept with it, and
			-- its heat map's view (laid from it at once, made again behind it from the occupancy)
			for slot in pairs(reloaded and Store.jobs or {}) do
				if slot:find("^extent:") or slot:find("^tiers:") then problem("%s after a reload: %s worked out again", key, slot) end
			end
			if reloaded and hasHeat and type((E.placed or E.sub.placed).heat) ~= "table" then problem("%s after a reload: its heat map not kept with its place", key) end
		end
		local bar = UI.header and UI.header.progress
		local working = bar and bar:IsShown() and not bar.ending
		local part = answered and (hasShape and not shape and "shape" or hasHeat and not heat and "heat") or nil
		if part and not working and silent then problem("%s, frame %d: its %s not drawn and the header bar says nothing", key, i, part) end
		silent = part and not working
		local f = working and assert(bar.value, "shown progress has no value") or nil
		if f and out.was and f < out.was then problem("%s, frame %d: the bar went back from %.2f to %.2f", key, i, out.was, f) end
		out.was = f
		if working and bar.words and bar.words:find("^Working out where it walks") then
			local w = out.walks or { from = f, frames = 0, still = 0, run = 0 }
			out.walks = w
			w.frames, w.to = w.frames + 1, f
			if w.last == f then w.run = w.run + 1 else w.run = 0 end
			w.last, w.still = f, math.max(w.still, w.run)
		end
		if shape and not out.shape then out.shape = i end
		if heat and not out.heat then out.heat = i end
		if answered and (out.shape or not hasShape) and (out.heat or not hasHeat) and not working and not next(Store.jobs) then break end
		if i == limit then problem("%s: map did not settle within %d frames", key, limit) end
	end
	out.answered = answered
	local w = out.walks
	if w and w.frames > 1 then
		out.walkFrames, out.walkStill = w.frames, w.still
		if not (w.to > w.from) then problem("%s: the bar stood at %.2f all the %d frames it worked out where it walks", key, w.from, w.frames) end
		if 2 * w.still > w.frames then problem("%s: the bar stood still %d of the %d frames it worked out where it walks", key, w.still, w.frames) end
	end
	if hasShape and not out.shape then problem("%s: no shape drawn in %d frames", key, limit) end
	if hasHeat and not out.heat then problem("%s: no heat drawn in %d frames", key, limit) end
	if reloaded and answered then
		if out.shape and out.shape > answered + within.shape then problem("%s after a reload: its shape drawn %d frames after its place answered", key, out.shape - answered) end
		if out.heat and out.heat > answered + within.heat then problem("%s after a reload: its heat drawn %d frames after its place answered", key, out.heat - answered) end
	end
	WowCompanionCompendium.BookUI.pop()
	TICK(1 / 60, true)
	return out
end
for _,case in ipairs({{"npc:4",true,true},{"npc:7",true,false},{"npc:8",false,false}}) do
    local out=watch(case[1],case[2],case[3],LIMIT_PANEL,RELOADED,{shape=22,heat=55})
    assert(not next(out.problems),table.concat(out.problems,"\n"))
end
local bad,movers=VIEWS()
assert(not next(bad) and movers>0,table.concat(bad,"\n"))
