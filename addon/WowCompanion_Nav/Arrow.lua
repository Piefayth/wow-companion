-- Our own navigation's arrow (player/research/own-navigation-plan-2026-12-05.md, stage 3): the nav
-- capability's aim and release, in place of Polestar's. Its callers go through WC.Aim (the one aim:
-- the Compendium's guide, Errands, the agents), which also pins every point.
--
-- A plain frame of ours over the play field, never the controller's (nothing on it is pressed): the
-- arrow turns toward the aim against the way the player faces (UnitPosition's north and west yards,
-- the aim's from C_Map.GetWorldPosFromMapPos, as Providers/Nav.lua's world and here; GetPlayerFacing:
-- 0 north, growing toward the west), the yards to it under it, the aim's words under those. Its art is
-- tools/art/make_arrow_art.py's round 3 (docs/looks.md): an arrowhead lying on the ground, lit by a light
-- fixed to the screen, so it is never one texture turned but a sheet of FRAMES headings (frame i turned
-- i / FRAMES of a turn counterclockwise): the nearest heading alone, turned the rest
-- of the way by its texture coordinates, its body and over it its highlight (ADD). The player picked Arrowhead or Broad and
-- judges them live: WC.Arrow.Look(name) shows that one ("Arrowhead" at load), then the other leaves.
-- Whoever aimed lets it go (WC.Aim.Release): reaching the place is theirs.
-- Publish a corner only while the corridor can be followed. Only the final
-- unmapped stretch has a bearing. Each plan starts at a resolved observation.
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
--   nav.aim(map, x, y, label, point) -> accepted, deferred during corpse guidance, or rejected
--   nav.release() -> true
--   nav.crown(ways, centre) -> true            ways as T.Crown's, centre "done" or nil; nil ways: none
--   WC.Arrow.At() -> c, x, y                   the point the needle turns to (the strip's reads, the tests)
local Style = WC.Style
if WC.StartupDeclare then WC.StartupDeclare("Route requested", "Route direction displayed") end
local ART = [[Interface\AddOns\WowCompanion_Nav\Art\]]
local LOOKS = { Arrowhead = true, Broad = true }
local FRAMES, VERSION = 64, 5 -- tools/art/make_arrow_art.py's FRAMES, HEAD_VERSION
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
function needle.Guide(route, bearing, facing, elapsed, alpha, x, y, dist, tx, ty)
	seat(false)
	setAlpha(alpha or 1)
	-- Animate the turn of the hand with a critically damped spring on world bearing,
	-- not the turn of the player, nor their walking: a change of bearing no larger than their own
	-- movement explains (its arc at the target's distance within twice the yards they moved) is shown
	-- at once, and only what was left of an earlier turn goes on easing out. Passing a near corner the
	-- hand would else trail it (10 degrees at mount speed two yards from a door: crates/wc-nav/tests/nav/walk.rs, 13).
	-- A new aim, or a fix after a gap, starts immediately.
	local true0, x0, y0, d0 = needle.aimed, needle.atX, needle.atY, needle.atDist
	needle.aimed, needle.atX, needle.atY, needle.atDist, needle.toX, needle.toY = bearing, x, y, dist, tx, ty
	if route and walk and worldAngle then
		local delta=(bearing-worldAngle+math.pi)%(2*math.pi)-math.pi
		if x and x0 and true0 and d0 then
			local turn=math.abs((bearing-true0+math.pi)%(2*math.pi)-math.pi)
			if turn <= 0.45 and turn*math.min(dist,d0) <= 2*math.sqrt((x-x0)^2+(y-y0)^2)+1e-3 then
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

local DOING = { flight = "fly to %s", ride = "board", lift = "take lift to %s", portal = "take portal to %s", passage = "through passage", leap = "jump across the gap", enter = "enter", bearing = "to mapped edge", jump = "Cast %s", split = "%s" }

-- Landings are observed after a successful cast and a world transition.
-- An inn or spell name cannot establish either coordinates or floor.
WC.Saved("WowCompanion_Nav", "WowCompanionNavBind")
local casts = {
	{8690,"Hearthstone",home=true,item=6948}, {556,"Astral Recall",home=true},
	{18960,"Teleport: Moonglade"}, {3567,"Teleport: Orgrimmar",rune=true},
	{3563,"Teleport: Undercity",rune=true}, {3566,"Teleport: Thunder Bluff",rune=true},
	{3561,"Teleport: Stormwind",rune=true}, {3562,"Teleport: Ironforge",rune=true},
	{3565,"Teleport: Darnassus",rune=true},
}
local function count(id)
	local n = C_Item and C_Item.GetItemCount(id)
	return known(n) and n or 0
end
local function cooldown(spell)
	if spell.item then
		if count(spell.item)>0 and C_Container and C_Container.GetItemCooldown then
			return C_Container.GetItemCooldown(spell.item)
		end
		return
	end
	local learned = IsSpellKnown and IsSpellKnown(spell[1])
	if not known(learned) or not learned or spell.rune and count(17031)==0 then return end
	if C_Spell and C_Spell.GetSpellCooldown then
		local info = C_Spell.GetSpellCooldown(spell[1])
		if known(info) then return info.startTime,info.duration,info.isEnabled end
	elseif GetSpellCooldown then return GetSpellCooldown(spell[1]) end
end
local function jump(spell)
	local b = WowCompanionNavBind
	local p = b and b[spell.home and "home" or spell[1]]
	if not (p and p.c and p.x and p.y and p.z) then return end
	if spell.home then
		local loc = GetBindLocation and GetBindLocation()
		if not known(loc) or p.name~=loc then return end
	end
	local start,duration,enabled = cooldown(spell)
	if not known(start,duration) or not readable(enabled) or enabled==false or enabled==0 then return end
	local ends = start+duration
	local icon
	if spell.item then icon=C_Item.GetItemIconByID and C_Item.GetItemIconByID(spell.item)
	elseif C_Spell and C_Spell.GetSpellTexture then icon=C_Spell.GetSpellTexture(spell[1]) end
	return {name=spell[2],spell=spell,cast=10,ready=math.max(0,ends-GetTime()),ends=ends,
		cooldown=duration>0 and duration or nil,icon=icon,c=p.c,x=p.x,y=p.y,z=p.z,ze=p.ze}
end
local function formatWait(sec)
	sec = math.ceil(sec)
	if sec >= 60 then
		local m, s = math.floor(sec / 60), sec % 60
		return s > 0 and ("%dm %ds"):format(m, s) or ("%dm"):format(m)
	end
	return ("%ds"):format(sec)
end
WC.Saved("WowCompanion_Nav", "WowCompanionNavKnown")
WC.Saved("WowCompanion_Nav", "WowCompanionNavDrops")
local DROP_CAP = 200
local lastDropAt = -10
local function logDrop(reason, c, x, y, z, dest, falling, run, stepMs)
	if not WowCompanionNavDrops then return end
	if reason ~= "frame spike" and navClock - lastDropAt < 1.0 then return end
	lastDropAt = navClock
	local db = WowCompanionNavDrops
	local idx = ((db.head or 0) % DROP_CAP) + 1
	db.head = idx
	local e = db[idx]
	if not e then e = {} db[idx] = e end
	local mounted = IsMounted and IsMounted() or (run and run > 8) or false
	local indoor = IsIndoors and IsIndoors() or false
	e.t, e.map, e.x, e.y, e.z = GetServerTime(), c, x, y, z
	e.dest, e.reason, e.falling, e.mounted, e.indoor = dest, reason, falling and true or false, mounted and true or false, indoor and true or false
	e.stepMs = stepMs and math.floor(stepMs * 100 + 0.5) / 100 or nil
end
function WC.Arrow.Jumps()
	local out={}
	for _,spell in ipairs(casts) do out[#out+1]=jump(spell) end
	return #out>0 and out or nil
end
local function sameJumps(a,b)
	if not a or not b then return a==b end
	if #a~=#b then return false end
	for i,p in ipairs(a) do
		local q=b[i]
		if p.name~=q.name or p.c~=q.c or p.x~=q.x or p.y~=q.y or p.z~=q.z or p.ze~=q.ze or p.ends~=q.ends then return false end
	end
	return true
end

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
	local first = way.first or 1
	local prev = way.walks > 0 and way.legs[way.walks].to or (way.legs[first] and way.legs[first].to)
	if not prev then return lines, marks end
	for k = (way.walks > 0 and way.walks + 1 or first + 1), #way.legs do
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
		elseif l.kind == "ride" or l.kind == "lift" or l.kind == "portal" then
			marks[#marks + 1] = { c = prev.c, x = prev.x, y = prev.y }
			if l.kind ~= "portal" and l.to.c == prev.c then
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
local function same(lines, marks, drawn, drawnMarks)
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
local function background(a, field, work, urgent)
	local stop
	local function more() return debugprofilestop() < stop end
	local function pace() if not more() then coroutine.yield() end end
	local co = coroutine.create(function()
		work(more, pace)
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
		if t then phase(a, a.search and "search queued" or a.way and "awaiting display" or a.floorQuery and "awaiting height" or "awaiting plan") end
		if not ok then
			if field == "search" then
				a.replan=nil
				if not a.way then a.none = "plan failed" end
			end
			error(WC.Stacked(co, done), 0)
		end
		return true
	end
	a[field] = job
	local t = a.trace
	if t and t.phase ~= "search" then phase(a, field .. " queued") end
	if t and field == "search" then t.searchFrames = t.searchFrames or {} end
	WC.Background(job, field, urgent, true, t and field == "search" and t.searchFrames)
end

local function distance(x, y, p) return math.sqrt((x - p.x) ^ 2 + (y - p.y) ^ 2) end

-- The initial uninterrupted walk and its suffix lengths. Later walks keep their two terrain lengths
-- too: all can be priced at either speed without a second path search.
local function wayOf(legs, cont, now, pace, first)
	local start = first or 1
	local way = { legs = legs, first = start, c = cont, planned = now, path = {}, rest = {}, water = {}, k = 1, walks = 0 }
	for i = start, #legs do
		local l = legs[i]
		pace()
		if l.kind == "passage" then
			l.yards = distance(l.to.x,l.to.y,legs[i-1].to)
			if not way.text then
				way.passage, way.text = l, DOING[WC.Travel.Data.passages[l.to.passage].motion or "passage"]
				way.path[#way.path+1] = l.to
				way.outgoing = i < #legs and wayOf(legs,cont,now,pace,i+1) or nil
				break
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
			if not way.text then
				way.walks = i
				way.walk = way.walk or (first and WC.Travel.Follow(l.walk) or l.walk)
			end
			l.yards, l.swim = yards, swim
		elseif not way.text then
			way.text = DOING[l.kind]:format(l.name or "")
			if l.kind == "jump" then
				local prefix = l.icon and ("|T%s:16:16:0:0|t "):format(tostring(l.icon)) or ""
				way.text = prefix .. way.text
				way.ready = l.to.jump and l.to.jump.ends
			elseif l.kind == "ride" and l.to.name then
				way.text = "wait; board " .. WC.Travel.Data.transports[l.transport].vessel .. " to " .. l.to.name
				way.crossing = "If aboard, leave when docked at " .. l.to.name
			elseif l.kind == "lift" and l.transfer and WC.Travel.Data.transfers and WC.Travel.Data.transfers[l.transfer] and WC.Travel.Data.transfers[l.transfer].tram then
				way.text = "take Deeprun Tram to " .. (l.name or "")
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
	-- The rest folded: its yards dry and swum, priced at the player's speeds when compared, and the seconds of every
	-- other leg, the planner's price of it (a ride's T.TransportEstimate)
	local after = { dry = 0, wet = 0, fixed = 0 }
	way.after = after
	for i=(way.walks>0 and way.walks+1 or start),#legs do
		pace()
		local l = legs[i]
		if l.kind == "passage" then
			if l ~= way.passage then after.dry = after.dry + l.yards end
		elseif l.kind == "walk" then
			after.dry, after.wet = after.dry + l.yards - l.swim, after.wet + l.swim
		elseif l.seconds then
			after.fixed = after.fixed + l.seconds
		end
	end
	local last = legs[#legs]
	if last.kind == "bearing" then
		way.gap = distance(last.to.x, last.to.y, legs[#legs-1].to)
		if way.walks == #legs-1 then way.bearing = last.to end
	end
	return way
end

local target, show, adopt
-- Where the player stands, as last followed (locate, fix, and a fall in the arrow's update). It is the player's, so a new
-- aim goes on from it: indoors a height may not be read for as long as they stay, and only the way in tells the floor.
-- c, x, y: the player's own place then; at, why: T.Locate's answer there; z, ze: the height read at zc, zx, zy; sample:
-- the last of Harvest's heights looked at; fall: T.Fall's follower while they fall. An aim and a trip each carry the
-- stand they start from (a.stand); whether a height was asked for them is their own (a.height).
local stand = {}
local function forget()
	for k in pairs(stand) do stand[k] = nil end
	stand.sample = Harvest and Harvest.HeightSample
end
local function liveAt(a) return a.stand.why ~= "unread" and a.stand.at or nil end
local function locate(a, c, x, y)
	if a.stand.why == "falling" then return end
	local T = WC.Travel
	if not (T and T.Locate) then a.stand.at, a.stand.why = nil, nil return end
	a.stand.c, a.stand.x, a.stand.y = c, x, y
	local z = c == a.stand.zc and x == a.stand.zx and y == a.stand.zy and a.stand.z or nil
	local was = a.stand.at
	if was and was.c ~= c then was = nil end
	local at, why = T.Locate(c, x, y, z, was)
	a.stand.at, a.stand.why = why == "unread" and was or at, why
	local w = a.way
	if w and w.passage then
		local b = w.passage.to
		local link = T.Data.passages[b.passage]
		local s = link.stops[3 - b.stop]
		local wasInside = w.inside
		local inside = c == b.c and T.InPassage(at, x, y, link, z, a.stand.ze, wasInside)
		local pastExit = c == b.c and (x - b.x) * (b.x - s.x) + (y - b.y) * (b.y - s.y) >= 0
		w.inside = inside
		if pastExit and (inside or wasInside or at) then
			local nextWay = w.outgoing
			if nextWay then
				local exit
				if not z and (inside or wasInside) and nextWay.walk and nextWay.walk.startpoint then
					exit = T.Advance(nextWay.walk.startpoint, x, y)
				end
				if not exit and at then
					exit = at
				end
				if exit and ((nextWay.walks == 0 and (inside or wasInside))
					or (nextWay.walks > 0 and target(nextWay, x, y, exit))) then
					at, a.stand.at, a.stand.why = exit, exit, nil
					nextWay.moved = w.moved
					a.replan = nil
					show(a, nextWay)
				end
			end
		end
	end
	return at
end

-- p: the player's stand or a hearth's landing
local function fix(p, c, x, y, z, ze, sample)
	local n,w,_,inst = UnitPosition("player")
	if not known(z,n,w,inst) or not readable(ze) or inst ~= c or n ~= x or w ~= y then return end
	if sample and (sample.c ~= c or sample.x ~= x or sample.y ~= y) then return end
	p.z,p.ze,p.zc,p.zx,p.zy,p.sample = z,ze,c,x,y,sample
	return z
end

-- A busy height reader is retried on the next update.
local function footWords(a)
	local why = a.stand.why
	if why == "nowhere" then return WC.Travel.NO_FOOTING, false end
	if why == "floors" and not a.floorQuery and a.heightWhy ~= "busy" then return "Need your floor", false end
	if why == "unreadable" then return "walking map unreadable here", false end
	if why == "no map" then return WC.Travel.NO_WALK_MAP, false end
	return "Finding direction...", true
end
local function offGroundLongEnough(a)
	return a.gapSince and navClock - a.gapSince >= 2.5
end
-- Keep the player's tile, prior tile across unread crossings, and current corridor alive across competing reads.
local function footing(a)
	local hold, way, prior = {}, a.way, a.stand.why == "unread" and a.stand.at or nil
	local walk = way and way.walks > 0 and way.walk
	local read = WC.Travel.Footing(hold,walk,function()
		local x,y,_,c = UnitPosition("player")
		if known(x,y,c) then return x,y,nil,c end
	end, prior)
	background(a, "footing", function(more)
		while not read(more) do coroutine.yield() end
		a.held, a.heldWay = hold, way
	end, true)
end

-- A declined request has no callback. Only a completed observation can
-- authorize a start. Never attach a delayed answer to the next position.
local function measure(a,c,x,y)
	if not (Harvest and Harvest.Height) then a.height = "unavailable" return end
	local query = {}
	a.floorQuery = query
	local ok,why = Harvest.Height(function(z,ze,sample)
		if a.floorQuery ~= query or not (a.valid and a.valid() or aim==a) then return end
		a.floorQuery = nil
		local sc = sample and sample.c or c
		local sx = sample and sample.x or x
		local sy = sample and sample.y or y
		if fix(a.stand,sc,sx,sy,z,ze,sample) then
			a.height = "measured"
			locate(a,sc,sx,sy)
		elseif not z and not (sample and sample.reason) then
			local n,w,_,inst = UnitPosition("player")
			if known(n,w,inst) and n==sx and w==sy and sc==inst then a.height="unavailable" end
		end
		if not a.height or a.stand.why=="floors" then a.floorWait=0.25 end
	end)
	a.heightWhy = why
	if not ok then
		a.floorQuery = nil
		if why == "anchorless" then a.height="unavailable"
		elseif why ~= "busy" and a.stand.why ~= "floors" and liveAt(a) then
			-- (whatever refuses it may last: the floor followed so far does until the player moves)
			a.height = "deferred"
			a.floorWait = 0.5
		elseif why ~= "busy" then a.floorWait = 0.25 end
	end
end

-- The way shown, and so what the map draws: a way with a walk replaces the last way's line with its own in the first
-- frame its needle steers (paint: no frame without a line between them), any other (a hearth, none) leaves the map
-- empty. (A replan that answered with the hearth left the way it replaced drawn, 2026-12-10.)
show = function(a, way)
	if not (way and way.walks > 0) then clearMap() end
	a.way, a.paint, a.pending = way, nil, nil
end

local function reset(a)
	a.gapSince = nil
	show(a, nil)
	a.search, a.continue, a.bearing, a.floorQuery = nil,nil,nil,nil
	a.challenge,a.replan,a.retryWait,a.regoal = nil,nil,nil,nil
end

local revision,live,checkedCharts,applied = 0,{},nil,0
local function changed(reason)
	revision=revision+1
	if not aim or aim.ghost then return end
	discarded(aim,reason)
	reset(aim)
	aim.want = true
end

-- Apply positive rows and only negatives with a forward connection.
-- Live observations supersede the archive even if Travel loads later.
local function chart(rows)
	local flights = WC.Travel and WC.Travel.Data.flights
	local reachable,updates = {},{}
	for _,r in ipairs(rows) do
		if r.reach==Enum.FlightPathState.Current or r.reach==Enum.FlightPathState.Reachable then
			reachable[r.node],updates[r.node]=true,true
		end
	end
	if flights then
		for _,r in ipairs(rows) do
			if r.reach==Enum.FlightPathState.Unreachable then
				for n in pairs(reachable) do
					if flights[n] and flights[n][r.node] then updates[r.node]=false break end
				end
			end
		end
	end
	local dirty
	for n,v in pairs(updates) do
		if (WowCompanionNavKnown[n]==true)~=v then
			WowCompanionNavKnown[n],dirty=v or nil,true
		end
	end
	if dirty then changed("flight chart") end
end
local function restoreCharts(nodes)
	if checkedCharts then return end
	while applied<#live do
		applied=applied+1
		chart(live[applied])
	end
	if not WC.Has("nav","flightCharts") then return end
	checkedCharts = true
	local function read()
		local charts = WC.Use("nav").flightCharts()
		if not charts then return false end
		local latest = {}
		for _,f in ipairs(charts) do
			local c = nodes[f.node] and nodes[f.node].c
			local old = latest[c]
			if c and (not old or f.t>old.t or f.t==old.t and f.node<old.node) then latest[c]=f end
		end
		for c,f in pairs(latest) do
			local rows={}
			for _,r in ipairs(f.rows) do
				if nodes[r.node] and nodes[r.node].c==c then rows[#rows+1]=r end
			end
			chart(rows)
		end
		for _,rows in ipairs(live) do chart(rows) end
		live=nil
		return true
	end
	if not read() then WC.Background(read, "Arrow read") end
end
local function observation(a,c,x,y)
	local at = a.stand.at
	-- (the body itself on its place's polygon: beside or off the mesh, the walk's first leg is the straight line to the
	-- polygon's point nearest, its yards run)
	return {c=c,x=x,y=y,z=a.stand.z,ze=a.stand.ze,height=a.height or "continuous",
		a=at and at.a or nil,p=at and at.p or nil,contacts=at and at.contacts or nil,
		dataset=WC.Travel.Dataset and WC.Travel.Dataset(c),castOnly=not at}
end
local function services(ghost)
	local nodes = {}
	if not ghost then
		for n,v in pairs(WowCompanionNavKnown) do if v==true then nodes[n]=true end end
	end
	local function knows(n) return nodes[n] end
	return nodes,not ghost and knows or nil,not ghost and WC.Arrow.Jumps() or nil
end

local function plan(a, reason, c, x, y, run, swim, ghost)
	phase(a, "setup")
	if a.trace then
		local t = a.trace
		t.attempts = t.attempts + 1
		t.starts[t.attempts]={reason=reason}
		t.workAtStart = t.wall.search or 0
	end
	local T, at, z = WC.Travel, a.stand.at, a.stand.z
	local start=observation(a,c,x,y)
	local exact,o=not start.castOnly,start.p
	local now = GetServerTime()
	local faction = UnitFactionGroup("player")
	if not readable(faction) then faction = nil end
	local nodes,knows,jumps=services(ghost)
	a.jumps=jumps
	a.none,a.planZ,a.planFloor,a.planWhy=nil,z,o,reason
	local entry = a.trace and a.trace.starts[a.trace.attempts]
	if entry then
		entry.x,entry.y,entry.c,entry.a,entry.o,entry.z,entry.run,entry.swim=x,y,c,at and at.a,o,z,run,swim
		-- what replays it (wowsim plan-replay): the aim, the time, the side, the masters known, the jumps (below)
		entry.to, entry.now, entry.side, entry.ze = a.goal, now, faction, a.stand.ze
		entry.height,entry.dataset,entry.castOnly,entry.contacts = start.height,start.dataset,start.castOnly,start.contacts
		local ids = {}
		for n in pairs(nodes) do ids[#ids+1]=n end
		table.sort(ids)
		entry.known,entry.plan,entry.jumps=ids,{},jumps
	end
	a.x, a.y, a.c, a.run, a.swim, a.ghost = x, y, c, run, swim, ghost
	if a.stand.why=="unreadable" or not exact and not jumps then
		a.none = at and T.NO_FOOTING or footWords(a)
		return
	end
	local moved0 = a.moved
	local job, issued, stale
	local function search(more, pace)
		if not job then
			job = T.Plan(start, a.goal, knows,
				{run=run,swim=swim,ghost=ghost}, a.walked, faction, jumps, entry and entry.plan, traceMs)
		end
		while true do
			local done = job.Step(more)
			if start.dataset and start.dataset~=T.Dataset(c) then a.want=true return end
			if job.legs and job.legs ~= issued then
				issued = job.legs
				local way = wayOf(issued, c, now, pace)
				way.moved, way.reason = moved0, reason
				local n,w,_,inst=UnitPosition("player")
				local pos = known(n,w,inst) and inst==c
				local here = pos and locate(a,c,n,w)
				local old=a.way
				-- A first way or a replacement for a lost corridor must be followable here.
				-- A challenge to a usable itinerary is prepared for the next steering frame.
				-- (or a way to where the aim's thing moved: it replaces the one shown, steered meanwhile, in one frame)
				if not old or old == a.regoal or old == a.replan and not (here and target(old,n,w,here)) then
					if pos and (way.walks == 0 or here and target(way,n,w,here)) then
						-- (a way to where the thing moved is no rival of the one shown, which goes elsewhere: it replaces it)
						local moved = old ~= nil and old == a.regoal
						a.replan, a.regoal, stale = nil, nil, nil
						if moved then show(a,way) else adopt(a,way,n,w,here,run,swim) end
						a.none, a.retryWait = nil, nil
						a.hadWalk = true
						if not done then background(a, "continue", search) end
						return
					end
					stale = true
				else
					if way.walks > 0 then
						way.later, way.marks = laterLegs(way, pace)
						if old.walks > 0 and not old.later then
							old.later, old.marks = laterLegs(old, pace)
							old.drawn = nil
						end
					end
					-- A passage can hand off during a slice. Only compare the pair we prepared.
					if a.way == old then a.pending = way end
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
				if a.regoal and a.regoal == a.way then
					-- (no way followable from here yet to where the thing moved: asked again; none at all: said)
					if stale then a.want = true else reset(a) a.none = job.reason or "no way" end
				elseif not a.way then
					if stale then a.want = true else a.none = job.reason or "no way" end
				end
				return
			end
			coroutine.yield()
		end
	end
	background(a, "search", search, not a.way or a.replan~=nil or a.regoal~=nil)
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
		if w.inside == nil then w.inside = WC.Travel.InPassage(at,x,y,link) end
		if w.inside then
			w.corners = nil
			return b.x,b.y,distance(x,y,b),0,#w.path
		end
	end
	if not at then return end
	local t = w.target
	if t and t.x == x and t.y == y and t.walk == w.walk and t.at
		and t.a == at.a and t.p == at.p and t.c == at.c and t.dataset == at.dataset
		and t.ax == at.x and t.ay == at.y then
		return t[1], t[2], t[3], t[4], t[5]
	end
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
	t.a, t.p, t.c, t.dataset, t.ax, t.ay = at.a, at.p, at.c, at.dataset, at.x, at.y
	t[1], t[2], t[3], t[4], t[5] = cx, cy, yards + w.rest[k], (swum and yards or 0) + w.water[k], mk
	return cx, cy, t[3], t[4], mk
end

-- Price comparisons and Pins use the same remaining points, including the moving front.
local function geometry(way,k,hx,hy)
	local cs = way.corners
	local pts, head2 = {}, {}
	if cs and #cs > 0 then
		for i = 1, #cs do pts[i] = { x = cs[i][1], y = cs[i][2] } end
	else
		pts[1] = { x = hx, y = hy }
	end
	for i = 1, #pts do head2[i] = pts[i] end
	for i = k + 1, #way.path do pts[#pts + 1] = way.path[i] end
	local line = { c = way.c, kind = "walk", from = true, pts = pts }
	local lines = { line }
	for i = 1, way.later and #way.later or 0 do lines[i+1] = way.later[i] end
	return lines,head2
end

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
	local lines, points = geometry(way,k,hx,hy)
	way.drawn, way.head = k, points
	if same(lines, way.marks, drawn, drawnMarks) then way.line = drawn[1]
	else way.line = lines[1] route(lines, way.marks) end
	if not way.later and not a.paint then
		background(a, "paint", function(_, pace)
			way.later, way.marks = laterLegs(way, pace)
			way.drawn = nil
			if a.way == way then paint(a, way, way.mapK, way.mapX, way.mapY) end
		end)
	end
end

local function price(way,left,wet,run,swim,now)
	local after = way.after
	local first = way.legs and way.legs[way.first or 1]
	if not (after and first and way.planned) then return end
	return (left-wet)/run + wet/swim - math.min(first.wait or 0, now - way.planned)
		+ after.dry/run + after.wet/swim + after.fixed
end

local function quote(way,x,y,at,run,swim,now)
	local hx,hy,left,wet,k
	if way.walks > 0 then
		hx,hy,left,wet,k = target(way,x,y,at)
		if not hx then return end
	end
	return price(way,left or 0,wet or 0,run,swim,now),hx and math.atan2(hy-y,hx-x),k,hx,hy
end

-- A way to the mapped edge is followed to it, and no further while a plan is under way. On the last leg, within EDGE
-- yards of the mapped edge (past it, or still on the way), or off the mesh within twice that (four times past it), the
-- bearing to the pin takes over.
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
	local near = dEdge <= EDGE and (past or target(way, n, w, liveAt(a)))
	local steppedOff = a.stand.why == "nowhere" and (dEdge <= 2 * EDGE or (past and dEdge <= 4 * EDGE))
	if near or steppedOff then
		reset(a)
		a.bearing = pin
		route({{c=pin.c,kind="bearing",from=true,pts={pin}}})
	end
end

local function faster(candidate,way,fresh,current,bearing,oldBearing)
	local gap, oldgap = candidate.gap or 0, way.gap or 0
	if gap ~= oldgap then return gap < oldgap end
	local level, oldLevel = (candidate.legs.drops or 0)==0,(way.legs.drops or 0)==0
	if level ~= oldLevel then return level end
	if bearing and oldBearing and current-fresh < 1 and math.cos(bearing-oldBearing) < 0 then return false end
	return fresh < current or fresh == current and not bearing and not oldBearing
end

adopt = function(a,candidate,x,y,at,run,swim)
	local way = a.way
	if not way then return show(a,candidate) end
	local now = GetServerTime()
	local fresh,bearing,k,hx,hy = quote(candidate,x,y,at,run,swim,now)
	if not fresh then return end
	local current,oldBearing,j,ox,oy = quote(way,x,y,at,run,swim,now)
	if current then
		if not faster(candidate,way,fresh,current,bearing,oldBearing) then return end
		if candidate.text == way.text and candidate.ready == way.ready then
			if not k and not j then
				way.moved,way.legs.rival,way.legs.seconds = candidate.moved,candidate.legs.rival,candidate.legs.seconds
				return
			end
			if k and j and hx == ox and hy == oy and same(geometry(candidate,k,hx,hy),candidate.marks,
				geometry(way,j,ox,oy),way.marks) then return end
		end
	elseif way.left then
		current = price(way,way.left,way.wet or 0,run,swim,now)
		oldBearing = way.bearingAtLastStep
	end
	candidate.change = {reason=candidate.reason,oldPrice=current,newPrice=fresh,
		oldBearing=oldBearing,newBearing=bearing}
	show(a,candidate)
end

local loading, entered = false, false -- between LOADING_SCREEN_ENABLED / PLAYER_LEAVING_WORLD and LOADING_SCREEN_DISABLED / PLAYER_ENTERING_WORLD
local carried, was -- moved last frame by anything but the player's own feet; the place and own speed then ({ cont, north, west, speed }, cont nil: none)
was = {}
-- Neither loading nor movement identifies a vessel. Keep the conditional landing
-- instruction until the next plan answers; never infer boarding from a clock.
local function carriedAway()
	forget()
	if not aim then return end
	aim.heightWhy,aim.floorQuery,aim.floorWait,aim.gapSince,aim.height=nil,nil,nil,nil,nil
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
		local at = liveAt(aim)
		e.first,e.why,e.x,e.y,e.c,e.floor,e.k=frame,why,x,y,c,at and at.p or false,k
		e.px,e.py,e.qx,e.qy=p and p.x,p and p.y,q and q.x,q and q.y
		e.drop=q and q.drop
	end
	e.last,e.endX,e.endY=frame,x,y
	g.blank=g.blank+1
end
-- A plan's trace as words (WC.Perf.TraceText("plan", n); wow-companion perf plans): the aim and its outcome, the wait by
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
local syncCorpse, restoreSavedAim, controlLost
local function suspend()
	if aim then
		stand.fall = nil
		aim.suspended,aim.paint = true,nil
		if aim.way then aim.way.line = nil end
		clearMap()
	end
	needle.Rest(false)
	crown:SetAlpha(0)
	frame:SetAlpha(0)
end
WC.KeptUpdate("Nav/Arrow", function(_,elapsed)
	local stepT0 = GetTimePreciseSec()
	navClock = navClock + (elapsed or 0.016)
	-- seen 2026-12-08: this ran with no aim on arriving at a guided NPC (WC.Aim.Release from another frame's
	-- update lets the aim go and hides this frame); a frame without an aim stops here unless on a flight path
	local onTaxi = UnitOnTaxi("player")
	local _, instance = IsInInstance()
	local ghost = ghostState()
	if not known(onTaxi,instance,ghost) then return suspend() end
	if ghost and not (aim and aim.corpse) or not ghost and corpse.active then syncCorpse() end
	if ghost and not (aim and aim.corpse) then return suspend() end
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
	aim.suspended = nil
	local north, west, _, cont = UnitPosition("player")
	local here = known(north, west, cont)
	if not here and not (onTaxi or loading or hidden or controlLost) then
		was.drift = nil
		return suspend()
	end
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
	was.drift = drift0 and (was.drift or 0) + dt or nil
	local now = hidden or loading or controlLost or onTaxi or jumped or was.drift and was.drift >= 0.5
	if drift0 and aim.search then
		discarded(aim,"stationary start changed")
		aim.search,aim.want = nil,true
	end
	if aim.trace then
		local t, tick = aim.trace, GetTimePreciseSec()
		t.frames = t.frames + 1
		t.maxGap = math.max(t.maxGap, tick - (t.lastFrame or t.started))
		t.lastFrame = tick
	end
	local falling = IsFalling()
	if moved and not (cont == stand.zc and north == stand.zx and west == stand.zy) then
		stand.z, stand.ze = nil, nil
		aim.height = (aim.height == "measured" or aim.height == "continuous") and liveAt(aim) and "continuous" or nil
	end
	if not known(falling) then return suspend() end
	if falling or stand.why == "falling" then
		-- Only the last grounded pose can establish the start of a fall.
		if stand.why ~= "falling" then
			local at = liveAt(aim)
			if at and at.c == cont and at.x and at.y then
				stand.fall = WC.Travel.Fall(at, was.north, was.west)
			end
			stand.z,stand.ze,aim.floorQuery,aim.floorWait,aim.height,aim.heightWhy = nil,nil,nil,nil,nil,nil
			if not aim.way then aim.search,aim.want = nil,true end
		end
		stand.at = here and not now and stand.fall and stand.fall(north,west,falling) or nil
		stand.why = falling and "falling" or nil
		if falling then stand.sample = Harvest and Harvest.HeightSample else stand.fall = nil end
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
	if now and not aim.crossing then return suspend() end
	frame:SetAlpha(1)
	if not WC.Travel and not now and not aim.retryWait then
		local _,why=C_AddOns.LoadAddOn("WowCompanion_Travel")
		if not WC.Travel then
			aim.none,aim.retryWait = why or "Travel unavailable",1
		end
	end
	if not WC.Travel then
		needle.Rest(false)
		say(aim.none)
		return
	end
	restoreCharts(WC.Travel.Data.nodes)
	-- (the speeds the game hides, it may in a fight: the plan's own, the last it read)
	if not known(run, swim) then run, swim = aim.run, aim.swim end
	local canRoute = not now and not falling and known(run,swim) and run>0 and swim>0
	local waiting = aim.none and aim.none == WC.Travel.NO_FOOTING
	if not now and not falling then
		local sample = Harvest and Harvest.HeightSample
		local prior, fresh = liveAt(aim)
		if sample and stand.sample ~= sample then
			stand.sample = sample
			fresh = fix(stand,sample.c,sample.x,sample.y,sample.z,sample.ze,sample)
			if fresh then aim.height,aim.floorQuery = "measured",nil end
		end
		local at = locate(aim,cont,north,west)
		-- A new polygon isn't necessarily a different floor. Keep the walk
		-- only if it can still steer from the newly measured surface.
		if fresh and (not prior or not at or prior.p ~= at.p or prior.a ~= at.a)
			and not (aim.way and target(aim.way,north,west,at)) then
			reset(aim)
			aim.want = true
		end
		if canRoute and (stand.why == "unread" or aim.way and (aim.heldWay ~= aim.way
			or at and not (aim.held and aim.held[at.c * 4096 + at.a]))) and not aim.footing then footing(aim) end
		if canRoute and not (aim.bearing or aim.floorQuery or aim.floorWait) and
			(stand.why=="floors" or (aim.want or aim.way and aim.way.walks > 0 and stand.why ~= "unread"
				and not target(aim.way,north,west,at)) and not aim.height) then
			measure(aim,cont,north,west)
		end
	end
	if canRoute then finishBearing(aim,north,west) end
	-- Off the mesh (beyond Travel's reach of it) while moving: this clock only controls the text; footing always
	-- resumes immediately.
	local between = canRoute and not aim.bearing and speedKnown and speed > 0
		and stand.why == "nowhere"
	aim.gapSince = between and (aim.gapSince or navClock) or nil
	local offGround = offGroundLongEnough(aim)
	if canRoute and not aim.bearing then
		local a,way = aim,aim.way
		-- Missing floor evidence says nothing about whether the route is lost.
		if way and way.walks > 0 and liveAt(a) and not (a.floorQuery or a.replan) and not target(way,north,west,a.stand.at) then
			a.search,a.continue,a.challenge,a.pending=nil,nil,nil,nil
			a.replan=way
		end
		local legs = way and way.legs
		if way and way.walks == 0 and legs.rival and not (a.search or a.continue or a.pending)
			and (a.moved - way.moved) / run >= legs.rival - legs.seconds then
			a.challenge = true
		end
		if a.pending then
			if way and not (a.want or a.replan) and a.stand.why ~= "unread" and a.run == run and a.swim == swim and cont == a.pending.c then
				adopt(a,a.pending,north,west,liveAt(a),run,swim)
			end
			a.pending = nil
		end
		if ghost ~= nil and (a.ghost == true) ~= ghost and (a.way or a.search or a.continue or a.pending or a.none) then
			reset(a)
			a.want = true
		end
		-- Moving across a gap, no exact start exists for a replacement yet.
		-- Leave the request pending; still report failed footing at rest.
		if not (a.search or a.continue or a.floorQuery or a.stand.why=="floors" or a.stand.why=="unread"
			or a.want and not a.height or between) then
			local reason
			if a.want then reason="request"
			elseif a.replan then reason="lost route"
			elseif a.challenge then reason="compare trips"
			elseif waiting then
				if a.stand.at then reason="mapped footing" end
			elseif a.run~=run or a.swim~=swim then reason="speed"
			elseif not way and a.none and a.none ~= WC.Travel.UNKNOWN_FLOOR and a.x and (north~=a.x or west~=a.y) and (stopped or not a.retryWait) then
				reason="position"
				if not stopped then a.retryWait = 1 end
			end
			if reason then
				if reason == "lost route" then
					if aim.thrashT and navClock - aim.thrashT <= 5.0 then
						aim.thrashN = (aim.thrashN or 0) + 1
						if aim.thrashN >= 3 then
							logDrop("route thrash", cont, north, west, stand.z, aim.label, falling, run)
							aim.thrashN, aim.thrashT = 0, navClock
						end
					else
						aim.thrashN, aim.thrashT = 1, navClock
					end
				end
				a.want,a.challenge = nil,nil
				plan(a,reason,cont,north,west,run,swim,ghost)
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
	if not aim.way and not aim.bearing and stand.why == "floors" then
		local text, pending = footWords(aim)
		if not pending then
			needle.Rest(true)
			crown:SetAlpha(0)
			say(text)
			return
		end
	end
	if offGround and not aim.way then
		needle.Rest(false)
		crown:SetAlpha(0)
		say("Off mapped ground")
		return
	end
	local facing = GetPlayerFacing()
	local to = aim.way
	local hx,hy,left,mapK,kind
	local c, n, w = aim.cont, aim.north, aim.west
	if to then
		if to.walks == 0 then
			if falling then return suspend() end
			if to.legs[to.first or 1].kind=="jump" and not sameJumps(aim.jumps,WC.Arrow.Jumps()) then
				changed("cast availability")
				needle.Rest(true)
				say("Planning route...")
				return
			end
			needle.Rest(false)
			crown:SetAlpha(0)
			local left = to.ready and to.ready-GetTime()
			say(left and left>0 and ("Wait %s, %s"):format(formatWait(left),to.text) or to.text)
			timed("first direction")
			return
		end
		c = to.c
		local wet
		n, w = nil, nil
		if here and cont == c then
			if falling then hx,hy,left,wet,mapK = to.hx,to.hy,to.left,to.wet,to.k
			else hx,hy,left,wet,mapK = target(to,north,west,liveAt(aim)) end
		end
		if hx then
			n,w,kind = hx,hy,"corridor"
			to.k,to.hx,to.hy,to.left,to.wet = mapK,hx,hy,left,wet
			-- the player off the corridor (onto a polygon it does not hold: T.Steer's count): the way is challenged by one
			-- planned from here, shown meanwhile, replaced only if the new one is the cheaper
			local C = to.walk.corridor
			if C and C.left and C.left ~= to.leftSeen then to.leftSeen, aim.challenge = C.left, true end
		else
			local why, pending = footWords(aim)
			if offGround then why, pending = "Off mapped ground", false end
			if here and aim.steering then missing(aim.steering,to,north,west,cont,why,aim.steering.frames) end
			if here and not falling then logDrop(why, cont, north, west, stand.z, aim.label, falling, run) end
			to.line,to.hx,to.hy,aim.paint = nil,nil,nil,nil
			clearMap()
			crown:SetAlpha(0)
			needle.Rest(aim.search ~= nil or aim.footing ~= nil or pending)
			say(why)
			return
		end
	elseif aim.bearing then c,n,w,kind=aim.bearing.c,aim.bearing.x,aim.bearing.y,"bearing"
	else
		needle.Rest(not none)
		local visible = known(facing) and cont==c
		crown:SetAlpha(visible and 1 or 0)
		if visible and crown:IsShown() then turn(facing) end
		say(none or (aim.heightWhy=="busy" and "Waiting for height" or "Planning route..."))
		if none then timed(none) end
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
		paint(aim,to,mapK,hx,hy)
		yards = left
	else
		yards = math.sqrt(dn * dn + dw * dw)
	end
	if dn ~= 0 or dw ~= 0 then
		needle.kind = kind
		local bearing = math.atan2(dw,dn)
		if to then to.bearingAtLastStep = bearing end
		needle.Guide(to,bearing,facing,elapsed,to and 1 or 0.65,north,west,math.sqrt(dn*dn+dw*dw),n,w)
	else needle.Rest(false) end
	crown:SetAlpha(1)
	if crown:IsShown() then turn(facing) end
	local words = to and to.text
	if not to then words="unmapped"
	elseif to.walk and (to.walk.drops or 0)>0 then words="ledge drop ahead" end
	sayYards(yards,words)
	timed("first direction")
	local stepMs = (GetTimePreciseSec() - stepT0) * 1000
	if stepMs > 16 then logDrop("frame spike", cont, north, west, stand.z, aim.label, falling, run, stepMs) end
end)
function WC.Arrow.At()
	if not aim or carried or aim.suspended or not needle.shown then return end
	local x,y,_,c = UnitPosition("player")
	if known(x,y,c) and x==needle.atX and y==needle.atY then return c,needle.toX,needle.toY end
end

-- the nodes the open flight map lists, all the character knows on its continent (Blizzard's own map's
-- read: C_TaxiMap.GetAllTaxiNodes of the continent), loading screens (which carry the player without
-- running OnUpdate frames between start and end), and death/ghost transitions (corpse override)
WC.KeptEvents("Nav/Arrow", { "TAXIMAP_OPENED", "PLAYER_CONTROL_LOST", "PLAYER_CONTROL_GAINED", "LOADING_SCREEN_ENABLED", "LOADING_SCREEN_DISABLED",
	"PLAYER_LEAVING_WORLD", "PLAYER_ENTERING_WORLD", "PLAYER_DEAD", "PLAYER_ALIVE",
	"PLAYER_UNGHOST", "CORPSE_OUT_OF_RANGE", "ZONE_CHANGED_NEW_AREA", "HEARTHSTONE_BOUND",
	"UNIT_SPELLCAST_SUCCEEDED","BAG_UPDATE_DELAYED","SPELLS_CHANGED","SPELL_UPDATE_COOLDOWN","BAG_UPDATE_COOLDOWN" },
	function(_, event, unit, _, id)
	if event=="HEARTHSTONE_BOUND" then
		WowCompanionNavBind.home=nil
		K.cast=nil
		changed("home changed")
		return
	end
	if event=="UNIT_SPELLCAST_SUCCEEDED" then
		if known(unit,id) and unit=="player" then
			K.cast=nil
			for _,spell in ipairs(casts) do
				if spell[1]==id then K.cast=spell break end
			end
		end
		return
	end
	if event=="BAG_UPDATE_DELAYED" or event=="SPELLS_CHANGED" or event=="SPELL_UPDATE_COOLDOWN" or event=="BAG_UPDATE_COOLDOWN" then
		if aim and not aim.ghost and not sameJumps(aim.jumps,WC.Arrow.Jumps()) then changed("cast availability") end
		return
	end
	if event == "LOADING_SCREEN_ENABLED" or event == "PLAYER_LEAVING_WORLD" then
		loading, entered = true, false
		if aim then carried = true end
		carriedAway()
		return
	end
	if event == "LOADING_SCREEN_DISABLED" then
		loading, entered = false, false
		local spell=K.cast
		K.cast=nil
		if spell and Harvest and Harvest.Height then
			local x,y,_,c=UnitPosition("player")
			local loc=spell.home and GetBindLocation()
			if known(x,y,c) and (not spell.home or known(loc)) then
				local key=spell.home and "home" or spell[1]
				local p={c=c,x=x,y=y,name=loc}
				WowCompanionNavBind[key]=p
				Harvest.Height(function(z,ze,sample)
					if WowCompanionNavBind[key]==p and fix(p,c,x,y,z,ze,sample) then
						p.sample=nil
						changed("landing observed")
					end
				end)
			end
		end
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
	if event=="PLAYER_CONTROL_GAINED" then controlLost=false return end
	if event == "PLAYER_CONTROL_LOST" then
		controlLost,carried=true,true
		carriedAway()
		if aim then suspend() end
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
	taxiMap = nil
	local m = C_Map.GetBestMapForUnit("player")
	for _ = 1, 8 do
		local info = mapInfo(m)
		if not info or not known(info.mapType) or info.mapType == Enum.UIMapType.Continent then break end
		m = info.parentMapID
	end
	if not known(m) then return end
	local list = C_TaxiMap.GetAllTaxiNodes(m)
	if not known(list) then return end
	local rows = {}
	local fromNode, bySlot = nil, {}
	for _, n in ipairs(list) do
		if known(n) and known(n.nodeID, n.state) then
			if n.state == Enum.FlightPathState.Current then fromNode = n.nodeID end
			if known(n.slotIndex) then
				local short = known(n.name) and type(n.name) == "string" and (n.name:match("^([^,]+)") or n.name) or nil
				bySlot[n.slotIndex] = { id = n.nodeID, name = short }
			end
			rows[#rows+1]={node=n.nodeID,reach=n.state}
		end
	end
	if live then
		live[#live+1]=rows
		if WC.Travel then applied=#live end
	end
	chart(rows)
	taxiMap = fromNode and { from = fromNode, bySlot = bySlot } or nil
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
	local w,at,g=a.way,liveAt(a),a.steering
	local valid=not carried and at and at.c==was.cont
	local issue
	if not carried then
		if a.none and not w and not a.bearing then issue=a.none
		elseif w and not hand and shown==footWords(a) then issue=shown
		elseif a.hadWalk and not w and not a.bearing and not a.crossing then issue="replanning" end
	end
	return id,label:GetText(),issue,g and g.blank or 0,
		{GetTimePreciseSec(),mode,hand,known(facing) and facing or nil,was.cont,
		was.cont and was.north,was.cont and was.west,was.speed,valid and at.p,a.stand.why,
		a.stand.z,a.planWhy,a.c,a.x,a.y,a.planZ,a.planFloor,w and w.k,w and w.hx,w and w.hy,issue,
		nil,needle.toX,needle.toY,needle.atDist,needle.kind} -- 22: the recorder's trigger
end

local function clearAim()
	needle.Rest(false)
	aim, carried, was.cont, was.speed = nil, nil, nil, nil
	ring(nil)
	clearMap()
	frame:Hide()
end

local function position(map,x,y,point)
	local w = point and point.world
	if w then return w.c,w.x,w.y end
	return worldPosition(map,x/100,y/100)
end

local function goal(c,x,y,point)
	point = point or {}
	return {c=c,x=x,y=y,z=point.z,ze=point.ze,a=point.a,p=point.p,dataset=point.dataset,
		surfaces=point.surfaces,visits=point.visits,radius=point.radius,point=point}
end

-- One snapshot for a directed tour. The caller owns jump cooldowns between
-- stops. Each onward departure is the polygon reached by the previous walk.
function WC.Arrow.Trip(more,owns)
	if not WC.Travel then C_AddOns.LoadAddOn("WowCompanion_Travel") end
	local T = WC.Travel
	if not T then return nil,"Travel unavailable" end
	restoreCharts(T.Data.nodes)
	local x,y,_,c = UnitPosition("player")
	local _,run,_,swim = GetUnitSpeed("player")
	local ghost,side = ghostState(),UnitFactionGroup("player")
	if not known(c,x,y,run,swim,side,ghost) or run<=0 or swim<=0 then return nil,"Player position or movement unavailable" end
	local generation,held,kept = revision,{},{}
	local _,knows,jumps = services(ghost)
	local speeds = {run=run,swim=swim,ghost=ghost}
	local datasets,a = {},{stand={}}
	local function valid()
		local sample=Harvest and Harvest.HeightSample
		if sample and a.height and sample~=a.stand.sample and sample.c==c and sample.x==x and sample.y==y
			and (sample.z~=a.stand.z or sample.ze~=a.stand.ze) then return false end
		local n,w,_,inst = UnitPosition("player")
		local _,r,_,s = GetUnitSpeed("player")
		local faction,taxi,falling = UnitFactionGroup("player"),UnitOnTaxi("player"),IsFalling()
		if not owns() or loading or controlLost or generation~=revision or not known(n,w,inst,r,s,faction,taxi,falling)
			or taxi or falling or c~=inst or x~=n or y~=w or r~=run or s~=swim or side~=faction or ghost~=ghostState() then return false end
		for id,d in pairs(datasets) do if T.Dataset(id)~=d then return false end end
		return ghost or sameJumps(jumps,WC.Arrow.Jumps())
	end
	a.valid,a.stand.sample=valid,Harvest and Harvest.HeightSample
	local read = T.Footing(held,nil,function() return x,y,nil,c end)
	while not read(more) do coroutine.yield() end
	while not a.height do
		if not valid() then return end
		if not a.floorQuery then measure(a,c,x,y) end
		if not a.height then coroutine.yield() end
	end
	locate(a,c,x,y)
	local start = observation(a,c,x,y)
	datasets[c] = start.dataset
	if a.stand.why=="unreadable" or a.stand.why=="floors" or start.castOnly and not jumps then
		return nil,a.stand.at and T.NO_FOOTING or (footWords(a))
	end
	local function quote(from,p)
		local id,n,w = position(p.map,p.x,p.y,p)
		if not known(id,n,w) then return nil,"Destination unavailable" end
		local job = T.Plan(from,goal(id,n,w,p),knows,speeds,kept,side)
		while not job.Step(more) do coroutine.yield() end
		local legs = job.legs
		local last = legs and legs[#legs]
		local endpoint = last and last.walk and last.walk.endpoint
		if not endpoint then return nil,job.reason or "No verified arrival" end
		datasets[id] = endpoint.dataset
		return {endpoint=endpoint,seconds=legs.seconds,drops=legs.drops}
	end
	return {start=start,jumps=jumps or {},quote=quote,valid=valid}
end

local function activateTarget(cont, north, west, where, text, isCorpse, point)
	local start = GetTimePreciseSec()
	needle.Rest(false)
	if not aim then
		-- nobody followed the player since the last aim went
		local x, y, _, c = UnitPosition("player")
		if not known(x, y, c) or c ~= stand.c or x ~= stand.x or y ~= stand.y then forget() end
	end
	aim = { stand = stand, trace = { when=GetServerTime(), started=start, since=start, phase="awaiting plan", wall={}, slices={}, discards={}, starts={}, discardedWork=0, attempts=0, frames=0, maxGap=0,
		share={ frames=0, ms=0, slice=0, before=0, over=0, worst=0 } }, cont = cont, north = north, west = west, where = where or "", want = true, walked = {}, moved = 0, corpse = isCorpse or nil }
	aim.goal = goal(cont,north,west,point)
	if WC.StartupMark then WC.StartupMark("Route requested") end
	ring(nil)
	clearMap()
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
	local info = mapInfo(saved.map)
	activateTarget(saved.c,saved.north,saved.west,info and known(info.name) and info.name or "",saved.text,false,saved.point)
	if corpse.crown then ring(corpse.crown.ways, corpse.crown.centre) end
end

syncCorpse = function()
	local ghost = ghostState()
	if ghost == nil then return end
	if ghost then
		local cont, north, west, where, text = findCorpse()
		corpse.active = true
		if not cont then
			if aim then reset(aim) end
			frame:Show()
			return
		end
		if corpse.active and aim and aim.corpse and aim.cont == cont
			and math.abs(aim.north - north) <= 1 and math.abs(aim.west - west) <= 1 then
			aim.where = where or ""
			aim.label = text or ""
			label:SetText(aim.label)
			return
		end
		forget() -- (a released spirit stands at a graveyard, a revived body at its corpse)
		activateTarget(cont, north, west, where, text, true)
	elseif corpse.active then
		corpse.active = false
		forget()
		restoreSavedAim()
	end
end

-- The thing aimed at (its creature or object) aimed at again somewhere else: the Compendium's guide when Harvest's
-- record of it in view moves its spot -> true when the aim now holding takes it. Within the current goal's reach (its
-- radius, or the window an approach to it was planned for) nothing changes. Further, the way shown stays, steered,
-- and a plan to the new place replaces it in one frame once it is followable (the search's adoption): never a
-- frame without the needle, never a way being worked out shown. With no way shown there is nothing to keep: the aim
-- starts afresh.
local function thing(point) return point and (point.npc and "npc:" .. point.npc or point.object and "object:" .. point.object) end
-- whether two lists of places (a goal's surfaces or visits) are the same places, field by field
local function samePlaces(u, v)
	if (u and #u or 0) ~= (v and #v or 0) then return false end
	for i = 1, u and #u or 0 do
		local p, q = u[i], v[i]
		for k, x in pairs(p) do
			local y = q[k]
			if type(x) == "table" and type(y) == "table" then
				for f, z in pairs(x) do if y[f] ~= z then return false end end
				for f in pairs(y) do if x[f] == nil then return false end end
			elseif x ~= y then return false end
		end
		for k in pairs(q) do if p[k] == nil then return false end end
	end
	return true
end
local function retarget(c, north, west, text, point)
	local a = aim
	local g = a and a.way and not a.corpse and a.goal
	if not (g and g.c == c and thing(point) and thing(point) == thing(g.point)) then return false end
	-- (only its position changed, and to within the reach the way shown was planned for)
	if point.z == g.z and point.ze == g.ze and point.a == g.a and point.p == g.p and point.radius == g.radius
		and samePlaces(point.surfaces, g.surfaces) and samePlaces(point.visits, g.visits) then
		if (north - g.x) ^ 2 + (west - g.y) ^ 2 <= (g.radius or 0) ^ 2 then return true end
		for _, s in ipairs(g.surfaces or {}) do
			local w = s.window
			if w and w.x and w.span and (north - w.x) ^ 2 + (west - w.y) ^ 2 <= w.span ^ 2 then return true end
		end
	end
	discarded(a, "target moved")
	a.goal, a.cont, a.north, a.west = goal(c, north, west, point), c, north, west
	a.label = text or ""
	label:SetText(a.label)
	a.search, a.continue, a.pending, a.challenge, a.replan, a.none = nil, nil, nil, nil, nil, nil
	a.regoal, a.want = a.way, true
	return true
end

local function release()
	corpse.saved, corpse.crown = nil, nil
	if corpse.active then return true end
	clearAim()
	return true
end

WC.Provide("nav", "WowCompanion_Nav", {
	aim = function(map, x, y, text, point)
		if not known(map,x,y) then return "rejected" end
		local c,north,west = position(map,x,y,point)
		if not known(c,north,west) then return "rejected" end
		corpse.saved = {map=map,c=c,north=north,west=west,text=text,point=point}
		corpse.crown = nil
		if not corpse.active and ghostState()==true then syncCorpse() end
		if corpse.active then return "deferred" end
		if not retarget(c, north, west, text, point) then restoreSavedAim() end
		return "accepted"
	end,
	arrived = function()
		local kind = aim and aim.goal and aim.goal.point and aim.goal.point.locationKind
		if kind and kind ~= "spot" then return false end
		if not (aim and aim.way and not aim.suspended and stand.why ~= "falling" and not carried and not corpse.active) then return false end
		-- Another frame can ask before the next steering update processes a landing or a new fix.
		local falling = IsFalling()
		if not known(falling) or falling or Harvest and Harvest.HeightSample and Harvest.HeightSample ~= stand.sample then return false end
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
