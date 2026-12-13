"""The real journal through the real Compendium tab, on this PC only (the developers'; never run
by the agents, never committed data): the PC's copies of Harvest's closed chunks
(%LOCALAPPDATA%\wow-companion\harvest\<install>\<n>.txt, src/harvest.rs) read by the real
Harvest_Checklist on tools/test_checklist_window.py's stand-in of the game's frames, the tab
opened and walked as a player would, standing on each map named. Prints counts only, and fails
on what the critiques found by this replay, which the planted and random worlds could not show:
  - the tab opened before the journal is read, and again with it read: the page says what still
    arrives (its bar never going back, a fight holding the read), and every place opened stops
    saying so within a frame of its things arriving
  - the biggest zone pushed and stepped down at once settles
  - each list's rows here, under each heading, in the order of the distance each row says
  - every entry the journal holds reachable: in Nearby, or in a zone's list under the same filter
    (each zone pushed); To do's under All
  - records that change no row draw nothing; a fresh look after a crowd seen while hidden
  - after a walk of a few yards every row says the player's distance; the tab's work at a player's
    pace (60 frames a second) under 8 ms a frame, its map's ease too
  - every creature a window of which was recorded is a spot on that map, unless it moved
  - no entry on a continent where the game names a zone at its point
  - the preview's map frames its thing and the player (a fifth of margin), never wider
  - a thing's page opens in under 8 ms, and each list a mode opens (its first open after the read);
    Find finds each entry by its name, typing timed
  - Zones' counts the book's walked whole, as first opened and after a crowd of records
  - an item hundreds of creatures drop (Linen Cloth): its page and its ways' lists pushed and walked to
    their foot, each press and frame under 8 ms, every row reached
  - the Market's lists (the read-first pass, on the house's reads): every frame of a list's read under
    8 ms; into each of a list's first items' pages and back under 8 ms a press, and a list come back
    to asks the game nothing (Yours' holdings kept)

    python -I tools/guard.py tools/book_replay.py [uiMapID x y ...] [--character ID] [--all | --read]   (needs `pip install lupa`)

A pass is the tab opened as a session's first open finds it, the journal unread (about a minute and a
half: the addon's own fold of the whole journal, 894 chunks on 2026-12-09); --all adds the two others,
the journal read before the open (with the house's reads, the Market's lists) and the game's names
hidden (a battleground's), each a pass of its own; --read runs the second alone.

Each map is stood on at x, y (0-1 of the map; default Orgrimmar 1454 at 0.5, 0.6). The character
is the one with the most sessions in the journal unless named. The map stood on is placed where the
client puts it (its size, instance map and corner, from the client's tables, tools/gamedata.py) with
our walking maps loaded on demand from addon/WowCompanion_Walk* as the game loads them, and what they
said of its cells counted; other maps' sizes are the stand-in's (5000 by 3333 yd).

Its passes run one after another, never side by side: each holds frames to 8 ms of this thread's
CPU time, which other processes' work does not count but their contention for the caches and
memory does (side by side, the same pass's slowest typing frame moved by 3 ms between two runs and
failed a commit that was no slower alone, 2026-12-05).
"""
import collections
import glob
import os
import re
import sys
import time

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import luagame  # noqa: E402 (Lua 5.1 as the client runs it, and the stand-ins' strict names)
from harness_compendium import ADDON, CORE, FILES, GAME, HIDEABLE, SECRETS  # noqa: E402 (the stand-in of the game's frames)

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

# the words that say something still arrives, and the frames whose words say one (TEXTED, the
# stand-in's SetText's watch), noted from before anything is drawn (a hidden answer is never one)
WAITING = r"""
WAITS = { "reading your journal", "building the search", "finding where things stand", "reading the market", "counting the zones",
	"finding where it comes from" }
WAITING = {}
function TEXTED(f, t)
	local hit = nil
	if type(t) == "string" and not issecretvalue(t) then
		local low = t:lower()
		for _, w in ipairs(WAITS) do
			if low:find(w, 1, true) then hit = true break end
		end
	end
	WAITING[f] = hit
end
"""

