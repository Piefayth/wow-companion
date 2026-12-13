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
-- gone and the words name the aim's map. A missing map assignment is retried on world or zone change.
-- A plan proposes an itinerary (Plan.lua); its first walk is followed on the walking mesh every frame: where the
-- player stands (Travel's T.Locate: the polygon kept from frame to frame and moved along the surface as they cross its
-- portals; a height asked of Harvest when floors lie over each other there; the ground there, and along the way's first
-- walk, read by a load of the arrow's own whenever T.Locate finds it unread or a new way is shown, and kept) and the way on
-- from there (T.Steer: the walk's corridor followed as Detour's dtPathCorridor is, its start moved along with the player
-- and kept straight by its local searches, so a cut corner or a drift off the plan's own polygons plans nothing): the
-- needle turns to its first corner from the player, the yards are along its corners and on along the path. When the
-- corridor cannot be followed to the player (another floor, a fall off the way, carried, or the ground unread) the
-- itinerary is planned again; falling (a drop leaves the mesh under them) plans nothing. A
-- way stays shown until a new one replaces it, its words and its needle one: the way's yards and the needle at the last
-- point it steered to ("Finding direction..." and the planning circle are never shown over a way); a why no plan answers
-- ("Need your floor", no footing) rests the needle under it. A plan's way replaces it once the player can follow it from where they stand
-- (one they moved off while it was planned is planned again). A way that begins with a jump is followed from anywhere,
-- so moving never leaves it: it is planned again once the player has moved (and waited, where its rival holds a timed
-- ride) as far as could let the fastest way without the jump (the plan's legs.rival) make up the seconds it was behind
-- (planned again every frame, it flashed "Finding direction...": Silithus, mounted, 2026-12-10). A different
-- sailing can challenge the itinerary; a changed flight chart, loading or being carried invalidates it. Only
-- positively reachable flight nodes from the character's own master charts are known. On an unreachable pin the
-- mapped edge comes first, then an unmapped bearing with no ETA.
-- In a fight all of it runs as out of one (the player, 2026-12-10: "the path doesn't get updated in combat"): it is plain
-- Lua over frames of ours, nothing protected, no frame made with a parent, nothing of the controller's; its jobs (plans,
-- the ground's reads and loads, the map's line) opt into WC.Background's combat, the same slice; Harvest's
-- height alone waits for the fight's end (Height.lua's), and the speeds and cooldowns the game hides there are the last it
-- showed.
-- The map draws the way shown and nothing else: its walk's line from the player through the needle's corners and on along
-- the walk (paint), or none for a way with no walk first (the hearth); while the needle is held, from its last point on.
-- The Crown (the player's pick, 2026-12-05): inside a creature's area, a ring of twelve bars round the
-- needle, each way's as the Compendium gives it (Places.lua's T.Crown through WC.Aim.Crown; the
-- addon draws, never computes it): a bar as long (five steps) and as warm (WARMTH: cold slate blue,
-- neutral, amber, hot gold, muted for the TV) as the way's warmest ground, hollow and bronze where the
-- way holds only ground looked at too seldom (unknown, never cold), a dark notch through it where its
-- warmest was gone to, nothing where the way holds none of the area; the done mark at the middle
-- while the player stands on ground gone to and found empty. The ways are bearings (way k (k - 1) * 30
-- degrees clockwise from north), each a texture turned (SetRotation) with the player's facing. Each new aim or
-- release clears it.
-- While the player is a ghost (UnitIsGhost("player")), the arrow temporarily overrides any active aim and
-- points to the player's corpse (found on the player's map, ancestor zones, continent child zones or other
-- continents via C_DeathInfo.GetCorpseMapPosition), routing without flight paths or jumps (Hearthstone,
-- class teleports). Underlying aim/release/crown calls update the saved aim without touching
-- WowCompanionAimDB.target, and resurrection restores the saved aim and Crown (or hides the arrow if none).
--   nav.aim(map, x, y, label, point) -> true | nil    x, y the 0-100 map coordinates players quote
--   nav.release() -> true
--   nav.crown(ways, centre) -> true            ways as T.Crown's, centre "done" or nil; nil ways: none
--   WC.Arrow.At() -> c, x, y                   the point the needle turns to (the strip's reads, the tests)
local Style = WC.Style
if WC.StartupDeclare then WC.StartupDeclare("Route requested", "Route direction displayed") end
local ART = [[Interface\AddOns\WowCompanion_Nav\Art\]]
local LOOKS = { Arrowhead = true, Broad = true }
local FRAMES, VERSION = 64, 5 -- tools/make_arrow_art.py's FRAMES, HEAD_VERSION
local TILT = math.sin(math.rad(52))             -- its ELEVATION: the ground's depth as the sheets show it
local SIDE = 96   -- units: the arrow's frame, the arrowhead about 50 across (the player, live: "kinda small"; Polestar's,
                  -- at its default scale, about 43). 173 pixels on the player's screen: the sheets are 256 a frame
                  -- (64 a frame, enlarged 2.7 times, was "extremely blurry", 2026-12-06)
local WIDE = 240  -- units: the aim's words wrap past this
local REACH = SIDE * 84 / 256 -- units: how far under its middle the arrowhead's art comes at any heading (measured on
                  -- the sheets: 44 clear pixels at least under it in a frame of 256); the words sit just under that
                  -- (under the frame they were 16 units lower: "a big gap", the player, 2026-12-06)

local K = WC.Kept("Nav/Arrow")
local frame = WC.KeptFrame("Nav/Arrow", UIParent)
if not K.built then
	frame:SetSize(SIDE, SIDE)
	frame:SetPoint("TOP", UIParent, "TOP", 0, -150)
	frame:SetFrameStrata("MEDIUM")
	frame:Hide()
end
-- the needle: the body and over it the highlight, each the sheet's frame nearest the heading, turned
-- the rest of the way (at most half a frame's step: 2.8 degrees on the ground, 3.6 on the screen) by its texture coordinates about
-- the frame's own middle: one arrow, exact at every heading. (Two frames crossfaded were two arrows
-- at once, their tips 6 pixels apart half way between: "two overlapping arrows", the player,
-- 2026-12-06. Texture:SetRotation turns the coordinates about the whole sheet's middle, into other
-- frames: measured.) The corners reach 11 pixels past the frame, inside its neighbour's empty margin (8 and 8).
local navClock = 0 -- seconds of the arrow's own frames (GetTime is flat in some suites)
local needle = {}
local layers = K.layers
-- The body's frames are 256 pixels in four sheets of sixteen, four a row (each file 1024 a side);
-- the highlight's, 128, in one sheet of eight a row.
if not layers then
	layers = {}
	for n, part in ipairs({ { "Body", "ARTWORK", "BLEND", 4, 4 }, { "Shine", "OVERLAY", "ADD", 1, 8 } }) do
		local t = frame:CreateTexture(nil, part[2])
		t:SetAllPoints()
		t:SetBlendMode(part[3])
		layers[n] = { tex = t, part = part[1], sheets = part[4], row = part[5] }
	end
	K.layers = layers
end
local look, pitch = nil, ""
-- the layer's sheet that holds frame i, shown; -> the frame's place in it
local function sheetOf(l, i)
	local per = FRAMES / l.sheets
	local k = math.floor(i / per)
	if l.at ~= k or l.look ~= look or l.pitch ~= pitch then
		l.at, l.look, l.pitch = k, look, pitch
		l.tex:SetTexture(ART .. look .. pitch .. l.part .. (l.sheets > 1 and (k + 1) or "") .. "-" .. VERSION)
	end
	return i % per
end
function needle.Pitch(p)
	local want = (look == "Arrowhead" and (p == "Up" or p == "Down")) and p or ""
	if pitch == want then return end
	pitch = want
	for _, l in ipairs(layers) do sheetOf(l, l.at and l.at * FRAMES / l.sheets or 0) end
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
function needle.Visible(on)
	if needle.shown == on then return end
	needle.shown = on
	for _, l in ipairs(layers) do l.tex:SetShown(on) end
end
WC.Arrow = WC.Arrow or {}
-- the look shown (the player judging Arrowhead and Broad live, through the strip); -> the look now
function WC.Arrow.Look(name)
	if LOOKS[name] then
		look = name
		for _, l in ipairs(layers) do sheetOf(l, l.at and l.at * FRAMES / l.sheets or 0) end
	end
	return look
end
WC.Arrow.Look("Arrowhead")
local words, label = K.words, K.label
if not words then
	words = Style.Font(frame, Style.FONT.caption, Style.PARCHMENT)
	words:SetPoint("TOP", frame, "CENTER", 0, -REACH - 2)
	words:SetJustifyH("CENTER")
	label = Style.Font(frame, Style.FONT.caption, Style.LABEL)
	label:SetPoint("TOP", words, "BOTTOM", 0, -2)
	label:SetWidth(WIDE)
	label:SetJustifyH("CENTER")
	-- over the world, not a panel: outlined, or they are lost on bright ground (the player, 2026-12-06)
	for _, fs in ipairs({ words, label }) do
		local face, size = fs:GetFont()
		fs:SetFont(face, size, "OUTLINE")
	end
	K.words, K.label = words, label
end

local RING = 150 -- units: the Crown's square, its middle the needle's (its bars from 40 to 70 out)
local WARMTH = { { 0, 0.42, 0.52, 0.62 }, { 0.35, 0.50, 0.50, 0.48 }, { 0.7, 0.84, 0.58, 0.30 }, { 1, 0.98, 0.82, 0.50 } }
local HOLLOW = Style.BRONZE
local crown, bars, notches, done = K.crown, K.bars, K.notches, K.done
if not crown then
	crown = CreateFrame("Frame", nil, frame)
	crown:SetSize(RING, RING)
	crown:SetPoint("CENTER", frame, "CENTER")
	crown:Hide()
	bars, notches = {}, {}
	for k = 1, 12 do
		bars[k] = crown:CreateTexture(nil, "BACKGROUND")
		bars[k]:SetAllPoints()
		notches[k] = crown:CreateTexture(nil, "BORDER")
		notches[k]:SetAllPoints()
		notches[k]:SetTexture(ART .. "CrownNotch-1")
	end
	done = crown:CreateTexture(nil, "BORDER")
	done:SetSize(68, 68)
	done:SetPoint("CENTER")
	done:SetTexture(ART .. "CrownDone-1")
	K.crown, K.bars, K.notches, K.done = crown, bars, notches, done
