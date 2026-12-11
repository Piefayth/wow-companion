-- Compendium live steering guide & Crown overlay (GD).
local C = HarvestChecklist
local Src = C.Sources
if not (Src.Companion() and Src.Companion().AddTab) then return end

local bs = C.BookState
local B, T, G, R = C.Book, C.Places, C.Grid, C.Game
local FX, UI, nav = bs.FX, bs.UI, bs.nav
local keyOf, placeOf, best, nameOf, player = bs.keyOf, bs.placeOf, bs.best, bs.nameOf, bs.player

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
local GD = bs.GD or { frame = CreateFrame("Frame") }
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
	bs.asking("guide", nil)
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
		bs.asking("guide", nil)
		GD.frame:SetScript("OnUpdate", nil)
		GD.frame:UnregisterAllEvents()
		return
	end
	-- a moving creature's tiers, once made (UI.tiersFor), its places beside its own
	bs.asking("guide", g.key)
	if g.placed and g.placed.moved and not g.tiersIn and UI.tiersFor(g.e, g.map, g.placed, "guide") then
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

function GD.intent()
	local ent = nav:Top()
	local g = ent.place.kind == "map" and UI.mapGround
	local r = not g and bs.subjectRow()
	local key = g and ("ground:%d:%d"):format(ent.place.map, g.cell) or r and keyOf(r.e)
	if key then return key, WC.Aim.Holds("compendium", key), r, g end
end
function GD.label()
	local key, held, r, g = GD.intent()
	if key and WC.Aim.Can() and (held or g or #GD.places(r.placed or placeOf(r.e, r.map)) > 0) then
		return held and "Stop guiding" or "Guide me", key, held
	end
end
function GD.toggle()
	local key, held, r, g = GD.intent()
	if not key then return end
	if held then GD.stop() else
		GD.start(r or { key = key, map = nav:Top().place.map, cell = g.cell, x = g.x, y = g.y, name = "Ground never walked" })
	end
end


bs.GD = GD
