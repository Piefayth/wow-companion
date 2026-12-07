-- Our own navigation's arrow (player/research/own-navigation-plan-2026-12-05.md, stage 3): the nav
-- capability's aim and release, in place of Polestar's. Its callers go through WC.Aim (the one aim:
-- the Compendium's guide, Errands, the agents), which also pins every point.
--
-- A plain frame of ours over the play field, never the controller's (nothing on it is pressed): the
-- arrow turns toward the aim against the way the player faces (UnitPosition's north and west yards,
-- the aim's from C_Map.GetWorldPosFromMapPos, as Providers/Nav.lua's world and here; GetPlayerFacing:
-- 0 north, growing toward the west), the yards to it under it, the aim's words under those. Its art is
-- tools/make_arrow_art.py's round 3 (docs/looks.md): an arrowhead lying on the ground, lit by a light
-- fixed to the screen, so it is never one texture turned but a sheet of FRAMES headings (frame i turned
-- i / FRAMES of a turn counterclockwise): the nearest heading alone, turned the rest
-- of the way by its texture coordinates, its body and over it its highlight (ADD). The player picked Arrowhead or Broad and
-- judges them live: WC.Arrow.Look(name) shows that one ("Arrowhead" at load), then the other leaves.
-- Whoever aimed lets it go (WC.Aim.Release): reaching the place is theirs.
-- On another continent, or where the game gives no place (an instance) or no facing, the arrow is
-- gone and the words name the aim's map; on a taxi the whole arrow is. An aim at a map with no
-- place in the world is refused (nil) and lets the last aim go, so the arrow never points at an aim
-- no longer anyone's.
-- The way is the planner's (WowCompanion_Travel's T.Plan, loaded out of a fight when a way is first
-- wanted, run in background slices, at their run and swim speeds, from the player's height when Harvest's
-- fix gives one (H.Height: asked at an aim, a flight map and a landing, never for a way lost while walking,
-- each fix a blink of Blizzard's arrow and a journal point without its height)): its first walks (to a flight master, a boat's stop, an entrance or the
-- aim) are a path of corners over the walking maps, and the arrow follows the furthest point of that path
-- the player can walk to straight (T.Furthest: anywhere along a leg, not only its corners), looked for
-- again from every place the player moves to. Where something holds the line of sight back from going
-- further along the path, the needle turns to the corner of the maps' cells the line turns about (the
-- same direction, and it stays the direction as the player walks at it: the point in sight slides along
-- the path, the needle does not jump from corner to corner); else to the point itself. A look writes
-- what the needle turns to only when it is done, all at once, and a new way shows at its first look: until
-- then the needle keeps the last. No point of the path's leg in sight is a way wanted again (not while
-- falling down a drop of the way, nor where the player stands on no surface of the maps). The words say
-- the yards to the point in sight and on along the path to its end, and what is done there (a walk to the
-- aim itself says only the yards). The way is drawn on the minimap and the world map too (drawWay, below).
-- The player's height is not known between Harvest's fixes (UnitPosition gives none), so where surfaces
-- lie over each other they are taken to stand on whichever walks straight to the path: under a bridge the
-- way crosses, the arrow does not know they left it. A way is wanted at each aim,
-- each flight map opened (the nodes known may
-- have grown) and each time the player stops being moved by anything but their own feet (a taxi, a
-- boat, a lift, a loading screen, an instance: on a taxi, moved while their own speed is 0
-- (GetUnitSpeed), or no place), and planned at the first frame out of a fight with a place and a speed
-- to time it by; a newer plan replaces the older, which writes nothing. The flight nodes the character knows are kept
-- per character (WowCompanionNavKnown) from every flight map opened: there C_TaxiMap.GetAllTaxiNodes
-- of the continent lists the nodes it knows, whatever their state; away from a master the continents'
-- maps list every node of both sides, none undiscovered (measured 2026-12-06), so they say nothing.
-- Until the planner finds a way (or where it finds none: no walking maps, a place on no surface, no walk
-- and flight that reach), the arrow points at the aim itself, and its yards are a straight line's.
-- The Crown (the player's pick, 2026-12-05): inside a creature's area, a ring of twelve bars round the
-- needle, each way's as the Compendium gives it (Places.lua's T.Crown through WC.Aim.Crown; the
-- addon draws, never computes it): a bar as long (five steps) and as warm (WARMTH: cold slate blue,
-- neutral, amber, hot gold, muted for the TV) as the way's warmest ground, hollow and bronze where the
-- way holds only ground looked at too seldom (unknown, never cold), a dark notch through it where its
-- warmest was gone to, nothing where the way holds none of the area; the done mark at the middle
-- while the player stands on ground gone to and found empty. The ways are bearings (way k (k - 1) * 30
-- degrees clockwise from north), each a texture turned (SetRotation) with the player's facing. Each new aim or
-- release clears it.
--   nav.aim(map, x, y, label) -> true | nil    x, y the 0-100 map coordinates players quote
--   nav.release() -> true
--   nav.crown(ways, centre) -> true            ways as T.Crown's, centre "done" or nil; nil ways: none
--   WC.Arrow.At() -> c, x, y                   the point the needle turns to (the strip's reads, the tests)
local Style = WC.Style
local ART = [[Interface\AddOns\WowCompanion_Nav\Art\]]
local LOOKS = { Arrowhead = true, Broad = true }
local FRAMES, VERSION = 64, 3 -- tools/make_arrow_art.py's FRAMES, HEAD_VERSION
local TILT = math.sin(math.rad(52))             -- its ELEVATION: the ground's depth as the sheets show it
local SIDE = 96   -- units: the arrow's frame, the arrowhead about 50 across (the player, live: "kinda small"; Polestar's,
                  -- at its default scale, about 43). 173 pixels on the player's screen: the sheets are 256 a frame
                  -- (64 a frame, enlarged 2.7 times, was "extremely blurry", 2026-12-06)