DRIVE = r"""
local C, B, T = HarvestChecklist, HarvestChecklist.Book, HarvestChecklist.Places
local out, bad = {}, {}
local function say(...) out[#out + 1] = string.format(...) end
local function wrong(...) bad[#bad + 1] = string.format(...) end
-- a pace for what the replay asks outside the game's frames (the walking maps' reads go on each call)
local function NOPACE() end
local page = CreateFrame("Frame")
page.shown = false
page.host = { head = CreateFrame("Frame", nil, page) }
TABS[1].build(page)
function BOOK_VERB(page, name)
	for _, entry in ipairs(page.pad.menu() or {}) do if entry[1] == name then return entry[2] end end
end
BUILT = true
local UI, nav = C.BookUI, C.BookNav
-- the page at the default window's size
local function size(w, h)
	page.w, page.h = w, h
	UI.page.host.head.w, UI.chipBar.w, UI.body.w, UI.body.h, UI.shift.w, UI.shift.h = w, w, w, h - 48, w, h - 48
	UI.lay()
end
size(740, 400)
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
-- a frame: every OnUpdate, then the timers due. The frames with an OnUpdate are found again only
-- when frames were made (the stand-in keeps thousands: walking them all every frame made a replay
-- minutes long)
local updaters, scanned = {}, -1
local EASE = C.BookMap.E.frame
local function frames(n, dt)
	for _ = 1, n do
		if #FRAMES ~= scanned then
			updaters, scanned = {}, #FRAMES
			for _, f in ipairs(FRAMES) do
				if f.scripts.OnUpdate and f ~= EASE and f ~= C.BookSlide then updaters[#updaters + 1] = f end
			end
		end
		for _, f in ipairs(updaters) do
			local u = f.scripts.OnUpdate
			if u then u(f, dt or 0.6) end
		end
		-- the map's ease and the slide, which set their OnUpdate only while they move, timed apart
		for _, f in ipairs({ EASE, C.BookSlide }) do
			local u = f.scripts.OnUpdate
			if u then
				local t = CLOCK()
				u(f, dt or 0.6)
				local ms = (CLOCK() - t) * 1000
				if f == EASE then EASES, EASE_MS = (EASES or 0) + 1, math.max(EASE_MS or 0, ms) end
			end
		end
		local due = TIMERS
		TIMERS = {}
		for _, fn in ipairs(due) do fn() end
	end
end
-- on the page and shown: itself and every frame it lies in (the stand-in keeps a hidden frame's
-- children shown)
local function inBook(f)
	local up = f
	while up do
		if not up.shown and up ~= page then return false end
		if up == page then return true end
		up = rawget(up, "parent")
	end
end
-- the page's stops' items, in order (the list laid whole, as a walk to its foot lays it)
local function stops()
	HarvestChecklist.BookList.layAll()
	local o = {}
	for _, idx in ipairs(UI.stops) do o[#o + 1] = UI.items[idx] end
	return o
end
local function keyOf(e) return (e.npc and "npc:" .. e.npc) or "object:" .. e.object end
-- frames until the list is no longer finding (and the journal read): how many, -1 for never
local function settle(limit)
	for i = 1, limit or 4000 do
		if C.Ready() and not C.BookStore.finding() then
			frames(1)
			return i
		end
		frames(1)
	end
	return -1
end
WINDOW = CreateFrame("Frame")
page.shown = true
if PREREAD then
	C.Read()
	for _ = 1, 6000 do if C.Ready() then break end frames(1) end
end
local t0 = CLOCK()
page.scripts.OnShow(page)
say("%s: the first draw %.1f ms", TAG, (CLOCK() - t0) * 1000)
-- what still arrives, said on the page: the journal, the search, the places (the bar's words, a
-- list's last line, Home's bar): of the frames whose words name a wait (WAITING, noted as each is
-- set: every frame walked at every frame was most of the journal's read), the first made, shown on
-- the page
local function finding()
	local first
	for f in pairs(WAITING) do
		if f.shown and inBook(f) and (not first or MADEAT(f) < MADEAT(first)) then first = f end
	end
	if not first then return end
	local low = first.text:lower()
	for _, w in ipairs(WAITS) do
		if low:find(w, 1, true) then return w end
	end
end
-- the journal read at the first open of a session (the player, 2026-12-04: "the loading process
-- providing no feedback hurts"): the wait says what it waits on and how far it is, its bar never
-- going back; a fight of half a second at the 50th frame holds the read (never in a fight)
local reading, backwards, said, lastDone = 0, 0, {}, -1
local fighting = InCombatLockdown
local held, fightAt = 0, nil -- the fight's frames the read stood still in, and where it stood as the fight began
while not C.Ready() and reading < 20000 do
	if reading == 50 then InCombatLockdown = function() return true end fightAt = C.ReadProgress() end
	if reading > 50 and reading <= 80 and C.ReadProgress() == fightAt then held = held + 1 end
	if reading == 80 then InCombatLockdown = fighting end
	frames(1, 1 / 60)
	reading = reading + 1
	local words, d = C.BookStore.loading.W.state()
	if words and words:find("^Reading your journal") then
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
		reading, reading / 60, held, log.chunks, log.bytes / 1024, log.work, log.frames)
	say("  while it read, the page said: %s", (function()
		local o = {}
		for w, n in pairs(said) do o[#o + 1] = ("%q %d frames"):format(w, n) end
		return #o > 0 and table.concat(o, ", ") or "nothing of a wait"
	end)())
	if backwards > 0 then wrong("%s: the journal's bar went back %d times", TAG, backwards) end
	if held ~= 30 then wrong("%s: a fight of 30 frames held the read %d frames", TAG, held) end
	if not said["reading your journal"] then wrong("%s: the tab, open as the journal was read, never said so", TAG) end
	local after, on = 0, nil
	for _ = 1, 4000 do
		local w = finding()
		if not w then break end
		on, after = w, after + 1
		frames(1, 1 / 60)
	end
	say("  then %d frames (%.2f s) until nothing was still arriving%s", after, after / 60, on and (", saying %q"):format(on) or "")
end
-- the ground walked (seen whole: C.Whole) on the map, in cells and square yards, and the path's
-- points left out for a burst of plate edges near them
do
	local G, n = C.Grid, 0
	for _ in pairs(C.Whole(MAP)) do n = n + 1 end
	say("  walked on %d: %d cells of %.1f yd, %.0f square yd; %d path points left out for a burst",
		MAP, n, G.CELL, n * G.CELL * G.CELL, C.LoadLog.read and C.LoadLog.read.dropped or 0)
end
-- each place a mode opens: its rows drawn within a frame of its places found; the press that opens
-- it (its list made and drawn) under 8 ms, the first open of each after a reload (To do's first stood
-- for seconds on a town's holiday creatures, its press outside every frame timed here, 2026-12-09)
local lag, opens = 0, {}
for i = 1, #C.BookModes do
	local t = CLOCK()
	C.BookMode(i)
	local ms = (CLOCK() - t) * 1000
	local m = C.BookModes[i]
	opens[#opens + 1] = ("%s %.1f"):format(m.home and "home" or m.filter and m.set .. ":" .. m.filter or m.set, ms)
	if ms > 8 then wrong("%s: opening %s took %.1f ms", TAG, opens[#opens]:match("^%S+"), ms) end
	local n = 0
	for _ = 1, 4000 do
		frames(1, 1 / 60)
		if not C.BookStore.finding() then break end
	end
	while finding() and n < 60 do
		frames(1, 1 / 60)
		n = n + 1
	end
	if n > lag then lag = n end
end
say("  each place's first open, ms: %s", table.concat(opens, ", "))
say("  frames from a place's things found to nothing said arriving: at most %d", lag)
if lag > 1 then wrong("%s: a place's rows came %d frames after its things were found", TAG, lag) end
if settle(8000) < 0 then wrong("%s: still finding after 8000 frames", TAG) end
frames(3)
local map, px, py = MAP, PX * C.Map(MAP).w, PY * C.Map(MAP).h
local modeOf = {}
for v, m in ipairs(C.BookModes) do modeOf[(m.set or "home") .. ":" .. tostring(m.filter)] = v end
local creatureMode, zonesMode, todoMode, findMode = modeOf["nearby:creature"], modeOf["zones:nil"], modeOf["todo:all"], modeOf["home:nil"]
-- Zones' rows against the book walked whole (each thing in every zone it was seen in, a continent only
-- for a thing seen on nothing narrower; marked when it has a gap): every count the list says the same
function ZONES_AGREE(when)
	C.BookMode(zonesMode)
	frames(1)
	settle()
	local want, none = {}, 0
	for _, t in ipairs({ C.BookStore.book.npcs, C.BookStore.book.objects }) do
		for _, e in C.Checkpoint.Each(t) do
			if B.Holds(e, "all") then
				local narrow, any = false, false
				for m in pairs(e.maps) do
					any = true
					if C.BookFormat.wide(m) ~= true then narrow = true end
				end
				local gaps = #B.Gaps(e, e.npc and (C.NpcTitle(e.npc) or (e.claims and e.claims.title)) or nil) > 0
				for m in pairs(e.maps) do
					if not narrow or C.BookFormat.wide(m) ~= true then
						local z = want[m] or { n = 0, marks = 0 }
						want[m] = z
						z.n, z.marks = z.n + 1, z.marks + (gaps and 1 or 0)
					end
				end
				if not any then none = none + 1 end
			end
		end
	end
	local wrongs, rows = 0, 0
	for _, it in ipairs(UI.items) do
		if it.zone then
			rows = rows + 1
			local z = want[it.zone]
			if not z or tostring(z.n) ~= it.right or (z.marks > 0) ~= (it.mark == true) then wrongs = wrongs + 1 end
			want[it.zone] = nil
		elseif it.none then
			rows = rows + 1
			if tostring(none) ~= it.right then wrongs = wrongs + 1 end
			none = 0
		end
	end
	for _ in pairs(want) do wrongs = wrongs + 1 end
	if none > 0 then wrongs = wrongs + 1 end
	-- (the replay's own walk of the book left for the collector now, never in a press timed after it)
	collectgarbage("collect")
	say("  zones %s: %d rows, %d saying other counts than the book walked whole", when, rows, wrongs)
	if wrongs > 0 then wrong("%s: Zones %s: %d rows' counts differ from the book's", TAG, when, wrongs) end
end
-- every entry key the zones' lists hold under filter f: each zone pushed (its filter f), popped
local function zonesReach(f)
	C.BookMode(zonesMode)
	frames(1)
	settle()
	local got = {}
	HarvestChecklist.BookList.layAll()
	for i = 1, #UI.stops do
		HarvestChecklist.BookList.choose(i)
		page.pad.crossDown(); page.pad.crossUp()
		nav:Top().filter, nav:Top().order = f, nil
		C.BookRedraw()
		settle()
		for _, it in ipairs(stops()) do if it.e then got[keyOf(it.e)] = true end end
		page.pad.circle()
		frames(1)
	end
	return got
end
local elsewhere = {}
for v, mode in ipairs(C.BookModes) do
	C.BookMode(v)
	local k = mode.set or "home"
	frames(1)
	if settle() < 0 then wrong("%s, %s: still finding", TAG, k) end
	frames(2)
	-- the rows here: under each heading, in the order of the distance each says
	local here, disorder, last, unknown = 0, 0, nil, false
	if k == "nearby" or k == "todo" then
		for _, it in ipairs(UI.items) do
			if it.heading then last, unknown = nil, false end
			if it.e and it.map == map then
				here = here + 1
				local _, near = B.Place(it.placed, px, py)
				if near == nil then unknown = true
				else
					if unknown or (last and near < last - 1e-6) then disorder = disorder + 1 end
					last = near
				end
			end
		end
	end
	-- every entry reachable: here, or in a zone's list under the same filter (To do's: those with
	-- an item the journal alone decides, under All)
	if k == "nearby" or k == "todo" then
		local want = {}
		for _, t in ipairs({ C.BookStore.book.npcs, C.BookStore.book.objects }) do
			for _, e in C.Checkpoint.Each(t) do
				local todo = false
				for _, t2 in ipairs(k == "todo" and B.Todo(e, nil, nil, nil) or {}) do
					if mode.filter == "all" or t2.key == mode.filter then todo = true end
				end
				if B.Holds(e, k == "todo" and "all" or mode.filter) and (k ~= "todo" or todo) then want[keyOf(e)] = true end
			end
		end
		local reached, nwant, missing = {}, 0, 0
		for _, it in ipairs(stops()) do if it.e then reached[keyOf(it.e)] = true end end
		local filter = k == "todo" and "all" or mode.filter
		elsewhere[filter] = elsewhere[filter] or zonesReach(filter)
		for key in pairs(elsewhere[filter]) do reached[key] = true end
		for key in pairs(want) do
			nwant = nwant + 1
			if not reached[key] then missing = missing + 1 end
		end
		say("  %-8s %-9s %4d here, %4d in all, %d out of the order their words say, %d unreachable", k, tostring(mode.filter), here, nwant, disorder, missing)
		if missing > 0 then wrong("%s, %s %s: %d of %d entries reachable nowhere", TAG, k, tostring(mode.filter), missing, nwant) end
	elseif k == "zones" then
		say("  zones    %4d zones", #stops())
		ZONES_AGREE("as first opened")
	end
	if disorder > 0 then wrong("%s, %s: %d rows out of the order of the distance they say", TAG, k, disorder) end
end
-- the biggest zone pushed and stepped down at once: it settles
C.BookMode(zonesMode)
frames(1)
settle()
local biggest, bn = nil, -1
for i, it in ipairs(stops()) do
	local n = tonumber(it.right) or 0
	if n > bn then biggest, bn = i, n end
end
if biggest then
	HarvestChecklist.BookList.choose(biggest)
	page.pad.crossDown(); page.pad.crossUp()
	page.pad.move(0, 1)
	local s = settle()
	say("  a zone of %d things pushed and stepped down at once: settled in %d frames", bn, s)
	if s < 0 then wrong("%s: still finding after a zone was pushed and stepped down at once", TAG) end
	page.pad.circle()
end
-- a record that changes nothing a row says draws nothing (the critique's fifth round: 96% of the
-- list's draws in a town changed nothing): each listed creature here seen again as it was last
-- read, the player still, two seconds of frames
C.BookMode(creatureMode)
frames(2)
settle()
frames(40, 1 / 60)
local again, n0 = 0, C.BookUI.draws
for _, it in ipairs(stops()) do
	local e = it.e
	-- (one only other players saw is no such creature: a record of ours makes it seen, a new row)
	if e and e.npc and not e.unseen and again < 40 then
		again = again + 1
		HARVEST_ON({ kind = "unit", via = "mouse", npc = e.npc, level = e.level and e.level.hi, class = e.class, reaction = e.reaction,
			them = e.them, attack = e.attack, map = MAP, x = PX * 1000, y = PY * 1000 })
	end
end
frames(120, 1 / 60)
local drawn = C.BookUI.draws - n0
say("  %d listed creatures seen again as they were: %d draws", again, drawn)
if drawn > 0 then wrong("%s: %d draws for records that change no row", TAG, drawn) end
-- a crowd while the tab is hidden, then a fresh look: how long until nothing is said arriving
local crowd = {}
for _, it in ipairs(stops()) do if it.e and it.e.npc then crowd[#crowd + 1] = it.e end end
page.shown = false
page.scripts.OnHide(page)
for _, e in ipairs(crowd) do
	HARVEST_ON({ kind = "unit", via = "plate", npc = e.npc, level = e.level and e.level.hi, class = e.class, reaction = e.reaction,
		them = e.them, attack = e.attack, map = MAP, x = PX * 1000 + 2, y = PY * 1000 })
end
frames(10, 1 / 60)
page.shown = true
page.scripts.OnShow(page)
C.BookMode(todoMode or creatureMode)
local waited, on, barBack, lastD = 0, nil, 0, -1
for _ = 1, 4000 do
	frames(1, 1 / 60)
	local w = finding()
	if not w then break end
	on, waited = w, waited + 1
	local _, d = C.BookStore.loading.W.state()
	if d < lastD then barBack = barBack + 1 end
	lastD = d
end
ZONES_AGREE("after a crowd seen while hidden")
say("  %d creatures here seen again while the tab was hidden, then a fresh look: %d frames still arriving (%.2f s)%s",
	#crowd, waited, waited / 60, on and (", %q"):format(on) or "")
if waited > 120 then wrong("%s: a fresh look after a crowd waited %d frames", TAG, waited) end
if barBack > 0 then wrong("%s: the places' bar went back %d times", TAG, barBack) end
C.BookMode(creatureMode)
frames(2)
settle()
-- a walk of a few yards, at a player's pace: every row here then says the distance from where the
-- player stands, and the tab's work in those frames
local m1 = C.Map(MAP)
frames(40, 1 / 60)
local t1, s0, l0 = ticks, slow, longest
slow, longest = 0, 0
local x1 = PX
for i = 1, 9 do
	PX = x1 + i / m1.w
	frames(10, 1 / 60)
end
frames(40, 1 / 60)
local staleRows = 0
local hx, hy = PX * m1.w, PY * m1.h
for _, it in ipairs(stops()) do
	if it.e and it.placed and not it.pending and it.map == MAP then
		local k, near = B.Place(it.placed, hx, hy)
		-- the words a row says as it is painted (rows out of view are worded when scrolled to)
		local said2 = tonumber((C.BookList.words(it, C.BookFormat.player()) or it.right or ""):match("^(%d+) yd"))
		if k == "spot" and near and said2 and said2 ~= math.floor(near + 0.5) then staleRows = staleRows + 1 end
	end
end
say("  after a 9 yd walk: %d rows here saying another distance than the player's place gives", staleRows)
if staleRows > 0 then wrong("%s: %d rows' distances stale after a 9 yd walk", TAG, staleRows) end
say("  the tab's work at a player's pace (%d frames walking): %d over 8 ms, the longest %.1f ms", ticks - t1, slow, longest)
say("  the map's ease: %d frames of it in all, the longest %.2f ms", EASES or 0, EASE_MS or 0)
if (EASE_MS or 0) > 8 then wrong("%s: a frame of the map's ease took %.1f ms", TAG, EASE_MS) end
if slow > 0 then wrong("%s: %d frames over 8 ms at a player's pace", TAG, slow) end
slow, longest = s0 + slow, math.max(l0, longest)
PX = x1
frames(40, 1 / 60)
-- no entry on a continent where the game names a zone at its point
local onContinent = 0
for _, t in pairs({ C.BookStore.book.npcs, C.BookStore.book.objects }) do
	for _, e in C.Checkpoint.Each(t) do
		if e.maps[1414] or e.maps[1415] then onContinent = onContinent + 1 end
	end
end
say("  entries on a continent where a zone was named: %d", onContinent)
if onContinent > 0 then wrong("%s: %d entries on a continent", TAG, onContinent) end
-- The preview's map goes to the thing under the cursor: for each creature row here with a spot,
-- the yards the view spans are no more than its place and the player need (a fifth of margin
-- round), or the art's own pixels, or the whole zone
local mini = UI.mini
local wide, spans, sum = 0, 0, 0
for i, it in ipairs(stops()) do
	if it.e and it.placed and it.map == MAP and #it.placed.spots > 0 and spans < 60 then
		HarvestChecklist.BookList.choose(i)
		for _ = 1, 120 do
			if not EASE.scripts.OnUpdate then break end
			frames(1, 1 / 60)
		end
		local canvas = UI.canvas
		if mini.shown and canvas.w and canvas.w > 0 then
			local span = mini.w * m1.w / canvas.w
			local x0, y0, x1b, y1 = px - 10, py - 10, px + 10, py + 10
			local function take(x, y, rr) x0, y0, x1b, y1 = math.min(x0, x - rr), math.min(y0, y - rr), math.max(x1b, x + rr), math.max(y1, y + rr) end
			for _, q in ipairs(it.placed.spots) do take(q.x, q.y, 10) end
			for _, q in ipairs(B.Apart(it.placed)) do take(q.x, q.y, q.r) end
			if it.placed.weak then
				local b = HarvestChecklist.Grid.ShapeBox(it.placed.weak)
				take(b[1], b[2], 0)
				take(b[3], b[4], 0)
			end
			local need = math.max((x1b - x0) * 1.4, (y1 - y0) * 1.4 * mini.w / mini.h)
			local least = mini.w * m1.w / 1002
			local whole = math.max(m1.w, m1.h * mini.w / mini.h)
			spans, sum = spans + 1, sum + span
			if span > math.min(whole, math.max(need, least)) * 1.05 + 1 then wide = wide + 1 end
		end
	end
end
say("  the preview's map on %d spots: %.0f yd across on average, %d wider than the thing and the player need", spans, spans > 0 and sum / spans or 0, wide)
if wide > 0 then wrong("%s: %d previews' maps wider than their thing and the player need", TAG, wide) end
-- a creature a window of which was recorded with its place is a spot there, unless it moved while watched
if PREREAD then
	local f, book = C.Facts(), C.BookStore.book
	local function windowed(npc, m)
		local function is(b) return b.lo == 0 and b.hi == T.WINDOW end
		for _, b in ipairs(f.sights[npc] and f.sights[npc][m] or {}) do if is(b) then return true end end
		for _, l in ipairs(f.livesOf[npc] or {}) do
			if l.map == m then for _, b in ipairs(l.bounds) do if is(b) then return true end end end
		end
	end
	local n, spot, moved = 0, 0, 0
	for npc, e in C.Checkpoint.Each(book.npcs) do
		for m in pairs(e.maps) do
			local mm = C.Map(m)
			if mm and windowed(npc, m) then
				local p = T.Places(f, m, mm, npc)
				n = n + 1
				if #p.spots > 0 then spot = spot + 1 elseif p.moved then moved = moved + 1 end
			end
		end
	end
	say("  creatures a window of which was recorded, by map: %d; a spot: %d; moved while watched: %d", n, spot, moved)
	if spot + moved < n then wrong("%s: %d creatures a window placed are no spot", TAG, n - spot - moved) end
end
-- the squares every creature's places draw, and the Horde Orphan's (14499: the player's case,
-- 2026-12-04, "showing up in ranges they are never seen in")
if PREREAD then
	local f, book = C.Facts(), C.BookStore.book
	local drawn = 0
	for npc, e in C.Checkpoint.Each(book.npcs) do
		for m in pairs(e.maps) do
			local mm = C.Map(m)
			if mm then
				local d = B.Drawn(T.Places(f, m, mm, npc))
				if d then drawn = drawn + d.n end
			end
		end
	end
	say("  %d squares drawn in all", drawn)
	local mm = C.Map(1454)
	if mm and book.npcs[14499] then
		local p = T.Places(f, 1454, mm, 14499)
		local tiers = p.movers and T.Tiers(f, 1454, mm, 14499, p.movers, NOPACE)
		p.sure, p.weak = tiers and tiers.sure, tiers and tiers.weak
		local d = B.Drawn(p)
		say("  the Horde Orphan in Orgrimmar: %d spots, %d areas, %d squares drawn (Sure %d, Weakly %d)%s", #p.spots, #p.areas, d and d.n or 0,
			p.sure and p.sure.n or 0, p.weak and p.weak.n or 0, p.moved and ", moved" or "")
	end
end
-- the heat map (occupancy, T.Occupancy: how often each square held it when looked at) lies in the
-- ground drawn where it says it was there (the player, 2026-12-04: "sometimes the heat map is outside
-- of the shape"): every drawn thing's view (C.BookStore.occView) has no square of it past its ground; the
-- Horde Orphan's counts said, and the whole map's making timed
if PREREAD then
	local f, book = C.Facts(), C.BookStore.book
	local G = HarvestChecklist.Grid
	local things, held, worst = 0, 0, 0
	for npc, e in C.Checkpoint.Each(book.npcs) do
		for m in pairs(e.maps) do
			local mm = C.Map(m)
			if mm then
				local p = T.Places(f, m, mm, npc)
				local d = B.Drawn(p)
				if d then
					local t0 = CLOCK()
					local occ = T.Occupancy(f, m, mm, npc)
					worst = math.max(worst, (CLOCK() - t0) * 1000)
					local v = occ and C.BookStore.occView(occ, d)
					things = things + 1
					for j, row in pairs(v and v.rows or {}) do
						for q = 1, #row, 3 do
							if row[q + 2] > 0 then
								for i = row[q], row[q + 1] do
									if not G.InShape(d, (i + 0.5) * v.step, (j + 0.5) * v.step) then held = held + 1 end
								end
							end
						end
					end
				end
			end
		end
	end
	say("  occupancy of %d drawn things: %d squares where it was past the ground drawn; the slowest made in %.0f ms (in slices in game)", things, held, worst)
	if held > 0 then wrong("%s: %d occupancy squares past the ground drawn", TAG, held) end
	local mm = C.Map(1454)
	local occ = mm and T.Occupancy(f, 1454, mm, 14499)
	if occ then
		local squares, looked, there, best, empty = 0, 0, 0, nil, 0
		T.OccEach(occ, function(_, _, n, t)
			squares, looked = squares + 1, looked + n
			if t > 0 then
				there = there + 1
				if not best or t * best[2] > best[1] * n or (t * best[2] == best[1] * n and n > best[2]) then best = { t, n } end
			elseif n >= 10 then
				empty = empty + 1
			end
		end)
		say("  the Horde Orphan's occupancy in Orgrimmar: %d squares looked at (%d looks), %d where it was (most %s), %d looked at 10+ times and never",
			squares, looked, there, best and ("%d of %d"):format(best[1], best[2]) or "none", empty)
		-- the open edge of where it Weakly may be (BookStore.openEdge), the orphan's and Bounty Hunter
		-- Kolark's (the player's shadow walk, 2026-12-05): each side's neighbour outside the shape and
		-- looked at fewer than 10 times on ground the walking maps hold;
		-- made in slices in game, its whole time said
		for _, who in ipairs({ { 14499, "the Horde Orphan" }, { 14182, "Bounty Hunter Kolark" } }) do
			local pl = T.Places(f, 1454, mm, who[1])
			local tw = pl.movers and T.Tiers(f, 1454, mm, who[1], pl.movers, NOPACE)
			local d = tw and tw.weak
			local oc = d and T.Occupancy(f, 1454, mm, who[1])
			local t0 = CLOCK()
			local v = oc and C.BookStore.openEdge(oc, d, 1454, NOPACE)
			local ms = (CLOCK() - t0) * 1000
			local bad, cells = 0, 0
			local dirs = { { -1, 0 }, { 1, 0 }, { 0, -1 }, { 0, 1 } }
			for q = 1, v and #v.sides or 0, 3 do
				local i, j, side = v.sides[q], v.sides[q + 1], v.sides[q + 2]
				local ni, nj = i + dirs[side][1], j + dirs[side][2]
				if not G.InShape(d, (i + 0.5) * v.step, (j + 0.5) * v.step) or G.InShape(d, (ni + 0.5) * v.step, (nj + 0.5) * v.step)
					or T.OccAt(oc, ni, nj) >= 10 then bad = bad + 1 end
			end
			for _ in pairs(v and v.cells or {}) do cells = cells + 1 end
			say("  %s's open edge: %d squares Weakly, %d sides open onto ground never looked at, %d cells for the guide, made in %.0f ms (in slices in game)",
				who[2], d and d.n or 0, v and v.n or 0, cells, ms)
			if bad > 0 then wrong("%s: %d of %s's open sides not on its edge onto ground looked at fewer than 10 times", TAG, bad, who[2]) end
		end
	else
		say("  the Horde Orphan's occupancy in Orgrimmar: none (no trusted path there yet)")
	end
	-- and the edge drawn round every square of each shape drawn (G.Outline): the inside (G.Fill, the
	-- edge's own) and the heat (the shapes' squares) never past it
	-- (even-odd: at height y, the x of each edge line crossing it, sorted; a point inside when an odd
	-- number of them lie past its x. A row's crossings once, not every edge at each corner of every
	-- square: that was a third of a replay)
	local function crossings(outline, y)
		local xs = {}
		for _, pts in ipairs(outline) do
			local m = #pts / 2
			for q = 1, m do
				local r = q % m + 1
				local ax, ay, bx, by = pts[2 * q - 1], pts[2 * q], pts[2 * r - 1], pts[2 * r]
				if (ay > y) ~= (by > y) then xs[#xs + 1] = ax + (bx - ax) * (y - ay) / (by - ay) end
			end
		end
		table.sort(xs)
		return xs
	end
	local function inside(xs, x)
		local lo, hi = 1, #xs + 1 -- the first crossing past x
		while lo < hi do
			local mid = math.floor((lo + hi) / 2)
			if xs[mid] > x then hi = mid else lo = mid + 1 end
		end
		return (#xs - lo + 1) % 2 == 1
	end
	local shapes, cut, segs, traps = 0, 0, 0, 0
	for npc, e in C.Checkpoint.Each(book.npcs) do
		for m in pairs(e.maps) do
			local mm = C.Map(m)
			local p = mm and T.Places(f, m, mm, npc)
			local list = {}
			if p then
				B.Drawn(p)
				if p.apart then list[#list + 1] = p.apart end
				if p.weak then list[#list + 1] = p.weak end
				if p.sure then list[#list + 1] = p.sure end
			end
			for _, s in ipairs(list) do
				shapes = shapes + 1
				for _, line in ipairs(G.Outline(s)) do segs = segs + #line / 2 end
				traps = traps + #G.Fill(s)
				local S, e6 = s.step, 1e-6
				local outline = G.Outline(s)
				for j, row in pairs(s.rows) do
					local near, far = crossings(outline, (j + e6) * S), crossings(outline, (j + 1 - e6) * S)
					for q = 1, #row, 2 do
						for i = row[q], row[q + 1] do
							for _, c in ipairs({ { e6, near }, { 1 - e6, near }, { e6, far }, { 1 - e6, far } }) do
								if not inside(c[2], (i + c[1]) * S) then cut = cut + 1 break end
							end
						end
					end
				end
			end
		end
	end
	say("  edges of %d shapes drawn (%d edge lines, %d inside trapezoids): %d squares cut by their edge", shapes, segs, traps, cut)
	if cut > 0 then wrong("%s: %d squares cut by the edge drawn round them", TAG, cut) end
end
-- Thing pages: every entry here pushed (its page drawn), its sections in the design's order
do
	C.BookMode(modeOf["nearby:all"])
	frames(1)
	settle()
	local pages, worst = 0, 0
	HarvestChecklist.BookList.layAll()
	for i = 1, math.min(#UI.stops, 60) do
		HarvestChecklist.BookList.choose(i)
		local t = CLOCK()
		page.pad.crossDown(); page.pad.crossUp()
		local ms = (CLOCK() - t) * 1000
		if ms > worst then worst = ms end
		pages = pages + 1
		page.pad.circle()
	end
	say("  %d things' pages opened: the longest push %.1f ms", pages, worst)
	if worst > 8 then wrong("%s: a thing's page took %.1f ms to open", TAG, worst) end
end
-- An item hundreds of creatures drop (Linen Cloth: other players' records name them, 160 ms to open its
-- page, 2026-12-09): its page and each of its ways' lists a level down pushed and walked to their last
-- row, each press and frame under 8 ms, every row of a way's list reachable
do
	local id = 2589
	local function timed(fn)
		local t = CLOCK()
		fn()
		return (CLOCK() - t) * 1000
	end
	local function settled()
		local most = 0
		for _ = 1, 4000 do
			most = math.max(most, timed(function() frames(1, 1 / 60) end))
			if not C.BookStore.finding() then break end
		end
		return math.max(most, timed(function() frames(1, 1 / 60) end))
	end
	-- (the ways counted for the check made in the replay, left for the collector before the presses)
	local want = {}
	for _, s in ipairs(C.BookItemModel.itemWaySections(id)) do want[s.way or ""] = want[s.way or ""] or {} want[s.way or ""][s.label] = #s.rows end
	collectgarbage("collect")
	C.BookMode(modeOf["nearby:all"])
	frames(1)
	settle()
	local push = timed(function() UI.push(C.BookPlaces.thing("item:" .. id)) end)
	local frame = settled()
	-- a list pushed, walked down a press at a time to its foot (its last row painted): its rows under
	-- each heading, counted into got, and the longest press or frame
	local function walk(place, got)
		local ms = timed(function() UI.push(place) end)
		ms = math.max(ms, settled())
		local guard, was = 0, nil
		repeat
			guard = guard + 1
			was = UI.sel .. ":" .. UI.vscroll
			ms = math.max(ms, timed(function() page.pad.move(0, 1) end))
		until UI.sel .. ":" .. UI.vscroll == was or guard > 20000
		local label, n = nil, {}
		for _, it in ipairs(UI.items) do
			if it.heading then label = it.heading
			elseif label and not it.note and not (it.key or ""):find("^all:") then n[label] = (n[label] or 0) + 1 end
		end
		for l, k in pairs(n) do got[l] = math.max(got[l] or 0, k) end
		local doors = {}
		for _, it in ipairs(UI.items) do if (it.key or ""):find("^all:") then doors[#doors + 1] = it.go end end
		local shown = UI.items[#UI.items]
		local foot = false
		for _, b in pairs(UI.painted) do if b.entry == shown then foot = true end end
		for _, b in ipairs(UI.rowPool) do if b.shown and b.entry == shown then foot = true end end
		return ms, doors, foot
	end
	local ways, worst, rows, short, feet = {}, 0, 0, 0, 0
	for _, way in pairs(C.BookPlaces.GET_KEY) do
		local got = {}
		local want = want[C.BookPlaces.GET_SIDE[way]] or {}
		if next(want) then
			local ms, doors, foot = walk(C.BookPlaces.thing(way .. ":" .. id), got)
			if not foot then feet = feet + 1 end
			for _, door in ipairs(doors) do
				local ms2, _, foot2 = walk(door, got)
				if not foot2 then feet = feet + 1 end
				ms = math.max(ms, ms2)
				page.pad.circle()
				frames(2, 1 / 60)
			end
			local n = 0
			for label, k in pairs(want) do
				n = n + (got[label] or 0)
				if (got[label] or 0) < k then short = short + k - (got[label] or 0) end
			end
			ways[#ways + 1] = ("%s %d rows %.1f ms"):format(way, n, ms)
			worst, rows = math.max(worst, ms), rows + n
			page.pad.circle()
			frames(2, 1 / 60)
		end
	end
	page.pad.circle()
	frames(2, 1 / 60)
	say("  Linen Cloth's page: pushed in %.1f ms, its frames at most %.1f ms; its ways' lists (%s)", push, frame, table.concat(ways, ", "))
	if push > 8 or frame > 8 then wrong("%s: Linen Cloth's page: a push of %.1f ms, a frame of %.1f ms", TAG, push, frame) end
	if worst > 8 then wrong("%s: a press or frame of Linen Cloth's ways' lists took %.1f ms", TAG, worst) end
	if short > 0 then wrong("%s: %d rows of Linen Cloth's ways' lists reachable nowhere", TAG, short) end
	if feet > 0 then wrong("%s: %d of Linen Cloth's ways' lists never showed their last row when walked down", TAG, feet) end
end
-- The Map: pushed from Nearby (the fog over its unwalked cells, its things pins), stepped between
-- things with the d-pad and eased each time, then Unwalked for the nearest unwalked ground: each
-- press's work, and the ease's frames, under 8 ms
do
	C.BookMode(modeOf["nearby:all"])
	frames(1)
	settle()
	EASE_MS = 0
	local t = CLOCK()
	assert(BOOK_VERB(page, "Map"))()
	local pushed = (CLOCK() - t) * 1000
	local worst = 0
	for _, d in ipairs({ { 1, 0 }, { 0, 1 }, { -1, 0 }, { 0, -1 }, { 1, 0 }, { 1, 0 } }) do
		local t2 = CLOCK()
		page.pad.move(d[1], d[2])
		worst = math.max(worst, (CLOCK() - t2) * 1000)
		for _ = 1, 40 do
			if not EASE.scripts.OnUpdate then break end
			frames(1, 1 / 60)
		end
	end
	local t3 = CLOCK()
	assert(BOOK_VERB(page, "Unwalked"))()
	local unwalked = (CLOCK() - t3) * 1000
	say("  the Map: pushed in %.1f ms (%d things), a step at most %.1f ms, the nearest unwalked %.1f ms, the ease's frames at most %.2f ms",
		pushed, #(UI.mapSet or {}), worst, unwalked, EASE_MS or 0)
	if pushed > 8 or worst > 8 or unwalked > 8 or (EASE_MS or 0) > 8 then wrong("%s: the Map's work over 8 ms", TAG) end
	page.pad.circle()
	frames(2)
end
-- Find: the index's size; a search for each entry's name finds it, every match ranked before it of
-- that name; typing at a player's pace
do
	local FX, F = C.BookIndex, C.Find
	local nWords, nEntries = F.Size(FX.ix)
	collectgarbage("collect")
	collectgarbage("stop")
	local kb, t = collectgarbage("count"), CLOCK()
	local again2 = F.New()
	for _, tt in ipairs({ C.BookStore.book.npcs, C.BookStore.book.objects }) do
		for _, e in C.Checkpoint.Each(tt) do
			if B.KindOf(e) then F.Set(again2, keyOf(e), FX.fields(e)) end
		end
	end
	local ms, grew = (CLOCK() - t) * 1000, collectgarbage("count") - kb
	collectgarbage("restart")
	say("  the search's index: %d entries, %d words; built whole in %.0f ms of work, %.0f KB", nEntries, nWords, ms, grew)
	local names, missed, before = 0, 0, 0
	-- every name of a thing Harvest saw; of the things only other players' records know (thousands
	-- world-wide), the first 300 by key: each search is a query of the whole index
	local keys, unseen = {}, {}
	for key in pairs(FX.ix.entries) do
		local e = HarvestChecklist.BookStore.entryOf(key)
		if e and e.unseen then unseen[#unseen + 1] = key else keys[#keys + 1] = key end
	end
	table.sort(unseen)
	for i = 1, math.min(300, #unseen) do keys[#keys + 1] = unseen[i] end
	for _, key in ipairs(keys) do
		local ent = FX.ix.entries[key]
		local name
		for _, tx in ipairs(ent.texts) do if tx.field == "name" and not name then name = tx end end
		if name then
			names = names + 1
			local hits, mine = F.Query(FX.ix, name.text), nil
			for _, h in ipairs(hits) do
				local e = HarvestChecklist.BookStore.entryOf(h.key)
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
	C.BookMode(findMode)
	frames(3)
	SimpleControllerKeyboard = { Edit = function() end }
	local worst, word = 0, ""
	HarvestChecklist.BookList.choose(1)
	page.pad.crossDown(); page.pad.crossUp()
	frames(1)
	-- a letter's cost: the keypress itself and every frame of its scoring (HarvestChecklist.BookStore.searchWork, a slice a
	-- frame), each frame timed alone; how many frames until the matches were shown
	local slowest, slowestFrames = 0, ""
	for _, q in ipairs({ "g", "gr", "gru", "grun", "grunt", "s", "si", "sil", "silk", "l", "li", "lin", "line", "linen", "o", "or" }) do
		local t2 = CLOCK()
		UI.editor.box:SetText(q)
		UI.editor.box.scripts.OnTextChanged(UI.editor.box)
		local w = (CLOCK() - t2) * 1000
		local n = 0
		repeat
			local t3 = CLOCK()
			frames(1, 1 / 60)
			local f = (CLOCK() - t3) * 1000
			if f > w then w = f end
			n = n + 1
		until not FX.job or n > 600
		if w > worst then worst, word = w, ("%q (%d matches)"):format(q, FX.n) end
		if n > tonumber(slowestFrames:match("^%d+") or "0") then slowestFrames = ("%d frames for %q"):format(n, q) end
	end
	say("  typing: the matches shown after at most %s", slowestFrames)
	UI.editor.box.scripts.OnEscapePressed(UI.editor.box)
	frames(2)
	SimpleControllerKeyboard = nil
	say("  typing a letter: the longest frame of a search (its keypress or a frame of its scoring) %.1f ms, at %s", worst, word)
	if worst > 8 then wrong("%s: a frame of typing over 8 ms", TAG) end
end
-- a moving creature's tiers from scratch (BookStore.tiersFor, in the page's slice), the Horde
-- Orphan's and Bounty Hunter Kolark's (the player's shadow walk, 2026-12-05): from its page pushed to
-- its Sure and Weakly ground drawn on the page's map (every layer the preview wants laid)
if MAP == 1454 then
	local SH, book = C.BookMap.laid, C.BookStore.book
	for _, who in ipairs({ { 14499, "Horde Orphan" }, { 14182, "Bounty Hunter Kolark" } }) do
		local e = book.npcs[who[1]]
		local placed = e and C.BookStore.placeOf(e, MAP)
		if not (placed and placed.moved) then
			say("  %s: no place on %d where it moves", who[2], MAP)
		else
			placed.tiers, placed.sure, placed.weak, placed.drawn = nil, nil, nil, nil
			C.BookMode(creatureMode)
			frames(2)
			UI.push(C.BookPlaces.thing("npc:" .. who[1]))
			local n, work, longest = 0, 0, 0
			-- its Weakly ground (which holds Sure) drawn, or the map's one shape holding it (BookMap's C.BookMap.WHERE)
			local function drawn()
				if not (placed.tiers and placed.weak) then return false end
				local weak = false
				for _, w in ipairs(SH.want) do
					if not w.layer.done then return false end
					local k = w.layer.key
					if k == placed.weak or (w.layer.kind == "fill" and C.Grid.ShapeWithin(placed.weak, k)) then weak = true end
				end
				return weak
			end
			repeat
				local t = CLOCK()
				frames(1, 1 / 60)
				local ms = (CLOCK() - t) * 1000
				work, n, longest = work + ms, n + 1, math.max(longest, ms)
			until drawn() or n >= 3000
			say("  %s's tiers from scratch: drawn after %d frames (%.2f s at 60 a second), the page's work %.0f ms, its longest frame %.1f ms (Sure %d, Weakly %d)",
				who[2], n, n / 60, work, longest, placed.sure and placed.sure.n or 0, placed.weak and placed.weak.n or 0)
			if not drawn() then wrong("%s: %s's tiers not drawn after %d frames", TAG, who[2], n) end
			if longest > 8 then wrong("%s: a frame of %s's tiers over 8 ms", TAG, who[2]) end
			page.pad.circle()
			frames(2)
		end
	end
end
say("  the tab's work in all %d frames (the harness's: every zone pushed, every frame a tick): %d over 8 ms, the longest %.1f ms",
	ticks, slow, longest)
-- the house's real reads (the player, 2026-12-04: "why is there both 'reading the marketplace' and
-- 'finding where things stand'? also as soon as the former loads, the entire list of results
-- disappears"): the Market's lists other than Yours read every item's facts a few milliseconds a
-- frame, saying so once, then list them with frames for what the view holds
if MARKET then
	local MK = C.BookMarket
	-- what of the wait the page shows: each status text on it (the bar's, Home's, a list's last line)
	local function statuses()
		local n = 0
		for _, f in ipairs(FRAMES) do
			if f.shown and type(f.text) == "string" and inBook(f) then
				local low = f.text:lower()
				for _, w in ipairs(WAITS) do
					if low:find(w, 1, true) then n = n + 1 break end
				end
			end
		end
		return n
	end
	-- the character holding some of the house's items (one in 200, a few each, more with the bank),
	-- and the game asked what of an item it holds (C_Item.GetItemCount), counted
	local held, asks, count = {}, 0, C_Item.GetItemCount
	for k, id in ipairs(WC.Market.Items(MK.house())) do
		if k % 200 == 0 then held[id] = k % 5 + 1 end
	end
	C_Item.GetItemCount = function(id, bank)
		asks = asks + 1
		return held[id] and (bank and held[id] + 2 or held[id]) or count(id, bank)
	end
	for i, m in ipairs(C.BookModes) do
		if m.set == "market" then
			local readFrames, worst, two = 0, 0, 0
			-- the house read anew (the walk above read it already)
			MK.at = nil
			C.BookMode(i)
			while m.filter ~= "all" and not MK.made[m.filter] and readFrames < 20000 do
				local t = CLOCK()
				frames(1, 1 / 60)
				worst = math.max(worst, (CLOCK() - t) * 1000)
				readFrames = readFrames + 1
				if statuses() > 1 then two = two + 1 end
			end
			frames(2, 1 / 60)
			local rows = 0
			for _, b in ipairs(UI.rowPool) do if b.shown then rows = rows + 1 end end
			local t = CLOCK()
			C.BookRedraw()
			local draw = (CLOCK() - t) * 1000
			say("  the market (%s): %d items read in %d frames (%.1f s at 60 a second), the longest of them %.1f ms; %d rows, %d row frames; drawn again %.1f ms",
				m.filter, MK.queue and #MK.queue or 0, readFrames, readFrames / 60, worst, #UI.items, rows, draw)
			if two > 0 then wrong("%s: the market's read showed two statuses at once in %d frames", TAG, two) end
			if #UI.stops == 0 and readFrames > 0 then wrong("%s: the market's %s list holds no rows once read", TAG, m.filter) end
			if worst > 8 then wrong("%s: a frame of the market's %s read took %.1f ms", TAG, m.filter, worst) end
			local bound = math.ceil(3 * HarvestChecklist.BookList.viewH() / 20 + 2)
			if rows > bound then wrong("%s: the market's %s list shows %d row frames, a view holds %d", TAG, m.filter, rows, bound) end
			if draw > 8 then wrong("%s: the market's %s list drawn again in %.1f ms", TAG, m.filter, draw) end
			-- into each of its first items' pages and back, as the player steps through the list (the
			-- player, 2026-12-09: "laggy on every screen transition"): each press's work under 8 ms, and
			-- the list drawn again asks the game nothing (what it read when made is kept)
			local push, pop, popAsks, items = 0, 0, 0, 0
			HarvestChecklist.BookList.layStop(20)
			for k = 1, math.min(20, #UI.stops) do
				local it = UI.items[UI.stops[k]]
				if it and it.item then
					items = items + 1
					HarvestChecklist.BookList.choose(k)
					local t1 = CLOCK()
					page.pad.crossDown(); page.pad.crossUp()
					push = math.max(push, (CLOCK() - t1) * 1000)
					frames(2, 1 / 60)
					local a0 = asks
					local t2 = CLOCK()
					page.pad.circle()
					pop = math.max(pop, (CLOCK() - t2) * 1000)
					popAsks = popAsks + asks - a0
					frames(2, 1 / 60)
				end
			end
			say("  the market (%s): %d items' pages opened and left, the longest push %.1f ms, pop %.1f ms; the game asked what is held %d times as the list came back",
				m.filter, items, push, pop, popAsks)
			if push > 8 or pop > 8 then wrong("%s: the market's %s list: a push of %.1f ms, a pop of %.1f ms", TAG, m.filter, push, pop) end
			if popAsks > 0 then wrong("%s: the market's %s list asked the game %d times as it came back", TAG, m.filter, popAsks) end
		end
	end
	C_Item.GetItemCount = count
end
-- what the walking maps (ours, when the map stood on is placed where the client puts it) said of its cells
do
	local kinds, swum, cells = {}, 0, C.Map(MAP) and C.Map(MAP).cols * C.Map(MAP).rows or 0
	for _, kind in pairs(C.Off(MAP)) do kinds[kind] = (kinds[kind] or 0) + 1 end
	for _ in pairs(C.Swim(MAP)) do swum = swum + 1 end
	local maps = WC.Travel and WC.Travel.Maps[WALK_INST or -1]
	local tiles = 0
	for _ in pairs(maps and maps.tiles or {}) do tiles = tiles + 1 end
	say("  the walking maps on %d: %s; of its %d cells %d none, %d unreachable, %d elsewhere, %d water; %d tiles loaded",
		MAP, maps and "ours" or "none", cells, kinds.none or 0, kinds.unreachable or 0, kinds.elsewhere or 0, swum, tiles)
end
return out, bad
"""