end
K.built = true
-- The compass socket stays put through an uncertain floor or a pending look.
-- Only its hand has a direction. Never coast on a bearing after losing the fix.
local socket = K.socket
if not socket then
	socket = frame:CreateTexture(nil, "BACKGROUND")
	socket:SetSize(32,32)
	socket:SetPoint("CENTER")
	socket:SetTexture([[Interface\Buttons\UI-RadioButton]])
	socket:SetTexCoord(0,0.25,0,1)
	socket:Hide()
	K.socket = socket
end
local flightIcon = K.flightIcon
if not flightIcon then
	flightIcon = frame:CreateTexture(nil, "ARTWORK")
	flightIcon:SetSize(42, 42)
	flightIcon:SetPoint("CENTER")
	flightIcon:SetAtlas("FlightMaster")
	flightIcon:Hide()
	K.flightIcon = flightIcon
end
local taxi, taxiMap
local walk, worldAngle, worldVel, seated
local SPRING_W = 24 -- critically damped spring angular frequency (rad/s)
local function setAlpha(a)
	for _, l in ipairs(layers) do l.tex:SetAlpha(a) end
end
local function seat(route)
	local on=not not route
	if seated~=on then socket:SetShown(on); seated=on end
end
function needle.Rest(onRoute)
	walk,worldAngle,worldVel=nil,nil,0
	needle.aimed,needle.atX,needle.atY,needle.atDist,needle.toX,needle.toY,needle.kind=nil,nil,nil,nil,nil,nil,nil
	seat(onRoute)
	needle.Visible(false)
end
function needle.Hold(facing)
	if not worldAngle then return false end
	seat(false)
	setAlpha(0.65)
	needle.Visible(true)
	needle.Turn(worldAngle - facing)
	return true
