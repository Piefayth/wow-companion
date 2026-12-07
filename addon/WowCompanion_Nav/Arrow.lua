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
-- then the needle keeps the last. Movement, speed changes and (when there is a timetable) the server clock
-- request one search at a time. Once it finishes, both ways are timed from the same position at today's
-- speeds and departures, including the straight walk to their points in sight. Only a strictly faster
-- way replaces one still in sight. The next search takes the newest position. The words say
-- the yards to the point in sight and on along the path to its end, and what is done there (a walk to the
-- aim itself says only the yards). The way is drawn on the minimap and the world map too (drawWay, below).
-- The player's height is not known between Harvest's fixes (UnitPosition gives none), so where surfaces
-- lie over each other they are taken to stand on whichever walks straight to the path: under a bridge the
-- way crosses, the arrow does not know they left it. A way is wanted at each aim,
-- each flight map opened (the nodes known may
-- have grown) and each time the player stops being moved by anything but their own feet (a taxi
-- (UnitOnTaxi), a loading screen (LOADING_SCREEN_ENABLED / PLAYER_LEAVING_WORLD to
-- LOADING_SCREEN_DISABLED), an instance (no place), another continent, or a boat/zeppelin/lift whose
-- position changes across frames while own speed stays 0 (was.speed == 0 and speed == 0; stopping on
-- one's own feet has was.speed > 0 and never counts)), and planned at the first frame out of a fight
-- with a place and a speed to time it by. The flight nodes the character knows are kept
-- per character (WowCompanionNavKnown) from every flight map opened: there C_TaxiMap.GetAllTaxiNodes
-- of the continent lists the nodes it knows, whatever their state; away from a master the continents'
-- maps list every node of both sides, none undiscovered (measured 2026-12-06), so they say nothing.
-- Until the planner finds a way (or where it finds none: no walking maps, a place on no surface, no walk
-- and flight that reach), the arrow points at the aim itself, and its yards are a straight line's, said with
-- why: "planning" until a plan answers (from the aim, a flight map opened or a landing: a way wanted anew),
-- "no way" when the last plan found none, "plan failed" when it threw (its error a problem, Background's).
-- The planner keeps each aim's walks between fixed places (a.walked: Plan.lua), so a plan again as the
-- player moves walks only the walks from where they stand.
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

local aim -- owns the active search, its completed candidate, the displayed way and its look; none: why no way
          -- is shown when a plan answered none (nil: none answered yet, "planning"); walked: Plan.lua's kept walks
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
local function laterLegs(way, pace)
	local D = WC.Travel.Data
	local lines, marks = {}, {}
	local prev = way.legs[way.walks].to
	for k = way.walks + 1, #way.legs do
		pace()
		local l = way.legs[k]
		if l.kind == "walk" then
			lines[#lines + 1] = { c = l.to.c, kind = "walk", later = true, pts = l.path }
		elseif l.kind == "flight" then
			marks[#marks + 1] = { c = prev.c, x = prev.x, y = prev.y }
			-- each hop's track, nil where players fly it off its track
			local tracks, at = {}, prev.node
			for h, hop in ipairs(l.hops) do
				pace()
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
					for i = joinBefore and 4 or 1, joinAfter and #t - 5 or #t - 2, 3 do
						pace()
						pts[#pts + 1] = { x = t[i], y = t[i + 1] }
					end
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
local function drawWay(way, k, hx, hy, pace)
	if not WC.Has("pins", "route") then return end
	if not way then
		WC.Use("pins").route(nil)
		return
	end
	if way.drawn == k then
		way.from.x, way.from.y = hx, hy
		return
	end
	if not way.later then way.later, way.marks = laterLegs(way, pace) end
	local from = { x = hx, y = hy }
	local here = { from }
	for i = k + 1, #way.path do
		pace()
		here[#here + 1] = way.path[i]
	end
	local lines = { { c = way.c, kind = "walk", from = true, pts = here } }
	for _, l in ipairs(way.later) do pace() lines[#lines + 1] = l end
	way.drawn, way.from = k, from
	WC.Use("pins").route(lines, way.marks)
end

-- Both jobs share WC.Background's frame deadline. A search can run beside the displayed way's look;
-- the two looks in a comparison run in sequence (T.Furthest owns one resumable ray).
local function background(a, field, work, reusable)
	local stop
	local function more() return debugprofilestop() < stop end
	local function pace() if not more() then coroutine.yield() end end
	local co = coroutine.create(function()
		repeat
			work(more, pace)
			if reusable then coroutine.yield(true) end
		until not reusable
		return true
	end)
	local function job(deadline)
		if aim ~= a or a[field] ~= job then return true end
		stop = deadline
		local ok, done = coroutine.resume(co)
		if ok and not done then return false end
		a[field] = nil
		if not ok then
			if reusable then a.looker = nil else a.none = "plan failed" end
			error(done, 0)
		end
		return true
	end
	a[field] = job
	WC.Background(job)
	return job
end

local function distance(x, y, p) return math.sqrt((x - p.x) ^ 2 + (y - p.y) ^ 2) end

-- The initial uninterrupted walk and its suffix lengths. Later walks keep their two terrain lengths
-- too: all can be priced at either speed without a second path search.
local function wayOf(legs, cont, pace)
	local way = { legs = legs, c = cont, path = {}, rest = {}, water = {}, k = 1 }
	for i, l in ipairs(legs) do
		pace()
		if l.kind == "walk" then
			local yards, swim = 0, 0
			for m, p in ipairs(l.path) do
				pace()
				if m > 1 then
					yards = yards + distance(p.x, p.y, l.path[m - 1])
					swim = swim + (p.swim or 0)
				end
				if not way.text and (m > 1 or #way.path == 0) then way.path[#way.path + 1] = p end
			end
			if not way.text then way.walks = i end
			l.yards, l.swim = yards, swim
		elseif not way.text then
			way.text = DOING[l.kind]:format(l.name or "")
		end
	end
	local path = way.path
	way.rest[#path], way.water[#path] = 0, 0
	for i = #path - 1, 1, -1 do
		pace()
		local p, q = path[i], path[i + 1]
		way.rest[i] = distance(p.x, p.y, q) + way.rest[i + 1]
		way.water[i] = (q.swim or 0) + way.water[i + 1]
	end
	return way
end

local function plan(a, height)
	if not WC.Travel then C_AddOns.LoadAddOn("WowCompanion_Travel") end
	local T = WC.Travel
	if height then a.none = nil end
	if not T then
		a.none = "no way"
		return
	end
	local request = {}
	a.search = request
	local function go(z)
		if aim ~= a or a.search ~= request then return end
		local x, y, _, c = UnitPosition("player")
		local _, run, _, swim = GetUnitSpeed("player")
		if InCombatLockdown() or not known(x, y, c, run, swim) or run <= 0 or swim <= 0 then
			a.search, a.want = nil, height
			return
		end
		local now = GetServerTime()
		a.x, a.y, a.c, a.run, a.swim, a.time = x, y, c, run, swim, now
		background(a, "search", function(more, pace)
			local job = T.Plan({ c = c, x = x, y = y, z = z }, { c = a.cont, x = a.north, y = a.west },
				now, knows, { run = run, swim = swim }, a.walked)
			a.scheduled = job.scheduled
			while not job.Step(more) do coroutine.yield() end
			a.pending = job.legs and wayOf(job.legs, c, pace) or false
			a.none = not job.legs and "no way" or nil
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

-- Look forward along visible legs and back around a corner when needed. A drop is followed
-- from its top to its landing. Return the needle, yards and swimming yards for this position.
local function along(way, here, more, pace)
	local T, path, k = WC.Travel, way.path, way.k
	local cx, cy = cellOf(here.x), cellOf(here.y)
	local back
	while true do
		local p, q = path[k], path[k + 1]
		local f, vx, vy, water
		if q and q.drop and cx == cellOf(p.x) and cy == cellOf(p.y) then
			f = 1
		elseif not q or q.drop then
			local seen, wet = T.Sight(here, p, more)
			f, water = seen and 0 or seen, wet
		else
			f, vx, vy, water = T.Furthest(here, p, q, more)
		end
		if f == nil then
			coroutine.yield()
		elseif f == false and p.drop and falling(path[k - 1], p, cx, cy) then
			return k, p.x, p.y, p.x, p.y, way.rest[k], way.water[k]
		elseif f == false then
			if k == 1 or p.drop or vx == "nowhere" or water == "nowhere" then return end
			k, back = k - 1, true
		elseif f < 1 or back then
			local hx, hy, rest, wet = p.x, p.y, way.rest[k], way.water[k]
			if q and not q.drop then
				hx, hy = p.x + (q.x - p.x) * f, p.y + (q.y - p.y) * f
				rest, wet = distance(hx, hy, q) + way.rest[k + 1], way.water[k + 1]
			end
			return k, vx or hx, vy or hy, hx, hy, rest, (water or 0) + wet
		else
			k = k + 1
		end
		pace()
	end
end

local function remaining(way, here, run, swim, now, more, pace)
	if not way or way.c ~= here.c then return end
	local k, x, y, hx, hy, rest, wet = along(way, here, more, pace)
	if not k then return end
	local yards = math.sqrt((here.x - hx) ^ 2 + (here.y - hy) ^ 2) + rest
	local seconds = (yards - wet) / run + wet / swim
	for i = way.walks + 1, #way.legs do
		pace()
		local l = way.legs[i]
		if l.kind == "walk" then seconds = seconds + (l.yards - l.swim) / run + l.swim / swim
		elseif l.kind == "ride" then seconds = WC.Travel.RideArrival(way.legs[i - 1].to, l.to, now + seconds) - now
		elseif l.kind == "flight" then seconds = seconds + l.seconds end
	end
	return seconds, k, x, y, hx, hy, rest
end

local function look(a, north, west, cont, run, swim)
	local here = a.here
	here.x, here.y, here.c, here.run, here.swim = north, west, cont, run, swim
	if a.looker then
		a.looking = a.looker
		WC.Background(a.looker)
		return
	end
	a.looker = background(a, "looking", function(more, pace)
		local candidate, shown = a.pending, a.way
		local now, run, swim = GetServerTime(), here.run, here.swim
		local old, k, x, y, hx, hy, rest = remaining(shown, here, run, swim, now, more, pace)
		local new, nk, nx, ny, nhx, nhy, nr = remaining(candidate, here, run, swim, now, more, pace)
		if new and (not old or new < old) then
			shown, k, x, y, hx, hy, rest = candidate, nk, nx, ny, nhx, nhy, nr
		elseif not old then
			if candidate == nil then return end
			shown = nil
		end
		if shown then
			drawWay(shown, k, hx, hy, pace)
			shown.k, shown.x, shown.y, shown.hx, shown.hy, shown.left = k, x, y, hx, hy, rest
		elseif a.way then drawWay(nil) end
		a.way = shown
		if candidate ~= nil then a.pending = nil end
	end, true)
end

local loading = false -- between LOADING_SCREEN_ENABLED / PLAYER_LEAVING_WORLD and LOADING_SCREEN_DISABLED
local carried, was -- moved last frame by anything but the player's own feet; the place and own speed then ({ cont, north, west, speed }, cont nil: none)
was = {}
frame:SetScript("OnUpdate", function()
	local north, west, _, cont = UnitPosition("player")
	local here = known(north, west, cont)
	local speed, run, _, swim = GetUnitSpeed("player")
	local speedKnown = known(speed)
	local moved = here and was.cont and (cont ~= was.cont or north ~= was.north or west ~= was.west)
	local jumped = here and was.cont and cont ~= was.cont
	local drifting = moved and speedKnown and speed == 0 and was.speed == 0
	local now = loading or UnitOnTaxi("player") or not here or jumped or drifting
	if carried and not now then aim.want = true end
	carried = now
	was.cont, was.north, was.west, was.speed = here and cont or nil, north, west, speedKnown and speed or nil
	-- carried (a taxi, a boat, a lift, a loading screen), the way from where the player stood is gone
	-- (planned again when they stop being carried)
	if now then
		aim.search, aim.pending, aim.looking, aim.looker = nil, nil, nil, nil
		if aim.way then aim.way = nil drawWay(nil) end
	end
	-- hidden on a taxi, and in a battleground or arena (the aim is kept and shows again on leaving:
	-- the player, 2026-12-07)
	local _, instance = IsInInstance()
	if UnitOnTaxi("player") or instance == "pvp" or instance == "arena" then
		frame:SetAlpha(0)
		return
	end
	frame:SetAlpha(1)
	if not now and not InCombatLockdown() and known(run, swim) and run > 0 and swim > 0 then
		if not aim.search and aim.pending == nil and (aim.want or aim.c ~= cont or aim.x ~= north
			or aim.y ~= west or aim.run ~= run or aim.swim ~= swim or aim.scheduled and aim.time ~= GetServerTime()) then
			local height = aim.want
			aim.want = nil
			plan(aim, height)
		end
		if not aim.looking and (aim.pending ~= nil or aim.way and (aim.here.c ~= cont or aim.here.x ~= north or aim.here.y ~= west)) then
			look(aim, north, west, cont, run, swim)
		end
	end
	local facing = GetPlayerFacing()
	local to = aim.way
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
		yards = math.sqrt((to.hx - north) ^ 2 + (to.hy - west) ^ 2) + to.left
	else
		yards = math.sqrt(dn * dn + dw * dw)
	end
	needle.Show()
	-- (standing on the point itself there is no way to it to show: the needle as it was)
	if dn ~= 0 or dw ~= 0 then needle.Turn(math.atan2(dw, dn) - facing) end
	crown:SetAlpha(1)
	if crown:IsShown() then turn(facing) end
	if to then sayYards(yards, to.text) else sayYards(yards, aim.none or "planning") end
end)
function WC.Arrow.At()
	if not aim then return nil end
	local to = aim.way
	if to then return to.c, to.x, to.y end
	return aim.cont, aim.north, aim.west
end

-- the nodes the open flight map lists, all the character knows on its continent (Blizzard's own map's
-- read: C_TaxiMap.GetAllTaxiNodes of the continent), and loading screens (which carry the player without
-- running OnUpdate frames between start and end)
frame:RegisterEvent("TAXIMAP_OPENED")
frame:RegisterEvent("LOADING_SCREEN_ENABLED")
frame:RegisterEvent("LOADING_SCREEN_DISABLED")
frame:RegisterEvent("PLAYER_LEAVING_WORLD")
frame:SetScript("OnEvent", function(_, event)
	if event == "LOADING_SCREEN_ENABLED" or event == "PLAYER_LEAVING_WORLD" then
		loading = true
		if aim then
			carried = true
			aim.search, aim.pending, aim.looking, aim.looker = nil, nil, nil, nil
			if aim.way then aim.way = nil drawWay(nil) end
		end
		return
	end
	if event == "LOADING_SCREEN_DISABLED" then
		loading = false
		return
	end
	local m = C_Map.GetBestMapForUnit("player")
	for _ = 1, 8 do
		local info = m and C_Map.GetMapInfo(m)
		if not info or info.mapType == Enum.UIMapType.Continent then break end
		m = info.parentMapID
	end
	local grew
	-- a node listed Unreachable is one Blizzard's flight map hides (FM_FlightPathDataProvider): not
	-- flown to from here. Every one was saved as known, and the arrow sent the player to a master for a
	-- flight to Cenarion Hold they did not have (the player, 2026-12-07); each map opened corrects the list.
	for _, n in ipairs(m and C_TaxiMap.GetAllTaxiNodes(m) or {}) do
		if known(n.nodeID, n.state) then
			local can = n.state ~= Enum.FlightPathState.Unreachable or nil
			if WowCompanionNavKnown[n.nodeID] ~= can then
				WowCompanionNavKnown[n.nodeID], grew = can, true
			end
		end
	end
	if grew and aim then aim.want = true end
end)

local function release()
	aim, carried, was.cont, was.speed = nil, nil, nil, nil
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
		aim = { cont = cont, north = north, west = west, where = info and info.name or "", want = true, here = {}, walked = {} }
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