def chunks():
    files = sorted(glob.glob(os.path.join(os.environ.get("LOCALAPPDATA", ""), "wow-companion", "harvest", "*", "*.txt")),
                   key=lambda p: (os.path.dirname(p), int(os.path.splitext(os.path.basename(p))[0])))
    return [open(p, encoding="utf-8").read() for p in files]


# what the replay's last pass hides (tcw.SECRETS): the game's answers a battleground or an instance
# keeps secret that leave the map a map (names, titles, quest states, a creature's tooltip, the
# player's class and side), with a creature's tooltip missing its second line besides
HIDDEN = [n for n in HIDEABLE if not n.startswith(("C_Map.", "C_CVar.", "C_Texture.", "C_GamePad.", "GetPlayerFacing"))]


# what Market.lua needs of Core and the game to read its history (none of its trading)
MARKET_STUBS = r"""
WC.Say, WC.Send = function() end, function() end
function WC.Saved(_, global) _G[global] = _G[global] or {} end
WC.House = WC.House or { Cut = function() return 0.05 end }
hooksecurefunc = hooksecurefunc or function() end
C_AuctionHouse = C_AuctionHouse or {}
UnitFactionGroup = function() return FACTION end
time = time or os.time
"""


def market_files():
    """The house's reads on this PC: Market's newest saved file, Blizzard's snapshots beside the
    addon (Sales.lua), the faction played last; None without them."""
    try:
        import game
    except ImportError:
        return None
    folder = game.addons()
    if not folder:
        return None
    saved = sorted(glob.glob(os.path.join(game.client(), "WTF", "Account", "*", "SavedVariables", "WowCompanion_Market.lua")),
                   key=os.path.getmtime)
    if not saved:
        return None
    sales = os.path.join(folder, "WowCompanion_Market", "Sales.lua")
    return saved[-1], sales if os.path.exists(sales) else None, game.faction() or "Horde"