end
function needle.Guide(route, bearing, facing, elapsed, alpha, x, y, dist, tx, ty)
	seat(false)
	setAlpha(alpha or 1)
	-- Animate the turn of the hand with a critically damped spring on world bearing,
	-- not the turn of the player, nor their walking: a change of bearing no larger than their own
	-- movement explains (its arc at the target's distance within twice the yards they moved) is shown
	-- at once, and only what was left of an earlier turn goes on easing out. Passing a near corner the
	-- hand would else trail it (10 degrees at mount speed two yards from a door: tools/test_walk.py, 13).
	-- A new aim, or a fix after a gap, starts immediately.
	local true0, x0, y0, d0 = needle.aimed, needle.atX, needle.atY, needle.atDist
	needle.aimed, needle.atX, needle.atY, needle.atDist, needle.toX, needle.toY = bearing, x, y, dist, tx, ty
	if route and route==walk and worldAngle then
		local delta=(bearing-worldAngle+math.pi)%(2*math.pi)-math.pi
		if x and x0 and true0 and d0 then
			local turn=math.abs((bearing-true0+math.pi)%(2*math.pi)-math.pi)
			if turn*math.min(dist,d0) <= 2*math.sqrt((x-x0)^2+(y-y0)^2)+1e-3 then
				delta=(true0-worldAngle+math.pi)%(2*math.pi)-math.pi
			end
		end
		local v=worldVel or 0
		local dt=math.min(elapsed or 0.016, 0.1)
		local e=math.exp(-SPRING_W*dt)
		local x=-delta
		local nx=(x+(v+SPRING_W*x)*dt)*e
		local nv=(v-SPRING_W*(v+SPRING_W*x)*dt)*e
		if math.abs(nx)<1e-4 and math.abs(nv)<1e-3 then
			worldVel=0
		else
			bearing=bearing+nx
			worldVel=nv
		end
	else
		worldVel=0
	end
	walk,worldAngle=route,bearing
	needle.Visible(true)
	needle.Turn(bearing-facing)
end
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

local aim -- one owner for the trip, steering fix, candidate, painter and fixed walks
local corpse = {} -- { active, saved = { map, x, y, text }, crown = { ways, centre } }
local function readable(v)
	return not (issecretvalue and issecretvalue(v))
end
local function known(...)
	for i = 1, select("#", ...) do
		local v = select(i, ...)
		if not readable(v) or v == nil then return false end
	end
	return true
end
local function ghostState()
	if not UnitIsGhost then return false end
	local g = UnitIsGhost("player")
	if not known(g) then return nil end
	return g == true
end
local function mapInfo(mapID)
	if not (known(mapID) and C_Map and C_Map.GetMapInfo) then return nil end
	local ok, info = pcall(C_Map.GetMapInfo, mapID)
	if not (ok and readable(info) and type(info) == "table") then return nil end
	return info
end
local function worldPosition(map, x, y)
	if not known(map, x, y) then return nil end
	local ok, cont, pos = pcall(C_Map.GetWorldPosFromMapPos, map, CreateVector2D(x, y))
	if not (ok and known(cont, pos) and cont and pos) then return nil end
	local okXY, north, west = pcall(pos.GetXY, pos)
	if okXY and known(north, west) then return cont, north, west end
end
local function corpseAt(mapID)
	if not known(mapID) then return nil end
	local ok, pos = pcall(C_DeathInfo.GetCorpseMapPosition, mapID)
	if not (ok and readable(pos) and pos) then return nil end
	local okXY, mx, my = pcall(pos.GetXY, pos)
	if okXY then return worldPosition(mapID, mx, my) end
end
local function corpseInChildren(parentID, mapType, skipMap, seen)
	if not (known(parentID) and C_Map and C_Map.GetMapChildrenInfo) then return nil end
	local ok, list = pcall(C_Map.GetMapChildrenInfo, parentID, mapType, true)
	if not (ok and readable(list) and type(list) == "table") then return nil end
	for _, child in ipairs(list) do
		local id
		if readable(child) and type(child) == "table" then id = child.mapID end
		if known(id) and id ~= skipMap and not seen[id] then
			seen[id] = true
			local cont, north, west = corpseAt(id)
			if cont then
				local name = known(child.name) and child.name or ""
				if name == "" then
					local info = mapInfo(id)
					name = info and known(info.name) and info.name or ""
				end
				return cont, north, west, name
			end
		end
	end
end
local function corpseLabel(name, sameZone)
	if sameZone or not name or name == "" then return "Corpse" end
	return "Corpse (" .. name .. ")"
end
local function findCorpse()
	if not (C_DeathInfo and C_DeathInfo.GetCorpseMapPosition and C_Map and C_Map.GetWorldPosFromMapPos) then return nil end
	local seen = {}
	local uiMapType = Enum and Enum.UIMapType
	local contType = uiMapType and uiMapType.Continent
	local zoneType = uiMapType and uiMapType.Zone
	local worldType = uiMapType and uiMapType.World
	local hereMap = C_Map.GetBestMapForUnit and C_Map.GetBestMapForUnit("player")
	if not known(hereMap) then hereMap = nil end
	if hereMap then
		seen[hereMap] = true
		local cont, north, west = corpseAt(hereMap)
		if cont then
			local info = mapInfo(hereMap)
			local name = info and known(info.name) and info.name or ""
			return cont, north, west, name, "Corpse"
		end
	end
	local startMap = hereMap or (C_Map.GetFallbackWorldMapID and C_Map.GetFallbackWorldMapID())
	if not known(startMap) then return nil end
	local continent, world, parents = nil, nil, {}
	local m = startMap
	for _ = 1, 8 do
		local info = mapInfo(m)
		if not info then break end
		if not known(info.mapType) then break end
		if contType and info.mapType == contType then
			continent = m
		elseif worldType and info.mapType == worldType then
			world = m
			break
		elseif m ~= hereMap then
			parents[#parents + 1] = { id = m, name = known(info.name) and info.name or "" }
		end
		local parent = info.parentMapID
		if not known(parent) or parent == 0 or parent == m then break end
		m = parent
	end
	for _, p in ipairs(parents) do
		if not seen[p.id] then
			seen[p.id] = true
			local cont, north, west = corpseAt(p.id)
			if cont then return cont, north, west, p.name, corpseLabel(p.name, false) end
		end
	end
	if continent then
		local cont, north, west, name = corpseInChildren(continent, zoneType, hereMap, seen)
		if cont then return cont, north, west, name, corpseLabel(name, false) end
		if not seen[continent] then
			seen[continent] = true
			local c, n, w = corpseAt(continent)
			if c then
				local info = mapInfo(continent)
				local cname = info and known(info.name) and info.name or ""
				return c, n, w, cname, corpseLabel(cname, false)
			end
		end
	end
	if world and C_Map.GetMapChildrenInfo then
		local ok, conts = pcall(C_Map.GetMapChildrenInfo, world, contType, true)
		if ok and readable(conts) and type(conts) == "table" then
			for _, entry in ipairs(conts) do
				local cid
				if readable(entry) and type(entry) == "table" then cid = entry.mapID end
				if known(cid) and cid ~= continent then
					local cont, north, west, name = corpseInChildren(cid, zoneType, hereMap, seen)
					if cont then return cont, north, west, name, corpseLabel(name, false) end
					if not seen[cid] then
						seen[cid] = true
						local c, n, w = corpseAt(cid)
						if c then
							local cname = known(entry.name) and entry.name or ""
							return c, n, w, cname, corpseLabel(cname, false)
						end
					end
				end
			end
		end
	end
	return nil
end

local shown -- the words last set, so a frame sets them only when they change
local yardsShown, doingShown -- the whole yards and what is done at the way's end, while the words say those
-- The last drawn needle, never asking the walker for a new steering fix: the aim (an identity, one an aim, to tell
-- one aim from the next), what it shows, the needle's angle while one is painted, and the frame.
function WC.Arrow.Display()
	if not aim then return nil, "idle", nil, frame end
	local mode = aim.way and "route" or aim.bearing and "unmapped" or aim.none or "planning"
	local angle = (not aim.trace or aim.trace.frames > 0) and needle.shown and frame:IsVisible() and frame:GetEffectiveAlpha() > 0 and was or nil
	return aim, mode, angle, frame
end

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

local DOING = { flight = "fly to %s", ride = "board", lift = "take lift to %s", passage = "through passage", enter = "enter", bearing = "to mapped edge", jump = "Cast %s" }

local TELEPORTS = {
	{ spell = 18960, name = "Teleport: Moonglade", place = "Nighthaven", cast = 10 },
	{ spell = 3567,  name = "Teleport: Orgrimmar", place = "Orgrimmar",  cast = 10, reagent = 17031 },
	{ spell = 3563,  name = "Teleport: Undercity", place = "Undercity",  cast = 10, reagent = 17031 },
	{ spell = 3566,  name = "Teleport: Thunder Bluff", place = "Thunder Bluff", cast = 10, reagent = 17031 },
	{ spell = 3561,  name = "Teleport: Stormwind", place = "Stormwind",  cast = 10, reagent = 17031 },
	{ spell = 3562,  name = "Teleport: Ironforge", place = "Ironforge",  cast = 10, reagent = 17031 },
	{ spell = 3565,  name = "Teleport: Darnassus", place = "Darnassus",  cast = 10, reagent = 17031 },
}
-- a spell's cooldown ends (GetTime), as last read where the game showed it: in a fight it hides cooldowns (secret), and a
-- plan made there takes the end it last showed (nil, never read: the spell left out of the plan)
local cooldownEnds = {}
local function spellWait(id)
	local learned = IsSpellKnown and IsSpellKnown(id)
	if not readable(learned) or not learned then return nil end
	local now = GetTime()
	if C_Spell and C_Spell.GetSpellCooldown then
		local info = C_Spell.GetSpellCooldown(id)
		if not readable(info) or info and not (readable(info.startTime) and readable(info.duration)) then
			local ends = cooldownEnds[id]
			return ends and math.max(0, ends - now)
		end
		if not info or not info.startTime or info.startTime == 0 or (info.duration or 0) <= 2 then
			cooldownEnds[id] = now
			return 0
		end
		cooldownEnds[id] = info.startTime + info.duration
		return math.max(0, info.startTime + info.duration - now)
	end
	if GetSpellCooldown then
		local start, dur = GetSpellCooldown(id)
		if not (readable(start) and readable(dur)) then return nil end
		if not start or start == 0 or (dur or 0) <= 2 then return 0 end
		return math.max(0, start + dur - now)
	end
	return 0
end
local function itemCount(id)
	local n = C_Item and C_Item.GetItemCount(id)
	return known(n) and n or 0
end
local function itemWait(id)
	if itemCount(id) < 1 then return nil end
	if C_Container and C_Container.GetItemCooldown then
		local start, dur = C_Container.GetItemCooldown(id)
		if not (readable(start) and readable(dur)) then return nil end
		if not start or start == 0 or (dur or 0) <= 2 then return 0 end
		return math.max(0, start + dur - GetTime())
	end
	return 0
end
local function formatWait(sec)
	sec = math.ceil(sec)
	if sec >= 60 then
		local m, s = math.floor(sec / 60), sec % 60
		return s > 0 and ("%dm %ds"):format(m, s) or ("%dm"):format(m)
	end
	return ("%ds"):format(sec)
end
local function bindPlace(T, side)
	local loc = GetBindLocation and GetBindLocation()
	if not readable(loc) or not loc or loc == "" then return nil end
	local b = WowCompanionNavBind
	if type(b) == "table" and b.name == loc and b.c and b.x and b.y then
		return { c = b.c, x = b.x, y = b.y, z = b.z, name = loc }
	end
	return T.ResolvePlace and T.ResolvePlace(loc, side) or nil
end
local function availableJumps(T, faction)
	local out = {}
	local side = faction == "Alliance" and "A" or faction == "Horde" and "H" or nil
	local inn = bindPlace(T, side)
	if inn then
		local hw = itemWait(6948)
		if hw then
			local icon = C_Item and C_Item.GetItemIconByID and C_Item.GetItemIconByID(6948)
			out[#out + 1] = { name = "Hearthstone", cast = 10, ready = hw, icon = icon, c = inn.c, x = inn.x, y = inn.y, z = inn.z }
		end
		local aw = spellWait(556)
		if aw then
			local icon = C_Spell and C_Spell.GetSpellTexture and C_Spell.GetSpellTexture(556)
			out[#out + 1] = { name = "Astral Recall", cast = 10, ready = aw, icon = icon, c = inn.c, x = inn.x, y = inn.y, z = inn.z }
		end
	end
	if T.ResolvePlace then
		for _, tp in ipairs(TELEPORTS) do
			local tw = (not tp.reagent or itemCount(tp.reagent) > 0) and spellWait(tp.spell)
			if tw then
				local p = T.ResolvePlace(tp.place, side) or (tp.spell == 18960 and T.ResolvePlace("Moonglade", side))
				if p then
					local icon = C_Spell and C_Spell.GetSpellTexture and C_Spell.GetSpellTexture(tp.spell)
					out[#out + 1] = { name = tp.name, cast = tp.cast, ready = tw, icon = icon, c = p.c, x = p.x, y = p.y, z = p.z }
				end
			end
		end
	end
	return #out > 0 and out or nil
end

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
	local prev = way.walks > 0 and way.legs[way.walks].to or (way.legs[1] and way.legs[1].to)
	if not prev then return lines, marks end
	for k = (way.walks > 0 and way.walks + 1 or 2), #way.legs do
		pace()
		local l = way.legs[k]
		if l.kind == "walk" then
			lines[#lines + 1] = { c = l.to.c, kind = "walk", later = true, pts = l.path }
		elseif l.kind == "passage" then
			if l ~= way.passage then lines[#lines+1] = {c=prev.c,kind="walk",later=true,pts={prev,l.to}} end
		elseif l.kind == "bearing" then
			lines[#lines+1] = {c=prev.c, kind="bearing", later=true, pts={prev,l.to}}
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
		elseif l.kind == "ride" or l.kind == "lift" then
			marks[#marks + 1] = { c = prev.c, x = prev.x, y = prev.y }
			if l.to.c == prev.c then
				lines[#lines + 1] = { c = prev.c, kind = "ride", later = true, pts = { { x = prev.x, y = prev.y }, { x = l.to.x, y = l.to.y } } }
			end
		end
		prev = l.to
	end
	return lines, marks
end

-- The complete route last handed to Pins. A crossing may add a mark without adding a line.
local drawn, drawnMarks
local function route(lines, marks)
	drawn, drawnMarks = lines, marks
	if WC.Has("pins","route") then WC.Use("pins").route(lines, marks) end
end
local function clearMap() route(nil) end
local function same(lines, marks)
	if not (drawn and #drawn == #lines) then return false end
	if marks ~= drawnMarks then
		local n = marks and #marks or 0
		if n ~= (drawnMarks and #drawnMarks or 0) then return false end
		for i = 1, n do
			local a, b = marks[i], drawnMarks[i]
			if a.c ~= b.c or a.x ~= b.x or a.y ~= b.y then return false end
		end
	end
	for i, l in ipairs(lines) do
		local d = drawn[i]
		if d.kind ~= l.kind or d.c ~= l.c or d.later ~= l.later or d.from ~= l.from or #d.pts ~= #l.pts then return false end
		for j, p in ipairs(l.pts) do
			if d.pts[j].x ~= p.x or d.pts[j].y ~= p.y then return false end
		end
	end
	return true
end

-- Each interval belongs to exactly one stage; a queued slice is not CPU work.
local function phase(a, name)
	local t = a.trace
	if not t or t.phase == name then return end
	local now = GetTimePreciseSec()
	t.wall[t.phase] = (t.wall[t.phase] or 0) + now - t.since
	t.phase, t.since = name, now
end
local function discarded(a, why)
	local t = a.trace
	if not t or not (a.search or a.pending ~= nil) then return end
	t.discards[why] = (t.discards[why] or 0) + 1
	t.discardedWork = t.discardedWork + (t.wall.search or 0) - (t.workAtStart or 0)
	phase(a, "awaiting plan")
end
-- The plan's account of the frames it ran in (search and continue, until the first direction): t.share's frames, ms
-- (its own), slice (the slices' ms), before (of them spent before its turn: draws, jobs served first), over (frames it
-- ran past the slice), worst (its most in a frame) and what (that frame's ms by stage and read, the plan trace's)
local STAGES = { "bound", "approach", "walks", "settle", "loadMs", "inflateMs", "decodeMs" }
-- the trace's clock (ms): its own, never the slice's (debugprofilestop, which the scheduler and more() read)
local function traceMs() return GetTimePreciseSec() * 1000 end
local was0 = {}
local function costs(plan, into)
	local st = plan.stages or {}
	for i = 1, 4 do into[i] = st[STAGES[i]] or 0 end
	for i = 5, 7 do into[i] = plan[STAGES[i]] or 0 end
end
local function share(t, s0)
	local used = traceMs() - s0
	local from, slice, turn = WC.Slice()
	local f = t.share
	local before = turn - from
	f.frames, f.ms, f.slice, f.before = f.frames + 1, f.ms + used, f.slice + slice, f.before + before
	if before + used > slice then f.over = f.over + 1 end
	if used > f.worst then
		f.worst = used
		local entry = t.starts[t.attempts]
		local plan = entry and entry.plan
		if plan then
			local now, parts = {}, {}
			costs(plan, now)
			for i = 1, 7 do
				local d = now[i] - was0[i]
				if d >= 0.05 then parts[#parts + 1] = ("%s %.1f"):format((STAGES[i]:gsub("Ms$", "")), d) end
			end
			f.what = table.concat(parts, ", ")
		end
	end
end
local function background(a, field, work, urgent, reusable)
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
		local t = a.trace
		if t then phase(a, field); t.slices[field] = (t.slices[field] or 0) + 1 end
		local planning = t and (field == "search" or field == "continue")
		local s0
		if planning then
			local entry = t.starts[t.attempts]
			if entry and entry.plan then costs(entry.plan, was0) end
			s0 = traceMs()
		end
		local ok, done = coroutine.resume(co)
		if planning then share(t, s0) end
		if ok and not done then
			if t then phase(a, field .. " queued") end
			return false
		end
		if a[field] == job then a[field] = nil end
		if t then phase(a, a.search and "search queued" or "awaiting display") end
		if not ok then
			if reusable then a.looker = nil
			elseif field == "search" then
				a.replan=nil
				if not a.way then a.none = "plan failed" end
			end
			error(done, 0)
		end
		return true
	end
	a[field] = job
	local t = a.trace
	if t and t.phase ~= "search" then phase(a, field .. " queued") end
	if t and field == "search" then t.searchFrames = t.searchFrames or {} end
	WC.Background(job, t and field == "search" and t.searchFrames, urgent, true)
	return job
end

local function distance(x, y, p) return math.sqrt((x - p.x) ^ 2 + (y - p.y) ^ 2) end

-- The initial uninterrupted walk and its suffix lengths. Later walks keep their two terrain lengths
-- too: all can be priced at either speed without a second path search.
local function wayOf(legs, cont, now, pace)
	local way = { legs = legs, c = cont, planned = now, path = {}, rest = {}, water = {}, k = 1, walks = 0 }
	for i, l in ipairs(legs) do
		pace()
		if l.kind == "ride" and not l.at then way.untimed = true end
		if l.kind == "passage" then
			l.yards = distance(l.to.x,l.to.y,legs[i-1].to)
			if not way.text then
				way.passage, way.text = l, DOING.passage
				way.path[#way.path+1] = l.to
			end
		elseif l.kind == "walk" then
			local yards, swim = 0, 0
			for m, p in ipairs(l.path) do
				pace()
				if m > 1 then
					yards = yards + distance(p.x, p.y, l.path[m - 1])
					swim = swim + (p.swim or 0)
				end
				if not way.text and (m > 1 or #way.path == 0) then way.path[#way.path + 1] = p end
			end
			if not way.text then way.walks, way.walk = i, way.walk or l.walk end
			l.yards, l.swim = yards, swim
		elseif not way.text then
			way.text = DOING[l.kind]:format(l.name or "")
			if l.kind == "jump" then
				local prefix = l.icon and ("|T%s:16:16:0:0|t "):format(tostring(l.icon)) or ""
				way.text = prefix .. (l.wait and l.wait > 0 and ("Wait %s; %s"):format(formatWait(l.wait), way.text) or way.text)
			elseif l.kind == "ride" and l.to.name then
				way.text = "wait; board " .. WC.Travel.Data.transports[l.transport].vessel .. " to " .. l.to.name
				way.crossing = "If aboard, leave when docked at " .. l.to.name
			end
		end
	end
	local path = way.path
	if #path > 0 then
		way.rest[#path], way.water[#path] = 0, 0
		for i = #path - 1, 1, -1 do
			pace()
			local p, q = path[i], path[i + 1]
			way.rest[i] = distance(p.x, p.y, q) + way.rest[i + 1]
			way.water[i] = (q.swim or 0) + way.water[i + 1]
		end
	end
	-- Fold the suffix in slices. Only a scheduled crossing needs an intermediate arrival
	-- when the frame prices the route at the player's current walking and swimming speeds.
	local part = { dry = 0, wet = 0, fixed = 0 }
	way.parts = { part }
	for i=way.walks+1,#legs do
		pace()
		local l = legs[i]
		if l.kind == "ride" and not way.untimed then
			part.dock, part.port = legs[i-1].to, l.to
			if #way.parts == 1 then way.arrival = now + l.at end
			part = { dry = 0, wet = 0, fixed = 0 }
			way.parts[#way.parts + 1] = part
		elseif l.kind == "passage" then
			if l ~= way.passage then part.dry = part.dry + l.yards end
		elseif l.kind == "walk" then
			part.dry, part.wet = part.dry + l.yards - l.swim, part.wet + l.swim
		elseif l.seconds then
			part.fixed = part.fixed + l.seconds
		end
	end
	local last = legs[#legs]
	if not way.text and (legs.surface and legs.surface.window or last.to and last.to.visit) then way.text = "recorded approach" end
	if last.kind == "bearing" then
		way.gap = distance(last.to.x, last.to.y, legs[#legs-1].to)
		if way.walks == #legs-1 then way.bearing = last.to end
	end
	return way
end

-- A fix describes its original observation, never wherever the callback happens
-- to run. A new fix supersedes horizontal continuity, even at identical x,y.
local function locate(a, c, x, y)
	local T = WC.Travel
	if not (T and T.Locate) then a.at, a.why = nil, nil return end
	local z = c == a.zc and x == a.zx and y == a.zy and a.z or nil
	a.at, a.why = T.Locate(c, x, y, z, a.at, z and a.ze)
	local w = a.way
	if w and w.passage then
		local b = w.passage.to
		w.crossing = c == b.c and T.InPassage(a.at,x,y,T.Data.passages[b.passage],z,a.ze,w.crossing)
	end
	return a.at
end

local function fix(a, c, x, y, z, ze, sample)
	local n,w,_,inst = UnitPosition("player")
	if not known(z,n,w,inst) or not readable(ze) or inst ~= c or n ~= x or w ~= y then return end
	if sample and (sample.c ~= c or sample.x ~= x or sample.y ~= y) then return end
	a.z,a.ze,a.zc,a.zx,a.zy,a.sample = z,ze,c,x,y,sample
	return z
end

-- the words while the needle has no place on the way, by locate's why
local function footWords(why)
	if why == "nowhere" then return WC.Travel.NO_FOOTING end
	if why == "floors" then return "Need your floor" end
	if why == "unreadable" then return "walking map unreadable here" end
	if why == "no map" then return WC.Travel.NO_WALK_MAP end
	return "Finding direction..."
end
local function offGroundLongEnough(a)
	return a.gapSince and navClock - a.gapSince >= 2.5
end
-- The ground the arrow reads: under the player (T.Load) and along the corridor of the way shown (T.Hold), read by a job
-- of its own (a.footing) whenever T.Locate says the player's is not ("unread") or a way is shown whose ground is not held
-- yet (a.heldWay), queued again by the next frame that finds it ended and that still so, so the ask lasts exactly as long
-- as the job; what it read is kept in a.held until the next one ends, so no other reader's reads (the Compendium's walks)
-- push it out. (Asked once a cell from the plan's own field, a way shown never asked at all and a load let go asked never
-- again: "Finding direction..." with nothing queued, Silithus, 2026-12-10. With only the player's own ground kept, a busy
-- Compendium pushed the way's next ADT out: at its border the next polygon was unread and the needle held at the last
-- point steered to, behind a mounted player: tools/arrow_follow.py --busy, 2026-12-10.)
local function footing(a)
	local hold, way = {}, a.way
	local walk = way and way.walks > 0 and way.walk
	background(a, "footing", function(_, pace)
		while true do
			local x, y, _, c = UnitPosition("player")
			if (not known(x, y, c) or WC.Travel.Load(c, x, y, hold)) and (not walk or WC.Travel.Hold(walk, hold)) then break end
			pace()
		end
		a.held, a.heldWay = hold, way
	end, true)
end

-- One owner for initial measurements and floor recovery. Busy means no
-- request was accepted: the next frame must supply its own position.
local function measure(a,c,x,y,resume)
	if not (Harvest and Harvest.Height) then return false end
	local query = { resume = resume }
	a.floorQuery = query
	local ok,why = Harvest.Height(function(z,ze,sample)
		if aim ~= a or a.floorQuery ~= query then return end
		a.floorQuery = nil
		local accepted = fix(a,c,x,y,z,ze,sample)
		if query.resume then query.resume()
		elseif not (accepted and locate(a,c,x,y)) then a.floorWait = 0.25 end
	end)
	a.heightWhy = why
	if not ok then
		a.floorQuery = nil
		if not query.resume and why ~= "busy" then a.floorWait = 0.25 end
	end
	return ok
end

-- The way shown, and so what the map draws: a way with a walk replaces the last way's line with its own in the first
-- frame its needle steers (paint: no frame without a line between them), any other (a hearth, none) leaves the map
-- empty. (A replan that answered with the hearth left the way it replaced drawn, 2026-12-10.)
local function show(a, way)
	if not (way and way.walks > 0) then clearMap() end
	a.way, a.paint = way, nil
end

local function reset(a)
	a.gapSince = nil
	show(a, nil)
	a.search, a.pending, a.continue, a.bearing, a.floorQuery = nil,nil,nil,nil,nil
	a.challenge,a.replan,a.retryWait = nil,nil,nil
end

local function flightsChanged()
	if not aim or aim.ghost then return end
	discarded(aim, "flight chart")
	reset(aim)
	aim.want = true
end

-- A saved flight map always contains its Current node. Fill only continents for
-- which Nav has NO map, from the character's latest archived master chart there.
-- A live map seen while the journal was loading wins, including its negatives.
local checkedCharts
local function restoreCharts(nodes)
	if checkedCharts then return end
	checkedCharts = true
	if not WC.Has("nav","flightCharts") then return end
	local function read()
		local charts = WC.Use("nav").flightCharts()
		if charts == false then return false end
		local seen, latest = {}, {}
		for n in pairs(WowCompanionNavKnown) do if nodes[n] then seen[nodes[n].c] = true end end
		for _,f in ipairs(charts or {}) do
			local n = f.node
			local c = nodes[n] and nodes[n].c
			if c and not seen[c] and (not latest[c] or f.t > latest[c].t or f.t == latest[c].t and n < latest[c].node) then latest[c] = f end
		end
		local grew
		for c,f in pairs(latest) do
			for _,r in ipairs(f.rows) do
				if nodes[r.node] and nodes[r.node].c == c and (r.reach == Enum.FlightPathState.Current or r.reach == Enum.FlightPathState.Reachable) then
					WowCompanionNavKnown[r.node], grew = true, true
				end
			end
		end
		if grew and aim and (aim.search or aim.way or aim.none or aim.bearing) then flightsChanged() end
		return true
	end
	if not read() then WC.Background(read) end
end

local target
local function plan(a, height, reason)
	phase(a, "setup")
	if a.trace then
		local t = a.trace
		t.attempts = t.attempts + 1
		t.starts[t.attempts]={reason=reason}
		t.workAtStart = t.wall.search or 0
	end
	if not WC.Travel then C_AddOns.LoadAddOn("WowCompanion_Travel") end
	local T = WC.Travel
	if height or reason=="mapped footing" then a.none=nil end
	if not T then
		local _,run,_,swim = GetUnitSpeed("player")
		if known(run, swim) then a.run, a.swim = run, swim end
		a.none = "no way"
		return
	end
	restoreCharts(T.Data.nodes)
	local request = {}
	a.search = request
	local function go()
		if aim ~= a or a.search ~= request then return end
		local x, y, _, c = UnitPosition("player")
		local _, run, _, swim = GetUnitSpeed("player")
		if not known(run, swim) then run, swim = a.run, a.swim end
		if not known(x, y, c, run, swim) or run <= 0 or swim <= 0 then
			discarded(a, "position or speed")
			a.search, a.want = nil, height or not a.way
			return
		end
		local z = c==a.zc and x==a.zx and y==a.zy and a.z or nil
		local at=locate(a,c,x,y)
		-- The position or loaded map can change during the initial fix.
		if a.why == "floors" or at and at.off then
			a.search, a.none = nil, T.NO_FOOTING
			return
		end
		local o=at and at.p
		a.planZ,a.planFloor,a.planWhy=z,o,reason
		local now = GetServerTime()
		local ghost = ghostState() == true
		local faction = UnitFactionGroup("player")
		if not readable(faction) then faction = nil end
		local entry = a.trace and a.trace.starts[a.trace.attempts]
		if entry then
			entry.x,entry.y,entry.c,entry.a,entry.o,entry.z,entry.run,entry.swim=x,y,c,at and at.a,o,z,run,swim
			-- what replays it (tools/plan_replay.py): the aim, the time, the side, the masters known, the jumps (below)
			entry.to, entry.now, entry.side, entry.ze = a.goal, now, faction, a.ze
			local knownNodes = {}
			if not ghost then
				for n in pairs(WowCompanionNavKnown) do knownNodes[#knownNodes + 1] = n end
				table.sort(knownNodes)
			end
			entry.known, entry.plan = knownNodes, {}
		end
		a.x, a.y, a.c, a.run, a.swim, a.ghost = x, y, c, run, swim, ghost
		local moved0, clock0 = a.moved, navClock
		local job, issued, stale
		local function search(more, pace)
			if not job then
				local jumps = not ghost and availableJumps(T, faction) or nil
				if entry then
					entry.jumps = {}
					for i, jp in ipairs(jumps or {}) do
						entry.jumps[i] = { name = jp.name, c = jp.c, x = jp.x, y = jp.y, z = jp.z, ready = jp.ready, cast = jp.cast }
					end
				end
				job = T.Plan({ c=c, x=x, y=y, z=z, ze=a.ze, a=at and at.a, p=o, dataset=at and at.dataset }, a.goal,
					now, not ghost and knows or nil, { run = run, swim = swim }, a.walked, faction, jumps, entry and entry.plan, traceMs)
			end
			while true do
				local done = job.Step(more)
				if job.legs and job.legs ~= issued then
					issued = job.legs
					local way = wayOf(issued, c, now, pace)
					way.moved, way.clock = moved0, clock0
					local n,w,_,inst=UnitPosition("player")
					local pos = known(n,w,inst) and inst==c
					local here = pos and locate(a,c,n,w)
					local old=a.way
					-- A first way or a replacement for a lost corridor must be followable here.
					-- A challenge to a usable itinerary is prepared for the next steering frame.
					if not old or old == a.replan and not (here and target(old,n,w,here)) then
						if way.walks == 0 or pos and n == x and w == y and (not at or here and here.p == o and here.a == at.a)
							or here and not here.off and target(way,n,w,here) then
							a.replan, stale = nil, nil
							show(a, way)
							a.none, a.retryWait = nil, nil
							if WC.Rush then WC.Rush(false) end
							a.hadWalk = true
							if not done then background(a, "continue", search) end
							return
						end
						stale = true
					else
						if way.walks > 0 then way.later, way.marks = laterLegs(way, pace) end
						a.pending = way
					end
				end
				if done then
					if a.replan and a.replan==a.way then
						local n,w,_,inst=UnitPosition("player")
						local here=known(n,w,inst) and n==x and w==y and inst==c and locate(a,c,n,w)
						if not (job.reason and job.reason==T.NO_FOOTING) and not a.pending and here and here.p==o
							and not target(a.way,n,w,here) then reset(a) end
						a.replan=nil
					end
					if not a.way then
						if stale then a.want = true else a.none = job.reason or "no way" end
					end
					return
				end
				coroutine.yield()
			end
		end
		background(a, "search", search, not a.way or a.replan~=nil)
	end
	if height then
		phase(a, "height")
		local n,w,_,inst = UnitPosition("player")
		if known(n,w,inst) and measure(a,inst,n,w,go) then return end
	end
	go()
end

-- The needle's point on a way, from world point x, y on place at (locate's): the first corner of the walk's corridor
-- from there (Travel's T.Steer: Detour's corridor, moved along with the player), the yards along it to the walk's end,
-- the yards of those swum and the path index the corners lead on from; the corners themselves in w.corners (the
-- line's head); nil when the corridor cannot be followed to the player
-- (asked again from the same place, the answer kept: a frame with nothing changed makes nothing)
target = function(w, x, y, at)
	if not w.walk then return end
	if w.passage then
		local b = w.passage.to
		local link = WC.Travel.Data.passages[b.passage]
		if w.crossing or w.crossing == nil and WC.Travel.InPassage(at,x,y,link) then
			-- Once across, retire the entrance corridor. The normal replan
			-- starts from this side, never turning the player back to the arch.
			if (x-b.x)^2+(y-b.y)^2 <= link.halfWidth^2 then return end
			w.corners = nil
			return b.x,b.y,distance(x,y,b),0,#w.path
		end
	end
	if not at then return end
	local t = w.target
	if t and t.x == x and t.y == y and t.at == at and t.walk == w.walk then return t[1], t[2], t[3], t[4], t[5] end
	local cx, cy, yards, swum, k, mk, corners = WC.Travel.Steer(w.walk, at, x, y)
	if not cx then return end
	local cs = w.corners or {}
	w.corners = cs
	local n = corners and #corners or 0
	for i = 1, n do cs[i] = corners[i] end
	for i = #cs, n + 1, -1 do cs[i] = nil end
	t = t or {}
	w.target = t
	t.x, t.y, t.at, t.walk = x, y, at, w.walk
	t[1], t[2], t[3], t[4], t[5] = cx, cy, yards + w.rest[k], (swum and yards or 0) + w.water[k], mk
	return cx, cy, t[3], t[4], mk
end

-- The way's line on the maps (the pins capability's route), from the player (from) through the corridor's corners
-- (target's w.corners; none: the needle's point) and on along the walk from path[k + 1], then the legs after the walk
-- once a job of its own has made them (laterLegs: a flight's tracks take slices). Made again in the frame the corners
-- or k change, so nothing the corridor has left behind is drawn.
local function paint(a, way, k, hx, hy)
	way.mapK, way.mapX, way.mapY = k, hx, hy
	if not WC.Has("pins", "route") then return end
	local cs, head, line = way.corners, way.head, way.line
	if line and way.drawn == k and head then
		local n = cs and #cs or 0
		local same = #head == math.max(1, n)
		for i = 1, same and #head or 0 do
			local c = n > 0 and cs[i]
			if head[i].x ~= (c and c[1] or hx) or head[i].y ~= (c and c[2] or hy) then same = false break end
		end
		if same then line.from = true return end
	end
	local pts, head2 = {}, {}
	if cs and #cs > 0 then
		for i = 1, #cs do pts[i] = { x = cs[i][1], y = cs[i][2] } end
	else
		pts[1] = { x = hx, y = hy }
	end
	for i = 1, #pts do head2[i] = pts[i] end
	for i = k + 1, #way.path do pts[#pts + 1] = way.path[i] end
	line = { c = way.c, kind = "walk", from = true, pts = pts }
	local lines = { line }
	for _, l in ipairs(way.later or lines) do if l ~= line then lines[#lines + 1] = l end end
	way.drawn, way.head = k, head2
	-- (another way through the same points, a challenge's that won: the line drawn kept, nothing drawn anew)
	if same(lines, way.marks) then way.line = drawn[1] else way.line = line route(lines, way.marks) end
	if not way.later and not a.paint then
		background(a, "paint", function(_, pace)
			way.later, way.marks = laterLegs(way, pace)
			way.drawn = nil
			if a.way == way then paint(a, way, way.mapK, way.mapX, way.mapY) end
		end)
	end
end

-- Only a leading walk needs steering. Every later leg contributes its planner cost.
local function cost(way,x,y,at,run,swim,now)
	local left, wet = 0, 0
	if way.walks > 0 then
		local _, _, yards, water = target(way,x,y,at)
		if not yards then return end
		left, wet = yards, water
	end
	local seconds = (left-wet)/run + wet/swim - math.min(way.legs[1].wait or 0, now - way.planned)
	for _, part in ipairs(way.parts) do
		seconds = seconds + part.dry/run + part.wet/swim + part.fixed
		if part.dock then seconds = WC.Travel.RideArrival(part.dock,part.port,now + seconds) - now end
	end
	return seconds
end

local function sailing(a,way,run,swim)
	if not way.arrival then return end
	local part = way.parts[1]
	local at = WC.Travel.RideArrival(part.dock,part.port,GetServerTime()+
		(way.left-way.wet+part.dry)/run+(way.wet+part.wet)/swim+part.fixed)
	if at ~= way.arrival then way.arrival,a.challenge = at,true end
end

-- An initial mapped edge is usable, but not necessarily final: the planner can still be testing an untimed crossing
-- to a closer endpoint. On the last leg, within EDGE yards of the mapped edge (past it, or still on the way), or off
-- the mesh within twice that (four times past it), the bearing to the pin takes over.
local EDGE = 2
local function finishBearing(a,n,w)
	local way = a.way
	if not (way and way.bearing and way.hx)
		or a.search or a.continue or a.pending then return end
	local last = #way.path
	if way.k < last - 1 then return end
	local edge, pin = way.path[last], way.bearing
	local dEdge = distance(n, w, edge)
	local past = (n - edge.x) * (pin.x - edge.x) + (w - edge.y) * (pin.y - edge.y) >= 0
	local near = dEdge <= EDGE and (past or target(way, n, w, a.at))
	local steppedOff = a.why == "nowhere" and (dEdge <= 2 * EDGE or (past and dEdge <= 4 * EDGE))
	if near or steppedOff then
		reset(a)
		a.bearing = pin
		route({{c=pin.c,kind="bearing",from=true,pts={pin}}})
	end
end

-- Price and adopt in the frame that steers and draws. Preparation has already finished.
local function faster(candidate,way,x,y,at,run,swim)
	local now = GetServerTime()
	local fresh = cost(candidate,x,y,at,run,swim,now)
	if not fresh then return false end
	local current = cost(way,x,y,at,run,swim,now)
	if not current then return true end
	local gap, oldgap = candidate.gap or 0, way.gap or 0
	if gap ~= oldgap then return gap < oldgap end
	if candidate.untimed ~= way.untimed then return not candidate.untimed end
	-- An equally fast jump plan also renews the planner's bound for its walking rival.
	return fresh < current or fresh == current and candidate.walks == 0 and way.walks == 0
end

local loading, entered = false, false -- between LOADING_SCREEN_ENABLED / PLAYER_LEAVING_WORLD and LOADING_SCREEN_DISABLED / PLAYER_ENTERING_WORLD
local carried, was -- moved last frame by anything but the player's own feet; the place and own speed then ({ cont, north, west, speed }, cont nil: none)
was = {}
-- Neither loading nor movement identifies a vessel. Keep the conditional landing
-- instruction until the next plan answers; never infer boarding from a clock.
local function carriedAway()
	aim.at,aim.z,aim.ze,aim.floorQuery,aim.floorWait,aim.gapSince=nil,nil,nil,nil,nil,nil
	discarded(aim, loading and "loading" or "carried or position lost")
	if aim.way then aim.crossing = aim.way.crossing end
	if aim.way or aim.bearing or aim.search or aim.pending then reset(aim) end
end
-- First-direction latency stops at display. Keep only eight recent runs of
-- missing steering, with the start pose and path segment for replay.
local function missing(g,way,x,y,c,why,frame)
	local e = g.runs[g.index]
	if not e or e.last ~= frame-1 or e.why ~= why then
		local k = way.k
		local p,q = way.path[k],way.path[k+1]
		g.count = g.count+1
		g.index = (g.index%8)+1
		e = g.runs[g.index]
		e.first,e.why,e.x,e.y,e.c,e.floor,e.k=frame,why,x,y,c,aim.at and aim.at.p or false,k
		e.px,e.py,e.qx,e.qy=p and p.x,p and p.y,q and q.x,q and q.y
		e.drop=q and q.drop
	end
	e.last,e.endX,e.endY=frame,x,y
	g.blank=g.blank+1
end
-- A plan's trace as words (WC.Perf.TraceText("plan", n); tools/perf.py plans): the aim and its outcome, the wait by
-- phase, the slices the plan got, then each plan begun: its request, its stages and reads, its walks
WC.Perf.Describe("plan", function(t)
	local out = {}
	local function add(...) out[#out + 1] = (select("#", ...) > 1 and string.format(...) or ...) end
	add("%s %s: %s in %.2f s, %d frames (worst gap %.0f ms), %d plan(s)", date("%H:%M:%S", t.when or 0), tostring(t.destination),
		tostring(t.result), t.seconds or 0, t.frames or 0, (t.maxGap or 0) * 1000, t.attempts or 0)
	local phases = {}
	for k, v in pairs(t.wall or {}) do if v >= 0.005 then phases[#phases + 1] = ("%s %.2f"):format(k, v) end end
	table.sort(phases)
	add("  wait (s): %s", table.concat(phases, ", "))
	local f = t.share
	if f and f.frames > 0 then
		add("  slices: %d frames ran the plan, %.0f ms of it in %.0f ms of slices (%.2f ms a frame; %.0f ms of them before its turn), %d past the slice; worst %.1f ms (%s)",
			f.frames, f.ms, f.slice, f.ms / f.frames, f.before, f.over, f.worst, f.what or "?")
	end
	for i, e in ipairs(t.starts or {}) do
		local p = e.plan or {}
		local to = e.to or {}
		add("  plan %d (%s): from c%s %.1f, %.1f%s to c%s %.1f, %.1f; run %.2f swim %.2f; %s, %d masters known, %d jumps",
			i, tostring(e.reason or "first"), tostring(e.c), e.x or 0, e.y or 0, e.z and (" z %.1f"):format(e.z) or "", tostring(to.c), to.x or 0,
			to.y or 0, e.run or 0, e.swim or 0, tostring(e.side), e.known and #e.known or 0, e.jumps and #e.jumps or 0)
		local st, parts = p.stages or {}, {}
		for _, k in ipairs({ "bound", "approach", "walks", "settle" }) do
			if st[k] then parts[#parts + 1] = ("%s %.0f"):format(k, st[k]) end
		end
		add("    ms: %s; reads: %d loads %.0f ms, %d inflates %.0f ms, decoding %.0f ms; %d pass(es)", table.concat(parts, ", "),
			p.loads or 0, p.loadMs or 0, p.inflates or 0, p.inflateMs or 0, p.decodeMs or 0, p.passes or 0)
		for _, w in ipairs(p.walks or {}) do
			add("    walk %s > %s %d yd: %.0f ms, %d slices, %s expanded, %s%s", w.from, w.to, w.yards or 0, w.cpu or 0, w.slices or 0,
				tostring(w.expanded or "-"), w.seconds and ("%.1f s"):format(w.seconds) or ("no way: " .. tostring(w.reason)), w.kept and " (kept)" or "")
		end
	end
	return table.concat(out, "\n")
end)
local function timed(result)
	local t = aim and aim.trace
	if not t then return end
	phase(aim, "finished")
	local seconds = t.since - t.started
	t.seconds, t.destination, t.result = seconds, label:GetText(), result
	t.workAtStart, t.lastFrame, t.phase, t.since, t.started = nil, nil, nil, nil, nil
	if result == "first direction" then
		t.steering={ frames=0, blank=0, count=0, index=0, runs={} }
		for i=1,8 do
			t.steering.runs[i]={first=false,why=false,x=false,y=false,c=false,floor=false,k=false,
				px=false,py=false,qx=false,qy=false,drop=false,last=false,endX=false,endY=false}
		end
		aim.steering=t.steering
	end
	WC.Perf.Trace("plan", t)
	aim.trace = nil
	if result == "first direction" and WC.StartupMark then WC.StartupMark("Route direction displayed", seconds) end
	WC.Say(("Route: %s - %s in %.1f s"):format(label:GetText() or "", result, seconds))
end
local function flightWords(t)
	if not t or not t.started then return "In flight" end
	local elapsed = GetTime() - t.started
	if t.duration then
		local rem = math.max(0, math.ceil(t.duration - elapsed))
		if rem >= 60 then return ("%dm %02ds"):format(math.floor(rem / 60), rem % 60) end
		return ("%ds"):format(rem)
	end
	local el = math.max(0, math.floor(elapsed))
	if el >= 60 then return ("%dm %02ds"):format(math.floor(el / 60), el % 60) end
	return ("%ds"):format(el)
end
local function showTaxi()
	if not taxi then taxi = {} end
	if not taxi.started then taxi.started = GetTime() end
	if not flightIcon:IsShown() then
		needle.Rest(false)
		crown:SetAlpha(0)
		flightIcon:Show()
	end
	frame:SetAlpha(1)
	say(flightWords(taxi))
	label:SetText(taxi.name and ("Flying to " .. taxi.name) or "In flight")
end
local function hideTaxi()
	if flightIcon:IsShown() then
		flightIcon:Hide()
		if aim then label:SetText(aim.label or "") end
	end
	if taxi and (taxi.started or (taxi.queued and GetTime() - taxi.queued > 2)) then
		taxi = nil
	end
end
local syncCorpse, restoreSavedAim
WC.KeptUpdate("Nav/Arrow", function(_,elapsed)
	navClock = navClock + (elapsed or 0.016)
	-- seen 2026-12-08: this ran with no aim on arriving at a guided NPC (WC.Aim.Release from another frame's
	-- update lets the aim go and hides this frame); a frame without an aim stops here unless on a flight path
	local onTaxi = UnitOnTaxi("player")
	local _, instance = IsInInstance()
	if not readable(onTaxi) or not readable(instance) then
		frame:SetAlpha(0)
		return
	end
	local hidden = instance == "pvp" or instance == "arena"
	if not aim then
		if onTaxi then
			if hidden then
				hideTaxi()
				frame:SetAlpha(0)
			else
				showTaxi()
			end
			return
		end
		hideTaxi()
		if not taxi then frame:Hide() end
		return
	end
	if corpse.active and ghostState() == false then
		syncCorpse()
		if not aim then return end
	end
	local north, west, _, cont = UnitPosition("player")
	local here = known(north, west, cont)
	if not here then north, west, cont = nil, nil, nil end
	if loading and entered and here then loading, entered = false, false end
	local dt = elapsed or 0.016
	if aim.floorWait then aim.floorWait = aim.floorWait - dt; if aim.floorWait <= 0 then aim.floorWait = nil end end
	if aim.retryWait then aim.retryWait = aim.retryWait - dt; if aim.retryWait <= 0 then aim.retryWait = nil end end
	local speed, run, _, swim = GetUnitSpeed("player")
	local speedKnown = known(speed)
	if aim.steering then aim.steering.frames=aim.steering.frames+1 end
	local moved = here and was.cont and (cont ~= was.cont or north ~= was.north or west ~= was.west)
	local jumped = here and was.cont and cont ~= was.cont
	local stopped = speedKnown and speed == 0 and was.speed and was.speed > 0
	local drift0 = moved and speedKnown and speed == 0 and was.speed == 0
	if drift0 then was.drift = (was.drift or 0) + dt elseif not (speedKnown and speed == 0) then was.drift = nil end
	local drifting = drift0 and was.drift >= 0.5
	local now = hidden or loading or onTaxi or not here or jumped or drifting
	if aim.trace then
		local t, tick = aim.trace, GetTimePreciseSec()
		t.frames = t.frames + 1
		t.maxGap = math.max(t.maxGap, tick - (t.lastFrame or t.started))
		t.lastFrame = tick
	end
	local falling = IsFalling()
	if not readable(falling) then falling = nil end
	if moved then aim.z,aim.ze = nil,nil end
	if falling or aim.falling then
		if aim.floorQuery and aim.floorQuery.resume then aim.search,aim.want = nil,true end
		aim.at,aim.z,aim.ze,aim.floorQuery = nil,nil,nil,nil
		aim.falling = falling
	end
	if carried and not now then aim.want = true end
	carried = now
	if moved and not now then aim.moved = aim.moved + math.sqrt((north - was.north) ^ 2 + (west - was.west) ^ 2) end
	was.cont, was.north, was.west, was.speed = here and cont or nil, north, west, speedKnown and speed or nil
	-- carried (a taxi, a boat, a lift, a loading screen), the way from where the player stood is gone
	-- (planned again when they stop being carried)
	if now then carriedAway() end
	if not aim then return end
	-- hidden on a taxi, and in a battleground or arena (the aim is kept and shows again on leaving:
	-- the player, 2026-12-07)
	if aim.trace then
		local gate = loading and "loading" or onTaxi and "taxi" or hidden and "instance" or now and "position or movement"
		local t = aim.trace
		if gate then
			if not t.resume then t.resume = t.phase end
			phase(aim, gate)
		elseif t.resume then
			if not aim.search and aim.pending == nil then t.resume = "awaiting plan" end
			phase(aim, t.resume); t.resume = nil
		end
	end
	if hidden then
		aim.gapSince = nil
		hideTaxi()
		needle.Rest(false)
		frame:SetAlpha(0)
		return
	end
	if onTaxi then
		showTaxi()
		return
	end
	hideTaxi()
	frame:SetAlpha(1)
	-- (the speeds the game hides, it may in a fight: the plan's own, the last it read)
	if not known(run, swim) then run, swim = aim.run, aim.swim end
	local canRoute = not now and known(run,swim) and run>0 and swim>0
	local waiting = aim.none and WC.Travel and aim.none == WC.Travel.NO_FOOTING
	if not now then
		local sample = Harvest and Harvest.HeightSample
		local prior, fresh = aim.at
		if sample and aim.sample ~= sample then
			aim.sample = sample
			if not falling then fresh = fix(aim,sample.c,sample.x,sample.y,sample.z,sample.ze,sample) end
		end
		if not falling then locate(aim,cont,north,west)
		elseif aim.way then aim.way.crossing = false end
		-- A new polygon isn't necessarily a different floor. Keep the walk
		-- only if it can still steer from the newly measured surface.
		if prior and fresh and (not aim.at or prior.p ~= aim.at.p or prior.a ~= aim.at.a)
			and not (aim.way and target(aim.way,north,west,aim.at)) then
			reset(aim)
			aim.want = true
		end
		if canRoute and (aim.why == "unread" or aim.way and aim.heldWay ~= aim.way) and not aim.footing then footing(aim) end
		-- Every reason to plan, including a speed change, needs a known
		-- start when levels overlap. Keep the request until Harvest answers.
		if aim.why == "floors" then
			if canRoute and not falling and not (aim.floorQuery or aim.floorWait or aim.bearing) then
				measure(aim,cont,north,west)
			end
		elseif not aim.search then aim.floorQuery,aim.floorWait = nil,nil end
	end
	if canRoute then finishBearing(aim,north,west) end
	-- Projection is useful for steering an existing walk, not for starting one.
	-- This clock only controls the text; exact footing always resumes immediately.
	local between = canRoute and not (falling or aim.bearing) and speedKnown and speed > 0
		and (aim.at and aim.at.off or aim.why == "nowhere")
	aim.gapSince = between and (aim.gapSince or navClock) or nil
	local offGround = offGroundLongEnough(aim)
	if canRoute and not aim.bearing then
		local a,way = aim,aim.way
		-- on the mesh where the corridor of the way's first walk cannot be followed to (not falling: a drop leaves the mesh
		-- under the player): planned again. A way that begins with a jump is followed from anywhere, so moving never leaves
		-- it; it is compared again (planned from here) once the player has moved, and waited where its rival holds a timed
		-- ride, as far as could let its rival gain the seconds it was behind
		if way and way.walks > 0 and a.at and not a.replan and readable(falling) and not falling and not target(way,north,west,a.at) then
			a.search,a.continue,a.challenge,a.pending=nil,nil,nil,nil
			a.replan=way
		end
		local legs = way and way.legs
		if way and way.walks == 0 and legs.rival and not (a.search or a.continue or a.pending)
			and (a.moved - way.moved) / run + (legs.rivalTimed and navClock - way.clock or 0) >= legs.rival - legs.seconds then
			a.challenge = true
		end
		if way and way.hx then sailing(a,way,run,swim) end
		if a.pending then
			if way and not (a.want or a.replan) and a.run == run and a.swim == swim and cont == a.pending.c
				and faster(a.pending,way,north,west,a.at,run,swim) then show(a,a.pending) end
			a.pending = nil
		end
		local ghost = ghostState()
		if ghost ~= nil and (a.ghost == true) ~= ghost and (a.way or a.search or a.continue or a.pending or a.none) then
			reset(a)
			a.want = true
		end
		-- Moving across a gap, no exact start exists for a replacement yet.
		-- Leave the request pending; still report failed footing at rest.
		if not (a.search or a.continue or falling or a.why == "floors" or between) then
			local reason
			if a.want then reason="request"
			elseif a.replan then reason="lost route"
			elseif a.challenge then reason="compare trips"
			elseif waiting then
				if a.at and not a.at.off then reason="mapped footing" end
			elseif a.run~=run or a.swim~=swim then reason="speed"
			elseif not way and a.none and a.none ~= WC.Travel.UNKNOWN_FLOOR and a.x and (north~=a.x or west~=a.y) and (stopped or not a.retryWait) then
				reason="position"
				if not stopped then a.retryWait = 1 end
			end
			if reason then
				local height = a.want and not a.z
				a.want,a.challenge = nil,nil
				plan(a,height,reason)
			end
		end
	end
	if aim.crossing and (now or not aim.way and not aim.none) then
		needle.Rest(false)
		crown:SetAlpha(0)
		say(aim.crossing)
		return
	end
	if aim.way or aim.none then aim.crossing = nil end
	local none = aim.none
	if none and WC.Travel and none == WC.Travel.UNKNOWN_FLOOR then
		needle.Rest(false)
		crown:SetAlpha(0)
		say(none)
		timed(none)
		return
	end
	if not aim.way and not aim.bearing and aim.why == "floors" then
		needle.Rest(true)
		crown:SetAlpha(0)
		say(footWords(aim.why))
		return
	end
	if offGround and not aim.way then
		needle.Rest(false)
		crown:SetAlpha(0)
		say("Off mapped ground")
		return
	end
	if waiting and none then none = not aim.at and aim.why ~= "unread" and footWords(aim.why) or nil end
	local facing = GetPlayerFacing()
	local to = aim.way
	local hx,hy,left,mapK,held,kind
	local c, n, w = aim.cont, aim.north, aim.west
	if to then
		local pz = aim.at and aim.at.z
		local path = to.walk and to.walk.path
		local gz = path and path[#path] and path[#path].z
		if pz and gz then
			local dz = gz - pz
			needle.Pitch(dz > 6 and "Up" or dz < -6 and "Down" or "")
		else
			needle.Pitch("")
		end
		if to.walks == 0 then
			needle.Rest(false)
			crown:SetAlpha(0)
			say(to.text or "cast")
			timed("first direction")
			return
		end
		c = to.c
		local wet
		n, w = nil, nil
		if here and cont == c then hx,hy,left,wet,mapK = target(to,north,west,aim.at) end
		held = false
		if hx then
			n,w,kind = hx,hy,"corridor"
			to.k,to.hx,to.hy,to.left,to.wet = mapK,hx,hy,left,wet
			-- the player off the corridor (onto a polygon it does not hold: T.Steer's count): the way is challenged by one
			-- planned from here, shown meanwhile, replaced only if the new one is the cheaper
			local C = to.walk.corridor
			if C and C.left and C.left ~= to.leftSeen then to.leftSeen, aim.challenge = C.left, true end
		else
			local why = offGround and "Off mapped ground" or footWords(aim.why)
			if here and aim.steering then missing(aim.steering,to,north,west,cont,why,aim.steering.frames) end
			-- the corridor not followed to here (another floor, a fall off the way, the ground unread): planned again, and
			-- shown until a new one replaces it, its words and its needle one: the last point it steered to (none yet:
			-- its start) and the yards from there (the needle at rest was the planning circle under the way's words, the
			-- player, 2026-12-10); a why no plan answers (no floor, no footing) at rest under that why
			if why == "Finding direction..." and here and cont == c then
				held, kind = true, "held"
				local p1 = to.path[1]
				n, w, left, mapK = to.hx or p1.x, to.hy or p1.y, to.left or to.rest[1], to.k
				hx, hy = n, w
			else
				if to.line and to.line.from then to.line.from = false end
				crown:SetAlpha(0)
				needle.Rest(not offGround and here and cont==c)
				say(why)
				return
			end
		end
	elseif aim.bearing then c,n,w,kind=aim.bearing.c,aim.bearing.x,aim.bearing.y,"bearing"
	elseif aim.hadWalk and here and cont==c and not aim.none then
		-- Retain the last valid bearing (dimmed) while replanning instead of blanking the arrow.
		if not (known(facing) and needle.Hold(facing)) then needle.Rest(true) end
		crown:SetAlpha(0)
		say("Planning route...")
		return
	end
	if not (here and known(facing) and cont == c) then
		needle.Rest(false)
		crown:SetAlpha(0)
		say(here and cont ~= c and (none or "Planning route...") or aim.where)
		if here and cont ~= c and none then timed(none) end
		return
	end
	local dn, dw = n - north, w - west
	local yards
	if to then
		if held then
			if to.line then to.line.from = false end
		else paint(aim,to,mapK,hx,hy) end
		yards = left
	else
		yards = math.sqrt(dn * dn + dw * dw)
	end
	if dn ~= 0 or dw ~= 0 then
		needle.kind = kind
		needle.Guide(to,math.atan2(dw,dn),facing,elapsed,to and 1 or 0.65,north,west,math.sqrt(dn*dn+dw*dw),n,w)
	elseif not to then needle.Rest(false) end -- (standing on a way's point: the needle as it was)
	crown:SetAlpha(1)
	if crown:IsShown() then turn(facing) end
	-- no way yet: "planning" (the arrow's jobs run in fights too: WC.Background's combat)
	if to then sayYards(yards, to.text) else sayYards(yards, aim.bearing and "unmapped" or none or "planning") end
	if to or aim.bearing then timed("first direction") elseif none then timed(none) end
end)
function WC.Arrow.At()
	if not aim or carried or aim.none and WC.Travel and aim.none == WC.Travel.UNKNOWN_FLOOR then return nil end
	if aim.way then
		local n,w,_,c = UnitPosition("player")
		if known(n,w,c) and c == aim.way.c then
			local x,y = target(aim.way,n,w,locate(aim,c,n,w))
			if x then return c,x,y end
			if needle.shown and needle.kind == "held" then return c, needle.toX, needle.toY end
		end
		return nil
	end
	local to = aim.bearing
	if to then return to.c, to.x, to.y end
	if aim.why == "floors" or aim.hadWalk and not aim.none or offGroundLongEnough(aim) then return nil end
	local _,_,_,c=UnitPosition("player")
	if known(c) and c==aim.cont then return c,aim.north,aim.west end
end

-- the nodes the open flight map lists, all the character knows on its continent (Blizzard's own map's
-- read: C_TaxiMap.GetAllTaxiNodes of the continent), loading screens (which carry the player without
-- running OnUpdate frames between start and end), and death/ghost transitions (corpse override)
WC.KeptEvents("Nav/Arrow", { "TAXIMAP_OPENED", "PLAYER_CONTROL_LOST", "LOADING_SCREEN_ENABLED", "LOADING_SCREEN_DISABLED",
	"PLAYER_LEAVING_WORLD", "PLAYER_ENTERING_WORLD", "PLAYER_DEAD", "PLAYER_ALIVE",
	"PLAYER_UNGHOST", "CORPSE_OUT_OF_RANGE", "ZONE_CHANGED_NEW_AREA" }, function(_, event)
	if event == "LOADING_SCREEN_ENABLED" or event == "PLAYER_LEAVING_WORLD" then
		loading, entered = true, false
		if aim then
			carried = true
			carriedAway()
		end
		return
	end
	if not aim and corpse.saved and (event == "LOADING_SCREEN_DISABLED" or event == "PLAYER_ENTERING_WORLD"
		or event == "ZONE_CHANGED_NEW_AREA") then restoreSavedAim() end
	if event == "LOADING_SCREEN_DISABLED" then
		loading, entered = false, false
		syncCorpse()
		return
	end
	if event == "PLAYER_ENTERING_WORLD" then
		entered = true
		syncCorpse()
		local taxiing = UnitOnTaxi("player")
		if known(taxiing) and taxiing then
			taxi = taxi or { started = GetTime() }
			frame:Show()
		end
		return
	end
	if event == "PLAYER_CONTROL_LOST" then
		local taxiing = UnitOnTaxi("player")
		if known(taxiing) and taxiing then
			taxi = taxi or {}
			taxi.started = taxi.started or GetTime()
			frame:Show()
		end
		return
	end
	if event == "PLAYER_DEAD" or event == "PLAYER_ALIVE" or event == "PLAYER_UNGHOST"
		or event == "CORPSE_OUT_OF_RANGE" or event == "ZONE_CHANGED_NEW_AREA" then
		syncCorpse()
		return
	end
	if event ~= "TAXIMAP_OPENED" then return end
	local m = C_Map.GetBestMapForUnit("player")
	for _ = 1, 8 do
		local info = mapInfo(m)
		if not info or not known(info.mapType) or info.mapType == Enum.UIMapType.Continent then break end
		m = info.parentMapID
	end
	local grew
	-- A node listed Unreachable is either undiscovered OR a genuinely known node in a
	-- disconnected graph component (Blizzard's FM_FlightPathDataProvider marks both Unreachable).
	-- Always record Current/Reachable as known; only clear a previously-known Unreachable node
	-- if the flight graph directly connects it to a node reachable from this master (proving
	-- it would have been Reachable if actually discovered).
	if not known(m) then return end
	local list = C_TaxiMap.GetAllTaxiNodes(m)
	if not known(list) then return end
	local reachable, unreachable = {}, {}
	local fromNode, bySlot = nil, {}
	for _, n in ipairs(list) do
		if known(n) and known(n.nodeID, n.state) then
			if n.state == Enum.FlightPathState.Current then fromNode = n.nodeID end
			if known(n.slotIndex) then
				local short = known(n.name) and type(n.name) == "string" and (n.name:match("^([^,]+)") or n.name) or nil
				bySlot[n.slotIndex] = { id = n.nodeID, name = short }
			end
			if n.state == Enum.FlightPathState.Current or n.state == Enum.FlightPathState.Reachable then
				reachable[n.nodeID] = true
				if WowCompanionNavKnown[n.nodeID] ~= true then
					WowCompanionNavKnown[n.nodeID], grew = true, true
				end
			elseif WowCompanionNavKnown[n.nodeID] then
				unreachable[n.nodeID] = true
			end
		end
	end
	local flights = WC.Travel and WC.Travel.Data and WC.Travel.Data.flights
	if flights and next(unreachable) then
		for id in pairs(unreachable) do
			local linked = false
			for from in pairs(reachable) do
				if (flights[from] and flights[from][id]) or (flights[id] and flights[id][from]) then
					linked = true; break
				end
			end
			if linked then
				WowCompanionNavKnown[id], grew = nil, true
			end
		end
	end
	taxiMap = fromNode and { from = fromNode, bySlot = bySlot } or nil
	if grew then flightsChanged() end
end)

WC.KeptSecureHook(K, "takeTaxi", nil, "TakeTaxiNode", function(slot)
	local dest = taxiMap and taxiMap.bySlot[slot]
	if not dest then return end
	if not WC.Travel then C_AddOns.LoadAddOn("WowCompanion_Travel") end
	local T = WC.Travel
	local sec = T and taxiMap.from and T.Flight(taxiMap.from, dest.id, function(n) return WowCompanionNavKnown[n] == true end) or nil
	taxi = { name = dest.name, duration = sec, queued = GetTime() }
	frame:Show()
end)

-- Read already-computed guidance. Never ask for a walk, a tile or a height
-- measurement on behalf of a recorder. Missing height is not zero.
function WC.Arrow.Observation()
	local a=aim
	if not a then return end
	local id,mode,hand=WC.Arrow.Display()
	local facing=GetPlayerFacing()
	local w,at,g=a.way,a.at,a.steering
	local valid=not carried and at and at.c==was.cont
	local issue
	if not carried then
		if a.none and not w and not a.bearing then issue=a.none
		elseif w and not hand and shown==footWords(a.why) then issue=shown
		elseif a.hadWalk and not w and not a.bearing and not a.crossing then issue="replanning" end
	end
	return id,label:GetText(),issue,g and g.blank or 0,
		{GetTimePreciseSec(),mode,hand,known(facing) and facing or nil,was.cont,
		was.cont and was.north,was.cont and was.west,was.speed,valid and at.p,valid and a.why,
		a.z,a.planWhy,a.c,a.x,a.y,a.planZ,a.planFloor,w and w.k,w and w.hx,w and w.hy,issue,
		nil,needle.toX,needle.toY,needle.atDist,needle.kind} -- 22: the recorder's trigger
end

local function clearAim()
	if WC.Rush then WC.Rush(false) end
	needle.Rest(false)
	aim, carried, was.cont, was.speed = nil, nil, nil, nil
	ring(nil)
	clearMap()
	frame:Hide()
end

local function activateTarget(cont, north, west, where, text, isCorpse, point)
	local start = GetTimePreciseSec()
	needle.Rest(false)
	if WC.Rush then WC.Rush(true) end
	aim = { trace = { when=GetServerTime(), started=start, since=start, phase="awaiting plan", wall={}, slices={}, discards={}, starts={}, discardedWork=0, attempts=0, frames=0, maxGap=0,
		share={ frames=0, ms=0, slice=0, before=0, over=0, worst=0 } }, cont = cont, north = north, west = west, where = where or "", want = true, walked = {}, moved = 0, corpse = isCorpse or nil }
	point = point or {}
	aim.goal = { c=cont, x=north, y=west, z=point.z, ze=point.ze, a=point.a, p=point.p, dataset=point.dataset,
		surfaces=point.surfaces, visits=point.visits, radius=point.radius, point=point }
	if WC.StartupMark then WC.StartupMark("Route requested") end
	ring(nil)
	clearMap()
	aim.sample = Harvest and Harvest.HeightSample
	aim.label = text or ""
	label:SetText(aim.label)
	shown, yardsShown = nil, nil
	frame:Show()
end

restoreSavedAim = function()
	local saved = corpse.saved
	if not saved then
		clearAim()
		return
	end
	local point = saved.point
	local world = point and point.world
	local cont, north, west
	if world then cont, north, west = world.c, world.x, world.y
	else cont, north, west = worldPosition(saved.map, saved.x / 100, saved.y / 100) end
	if not known(cont,north,west) then clearAim() return end
	local info = mapInfo(saved.map)
	activateTarget(cont, north, west, info and known(info.name) and info.name or "", saved.text, false, point)
	if corpse.crown then ring(corpse.crown.ways, corpse.crown.centre) end
end

syncCorpse = function()
	local ghost = ghostState()
	if ghost == nil then return end
	if ghost then
		local cont, north, west, where, text = findCorpse()
		if not cont then return end
		if corpse.active and aim and aim.corpse and aim.cont == cont
			and math.abs(aim.north - north) <= 1 and math.abs(aim.west - west) <= 1 then
			aim.where = where or ""
			aim.label = text or ""
			label:SetText(aim.label)
			return
		end
		corpse.active = true
		activateTarget(cont, north, west, where, text, true)
	elseif corpse.active then
		corpse.active = false
		restoreSavedAim()
	end
end

local function release()
	corpse.saved, corpse.crown = nil, nil
	if corpse.active then return true end
	clearAim()
	return true
end

WC.Provide("nav", "WowCompanion_Nav", {
	aim = function(map, x, y, text, point)
		if not known(map, x, y) then return nil end
		corpse.saved = { map = map, x = x, y = y, text = text, point = point }
		corpse.crown = nil
		if corpse.active then return true end
		if ghostState() == true then
			syncCorpse()
			if corpse.active then return true end
		end
		restoreSavedAim()
		return aim and true
	end,
	arrived = function()
		local kind = aim and aim.goal and aim.goal.point and aim.goal.point.locationKind
		if kind and kind ~= "spot" then return false end
		if not (aim and aim.way and not aim.falling and not carried and not corpse.active) then return false end
		-- Another frame can ask before the next steering update processes a landing or a new fix.
		local falling = IsFalling()
		if not readable(falling) or falling or Harvest and Harvest.HeightSample and Harvest.HeightSample ~= aim.sample then return false end
		local x,y,_,c = UnitPosition("player")
		return known(x,y,c) and WC.Travel.Arrived(aim.way.legs, locate(aim,c,x,y))
	end,
	release = release,
	crown = function(ways, centre)
		if corpse.active then
			if not corpse.saved then return nil end
			corpse.crown = ways and { ways = ways, centre = centre } or nil
			return true
		end
		if not aim then return nil end
		corpse.crown = ways and { ways = ways, centre = centre } or nil
		ring(ways, centre)
		return true
	end,
}, { addon = "WowCompanion_Nav", rank = 20 })
