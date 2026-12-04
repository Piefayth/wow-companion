"""The real journal through the real Compendium tab, on this PC only (the developers'; never run
by the agents, never committed data): the PC's copies of Harvest's closed chunks
(%LOCALAPPDATA%\\wow-companion\\harvest\\<install>\\<n>.txt, src/harvest.rs) read by the real
Harvest_Checklist on tools/test_checklist_window.py's stand-in of the game's frames, the tab
opened and walked as a player would, standing on each map named. Prints counts only, and fails
on what the critique's fourth round found by this replay (2026-12-04), which the planted and
random worlds could not show:
  - the tab opened before the journal is read (the Compendium opened before Explore in a
    session), and again with it read: every view lists, none says "finding" for good
  - cross on the biggest zone of the Zones door (Creatures) and down at once: the same
  - each view's rows here in the order of the distance each row says (one distance for both),
    inside each labelled run
  - every entry the journal holds reachable: here, or in a zone of the Zones door under the same
    filter (each zone entered; "Place not recorded" holds those with no map); To do's under
    Everything
  - the tab's work in a frame (its solving and drawing, on the stand-in's frames): the longest,
    and how many frames passed 8 ms
  - (the fifth round) every creature a window of which was recorded is a spot on that map, unless
    it moved while watched
  - (the sixth round) no entry is on a continent where the game names a zone at its point (the
    stand-in names one for every point of Kalimdor and the Eastern Kingdoms); after a walk of a
    few yards, every row here says the distance of where the player now stands; the tab's work at
    a player's pace (a walk, 60 frames a second) apart from the harness's own

    python -I tools/book_replay.py [uiMapID x y ...] [--character ID]   (needs `pip install lupa`)

Each map is stood on at x, y (0-1 of the map; default Orgrimmar 1454 at 0.5, 0.6). The character
is the one with the most sessions in the journal unless named. Map sizes are the stand-in's
(Orgrimmar's approximate, others 5000 by 3333 yd): yards and pixels are indicative, counts exact.
"""
import collections
import glob
import multiprocessing
import os
import re
import sys
import time

from lupa import lua51

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import test_checklist_window as tcw  # noqa: E402 (the stand-in of the game's frames)

ROOT = os.path.join(HERE, "..")

SETUP = r"""
local SIZES = { [1454] = { 1402, 935 }, [1411] = { 5287, 3525 }, [1413] = { 10133, 6756 } }
C_Map.GetMapWorldSize = function(map) local s = SIZES[map] if s then return s[1], s[2] end if map > 0 then return 5000, 3333 end return 0, 0 end
local CONTINENT = { [1414] = 1411, [1415] = 1413 } -- Kalimdor, the Eastern Kingdoms: the zone the stand-in names at every point
C_Map.GetMapInfo = function(map)
	if CONTINENT[map] then return { mapID = map, name = "Continent" .. map, mapType = 2, parentMapID = 947 } end
	if map > 0 then return { mapID = map, name = "Zone" .. map, mapType = 3, parentMapID = -1 } end
end
C_Map.GetMapArtLayers = function() return { { layerWidth = 1002, layerHeight = 668, tileWidth = 256, tileHeight = 256, minScale = 1, maxScale = 1 } } end
C_Map.GetPlayerMapPosition = function(map) if map == MAP then return { x = PX, y = PY } end end
C_Map.GetMapInfoAtPosition = function(map) return C_Map.GetMapInfo(CONTINENT[map] or map) end
C_Map.GetMapRectOnMap = function() return 0, 1, 0, 1 end
C_Map.GetMapChildrenInfo = function() return {} end
debugprofilestop = function() return CLOCK() * 1000 end
C_QuestLog.GetTitleForQuestID = function(q) return "Quest " .. q end
C_QuestLog.ReadyForTurnIn = function() return false end
C_QuestLog.IsOnQuest = function() return false end
C_Item.GetItemNameByID = function(id) return "Item " .. id end
"""