def walking(lua, map_):
    """Our walking maps as the game has them (addon/WowCompanion_Walk*, loaded on demand through Travel), with the map stood on
    put where the client puts it (UiMapAssignment: its instance map, its top left and size), so the journal's
    points and the maps meet; without the client's tables, none (every square ground, as Sources says)."""
    try:
        import gamedata
        rows = gamedata.by(gamedata.table("UiMapAssignment"), "UiMapID").get(str(map_))
    except Exception:  # noqa: BLE001 (no client tables on this PC: the replay goes without walking maps)
        rows = None
    if not rows or len(rows) != 1:
        return
    a = rows[0]
    r = [float(a["Region_%d" % i]) for i in range(6)]
    if [float(a[k]) for k in ("UiMin_0", "UiMin_1", "UiMax_0", "UiMax_1")] != [0, 0, 1, 1]:
        return
    addons = os.path.join(ROOT, "addon")

    def files(name):
        toc = os.path.join(addons, name, name + ".toc")
        if not os.path.exists(toc):
            return None
        return [os.path.join(addons, name, line.strip()) for line in open(toc, encoding="utf-8") if line.strip().endswith(".lua")]

    # (the files' words handed over, run by Lua: a Python function holding the runtime, given to it, made a
    # cycle neither collector sees, and each pass's 1.5 GB stayed until the third ran out of memory)
    g = lua.globals()
    g.ADDON_FOUND = lambda name: files(name) is not None
    g.ADDON_LISTED = lambda name: bool(files(name))
    g.ADDON_FILES = lambda name: tuple(open(f, encoding="ascii").read() for f in files(name) or ())
    lua.execute("""
        C_AddOns = {
            GetAddOnInfo = function(name) return name, nil, nil, true, (not ADDON_LISTED(name)) and "MISSING" or nil end,
            LoadAddOn = function(name)
                for _, text in ipairs({ ADDON_FILES(name) }) do assert(loadstring(text))() end
                return ADDON_FOUND(name)
            end,
        }""")
    # (their tiles decoded by the stand-in's C_EncodingUtil, luagame's ENCODING: a stand-in of its own
    # here, base64 the identity, put the journal's checkpoint, written as the read ends, out of reach:
    # "attempt to call field 'SerializeCBOR'", every pass, 2026-12-09)
    g.WALK_MAP, g.WALK_INST, g.WALK_TOP, g.WALK_LEFT, g.WALK_W, g.WALK_H = map_, int(a["MapID"]), r[3], r[4], r[4] - r[1], r[3] - r[0]
    lua.execute("""
        local size, pos = C_Map.GetMapWorldSize, C_Map.GetWorldPosFromMapPos
        C_Map.GetMapWorldSize = function(map) if map == WALK_MAP then return WALK_W, WALK_H end return size(map) end
        C_Map.GetWorldPosFromMapPos = function(map, p)
            if map == WALK_MAP then return WALK_INST, { x = WALK_TOP - p.y * WALK_H, y = WALK_LEFT - p.x * WALK_W } end
            return pos(map, p)
        end""")