local WIDE = 240  -- units: the aim's words wrap past this
local REACH = SIDE * 84 / 256 -- units: how far under its middle the arrowhead's art comes at any heading (measured on
                  -- the sheets: 44 clear pixels at least under it in a frame of 256); the words sit just under that
                  -- (under the frame they were 16 units lower: "a big gap", the player, 2026-12-06)

local frame = CreateFrame("Frame", nil, UIParent)
frame:SetSize(SIDE, SIDE)
frame:SetPoint("TOP", UIParent, "TOP", 0, -150)
frame:SetFrameStrata("MEDIUM")
frame:Hide()
-- the needle: the body and over it the highlight, each the sheet's frame nearest the heading, turned
-- the rest of the way (at most half a frame's step: 2.8 degrees on the ground, 3.6 on the screen) by its texture coordinates about
-- the frame's own middle: one arrow, exact at every heading. (Two frames crossfaded were two arrows
-- at once, their tips 6 pixels apart half way between: "two overlapping arrows", the player,
-- 2026-12-06. Texture:SetRotation turns the coordinates about the whole sheet's middle, into other
-- frames: measured.) The corners reach 11 pixels past the frame, inside its neighbour's empty margin (8 and 8).
local needle = {}
local layers = {}
-- The body's frames are 256 pixels in four sheets of sixteen, four a row (each file 1024 a side);
-- the highlight's, 128, in one sheet of eight a row.
for n, part in ipairs({ { "Body", "ARTWORK", "BLEND", 4, 4 }, { "Shine", "OVERLAY", "ADD", 1, 8 } }) do
	local t = frame:CreateTexture(nil, part[2])
	t:SetAllPoints()
	t:SetBlendMode(part[3])
	layers[n] = { tex = t, part = part[1], sheets = part[4], row = part[5] }
end
local look
-- the layer's sheet that holds frame i, shown; -> the frame's place in it
local function sheetOf(l, i)
	local per = FRAMES / l.sheets
	local k = math.floor(i / per)
	if l.at ~= k or l.look ~= look then
		l.at, l.look = k, look
		l.tex:SetTexture(ART .. look .. l.part .. (l.sheets > 1 and (k + 1) or "") .. "-" .. VERSION)
	end
	return i % per