DRIVE = r"""
local C, B, T = HarvestChecklist, HarvestChecklist.Book, HarvestChecklist.QuestionRules
local out, bad = {}, {}
local function say(...) out[#out + 1] = string.format(...) end
local function wrong(...) bad[#bad + 1] = string.format(...) end
local page0 = CreateFrame("Frame")
page0.shown = false
TAB.build(page0)
local page = CreateFrame("Frame")
page.shown = false
TABS[2].build(page)
C.BookScroll.w = 226
BUILT = true
-- the tab's own work in each frame (its solving and drawing, on the stand-in's frames), timed
local ticks, slow, longest = 0, 0, 0
local tick = page.scripts.OnUpdate
page.scripts.OnUpdate = function(...)
	local t = CLOCK()
	tick(...)
	local ms = (CLOCK() - t) * 1000
	ticks = ticks + 1
	if ms > 8 then slow = slow + 1 end
	if ms > longest then longest = ms end
end
local detail = page.pad.spot
detail.w, detail.h = 470, 398
-- a frame: every OnUpdate, then the timers due. The frames with an OnUpdate are found again only
-- when frames were made (the stand-in keeps thousands, a pin or row each: walking them all every
-- frame made a replay minutes long)
local updaters, scanned = {}, -1
local function frames(n, dt)
	for _ = 1, n do
		if #FRAMES ~= scanned then
			updaters, scanned = {}, #FRAMES
			for _, f in ipairs(FRAMES) do
				if f.scripts.OnUpdate then updaters[#updaters + 1] = f end
			end
			-- the map's ease sets its OnUpdate only while it moves
			local ease = HarvestChecklist.BookEase and HarvestChecklist.BookEase.frame
			if ease and not ease.scripts.OnUpdate then updaters[#updaters + 1] = ease end
		end
		for _, f in ipairs(updaters) do
			local u = f.scripts.OnUpdate
			if u and f == (HarvestChecklist.BookEase and HarvestChecklist.BookEase.frame) then
				-- the map's ease, timed apart (its frames are the page's too)
				local t = CLOCK()
				u(f, dt or 0.6)
				local ms = (CLOCK() - t) * 1000
				EASES, EASE_MS = (EASES or 0) + 1, math.max(EASE_MS or 0, ms)
			elseif u then u(f, dt or 0.6) end
		end
		local due = TIMERS
		TIMERS = {}
		for _, fn in ipairs(due) do fn() end
	end
end
local function inBook(f)
	local up = f
	while up do
		if up == page then return true end
		up = rawget(up, "parent")
	end
end
local function rows()
	local o = {}
	for _, f in ipairs(FRAMES) do
		local e = rawget(f, "entry")
		if f.shown and type(e) == "table" and (e.e or e.zone or e.section or e.none) and inBook(f) then o[#o + 1] = f end
	end
	return o
end
-- frames until the list is no longer finding (and the journal read): how many, -1 for never
local function settle(limit)
	for i = 1, limit or 4000 do
		if C.Ready() and not C.BookFinding() then return i end
		frames(1)
	end
	return -1
end
WINDOW = {}
page.shown = true
if PREREAD then
	C.Read()
	for _ = 1, 6000 do if C.Ready() then break end frames(1) end
end
local t0 = CLOCK()
page.scripts.OnShow(page)
say("%s: the first draw %.1f ms", TAG, (CLOCK() - t0) * 1000)
-- a view's rows drawn in the frame its places are all found (the critique's fifth round: at the
-- next half second, 31 frames after), at a player's pace of frames (60 a second). A wait is said
-- in the list's head (BookTab's L.W: the journal, the search, the places) over its bar
local WAITS = { "Reading your journal", "Building the search", "Finding where things stand" }
local function finding()
	for _, f in ipairs(FRAMES) do
		if f.shown and type(f.text) == "string" and inBook(f) then
			for _, w in ipairs(WAITS) do
				if f.text:find(w, 1, true) then return w end
			end
		end
	end
end
-- the journal read at the first open of a session, at that pace (the checklist's reader, shared
-- with Explore: a slice of each frame)
-- (the player, 2026-12-04: "the loading process providing no feedback hurts"): the wait says what
-- it waits on and how far it is, its bar never going back; a fight of half a second at the 50th
-- frame holds the read (never in a fight), and the read's cost is its own load log's
local reading, readAt, backwards, said, lastDone = 0, CLOCK(), 0, {}, -1
local fighting = InCombatLockdown
while not C.Ready() and reading < 20000 do
	if reading == 50 then InCombatLockdown = function() return true end end
	if reading == 80 then InCombatLockdown = fighting end
	frames(1, 1 / 60)
	reading = reading + 1
	local words, d = C.BookWait()
	if words == "Reading your journal" then
		if d < lastDone then backwards = backwards + 1 end
		lastDone = d
	end
	local w = finding()
	if w then said[w] = (said[w] or 0) + 1 end
end
InCombatLockdown = fighting
if reading > 0 then
	local log = C.LoadLog.read
	say("  the journal read in %d frames (%.1f s at 60 a second), %d of them held by a fight; %d chunks, %.0f KB, %.0f ms of its own work in %d frames",
		reading, reading / 60, log.fight, log.chunks, log.bytes / 1024, log.work, log.frames)
	say("  while it read, the head said: %s", (function()
		local o = {}
		for w, n in pairs(said) do o[#o + 1] = ("%q %d frames"):format(w, n) end
		return #o > 0 and table.concat(o, ", ") or "nothing of a wait"
	end)())
	if backwards > 0 then wrong("%s: the journal's bar went back %d times", TAG, backwards) end
	if log.fight ~= 30 then wrong("%s: a fight of 30 frames held the read %d frames", TAG, log.fight) end
	if not said["Reading your journal"] then wrong("%s: the tab, open as the journal was read, never said so", TAG) end
	-- then the places of the list open (Nearby, the first door): frames until it lists
	local after, on = 0, nil
	for _ = 1, 4000 do
		local w = finding()
		if not w then break end
		on, after = w, after + 1
		frames(1, 1 / 60)
	end
	say("  then %d frames (%.2f s) until the open list listed%s", after, after / 60, on and (", saying %q"):format(on) or "")
end
local lag = 0
for i = 1, #C.BookModes do
	C.BookMode(i)
	local n = 0
	for _ = 1, 4000 do
		frames(1, 1 / 60)
		if not C.BookFinding() then break end
	end
	while finding() and n < 60 do
		frames(1, 1 / 60)
		n = n + 1
	end
	if n > lag then lag = n end
end
say("  frames from a view's places found to its rows drawn: at most %d", lag)
if lag > 1 then wrong("%s: a view's rows came %d frames after its places were found", TAG, lag) end
local n = settle(8000)
if n < 0 then wrong("%s: still finding after 8000 frames", TAG) end
frames(3)
local map, px, py = MAP, PX * C.Map(MAP).w, PY * C.Map(MAP).h
local creatureMode, zonesMode
for v = 1, #C.BookModes do
	if C.BookModes[v].filter == "creature" and C.BookModes[v].door == 2 then creatureMode = v end
	if C.BookModes[v].door == 4 then zonesMode = v end
end
-- every entry key a zone of the Zones door holds under filter f: each zone entered, circle back
local function zonesReach(f)
	C.BookModes[zonesMode].filter = f
	C.BookMode(zonesMode)
	frames(1)
	settle()
	local zoneRows, got = {}, {}
	for _, z in ipairs(rows()) do zoneRows[#zoneRows + 1] = z.entry.key end
	for _, key in ipairs(zoneRows) do
		for _, z in ipairs(rows()) do
			if z.entry.key == key then
				SELECT(z)
				z.scripts.OnClick(z, "LeftButton")
				frames(1)
				settle()
				for _, g in ipairs(rows()) do
					local e = g.entry.e
					if e then got[(e.npc and "npc:" .. e.npc) or "object:" .. e.object] = true end
				end
				if page.pad.circle then page.pad.circle() end
				frames(1)
				break
			end
		end
	end
	C.BookModes[zonesMode].filter = "all"
	return got
end
local elsewhere = {}
for v = 1, #C.BookModes do
	C.BookMode(v)
	local k = { key = C.BookList() }
	frames(1)
	if settle() < 0 then wrong("%s, %s: still finding", TAG, k.key) end
	frames(2)
	-- the rows here: in the order of the distance each says (B.Place's), each labelled run (a To
	-- do section, a giver's state) restarting it
	local here, disorder, last, unknown, run = 0, 0, nil, false, nil
	for _, f in ipairs(rows()) do
		local r = f.entry
		if r.zone or r.none then break end
		local k2 = r.todo or (k.key == "giver" and r.e and ((r.ready and 1) or (r.offered and 2) or (r.e.read and 3) or 4)) or 0
		if k2 ~= run then last, unknown, run = nil, false, k2 end
		if r.e then
			here = here + 1
			local _, near = B.Place(r.placed, px, py)
			if near == nil then
				unknown = true
			else
				if unknown or (last and near < last - 1e-6) then disorder = disorder + 1 end
				last = near
			end
		end
	end
	-- every entry reachable: here, or in a zone of the Zones door under the same filter (To do's:
	-- those with an item the journal alone decides, under Everything)
	local want = {}
	local todoFilter = C.BookModes[v].todo
	for _, t in ipairs({ C.BookFacts().npcs, C.BookFacts().objects }) do
		for _, e in pairs(t) do
			local todo = false
			for _, t2 in ipairs(k.key == "todo" and B.Todo(e, nil, nil, nil) or {}) do
				if todoFilter == "all" or t2.key == todoFilter then todo = true end
			end
			if C.BookHolds(e) and (k.key ~= "todo" or todo) then
				want[(e.npc and "npc:" .. e.npc) or "object:" .. e.object] = true
			end
		end
	end
	local reached, nwant, missing = {}, 0, 0
	for _, f in ipairs(rows()) do
		local e = f.entry.e
		if e then reached[(e.npc and "npc:" .. e.npc) or "object:" .. e.object] = true end
	end
	if k.key ~= "find" and k.key ~= "zones" then
		local filter = k.key == "todo" and "all" or k.key
		elsewhere[filter] = elsewhere[filter] or zonesReach(filter)
		for key in pairs(elsewhere[filter]) do reached[key] = true end
		C.BookMode(v)
		frames(1)
		settle()
	end
	for key in pairs(want) do
		nwant = nwant + 1
		if not reached[key] then missing = missing + 1 end
	end
	if k.key == "find" then
		say("  find     (its words match: each entry's name searched for, below)")
	elseif k.key == "zones" then
		say("  zones    %4d zones (each entered for the reach of the lists above)", #rows())
	else
		say("  %-8s %4d here, %4d in all, %d out of the order their words say, %d unreachable", k.key, here, nwant, disorder, missing)
	end
	if disorder > 0 then wrong("%s, %s: %d rows out of the order of the distance they say", TAG, k.key, disorder) end
	-- (Find reaches each by its name: below)
	if missing > 0 and k.key ~= "find" and k.key ~= "zones" then wrong("%s, %s: %d of %d entries reachable nowhere", TAG, k.key, missing, nwant) end
end
-- the Zones door under Creatures: the biggest zone entered, and down at once
C.BookModes[zonesMode].filter = "creature"
C.BookMode(zonesMode)
frames(1)
settle()
local biggest
for _, f in ipairs(rows()) do
	local r = f.entry
	if r.zone and r.list and (not biggest or #r.list > #biggest.entry.list) then biggest = f end
end
if biggest then
	local n = #biggest.entry.list
	SELECT(biggest)
	biggest.scripts.OnClick(biggest, "LeftButton")
	local rs = rows()
	if rs[2] then SELECT(rs[2]) end
	local s = settle()
	say("  a zone of %d things entered and stepped down at once: settled in %d frames", n, s)
	if s < 0 then wrong("%s: still finding after a zone was entered and stepped down at once", TAG) end
	if page.pad.circle then page.pad.circle() end
end
C.BookModes[zonesMode].filter = "all"
-- a record that changes nothing a row says draws nothing (the critique's fifth round: 96% of the
-- list's draws in a town changed nothing): each listed creature here seen again as it was last
-- read, the player still, two seconds of frames
C.BookMode(creatureMode)
frames(2)
settle()
frames(40, 1 / 60)
local again, n0 = 0, C.BookDraws
for _, f in ipairs(rows()) do
	local e = f.entry.e
	if e and e.npc and again < 40 then
		again = again + 1
		HARVEST_ON({ kind = "unit", via = "mouse", npc = e.npc, level = e.level and e.level.hi, class = e.class, reaction = e.reaction,
			them = e.them, attack = e.attack, map = MAP, x = PX * 1000, y = PY * 1000 })
	end
end
frames(120, 1 / 60)
local drawn = C.BookDraws - n0
say("  %d listed creatures seen again as they were: %d draws of the list", again, drawn)
if drawn > 0 then wrong("%s: %d draws of the list for records that change no row", TAG, drawn) end
-- a crowd while the tab is hidden (the player, 2026-12-04: "sometimes a screen will say reading
-- journal when I kinda expected it to be loaded already"): every listed creature here seen again,
-- each record making its place stale, then the tab opened on a fresh look: how long it waits, and
-- on what (once its places were solved again only a slice each half-second tick)
local crowd = {}
for _, f in ipairs(rows()) do
	local e = f.entry.e
	if e and e.npc then crowd[#crowd + 1] = e end
end
page.shown = false
page.scripts.OnHide(page)
for _, e in ipairs(crowd) do
	HARVEST_ON({ kind = "unit", via = "plate", npc = e.npc, level = e.level and e.level.hi, class = e.class, reaction = e.reaction,
		them = e.them, attack = e.attack, map = MAP, x = PX * 1000 + 2, y = PY * 1000 })
end
frames(10, 1 / 60)
page.shown = true
page.scripts.OnShow(page)
local todoMode
for v = 1, #C.BookModes do if C.BookModes[v].door == 3 and C.BookModes[v].todo == "all" then todoMode = v end end
C.BookMode(todoMode or creatureMode)
local waited, on, barBack, last = 0, nil, 0, -1
for _ = 1, 4000 do
	frames(1, 1 / 60)
	local w = finding()
	if not w then break end
	on, waited = w, waited + 1
	local _, d = C.BookWait()
	if d < last then barBack = barBack + 1 end
	last = d
end
say("  %d creatures here seen again while the tab was hidden, then a fresh look: %d frames waiting (%.2f s at 60 a second)%s",
	#crowd, waited, waited / 60, on and (", on %q"):format(on) or "")
if waited > 120 then wrong("%s: a fresh look after a crowd waited %d frames", TAG, waited) end
if barBack > 0 then wrong("%s: the places' bar went back %d times", TAG, barBack) end
C.BookMode(creatureMode)
frames(2)
settle()
-- a walk of a few yards, at a player's pace: every row here then says the distance from where the
-- player stands (the critique's sixth round: a 10 yd step was waited for, a row said "7 yd" beside
-- a head saying "0 yd away"), and the tab's work in those frames
local m1 = C.Map(MAP)
frames(40, 1 / 60)
local t0, s0, l0 = ticks, slow, longest
slow, longest = 0, 0
local x1 = PX
for i = 1, 9 do
	PX = x1 + i / m1.w
	frames(10, 1 / 60)
end
frames(40, 1 / 60)
local stale = 0
local hx, hy = PX * m1.w, PY * m1.h
for _, f in ipairs(rows()) do
	local r = f.entry
	if r.zone or r.none then break end
	if r.e and r.placed and not r.pending then
		local k, near = B.Place(r.placed, hx, hy)
		local said = tonumber((r.line or ""):match("^(%d+) yd"))
		if k == "spot" and near and said and said ~= math.floor(near + 0.5) then stale = stale + 1 end
	end
end
say("  after a 9 yd walk: %d rows here saying another distance than the player's place gives", stale)
if stale > 0 then wrong("%s: %d rows' distances stale after a 9 yd walk", TAG, stale) end
say("  the tab's work at a player's pace (%d frames walking): %d over 8 ms, the longest %.1f ms", ticks - t0, slow, longest)
say("  the map's ease: %d frames of it in all, the longest %.2f ms", EASES or 0, EASE_MS or 0)
if (EASE_MS or 0) > 8 then wrong("%s: a frame of the map's ease took %.1f ms", TAG, EASE_MS) end
slow, longest = s0 + slow, math.max(l0, longest)
PX = x1
frames(40, 1 / 60)
-- no entry on a continent where the game names a zone at its point
local onContinent = 0
for _, t in pairs({ C.BookFacts().npcs, C.BookFacts().objects }) do
	for _, e in pairs(t) do
		if e.maps[1414] or e.maps[1415] then onContinent = onContinent + 1 end
	end
end
say("  entries on a continent where a zone was named: %d", onContinent)
if onContinent > 0 then wrong("%s: %d entries on a continent", TAG, onContinent) end
-- a walk of 400 yd with the window focused (a thumb on the list, the cursor on a row, not in the
-- details): the order follows the player (the critique's fifth round: held for the whole look,
-- 43 of 95 rows out of the order their words said)
local m0 = C.Map(MAP)
local sx, sy = PX, PY
for i = 1, 80 do
	PX = sx + i * 5 / m0.w
	frames(4, 1 / 60)
end
frames(40, 1 / 60)
local wx, wy = PX * m0.w, PY * m0.h
local wrongly, last, unknown = 0, nil, false
for _, f in ipairs(rows()) do
	local r = f.entry
	if r.zone or r.none then break end
	if r.e then
		local _, near = B.Place(r.placed, wx, wy)
		if near == nil then unknown = true
		else
			if unknown or (last and near < last - 1e-6) then wrongly = wrongly + 1 end
			last = near
		end
	end
end
say("  after a 400 yd walk with the window focused: %d creature rows out of the order their words say", wrongly)
if wrongly > 0 then wrong("%s: %d rows out of order after a walk", TAG, wrongly) end
PX, PY = sx, sy
frames(40, 1 / 60)
-- whether a page has a map has one owner (the critique's fifth round): an empty view shows none,
-- and the smallest window's entry page shows none, a record of the view arriving or not
local mini
for _, f in ipairs(FRAMES) do if rawget(f, "parent") == detail and f.scripts.OnSizeChanged then mini = f end end
local leftover = 0
for i = 1, #C.BookModes do
	C.BookMode(i)
	frames(1)
	settle()
	frames(2)
	local any = #rows() > 0
	if not any and mini.shown then
		leftover = leftover + 1
		wrong("%s, %s: an empty view shows a map", TAG, C.BookList())
	end
end
-- the smallest window and the head's map, on Creatures (the walk above ended on the last door)
C.BookMode(creatureMode)
frames(2)
settle()
detail.w, detail.h = 270, 230
frames(2)
local entry, other
for _, f in ipairs(rows()) do
	if f.entry.e and not entry then entry = f elseif f.entry.e and not other then other = f end
end
if entry then
	if other then SELECT(other) end
	frames(1)
	SELECT(entry)
	frames(1)
	if other then HARVEST_ON({ kind = "unit", via = "plate", npc = other.entry.e.npc or 0, map = MAP, x = 500, y = 600 }) end
	for _ = 1, 3 do
		frames(1)
		if mini.shown then
			leftover = leftover + 1
			wrong("%s: the smallest window's entry page shows a map", TAG)
			break
		end
	end
end
detail.w, detail.h = 470, 398
frames(2)
say("  a map left over on a page that has none: %d", leftover)
-- the head's map goes to the chosen thing (the critique's fifth round: every row's box, 2,700 to
-- 4,300 yd across, a place 6 to 9 px): for each creature row here with a spot, the yards the view
-- spans are no more than its spot and the player need (each with MARGIN yards round), or the
-- art's own pixels
-- the canvas the art is laid on: the widest frame inside the map's clipped view
local inMap = {}
for _, f in ipairs(FRAMES) do
	local p = rawget(f, "parent")
	if p and rawget(p, "parent") == mini then inMap[#inMap + 1] = f end
end
local function canvasNow()
	local best
	for _, f in ipairs(inMap) do if f.w and (not best or f.w > best.w) then best = f end end
	return best
end
local wide, spans, sum = 0, 0, 0
for _, f in ipairs(rows()) do
	local r = f.entry
	if r.zone or r.none then break end
	if r.e and r.placed and #r.placed.spots > 0 and spans < 60 then
		SELECT(f)
		frames(1, 1 / 60)
		-- the map eases to it: measured once at rest
		for _ = 1, 120 do
			if not C.BookEase.frame.scripts.OnUpdate then break end
			frames(1, 1 / 60)
		end
		local canvas = canvasNow()
		if mini.shown and canvas and canvas.w > 0 then
			local span = mini.w * m0.w / canvas.w
			-- the box of the player and the chosen's whole place, as drawMap's boxOf
			local x0, y0, x1, y1 = px - 40, py - 40, px + 40, py + 40
			local function take(x, y, rr) x0, y0, x1, y1 = math.min(x0, x - rr), math.min(y0, y - rr), math.max(x1, x + rr), math.max(y1, y + rr) end
			for _, q in ipairs(r.placed.spots) do take(q.x, q.y, 40) end
			for _, q in ipairs(r.placed.areas) do take(q.x, q.y, q.r) end
			for _, q in ipairs(r.placed.patches or {}) do take(q.x, q.y, q.r) end
			local need = math.max(x1 - x0, (y1 - y0) * mini.w / mini.h)
			local least = mini.w * m0.w / 1002
			spans, sum = spans + 1, sum + span
			if span > math.max(need, least) * 1.05 + 1 then wide = wide + 1 end
		end
	end
end
say("  the head's map on %d spots: %.0f yd across on average, %d wider than the spot and the player need", spans, spans > 0 and sum / spans or 0, wide)
if wide > 0 then wrong("%s: %d heads' maps wider than their spot and the player need", TAG, wide) end
-- a creature a window of which was recorded with its place is a spot there (the critique's fifth
-- round: the rounding of records in whole thousandths filed two thirds of them as areas), unless
-- it moved while watched
if PREREAD then
	local f, book = C.Facts(), C.BookFacts()
	local function windowed(npc, map)
		local function is(b) return b.lo == 0 and b.hi == T.WINDOW end
		for _, b in ipairs(f.sights[npc] and f.sights[npc][map] or {}) do if is(b) then return true end end
		for _, l in ipairs(f.livesOf[npc] or {}) do
			if l.map == map then for _, b in ipairs(l.bounds) do if is(b) then return true end end end
		end
	end
	local n, spot, moved = 0, 0, 0
	for npc, e in pairs(book.npcs) do
		for map in pairs(e.maps) do
			local m = C.Map(map)
			if m and windowed(npc, map) then
				local p = T.Places(f, map, m, npc)
				n = n + 1
				if #p.spots > 0 then spot = spot + 1 elseif p.moved then moved = moved + 1 end
			end
		end
	end
	say("  creatures a window of which was recorded, by map: %d; a spot: %d; moved while watched: %d", n, spot, moved)
	if spot + moved < n then wrong("%s: %d creatures a window placed are no spot", TAG, n - spot - moved) end
end
-- Find (stage 2): the index's size and the time and memory of building it whole; a search for each
-- entry's name finds it, every match ranked before it of that name; typing at a player's pace
do
	local FX, F = C.BookFind, C.Find
	local nWords, nEntries = F.Size(FX.ix)
	collectgarbage("collect")
	collectgarbage("stop")
	local kb, t = collectgarbage("count"), CLOCK()
	local again = F.New()
	for _, tt in ipairs({ C.BookFacts().npcs, C.BookFacts().objects }) do
		for _, e in pairs(tt) do
			if B.KindOf(e) then F.Set(again, (e.npc and "npc:" .. e.npc) or "object:" .. e.object, FX.fields(e)) end
		end
	end
	local ms, grew = (CLOCK() - t) * 1000, collectgarbage("count") - kb
	collectgarbage("restart")
	say("  the search's index: %d entries, %d words; built whole in %.0f ms of work, %.0f KB (made, garbage included)", nEntries, nWords, ms, grew)
	-- each entry's name: found, and only those of that name ranked before it
	local names, missed, before = 0, 0, 0
	for key, ent in pairs(FX.ix.entries) do
		local name
		for _, tx in ipairs(ent.texts) do if tx.field == "name" and not name then name = tx end end
		if name then
			names = names + 1
			local hits, mine = F.Query(FX.ix, name.text), nil
			for _, h in ipairs(hits) do
				local e = FX.entryOf(h.key)
				h.name = e and (e.npc and C.NpcName(e.npc) or "") or ""
				if h.key == key then mine = h end
			end
			if not mine then missed = missed + 1
			else
				table.sort(hits, F.Before)
				for _, h in ipairs(hits) do
					if h == mine then break end
					local other = FX.ix.entries[h.key]
					local same = false
					for _, tx in ipairs(other.texts) do
						if tx.field == "name" and table.concat(tx.words, " ") == table.concat(name.words, " ") then same = true end
					end
					if not same then before = before + 1 break end
				end
			end
		end
	end
	say("  a search for each of %d names: %d not found, %d with another name ranked first", names, missed, before)
	if missed > 0 then wrong("%s: %d entries not found by their names", TAG, missed) end
	if before > 0 then wrong("%s: %d names' searches ranked another name first", TAG, before) end
	-- typing, a letter a frame: the work of each (its search and its draw)
	local findMode
	for i = 1, #C.BookModes do if C.BookModes[i].door == 1 then findMode = i end end
	C.BookMode(findMode)
	frames(3)
	SimpleControllerKeyboard = { Edit = function() end }
	WINDOW = CreateFrame("Frame") -- a frame: the box takes its scale and strata
	local box
	for _, f in ipairs(FRAMES) do
		local e = rawget(f, "entry")
		if f.shown and type(e) == "table" and e.box and inBook(f) then box = f end
	end
	local worst, word = 0, ""
	if box then
		SELECT(box)
		box.scripts.OnClick(box, "LeftButton")
		frames(1)
		for _, q in ipairs({ "g", "gr", "gru", "grun", "grunt", "s", "si", "sil", "silk", "l", "li", "lin", "line", "linen", "o", "or" }) do
			local t0 = CLOCK()
			FX.box:SetText(q)
			FX.box.scripts.OnTextChanged(FX.box)
			local w = (CLOCK() - t0) * 1000
			if w > worst then worst, word = w, ("%q (%d matches)"):format(q, FX.n) end
			frames(1, 1 / 60)
		end
		FX.box.scripts.OnEscapePressed(FX.box)
		frames(2)
	end
	SimpleControllerKeyboard = nil
	say("  typing a letter: the longest search and draw %.1f ms, at %s", worst, word)
end
say("  the tab's work in all %d frames (the harness's: every zone entered, every frame a tick): %d over 8 ms, the longest %.1f ms",
	ticks, slow, longest)
return out, bad
"""