def run(texts, character, map_, x, y, preread, hide=(), market=None):
    lua = luagame.runtime()
    luagame.strict(lua)  # the stand-in's Known/Unknown (test_checklist_window's setup does the same)
    g = lua.globals()
    g.MAP, g.CHILD, g.PARENT, g.NEIGHBOUR, g.MW, g.MH = map_, -9, -1, -77, 1400.0, 933.0
    g.SEED = 1
    lua.execute(GAME)
    g.HIDE = lua.table_from({n: True for n in hide})
    g.TIPS = "one" if hide else "whole"
    lua.execute(SECRETS)
    g.CLOCK = lambda: luagame.cpu_ms() / 1000  # the work done, never the wall clock
    g.PX, g.PY = x, y
    lua.execute(SETUP)
    lua.execute(WAITING)
    walking(lua, map_)
    engine = open(os.path.join(CORE, "Engine.lua"), encoding="utf-8").read()
    lua.execute(re.search(r"(?ms)^(\s*)function WC\.ChildFrame\(.*?^\1end$", engine).group(0))
    for name in ("ItemNames.lua", "Background.lua", "Style.lua", "Nav.lua", "Chart.lua", "Aim.lua"):
        lua.execute(open(os.path.join(CORE, name), encoding="utf-8").read())
    lua.execute("WC.Problem = WC.Problem or function(text) error(text, 0) end")  # a job that throws: a failure here
    lua.execute(open(os.path.join(ROOT, "addon", "Harvest", "Model.lua"), encoding="utf-8").read())
    g.NOW = 1797000000
    g.HarvestDB = lua.table_from({"on": True, "seq": len(texts), "chunks": lua.table_from({i + 1: c for i, c in enumerate(texts)})})
    g.HarvestCharacterDB = lua.table_from({"id": character})
    g.WCPins = lua.table()
    # other players' records, as the game loads the data addons before the Compendium (its OptionalDeps)
    for name in ("Compendium_EGLink", "Compendium_DropTables"):
        data = os.path.join(ROOT, "addon", name)
        if os.path.exists(os.path.join(data, name + ".toc")):
            for line in open(os.path.join(data, name + ".toc"), encoding="utf-8"):
                if line.strip().endswith(".lua"):
                    lua.execute(open(os.path.join(data, line.strip()), encoding="utf-8").read())
    for name in FILES:
        if name == "Grid.lua":
            lua.execute("HarvestChecklist = HarvestChecklist or {}")
        lua.execute(open(os.path.join(ADDON, name), encoding="utf-8").read())
    if market:
        # the house's real reads: Market's saved scans and Blizzard's snapshots, read by Market.lua
        saved, sales, faction = market
        lua.execute(open(saved, encoding="utf-8", errors="replace").read())
        if sales:
            lua.execute(open(sales, encoding="utf-8", errors="replace").read())
        g.FACTION = faction
        lua.execute(MARKET_STUBS)
        for name in ("Market.lua", "Stats.lua"):
            lua.execute(open(os.path.join(ROOT, "addon", "WowCompanion_Market", name), encoding="utf-8").read())
        g.MARKET = True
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
    every, read = "--all" in args, "--read" in args
    for flag in ("--all", "--read"):
        if flag in args:
            args.remove(flag)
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
    # each pass its own Lua state, one after another (timed: see the header), each said as it ends
    market = market_files()
    passes = ((False, ()), (True, ()), (True, HIDDEN)) if every else ((True, ()),) if read else ((False, ()),)
    jobs = [(texts, character, map_, x, y, preread, hide, market if (preread and not hide and k == 0) else None)
            for k, (map_, x, y) in enumerate(spots)
            for preread, hide in passes]
    t = time.perf_counter()
    for job in jobs:
        out, bad = run(*job)
        for line in out:
            print(line)
        for line in bad:
            print("FAIL", line)
        print("  (%.0f s so far)" % (time.perf_counter() - t), flush=True)
        failed += len(bad)
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