end
local was -- the heading last shown
-- the needle turned to heading (radians counterclockwise from up); nothing done for the heading shown
function needle.Turn(heading)
	if heading == was then return end
	was = heading
	local f = (heading / (2 * math.pi) % 1) * FRAMES
	local near = math.floor(f + 0.5)
	local i = near % FRAMES -- a heading a hair under a whole turn is frame 0, never 64
	-- what is left, as the screen shows it: the sheets see the ground at a tilt, so a turn on the
	-- ground is more of one on the screen across the view and less along it
	local th = near / FRAMES * 2 * math.pi
	local a = (f - near) / FRAMES * 2 * math.pi * TILT / (math.cos(th) ^ 2 * TILT ^ 2 + math.sin(th) ^ 2)
	-- the frame's corners (upper left, lower left, upper right, lower right) turned by a about its middle
	for _, l in ipairs(layers) do
		local j, side = sheetOf(l, i), 1 / l.row
		local cu, cv, h = (j % l.row + 0.5) * side, (math.floor(j / l.row) + 0.5) * side, side / 2
		local c, s = math.cos(a) * h, math.sin(a) * h
		l.tex:SetTexCoord(cu - c + s, cv - s - c, cu - c - s, cv - s + c, cu + c + s, cv + s - c, cu + c - s, cv + s + c)
	end
end
function needle.Show()
	if needle.shown then return end
	needle.shown = true
	for _, l in ipairs(layers) do l.tex:Show() end
end
function needle.Hide()
	if needle.shown == false then return end
	needle.shown = false
	for _, l in ipairs(layers) do l.tex:Hide() end
end
WC.Arrow = {}
-- the look shown (the player judging Arrowhead and Broad live, through the strip); -> the look now
function WC.Arrow.Look(name)
	if LOOKS[name] then
		look = name
		for _, l in ipairs(layers) do sheetOf(l, l.at and l.at * FRAMES / l.sheets or 0) end
	end
	return look
end
WC.Arrow.Look("Arrowhead")
local words = Style.Font(frame, Style.FONT.caption, Style.PARCHMENT)
words:SetPoint("TOP", frame, "CENTER", 0, -REACH - 2)
words:SetJustifyH("CENTER")
local label = Style.Font(frame, Style.FONT.caption, Style.LABEL)
label:SetPoint("TOP", words, "BOTTOM", 0, -2)
label:SetWidth(WIDE)
label:SetJustifyH("CENTER")
-- over the world, not a panel: outlined, or they are lost on bright ground (the player, 2026-12-06)
for _, fs in ipairs({ words, label }) do
	local face, size = fs:GetFont()
	fs:SetFont(face, size, "OUTLINE")
end

local RING = 150 -- units: the Crown's square, its middle the needle's (its bars from 40 to 70 out)
local WARMTH = { { 0, 0.42, 0.52, 0.62 }, { 0.35, 0.50, 0.50, 0.48 }, { 0.7, 0.84, 0.58, 0.30 }, { 1, 0.98, 0.82, 0.50 } }
local HOLLOW = Style.BRONZE
local crown = CreateFrame("Frame", nil, frame)
crown:SetSize(RING, RING)
crown:SetPoint("CENTER", frame, "CENTER")
crown:Hide()
local bars, notches = {}, {}
for k = 1, 12 do
	bars[k] = crown:CreateTexture(nil, "BACKGROUND")
	bars[k]:SetAllPoints()
	notches[k] = crown:CreateTexture(nil, "BORDER")
	notches[k]:SetAllPoints()
	notches[k]:SetTexture(ART .. "CrownNotch-1")
