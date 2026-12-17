-- Headless map-layer solver and shared map palette (LOOK, FusedColor, FusedEdgeColor,
-- fused density view resolution, and placeLayers for both BookMap and Provide/MapView).
local C = HarvestChecklist
local B, T, G = C.Book, C.Places, C.Grid
local Store, Fmt = C.BookStore, C.BookFormat
local keyOf, entryAtlas, ART = Fmt.keyOf, Fmt.entryAtlas, Fmt.ART
local pace, prepare = Store.pace, Store.prepare
local Layers = WC.Kept("HarvestChecklist/BookLayers")
C.BookLayers = Layers

-- What the maps draw over the art, one palette (tools/test_checklist_window.py holds each to a floor
-- so it cannot drift faint again). Colours are r, g, b, a.
local LOOK = {
	fog = { 0.02, 0.03, 0.06, 0.6 },       -- over unwalked ground
	area = { 0.8, 0.6, 0.32, 0.38 },        -- where a creature may stand (its row lit): inside
	areaEdge = { 0.96, 0.78, 0.46, 1 },     -- and its edge
	roam = { 0.84, 0.94, 1, 0.28 },         -- where a moving creature is Sure to be: pale ice
	roamEdge = { 0.75, 0.9, 1, 1 },         -- and its edge
	weak = { 0.84, 0.94, 1, 0.16 },         -- where it Weakly may be: fainter ice, no edge
	edge = 1.5,                             -- an edge's width, pixels
	heatLow = { 1, 0.72, 0.18, 0.5 },
	heatHigh = { 0.86, 0.08, 0.04, 0.85 },
	heatEmpty = { 0.55, 0.58, 0.62, 0.1 },
	heatFloor = 0.45,
	-- Relative pass rate controls hue. Location evidence has its own neutral contour.
	fusedLow = { 0.08, 0.56, 0.54, 0.24 },
	fusedMid = { 0.16, 0.78, 0.68, 0.46 },
	fusedHigh = { 0.98, 0.80, 0.24, 0.76 },
	fusedEdge = { 0.82, 0.84, 0.84, 0.78 },
	dimAlpha = 0.9,                         -- a pin not chosen
	dimSize = 13,                           -- its side (the chosen: the page's PIN)
	arrow = 22,                             -- the player's arrow's side
}
Layers.LOOK = LOOK

function Layers.FusedColor(q, maxQ, dim, cov)
	local t = (maxQ and maxQ > 1) and (q - 1) / (maxQ - 1) or 1
	t = math.sqrt(math.max(0, math.min(t, 1)))
	local a, b, u
	if t <= 0.5 then
		a, b, u = LOOK.fusedLow, LOOK.fusedMid, t * 2
	else
		a, b, u = LOOK.fusedMid, LOOK.fusedHigh, (t - 0.5) * 2
	end
	local r = a[1] + (b[1] - a[1]) * u
	local g = a[2] + (b[2] - a[2]) * u
	local bl = a[3] + (b[3] - a[3]) * u
	local al = (a[4] + (b[4] - a[4]) * u) * (cov or 4) / 4
	if dim then
		local lum = 0.299 * r + 0.587 * g + 0.114 * bl
		return lum, lum, lum, al * 0.5
	end
	return r, g, bl, al
end

function Layers.FusedEdgeColor(dim)
	local ed = LOOK.fusedEdge
	if dim then
		local lum = 0.299 * ed[1] + 0.587 * ed[2] + 0.114 * ed[3]
		return { lum, lum, lum, (ed[4] or 1) * 0.5 }
	end
	return ed
end

-- One published view per requesting surface (Book map or side panel). Surfaces showing
-- the same subject share the record and the worker slot.
Layers.views = Layers.views or {}
local views = Layers.views
local mapUpdate = Layers.mapUpdate
function Layers.onMapUpdate(fn)
	mapUpdate = fn
	Layers.mapUpdate = fn
end

local function cached(e, map)
	local pack, key, source = C.Fused.Lookup(e.npc, map)
	if not pack then return end
	local facts = C.Facts and C.Facts()
	for _, rec in pairs(views) do
		if rec.pack == pack and rec.key == key and rec.facts == facts then return rec, pack, key, source, facts end
	end
	return nil, pack, key, source, facts
end

function Layers.peekFused(e, map)
	local rec = cached(e, map)
	return rec and rec.view
end

function Layers.resolveFused(e, map, asker)
	local rec, pack, key, source, facts = cached(e, map)
	if not pack then return end
	local npc = e.npc
	-- Appends extend the next pass. Only a source replacement retires a worker.
	local rev = T.EvidenceRev(facts, npc, map)
	local samples = facts and facts.passCount[map]
	local dim = source == "shipped" and not T.HasLiveEvidence(facts, map, npc) and (e.unseen or not (e.maps and e.maps[map]))
	if rec and rec.rev == rev and (not samples or not rec.view or rec.view.cursor == samples) then
		views[asker or false] = rec
		return rec.view, dim, false
	end
	local slot = "fused:" .. key
	local j = Store.want(asker, slot, 0, function()
		local fp = rec and rec.entry or C.Fused.Get(npc, map, pace)
		local old = rec and rec.view
		local prior = old or fp and Store.checkpoint.resume(key, fp, facts, samples)
		local view = fp and C.Fused.MergeLive(fp, facts, map, C.Map(map), pace, prior)
		local changed = not old or not view or view.paint ~= old.paint or view.outline ~= old.outline
		if changed and view then
			if view.shape then G.ShapeBox(view.shape) end
			if view.outline and (not old or view.outline ~= old.outline) then
				G.ShapeBox(view.outline)
				G.Outline(view.outline, pace)
			end
		end
		pace()
		local published = { pack = pack, key = key, facts = facts, rev = view and view.rev or rev, entry = fp, view = view }
		return function(askers)
			local nextPass = published.rev ~= T.EvidenceRev(facts, npc, map) or view and view.cursor < (facts.passCount[map] or 0)
			local accepted = old or T.EvidenceRev(facts, npc, map) == rev
			if accepted then
				if next(askers) then
					for surface in pairs(askers) do views[surface] = published end
				else
					views[false] = published
				end
				if view and (not prior or prior.cursor ~= view.cursor) then
					Store.checkpoint.passesFor(key, fp, view, facts, map)
				end
				if changed then Store.countPatch() end
			end
			if askers.map and mapUpdate then
				if mapUpdate(old, view, changed, nextPass, accepted) == false then
					return false
				end
			end
			return changed and accepted
		end
	end, facts, pack, function() return C.Facts() == facts and C.Fused.Lookup(npc, map) == pack end)
	j.live = rec ~= nil
	return rec and rec.view, dim, true
end

-- A patrol can have stationary siblings. The personal solve supplies
-- those pins while the packed reducer owns the moving ground.
function Layers.usesFused(sub)
	local p = sub and sub.placed
	return p and (p.packed or p.moved and sub.e and C.Fused.Header(sub.e.npc, sub.map))
end

-- Compare the actual pin stream when layers.pinCount is active; otherwise append fresh pins.
local function addPin(layers, p, e, atlas, lit, other)
	local kind = layers.reference and "reference" or "spot"
	if layers.pinCount ~= nil then
		layers.pinCount = layers.pinCount + 1
		local old = layers.marks[layers.pinCount]
		if old and old.x == p.x and old.y == p.y and old.e == e and old.atlas == atlas and old.lit == lit and old.other == other and old.locationKind == kind then return end
		layers.laid = nil
		layers.marks[layers.pinCount] = { x = p.x, y = p.y, e = e, atlas = atlas, lit = lit, other = other, locationKind = kind }
	else
		layers.marks[#layers.marks + 1] = { x = p.x, y = p.y, e = e, atlas = atlas, lit = lit, other = other, locationKind = kind }
	end
end
Layers.addPin = addPin

function Layers.subjectOf(sub)
	return sub and not (sub.placed and sub.placed.reference) and sub.e and keyOf(sub.e) .. ":" .. sub.map or nil
end

-- The panel and Book share the same marks and layers. Callers own their asker's subject via Store.asking.
function Layers.placeLayers(sub, layers, asker, heat)
	local placed = sub.placed
	layers.shapes, layers.heatKey, layers.drawn, layers.weak, layers.one, layers.waiting, layers.placed = {}, nil, nil, nil, nil, nil, nil
	layers.fused, layers.fusedDim, layers.fusedEdge = nil, nil, nil
	layers.reference = placed and placed.reference or nil
	layers.thing = Layers.subjectOf(sub)
	if layers.reference then
		for _, p in ipairs(placed.spots) do addPin(layers, p, nil, nil, true, true) end
		return
	end
	if placed and placed.observations then
		if not placed.drawn and sub.e then
			local geom, waiting = Store.geometryOf(sub.e, sub.map, asker)
			if geom and geom.drawn then placed = geom else layers.waiting = waiting or true end
		end
		if placed.drawn then
			layers.placed = placed
			layers.drawn = placed.drawn
			layers.shapes[1] = { shape = placed.drawn, fill = LOOK.area, edge = LOOK.areaEdge }
		end
	elseif Layers.usesFused(sub) then
		layers.placed = placed
		for _, p in ipairs(placed.spots) do addPin(layers, p, sub.e, entryAtlas(sub.e), true, placed.claimed) end
		local view, dim, merging = Layers.resolveFused(sub.e, sub.map, asker)
		layers.waiting = merging or nil
		if view then
			layers.fused, layers.fusedDim = view, dim
			layers.fusedEdge = Layers.FusedEdgeColor(dim)
			layers.drawn = view.outline or view.shape
		end
		return
	elseif placed and sub.e and #placed.spots > 0 and not placed.moved and #placed.areas == 0 then
		layers.placed = placed
		for _, p in ipairs(placed.spots) do addPin(layers, p, sub.e, entryAtlas(sub.e), true, placed.claimed) end
		return
	else
		if placed and sub.e and placed.drawn == nil then
			local geom, waiting = Store.geometryOf(sub.e, sub.map, asker)
			if geom then
				placed = geom
			elseif waiting then
				layers.waiting = true
				for _, p in ipairs(placed.spots) do addPin(layers, p, sub.e, entryAtlas(sub.e), true, placed.claimed) end
				return
			elseif not C.Map(sub.map) then
				return
			end
			if placed.reference then
				layers.reference = true
				for _, p in ipairs(placed.spots) do addPin(layers, p, nil, nil, true, true) end
				return
			end
			if not placed.moved and #placed.areas == 0 then
				layers.placed = placed
				for _, p in ipairs(placed.spots) do addPin(layers, p, sub.e, entryAtlas(sub.e), true, placed.claimed) end
				return
			end
		end
		layers.placed = placed
		if placed then
			if placed.drawn == nil then prepare(placed) end -- one not from the solver (the Map's ground, or post-tiers geometry)
			layers.drawn = B.Drawn(placed)
			local one = sub.e and Store.extentFor(sub, placed, asker)
			layers.waiting = Store.walksUnknown(placed) or (sub.e and placed.extent == nil)
			Store.tiersFor(sub.e, sub.map, placed, asker)
			layers.one = one or nil
			if placed.weak then layers.weak = placed.weak end
			if one then
				local f, ed = LOOK.area, LOOK.areaEdge
				local half = placed.claimed and 0.5 or 1
				-- the heat carries the inside when on: the fill steps back so its amber and red read
				local fa = (f[4] or 1) * half * (heat and 1 / 3 or 1)
				layers.shapes[#layers.shapes + 1] = { shape = one.shape, fill = { f[1], f[2], f[3], fa }, edge = { ed[1], ed[2], ed[3], (ed[4] or 1) * half } }
			elseif not sub.e and placed.apart then
				layers.shapes[1] = { shape = placed.apart, fill = LOOK.area, edge = LOOK.areaEdge }
			end
		end
		if placed and not sub.e then
			for _, p in ipairs(placed.spots) do addPin(layers, p, nil, sub.atlas or ART.quest, true) end
		end
		if placed and sub.e then
			for _, p in ipairs(placed.spots) do addPin(layers, p, sub.e, entryAtlas(sub.e), true, placed.claimed) end
		end
		if placed and sub.e and sub.e.npc then layers.heatKey = { npc = sub.e.npc, map = sub.map } end
	end
	for i, layer in ipairs(layers.shapes) do
		local shape = layer.shape
		if not shape.fill then
			layers.waiting = true
			Store.want(asker, "fill:" .. tostring(layers.thing) .. ":" .. i, Store.RANK.extent,
				function() G.Fill(shape, pace) end, shape)
		end
	end
end