def chunks():
    files = sorted(glob.glob(os.path.join(os.environ.get("LOCALAPPDATA", ""), "wow-companion", "harvest", "*", "*.txt")),
                   key=lambda p: (os.path.dirname(p), int(os.path.splitext(os.path.basename(p))[0])))
    return [open(p, encoding="utf-8").read() for p in files]


# what the replay's last pass hides (tcw.SECRETS): the game's answers a battleground or an instance
# keeps secret that leave the map a map (names, titles, quest states, a creature's tooltip, the
# player's class and side), with a creature's tooltip missing its second line besides
HIDDEN = [n for n in tcw.HIDEABLE if not n.startswith(("C_Map.", "C_MapExplorationInfo.", "C_CVar.", "C_Texture.", "C_GamePad.", "GetPlayerFacing"))]


def run(texts, character, map_, x, y, preread, hide=()):
    lua = lua51.LuaRuntime(unpack_returned_tuples=True)
    g = lua.globals()
    g.MAP, g.CHILD, g.PARENT, g.NEIGHBOUR, g.MW, g.MH = map_, -9, -1, -77, 1400.0, 933.0
    g.SEED = 1
    lua.execute(tcw.GAME)
    g.HIDE = lua.table_from({n: True for n in hide})
    g.TIPS = "one" if hide else "whole"
    lua.execute(tcw.SECRETS)
    g.CLOCK = time.perf_counter
    g.PX, g.PY = x, y
    lua.execute(SETUP)
    engine = open(os.path.join(tcw.CORE, "Engine.lua"), encoding="utf-8").read()
    lua.execute(re.search(r"(?ms)^(\s*)function WC\.ChildFrame\(.*?^\1end$", engine).group(0))
    for name in ("Style.lua", "Aim.lua"):
        lua.execute(open(os.path.join(tcw.CORE, name), encoding="utf-8").read())
    lua.execute(open(os.path.join(ROOT, "addon", "Harvest", "Model.lua"), encoding="utf-8").read())
    g.NOW = 1797000000
    g.HarvestDB = lua.table_from({"on": True, "seq": len(texts), "chunks": lua.table_from({i + 1: c for i, c in enumerate(texts)})})
    g.HarvestCharacterDB = lua.table_from({"id": character})
    g.WCPins = lua.table()
    for name in tcw.FILES:
        if name == "Grid.lua":
            lua.execute("HarvestChecklist = HarvestChecklist or {}")
        lua.execute(open(os.path.join(tcw.ADDON, name), encoding="utf-8").read())
    g.PREREAD = preread
    g.TAG = "%d, journal %s%s" % (map_, "read first" if preread else "unread at the open", ", the game's names hidden" if hide else "")
    out, bad = lua.execute(DRIVE)
    bad = list(bad.values())
    leaks = sorted(set(lua.eval("LEAKS").values()))
    if leaks:
        bad.append("%s: a secret value of the game's handed to a frame (%s)" % (g.TAG, ", ".join(leaks)))
    return list(out.values()), bad