end
local done = crown:CreateTexture(nil, "BORDER")
done:SetSize(68, 68)
done:SetPoint("CENTER")
done:SetTexture(ART .. "CrownDone-1")
local function colour(w)
	for i = 2, #WARMTH do
		local a, b = WARMTH[i - 1], WARMTH[i]
		if w <= b[1] then
			local t = (w - a[1]) / (b[1] - a[1])
			return a[2] + (b[2] - a[2]) * t, a[3] + (b[3] - a[3]) * t, a[4] + (b[4] - a[4]) * t
		end
	end
	local top = WARMTH[#WARMTH]
	return top[2], top[3], top[4]
end
-- the Crown's ways drawn; turned (turn) to the facing only when it changed, the shown bars alone
local turned -- the facing the bars were last turned to
local function turn(facing)
	if facing == turned then return end
	turned = facing
	for k = 1, 12 do
		local r = -(k - 1) * math.pi / 6 - facing
		if bars[k]:IsShown() then bars[k]:SetRotation(r) end
		if notches[k]:IsShown() then notches[k]:SetRotation(r) end
	end
end
local function ring(ways, centre)
	turned = nil
	words:SetPoint("TOP", frame, "CENTER", 0, -(ways and RING / 2 or REACH) - 2) -- under the Crown while it shows
	if not ways then
		crown:Hide()
		return
	end
	for k = 1, 12 do
		local way = ways[k]
		if not way then
			bars[k]:Hide()
		elseif way.unknown then
			bars[k]:SetTexture(ART .. "CrownHollow-1")
			bars[k]:SetVertexColor(HOLLOW[1], HOLLOW[2], HOLLOW[3])
			bars[k]:Show()
		else
			bars[k]:SetTexture(ART .. "CrownBar" .. (1 + math.min(4, math.floor(way.w * 5))) .. "-1")
			bars[k]:SetVertexColor(colour(way.w))
			bars[k]:Show()
		end
		notches[k]:SetShown(way ~= nil and way.notched == true)
	end
	done:SetShown(centre == "done")
	crown:Show()
end

local aim -- { cont, north, west (the aim's), where (its map's name), way ({ c, path ({ x, y, o, drop } ...:
          -- its corners, T.Walk's), rest (rest[k]: the yards from corner k to the path's end), k (the leg the
          -- point in sight is on: from corner k), text, looking (a look under way), stood (north, west:
          -- where the last look looked from), drawn, from (the leg drawn from, and the point: drawWay) }),
          -- to (what the needle turns to and the words count, as the last look found: { c, x, y (the point:
          -- the cells' corner the line of sight turns about, else the point in sight), hx, hy (the furthest
          -- point of the way in sight), rest (the yards from it to the path's end), text }; none: the aim
          -- itself), want (a way wanted: true, from the player's height; "again", off the way, without the
          -- fix), planning (a plan under way), asked (the plan asked for last), job (the planner's last) }
local secret = issecretvalue or function() return false end
local function known(...)
	for i = 1, select("#", ...) do
		local v = select(i, ...)
		if v == nil or secret(v) then return false end
	end
	return true
end

local shown -- the words last set, so a frame sets them only when they change
local yardsShown, doingShown -- the whole yards and what is done at the way's end, while the words say those
local function say(text)
	yardsShown = nil
	if text ~= shown then
		shown = text
		words:SetText(text)
	end
end
-- the words for yards to go and what is done where the walk ends (none: the yards alone): written only when
-- the whole yards or what is done changed, so a frame that changes neither makes no string
local function sayYards(yards, doing)
	local whole = math.floor(yards)
	if whole == yardsShown and doing == doingShown then return end
	say(doing and ("%d yd, %s"):format(whole, doing) or ("%d yd"):format(whole))
	yardsShown, doingShown = whole, doing
end

local DOING = { flight = "fly to %s", ride = "board", enter = "enter" } -- what is done where the walk ends

WC.Saved("WowCompanion_Nav", "WowCompanionNavKnown")
local function knows(n) return WowCompanionNavKnown[n] == true end

-- the way on the minimap and the world map (the pins capability's route, WowCompanion_Pins' Route.lua): from
-- where the player stands to the point of the way in sight, on along the walks under way, then each leg after
-- them (a flight along its masters' tracks, a boat or zeppelin from stop to stop, walks along their corners),
-- a mark where each flight or ride begins; none without a way
-- the legs after the walks under way as lines and marks, once a way: a flight along its masters' tracks
-- joined as the server flies them (Travel.lua: from one path's next to last point to the next's second,
-- never through the master between), straight where players fly a path off its track; a boat or zeppelin
-- straight from stop to stop on one continent
local function laterLegs(way)
	local D = WC.Travel.Data
	local lines, marks = {}, {}
	local prev = way.legs[way.walks].to
	for k = way.walks + 1, #way.legs do
		local l = way.legs[k]
		if l.kind == "walk" then
			lines[#lines + 1] = { c = l.to.c, kind = "walk", later = true, pts = l.path }
		elseif l.kind == "flight" then
			marks[#marks + 1] = { c = prev.c, x = prev.x, y = prev.y }
			-- each hop's track, nil where players fly it off its track
			local tracks, at = {}, prev.node
			for h, hop in ipairs(l.hops) do
				local f = D.flights[at] and D.flights[at][hop]
				tracks[h] = f and not f.seconds and f.track or false
				at = hop
			end
			local pts = { { x = prev.x, y = prev.y } }
			for h, hop in ipairs(l.hops) do
				local t = tracks[h]
				-- joined where both paths keep their tracks: the first point after the master flown through
				-- and the last before it left out
				local joinBefore, joinAfter = h > 1 and t and tracks[h - 1], t and tracks[h + 1]
				if t then
					for i = joinBefore and 4 or 1, joinAfter and #t - 5 or #t - 2, 3 do pts[#pts + 1] = { x = t[i], y = t[i + 1] } end
				end
				if not joinAfter then pts[#pts + 1] = { x = D.nodes[hop].x, y = D.nodes[hop].y } end
			end
			lines[#lines + 1] = { c = prev.c, kind = "flight", later = true, pts = pts }
		elseif l.kind == "ride" then
			marks[#marks + 1] = { c = prev.c, x = prev.x, y = prev.y }
			if l.to.c == prev.c then
				lines[#lines + 1] = { c = prev.c, kind = "ride", later = true, pts = { { x = prev.x, y = prev.y }, { x = l.to.x, y = l.to.y } } }
			end
		end
		prev = l.to
	end
	return lines, marks
end

-- the way drawn from its point in sight (hx, hy, on the leg from corner k); none: no way drawn. On the leg
-- drawn last only the point moves (the route reads it as it is)
local function drawWay(way, k, hx, hy)
	if not WC.Has("pins", "route") then return end
	if not way then
		WC.Use("pins").route(nil)
		return
	end
	if way.drawn == k then
		way.from.x, way.from.y = hx, hy
		return
	end
	if not way.later then way.later, way.marks = laterLegs(way) end
	way.drawn, way.from = k, { x = hx, y = hy }
	local here = { way.from }
	for i = k + 1, #way.path do here[#here + 1] = way.path[i] end
	local lines = { { c = way.c, kind = "walk", from = true, pts = here } }
	for _, l in ipairs(way.later) do lines[#lines + 1] = l end
	WC.Use("pins").route(lines, way.marks)
end

-- the planner run from where the player stands to the aim (from their height when height is asked for and
-- Harvest's fix gives one): the aim's way when it is done, unless a newer plan or aim began
local function plan(height)
	if not WC.Travel then C_AddOns.LoadAddOn("WowCompanion_Travel") end
	local T = WC.Travel
	if not T then return end
	local a, asked = aim, {}
	a.planning, a.asked = true, asked
	local function go(z)
		if aim ~= a or a.asked ~= asked then return end
		local north, west, _, cont = UnitPosition("player")
		local _, run, _, swim = GetUnitSpeed("player")
		if InCombatLockdown() or not known(north, west, cont, run, swim) or run <= 0 or swim <= 0 then
			a.planning, a.want = false, height and true or "again"
			return
		end
		local job = T.Plan({ c = cont, x = north, y = west, z = z }, { c = a.cont, x = a.north, y = a.west },
			GetServerTime(), knows, { run = run, swim = swim })
		a.job = job
		WC.Background(function(stop)
			if aim ~= a or a.job ~= job then return true end
			if not job.Step(function() return debugprofilestop() < stop end) then return false end
			a.planning = false
			local legs, i = job.legs, 1
			if not legs then
				a.way, a.to = nil, nil
				drawWay(nil)
				return true
			end
			local path = {}
			for k = 1, #legs do
				if legs[k].kind ~= "walk" then break end
				i = k
				for m, p in ipairs(legs[k].path) do
					if m > 1 or #path == 0 then path[#path + 1] = p end
				end
			end
			local after = legs[i + 1]
			local rest = { [#path] = 0 }
			for k = #path - 1, 1, -1 do
				rest[k] = rest[k + 1] + math.sqrt((path[k + 1].x - path[k].x) ^ 2 + (path[k + 1].y - path[k].y) ^ 2)
			end
			-- shown at its first look (the next frame's), from where the player stands then
			a.way = { c = cont, path = path, rest = rest, k = 1, text = after and DOING[after.kind]:format(after.name or ""),
				legs = legs, walks = i }
			return true
		end)
	end
	local H = Harvest
	if not (height and H and H.Height and H.Height(go)) then go(nil) end
end

local function cellOf(v) return math.floor(v / WC.Travel.CELL) end
-- whether the cell (cx, cy) is one of a drop's: the cells from its top p's straight to its landing q's
local function falling(p, q, cx, cy)
	local px, py, qx, qy = cellOf(p.x), cellOf(p.y), cellOf(q.x), cellOf(q.y)
	return (cx == px and cx == qx and (cy - py) * (cy - qy) <= 0) or (cy == py and cy == qy and (cx - px) * (cx - qx) <= 0)
end

-- the furthest point of the way in sight from where the player stands, looked for in the background from
-- the leg the last was on: on along each leg whose end is in sight, over a drop once they stand in the cell
-- of its top, to the first leg only part in sight (T.Furthest); a leg with no point in sight: the leg before
-- it, and so back (the player stepped back round a corner; never back up a drop). Written (aim.to, the way's
-- leg, its drawing) only when done. No point of any leg in sight: a way wanted again, unless one is being
-- planned or the player is falling down the way's drop to the leg. Where the player stands on no surface of
-- the maps nothing is written (a way not yet shown shows nothing of the way before it: the aim itself). A
-- look that throws is over (the next place looks again).
-- One look at a time, its state here and its work one function, so a look makes nothing (a closure, a place
-- and a clock's closure a look, and one more a slice, were a player's every step): a (the aim) and way it
-- looks along, here (the place looked from), cx, cy (its cell), k (the leg come to), back (a leg gone back to:
-- its end in sight is its furthest point, not the leg after's start), stop (the slice's end). A look begun
-- while another waits takes its place (a way has one look at a time; a newer way's is the one wanted).
local L = { here = {} }
local function more() return debugprofilestop() < L.stop end
local function lookSome()
	local a, way = L.a, L.way
	if aim ~= a or a.way ~= way then return true end
	local T = WC.Travel
	local here, path, cx, cy = L.here, way.path, L.cx, L.cy
	local k, back = L.k, L.back
	local t, vx, vy = 0, nil, nil
	while true do
		local p, q = path[k], path[k + 1]
		local f, x, y
		if q and q.drop and cx == cellOf(p.x) and cy == cellOf(p.y) then
			f = 1
		elseif not q or q.drop then
			-- the way's end, or a drop's top: only the point itself
			f, x = T.Sight(here, p, more)
			f = f and 0
		else
			f, x, y = T.Furthest(here, p, q, more)
		end
		if f == nil then
			L.k, L.back = k, back
			return false
		end
		if not f then
			if x == "nowhere" then
				way.looking = false
				if not way.drawn and a.to then
					a.to = nil
					drawWay(nil)
				end
				return true
			end
			if p.drop then
				way.looking = false
				if falling(path[k - 1], p, cx, cy) then break end
				if not a.planning then a.want = a.want or "again" end
				return true
			end
			if k == 1 then
				way.looking = false
				if not a.planning then a.want = a.want or "again" end
				return true
			end
			k, back = k - 1, true
		elseif f < 1 or back then
			t, vx, vy = f, x, y
			break
		else
			k = k + 1
		end
		-- (a leg looked along: on to another only while the slice lasts)
		if not more() then
			L.k, L.back = k, back
			return false
		end
	end
	way.looking, way.k = false, k
	local p, q = path[k], path[k + 1]
	local to = a.to or {}
	to.hx, to.hy, to.rest = p.x, p.y, way.rest[k]
	if t > 0 then
		to.hx, to.hy = p.x + (q.x - p.x) * t, p.y + (q.y - p.y) * t
		to.rest = math.sqrt((q.x - to.hx) ^ 2 + (q.y - to.hy) ^ 2) + way.rest[k + 1]
	end
	to.c, to.x, to.y, to.text = way.c, vx or to.hx, vy or to.hy, way.text
	a.to = to
	drawWay(way, k, to.hx, to.hy)
	return true
end
local function lookJob(stop)
	L.stop = stop
	local ok, done = pcall(lookSome)
	if ok then return done end
	L.way.looking = false
	error(done, 0)
end
local function look(north, west, cont)
	local way = aim.way
	way.looking, way.stood = true, way.stood or {}
	way.stood.north, way.stood.west = north, west
	L.a, L.way, L.k, L.back = aim, way, way.k, false
	L.here.c, L.here.x, L.here.y = cont, north, west
	L.cx, L.cy = cellOf(north), cellOf(west)
	WC.Background(lookJob)
end

local carried, was -- moved last frame by anything but the player's own feet; the place then ({ cont, north, west }, cont nil: none)
was = {}
frame:SetScript("OnUpdate", function()
	local north, west, _, cont = UnitPosition("player")
	local here = known(north, west, cont)
	local speed, run, _, swim = GetUnitSpeed("player")
	local moved = here and was.cont and (cont ~= was.cont or north ~= was.north or west ~= was.west)
	local now = UnitOnTaxi("player") or not here or (moved and known(speed) and speed == 0)
	if carried and not now then aim.want = true end
	carried = now
	was.cont, was.north, was.west = here and cont or nil, north, west
	-- carried (a taxi, a boat, a lift, a loading screen), the way from where the player stood is gone
	-- (planned again when they stop being carried)
	if now and aim.way then
		aim.way, aim.to = nil, nil
		drawWay(nil)
	end
	if UnitOnTaxi("player") then
		frame:SetAlpha(0)
		return
	end
	frame:SetAlpha(1)
	-- (no speed, no seconds to plan by)
	if aim.want and here and not InCombatLockdown() and known(run, swim) and run > 0 and swim > 0 then
		local height = aim.want == true
		aim.want = false
		plan(height)
	end
	local facing = GetPlayerFacing()
	local way = aim.way
	if way and here and cont == way.c and not way.looking and not InCombatLockdown() then
		local s = way.stood
		if not s or s.north ~= north or s.west ~= west then look(north, west, cont) end
	end
	local to = aim.to
	local c, n, w = aim.cont, aim.north, aim.west
	if to then c, n, w = to.c, to.x, to.y end
	if not (here and known(facing) and cont == c) then
		needle.Hide()
		crown:SetAlpha(0)
		say(aim.where)
		return
	end
	local dn, dw = n - north, w - west
	local yards
	if to then
		yards = math.sqrt((to.hx - north) ^ 2 + (to.hy - west) ^ 2) + to.rest
	else
		yards = math.sqrt(dn * dn + dw * dw)
	end
	needle.Show()
	-- (standing on the point itself there is no way to it to show: the needle as it was)
	if dn ~= 0 or dw ~= 0 then needle.Turn(math.atan2(dw, dn) - facing) end
	crown:SetAlpha(1)
	if crown:IsShown() then turn(facing) end
	sayYards(yards, to and to.text or nil)
end)
function WC.Arrow.At()
	if not aim then return nil end
	local to = aim.to
	if to then return to.c, to.x, to.y end
	return aim.cont, aim.north, aim.west
end

-- the nodes the open flight map lists, all the character knows on its continent (Blizzard's own map's
-- read: C_TaxiMap.GetAllTaxiNodes of the continent)
frame:RegisterEvent("TAXIMAP_OPENED")
frame:SetScript("OnEvent", function()
	local m = C_Map.GetBestMapForUnit("player")
	for _ = 1, 8 do
		local info = m and C_Map.GetMapInfo(m)
		if not info or info.mapType == Enum.UIMapType.Continent then break end
		m = info.parentMapID
	end
	local grew
	for _, n in ipairs(m and C_TaxiMap.GetAllTaxiNodes(m) or {}) do
		if known(n.nodeID) and not WowCompanionNavKnown[n.nodeID] then
			WowCompanionNavKnown[n.nodeID], grew = true, true
		end
	end
	if grew and aim then aim.want = true end
end)

local function release()
	aim, carried, was.cont = nil, nil, nil
	ring(nil)
	drawWay(nil)
	frame:Hide()
	return true
end

WC.Provide("nav", "WowCompanion_Nav", {
	aim = function(map, x, y, text)
		local ok, cont, pos = pcall(C_Map.GetWorldPosFromMapPos, map, CreateVector2D(x / 100, y / 100))
		if not (ok and cont and pos) then
			release()
			return nil
		end
		local north, west = pos:GetXY()
		local info = C_Map.GetMapInfo(map)
		aim = { cont = cont, north = north, west = west, where = info and info.name or "", want = true }
		ring(nil)
		drawWay(nil)
		label:SetText(text or "")
		shown, yardsShown = nil, nil
		frame:Show()
		return true
	end,
	release = release,
	crown = function(ways, centre)
		if not aim then return nil end
		ring(ways, centre)
		return true
	end,
}, { addon = "WowCompanion_Nav", rank = 20 })