def main():
    args = sys.argv[1:]
    character = None
    if "--character" in args:
        i = args.index("--character")
        character = args[i + 1]
        del args[i:i + 2]
    spots = [(int(args[i]), float(args[i + 1]), float(args[i + 2])) for i in range(0, len(args) - 2, 3)] or [(1454, 0.5, 0.6)]
    texts = chunks()
    if not texts:
        print("no journal copies on this PC")
        return 0
    if not character:
        sessions = collections.Counter(c for t in texts for c in re.findall(r"(?m)^\d+ session .*?\bcharacter=(\S+)", t))
        character = sessions.most_common(1)[0][0] if sessions else "?"
    print("%d chunks" % len(texts))
    failed = 0
    # each pass its own Lua state, so they run side by side (one after another they were 36 s)
    jobs = [(texts, character, map_, x, y, preread, hide) for map_, x, y in spots
            for preread, hide in ((False, ()), (True, ()), (True, HIDDEN))]
    t = time.perf_counter()
    with multiprocessing.Pool(max(1, min(len(jobs), (os.cpu_count() or 2) - 1))) as pool:
        results = pool.starmap(run, jobs)
    for out, bad in results:
        for line in out:
            print(line)
        for line in bad:
            print("FAIL", line)
        failed += len(bad)
    print("  (%.0f s)" % (time.perf_counter() - t))
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
