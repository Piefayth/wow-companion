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
-- gone and the words name the aim's map (or why the crossing could not be routed); on a taxi the whole arrow is. An aim at a map with no
-- place in the world is refused (nil) and lets the last aim go, so the arrow never points at an aim
-- no longer anyone's.
-- First trip and local steering get first use of the shared job slice. A plan proposes an
-- itinerary; a steering fix is a visible walk from a specific position, never a stored
-- turn to blindly replay. Its walk ray ends on the path; the needle can point at the
-- intervening terrain corner. A map repaint or optional better trip cannot delay a fix.
-- Speed changes, a different sailing and a departure from the walked corridor can
-- challenge the itinerary. A successful rejoin needs no replacement. A changed flight
-- chart, loading or being carried invalidates the old trip. Only positively reachable
-- flight nodes from the character's own master charts are known.
-- A height observation selects a floor. Carry it only through connected sample
-- edges; if more than one floor remains possible ask for height again. Sight checks terrain surfaces; XY progress never authorizes
-- a shortcut to a projected floor or across a directed drop. On an unreachable pin the
-- mapped edge comes first, then an unmapped bearing with no ETA.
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
if WC.StartupDeclare then WC.StartupDeclare("Route requested", "Route direction displayed") end
local ART = [[Interface\AddOns\WowCompanion_Nav\Art\]]
local LOOKS = { Arrowhead = true, Broad = true }
local FRAMES, VERSION = 64, 4 -- tools/make_arrow_art.py's FRAMES, HEAD_VERSION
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
local navClock = 0 -- seconds of the arrow's own frames (GetTime is flat in some suites)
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
function needle.Visible(on)
	if needle.shown == on then return end
	needle.shown = on
	for _, l in ipairs(layers) do l.tex:SetShown(on) end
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
-- The compass socket stays put through an uncertain floor or a pending look.
-- Only its hand has a direction. Never coast on a bearing after losing the fix.
local socket = frame:CreateTexture(nil, "BACKGROUND")
socket:SetSize(32,32)
socket:SetPoint("CENTER")
socket:SetTexture([[Interface\Buttons\UI-RadioButton]])
socket:SetTexCoord(0,0.25,0,1)
socket:Hide()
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
	-- hand would else trail it (10 degrees at mount speed two yards from a door: tools/test_nav_corridor.py).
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
-- Observe the last drawn needle without asking the walker for a new steering fix.
-- The per-trip pose record stays distinct even after its startup timer finishes.
function WC.Arrow.Display()
	if not aim then return nil, "idle", nil, frame end
	local mode = aim.way and "route" or aim.bearing and "unmapped" or aim.none or "planning"
	local angle = (not aim.trace or aim.trace.frames > 0) and needle.shown and frame:IsVisible() and frame:GetEffectiveAlpha() > 0 and was or nil
	return aim.here, mode, angle, frame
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

local DOING = { flight = "fly to %s", ride = "board", enter = "enter", bearing = "to mapped edge", jump = "Cast %s" } -- what is done where the walk ends

local TELEPORTS = {
	{ spell = 18960, name = "Teleport: Moonglade", place = "Nighthaven", cast = 10 },
	{ spell = 3567,  name = "Teleport: Orgrimmar", place = "Orgrimmar",  cast = 10, reagent = 17031 },
	{ spell = 3563,  name = "Teleport: Undercity", place = "Undercity",  cast = 10, reagent = 17031 },
	{ spell = 3566,  name = "Teleport: Thunder Bluff", place = "Thunder Bluff", cast = 10, reagent = 17031 },
	{ spell = 3561,  name = "Teleport: Stormwind", place = "Stormwind",  cast = 10, reagent = 17031 },
	{ spell = 3562,  name = "Teleport: Ironforge", place = "Ironforge",  cast = 10, reagent = 17031 },
	{ spell = 3565,  name = "Teleport: Darnassus", place = "Darnassus",  cast = 10, reagent = 17031 },
}
local function spellWait(id)
	if not (IsSpellKnown and IsSpellKnown(id)) then return nil end
	local now = GetTime()
	if C_Spell and C_Spell.GetSpellCooldown then
		local info = C_Spell.GetSpellCooldown(id)
		if not info or not info.startTime or info.startTime == 0 or (info.duration or 0) <= 2 then return 0 end
		return math.max(0, info.startTime + info.duration - now)
	end
	if GetSpellCooldown then
		local start, dur = GetSpellCooldown(id)
		if not start or start == 0 or (dur or 0) <= 2 then return 0 end
		return math.max(0, start + dur - now)
	end
	return 0
end
local function itemCount(id)
	if C_Item and C_Item.GetItemCount then return C_Item.GetItemCount(id) or 0 end
	if GetItemCount then return GetItemCount(id) or 0 end
	return 0
end
local function itemWait(id)
	if itemCount(id) < 1 then return nil end
	if C_Container and C_Container.GetItemCooldown then
		local start, dur = C_Container.GetItemCooldown(id)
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
	if not loc or loc == "" then return nil end
	local b = WowCompanionNavBind
	if type(b) == "table" and b.name == loc and b.c and b.x and b.y then
		return { c = b.c, x = b.x, y = b.y, z = b.z, name = loc }
	end
	return T.ResolvePlace and T.ResolvePlace(loc, side) or nil
end
local function availableJumps(T)
	local out = {}
	local faction = UnitFactionGroup and UnitFactionGroup("player")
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
WC.Saved("WowCompanion_Nav", "WowCompanionNavTiming")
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

local function clearMap()
	if WC.Has("pins","route") then WC.Use("pins").route(nil) end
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
	if not t or not (a.search or a.pending ~= nil or a.looking) then return end
	t.discards[why] = (t.discards[why] or 0) + 1
	t.discardedWork = t.discardedWork + (t.wall.search or 0) + (t.wall.looking or 0) - (t.workAtStart or 0)
	phase(a, "awaiting plan")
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
		if field == "compare" and a.looking then return false end
		stop = deadline
		local t = a.trace
		if t then phase(a, field); t.slices[field] = (t.slices[field] or 0) + 1 end
		local ok, done = coroutine.resume(co)
		if ok and not done then
			if t then phase(a, field .. " queued") end
			return false
		end
		if a[field] == job then a[field] = nil end
		if t then phase(a, a.looking and "looking queued" or a.search and "search queued" or "awaiting display") end
		if not ok then
			if reusable then a.looker = nil
			elseif field == "compare" then a.pending = nil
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
	if t and not (t.phase == "search" or t.phase == "looking") then phase(a, field .. " queued") end
	if t and field == "search" then t.searchFrames = t.searchFrames or {} end
	WC.Background(job, t and field == "search" and t.searchFrames, urgent)
	return job
end

local function distance(x, y, p) return math.sqrt((x - p.x) ^ 2 + (y - p.y) ^ 2) end

-- The initial uninterrupted walk and its suffix lengths. Later walks keep their two terrain lengths
-- too: all can be priced at either speed without a second path search.
local function wayOf(legs, cont, now, pace)
	local way = { legs = legs, c = cont, path = {}, rest = {}, water = {}, k = 1, walks = 0 }
	for i, l in ipairs(legs) do
		pace()
		if l.kind == "ride" and not l.at then way.untimed = true end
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
	-- Only a different sailing changes the incumbent timetable. Do not run a
	-- whole search every server second just because a timetable exists.
	local dry,wet,fixed = 0,0,0
	for i=way.walks+1,#legs do
		pace()
		local l = legs[i]
		if l.kind == "ride" then
			if l.at then
				way.dock,way.port,way.arrival = legs[i-1].to,l.to,now+l.at
				way.dry,way.swim,way.fixed = dry,wet,fixed
			end
			break
		elseif l.kind == "walk" then dry,wet = dry+l.yards-l.swim,wet+l.swim
		elseif l.kind == "flight" or l.kind == "jump" then fixed = fixed+l.seconds end
	end
	local last = legs[#legs]
	if last.kind == "bearing" then
		way.gap = distance(last.to.x, last.to.y, legs[#legs-1].to)
		if way.walks == #legs-1 then way.bearing = last.to end
	end
	if path[1] and path[1].o then way.guides={} end
	return way
end

-- Prepare only corridors that can contain this source sample. This box is
-- the exact outer bound of the builder's one-chunk apron, not permission to
-- follow a route: the surface and every portal are still required at display.
local function warmLeg(way, idx, here, u, v, pad, T, more)
	local p, q = way.path[idx], way.path[idx + 1]
	if not q or q.drop or not q.o then return end
	local x, y = math.floor(p.x / T.SAMPLE), math.floor(p.y / T.SAMPLE)
	local i, j = math.floor(q.x / T.SAMPLE), math.floor(q.y / T.SAMPLE)
	if u >= math.min(x, i) - pad and u <= math.max(x, i) + pad and
		v >= math.min(y, j) - pad and v <= math.max(y, j) + pad then
		local g = way.guides[idx]
		local longLeg = math.max(math.abs(i - x), math.abs(j - y)) > 96
		if g == nil or (longLeg and g and here.o and not g(here.x, here.y, here.o)) then
			way.guides[idx] = T.LegCorridor(way.c, p, q, more, coroutine.yield, here) or false
		end
	end
end

local function prepareGuides(way, here, more)
	if not way.guides then return end
	local T = WC.Travel
	local u, v = math.floor(here.x / T.SAMPLE), math.floor(here.y / T.SAMPLE)
	local k = way.k < #way.path and way.k or (#way.path - 1)
	if k < 1 then return end
	local pad = math.min(16, T.APRON)
	warmLeg(way, k, here, u, v, pad, T, more)
	if k + 1 < #way.path then
		local q = way.path[k + 1]
		local qi, qj = math.floor(q.x / T.SAMPLE), math.floor(q.y / T.SAMPLE)
		if math.abs(u - qi) <= pad and math.abs(v - qj) <= pad then
			warmLeg(way, k + 1, here, u, v, pad, T, more)
		end
	end
end

local function foot(a,c,x,y,hold)
	local T=WC.Travel
	if T and T.Foot then return T.Foot(a.foot,c,x,y,(x==a.zx and y==a.zy) and a.z or nil,hold) end
end

-- Where the foot's floor is: the snapped sample when the player's own is too steep to stand on.
-- A floor is only ever paired with this place, never with the raw position.
local function stood(a,x,y)
	local f=a.foot
	if f.c and f.sx then return f.sx,f.sy end
	return x,y
end

local function warmGuides(a,way)
	if not way or not way.guides or a.guideJob then return end
	background(a,"guideJob",function(more)
		if a.way~=way then return end
		local x,y,_,c=UnitPosition("player")
		if not known(x,y,c) or c~=way.c then return end
		local o=foot(a,c,x,y)
		x,y=stood(a,x,y)
		prepareGuides(way,{x=x,y=y,c=c,o=o},more)
	end,false)
end

-- A loaded sample with zero surfaces cannot supply a walk origin. This says
-- nothing about the rest of a mapped itinerary; an unread tile is different.
-- A directed drop crosses unmapped cliff-face samples between top and landing.
local falling
local function unmapped(way,f)
	if not (way and way.guides and f and f.c==way.c and f.n==0) then return false end
	if f.kept and not way.bearing then return false end
	local p=way.path[way.k]
	if p and p.drop and way.path[way.k-1] and falling(way.path[way.k-1],p,f.ix,f.iy) then return false end
	return true
end

-- Single-flight floor request. A busy height reader hasn't accepted the request.
local function resolveFloor(a,c)
	if not Harvest or not Harvest.Height then return end
	if a.floorWait and a.floorWait>0 then return end
	local query=a.floorQuery
	if not query then
		query={}
		a.floorQuery=query
		query.ask=function(z)
			if aim~=a or a.floorQuery~=query then return end
			local x,y,_,inst=UnitPosition("player")
			if z and known(x,y,inst) and inst==c then
				a.z,a.zx,a.zy=z,x,y
				foot(a,c,x,y)
				if a.foot.o then return end
			end
			a.floorQuery=nil
			a.floorWait=0.25
		end
	end
	if query.ask then
		local ok,why=Harvest.Height(query.ask)
		if ok then query.ask=nil
		elseif why~="busy" then
			a.floorQuery=nil
			a.floorWait=0.25
		end
	end
end

local function reset(a)
	a.way, a.search, a.pending, a.compare, a.continue, a.looking, a.looker, a.lookingUrgent, a.paint, a.bearing = nil,nil,nil,nil,nil,nil,nil,nil,nil,nil
	a.guideJob,a.fieldJob,a.challenge,a.replan,a.retryWait,a.footTry = nil,nil,nil,nil,nil,nil
	-- A replan keeps its way (and so its drawn route); only a way given up is wiped from the map.
	clearMap()
end

local function flightsChanged()
	if not aim then return end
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

local OPEN_GROUND, SIGHT_AHEAD, SIGHT_HOLD, CATCH_DZ = 100, 150, 12, 10
-- Late-path catch-up (Follow.Catch): when an async replan finishes while the player
-- kept moving, project them forward onto the new path (within CATCH_DZ Z tolerance)
-- so the arrow never points behind them.
local function catchUp(way, n, w, fz)
	local path = way.path
	if not path or #path < 2 then return end
	local bestJ, bestD2 = nil, 25 * 25
	for j = 1, #path - 1 do
		local p, q = path[j], path[j + 1]
		if q.drop then break end
		if not (fz and p.z and math.abs(p.z - fz) > CATCH_DZ) then
			local dx, dy = q.x - p.x, q.y - p.y
			local len2 = dx * dx + dy * dy
			local t = len2 > 0 and math.max(0, math.min(1, ((n - p.x) * dx + (w - p.y) * dy) / len2)) or 0
			local px, py = p.x + dx * t, p.y + dy * t
			local d2 = (n - px) ^ 2 + (w - py) ^ 2
			if d2 <= bestD2 then bestJ, bestD2 = j, d2 end
		end
	end
	if bestJ and bestJ > way.k then way.k = bestJ end
end

-- Open-ground Sight lookahead: before triggering a replan on corridor departure
-- (up to OPEN_GROUND=100 yd off-path), check T.Sight to candidate points up to
-- SIGHT_AHEAD=150 yd ahead along the current path (with SIGHT_HOLD=12 yd hysteresis).
local function sightLookahead(way, here, more, pace)
	local T, path = WC.Travel, way.path
	if not (T and T.Sight and path and #path >= 2) then return end
	local k = way.k or 1
	local cur = path[k]
	if not cur or distance(here.x, here.y, cur) > OPEN_GROUND then return end
	local ahead = 0
	for j = k + 1, #path do
		local prev, pt = path[j - 1], path[j]
		if pt.drop then break end
		ahead = ahead + distance(prev.x, prev.y, pt)
		if ahead > SIGHT_AHEAD then break end
		if distance(here.x, here.y, pt) > 1 then
			local seen, wet
			repeat
				seen, wet = T.Sight(here, pt, more)
				if seen == nil then coroutine.yield() end
			until seen ~= nil
			if seen then
				return j, pt.x, pt.y, pt.x, pt.y, way.rest[j] or 0, (wet or 0) + (way.water[j] or 0)
			end
		end
		pace()
	end
end

local steer, target
local function plan(a, height, reason)
	phase(a, "setup")
	if a.trace then
		local t = a.trace
		t.attempts = t.attempts + 1
		t.starts[t.attempts]={reason=reason}
		t.workAtStart = (t.wall.search or 0) + (t.wall.looking or 0)
	end
	if not WC.Travel then C_AddOns.LoadAddOn("WowCompanion_Travel") end
	local T = WC.Travel
	if height or reason=="mapped footing" then a.none=nil end
	if not T then
		local _,run,_,swim = GetUnitSpeed("player")
		a.run,a.swim,a.none = run,swim,"no way"
		return
	end
	restoreCharts(T.Data.nodes)
	local request = {}
	a.search = request
	local function go(z)
		if aim ~= a or a.search ~= request then return end
		local x, y, _, c = UnitPosition("player")
		local _, run, _, swim = GetUnitSpeed("player")
		if InCombatLockdown() or not known(x, y, c, run, swim) or run <= 0 or swim <= 0 then
			discarded(a, "position, speed or combat")
			a.search, a.want = nil, height or not a.way
			return
		end
		if z then a.z,a.zx,a.zy=z,x,y elseif x==a.zx and y==a.zy then z=a.z end
		local o=foot(a,c,x,y)
		local px,py=stood(a,x,y)
		a.planZ,a.planFloor,a.planWhy=z,o,reason
		if a.trace then local entry=a.trace.starts[a.trace.attempts];entry.x,entry.y,entry.c,entry.o,entry.z,entry.run,entry.swim=x,y,c,o,z,run,swim end
		local now = GetServerTime()
		a.x, a.y, a.c, a.run, a.swim = x, y, c, run, swim
		local job, issued
		local function search(more, pace)
			job = job or T.Plan({ c = c, x = px, y = py, z = z, o=o }, { c = a.cont, x = a.north, y = a.west },
				now, knows, { run = run, swim = swim }, a.walked, UnitFactionGroup("player"), availableJumps(T))
			while true do
				local done = job.Step(more)
				if job.legs and job.legs ~= issued then
					issued = job.legs
					local way = wayOf(issued, c, now, pace)
					way.startX, way.startY,way.startO = px,py,o
					local n,w,_,inst=UnitPosition("player")
					local old=a.replan
					if not a.way or old and old==a.way and known(n,w,inst) and inst==c and not target(old,n,w,foot(a,c,n,w),a.foot) then
						if known(n,w,inst) and inst==c and (n~=x or w~=y) then catchUp(way, n, w, a.foot.fz) end
						a.looking,a.looker,a.lookingUrgent,a.paint,a.guideJob,a.fieldJob,a.replan=nil,nil,nil,nil,nil,nil,nil
						a.way, a.none, a.retryWait = way, nil, nil
						steer(a, true)
						if not done then background(a, "continue", search) end
						return
					end
					a.pending = way
				end
				if done then
					if a.replan and a.replan==a.way then
						local n,w,_,inst=UnitPosition("player")
						if not (job.reason and job.reason==T.NO_FOOTING) and not a.foot.sx and not a.pending and n==x and w==y and inst==c and foot(a,c,n,w)==o
							and not target(a.way,n,w,o,a.foot) then reset(a) end
						a.replan=nil
					end
					if not a.way then a.none = job.reason or "no way" end
					return
				end
				coroutine.yield()
			end
		end
		background(a, "search", search, not a.way or a.replan~=nil)
	end
	phase(a, "height")
	local H = Harvest
	if height and H and H.Height then
		local ok, why = H.Height(go)
		if ok then return end
		if why == "busy" and not a.foot.o and (a.foot.n or 0) > 1 then
			a.search = nil
			if not a.replan then a.want = true end
			return
		end
	end
	go(nil)
end

local function sample(v) return math.floor(v / WC.Travel.SAMPLE) end
-- The directed drop crosses one row or column of terrain samples, not whole cells.
falling = function(p, q, cx, cy)
	local px, py, qx, qy = sample(p.x), sample(p.y), sample(q.x), sample(q.y)
	return (cx == px and cx == qx and (cy - py) * (cy - qy) <= 0) or (cy == py and cy == qy and (cx - px) * (cx - qx) <= 0)
end

-- Intersection of a directed segment with the player's walk sample. Half-open
-- ownership at grid lines is the walking map's floor(), including negative yards.
local function interval(v, d, at, size)
	local low = math.floor(at/size)*size
	if d == 0 then
		if math.floor(v/size) == math.floor(at/size) then return 0, 1 end
		return 1, 0
	end
	local a,b = (low-v)/d, (low+size-v)/d
	return math.min(a,b), math.max(a,b)
end
local function crossing(ax, ay, bx, by, x, y)
	local size = WC.Travel.SAMPLE
	local x0,x1 = interval(ax,bx-ax,x,size)
	local y0,y1 = interval(ay,by-ay,y,size)
	local last = math.min(1,x1,y1)
	if math.max(0,x0,y0) < last then return last end
end

-- A look proves a walk to a point ON the route. A later pose may use the
-- same join only when the terrain's visibility field proves its own straight
-- walk there. Never steer at the place a previous ray left the current sample.
local function exact(w,x,y,o,rx,ry)
	if not w.x then return end
	if x==w.ax and y==w.ay and (not w.originO or o==w.originO) then return w.x,w.y,w.hx,w.hy,w.left,"origin" end
	local dx,dy=w.x-w.ax,w.y-w.ay
	if (w.x-x)*dx+(w.y-y)*dy<=0 then return end
	if w.field then
		local tx,ty,hx,hy=w.field(x,y,o)
		if tx then return tx,ty,hx,hy,w.left+math.sqrt((hx-w.hx)^2+(hy-w.hy)^2),"field" end
	end
	local p=w.path[w.k]
	if p and p.drop and w.path[w.k-1] and falling(w.path[w.k-1],p,sample(rx or x),sample(ry or y)) then
		return w.x,w.y,w.hx,w.hy,w.left,"drop"
	end
	if (not w.guides or w.originO and o==w.originO and sample(w.ax)==sample(x) and sample(w.ay)==sample(y)) and crossing(w.ax,w.ay,w.x,w.y,x,y) and
		(x-w.ax)*dy==(y-w.ay)*dx then return w.x,w.y,w.hx,w.hy,w.left,"exact" end
end

-- A compiled leg is a live position-to-turn function, not a previously
-- published vector. Drops separate corridors even when their XY overlap.
local function onWalk(w,x,y,o)
	local tx,ty,hx,hy
	if not w.guides then return end
	local k=w.k
	local first=k
	while first>1 and not w.path[first].drop do first=first-1 end
	-- A later leg is admissible even past a drop ONLY if a wholly walkable
	-- ray on the current sheet rejoins it. This never guesses a landing.
	local last=#w.path
	for j=last-1,first,-1 do
		local g=w.guides[j]
		if g then
			local p,q=w.path[j],w.path[j+1]
			if (q.x-x)*(q.x-p.x)+(q.y-y)*(q.y-p.y)>0 then
				tx,ty,hx,hy=g(x,y,o)
				if tx then return tx,ty,hx,hy,distance(hx,hy,q)+w.rest[j+1],j end
			end
		end
	end
end

target = function(w,x,y,o,feet)
	if unmapped(w,feet) then return end
	local rx,ry = x,y
	if feet and feet.sx then x, y = feet.sx, feet.sy end
	if o or not w.ambiguous then
		local tx,ty,hx,hy,left,proof=exact(w,x,y,o,rx,ry)
		-- (an origin the looker moved without publishing proves nothing: the guide competes there)
		if tx and x==w.ax and y==w.ay and not w.moved then return tx,ty,hx,hy,left,w.k,proof end
		local nx,ny,jx,jy,rest,j=onWalk(w,x,y,o)
		if nx and (not tx or rest + 0.5 < left) then return nx,ny,jx,jy,rest,j,"onWalk" end
		if tx then return tx,ty,hx,hy,left,w.k,proof end
	end
	if feet and WC.Travel and WC.Travel.NearJoin then
		for j = w.k, math.min(w.k + 1, #w.path - 1) do
			local p, q = w.path[j], w.path[j + 1]
			if q.drop then break end
			if (q.x - x) * (q.x - p.x) + (q.y - y) * (q.y - p.y) > 0
				and WC.Travel.NearJoin(feet, w.c, x, y, q) then
				return q.x, q.y, q.x, q.y, w.rest[j + 1], j, "nearJoin"
			end
		end
	end
end

-- The painter coalesces changes to the current walk. A yielded suffix belongs to
-- its way and leg, not to whoever happens to be shown when the painter gets a turn.
-- How far along the walk is left from a head (hx,hy) joining leg k: the line's progress, to compare two heads.
local function headLeft(way, k, hx, hy)
	local q = way.path and way.path[(k or way.k or 1) + 1]
	if not (q and hx and hy and way.rest) then return nil end
	return math.sqrt((hx - q.x) ^ 2 + (hy - q.y) ^ 2) + (way.rest[(k or way.k or 1) + 1] or 0)
end
local paintedWay, paintedLeft, backAt -- the head last painted, and since when one behind it has been offered
local detachLine, detachAt -- the line whose head the needle has left, and since when
local function detach(line, off)
	if not off then detachLine, detachAt = nil, nil; line.from = true; return end
	if detachLine ~= line then detachLine, detachAt = line, navClock end
	if navClock - detachAt >= 0.35 then line.from = false end
end
local function paint(a, way, k, hx, hy)
	k,hx,hy=k or way.k,hx or way.hx,hy or way.hy
	-- The line's head steps back along the walk only when that lasts. A look's far join and the visibility
	-- field's nearer one are both proven; painting each as it came made the first segment jump 160-430 yd every
	-- other frame (live clips 331, 333, 334, 2026-12-08). Upvalues only: a held frame makes nothing.
	local hl = headLeft(way, k, hx, hy)
	if hl and paintedWay == way and paintedLeft and way.drawn and hl > paintedLeft + 1 then
		backAt = backAt or navClock
		if navClock - backAt < 0.35 then return end
	end
	paintedWay, paintedLeft, backAt = way, hl, nil
	way.mapK,way.mapX,way.mapY=k,hx,hy
	if not WC.Has("pins","route") then return end
	if way.drawn == k or way.fightDrawn == k and not way.later and InCombatLockdown() then
		way.from.x, way.from.y = hx,hy
	elseif (way.later or InCombatLockdown()) and hx and hy then
		local from = { x = hx, y = hy }
		local pts = { from }
		for i = k + 1, #way.path do pts[#pts + 1] = way.path[i] end
		local lines = { { c = way.c, kind = "walk", from = true, pts = pts } }
		if way.later then
			for _, l in ipairs(way.later) do lines[#lines + 1] = l end
			way.drawn = k
		else way.fightDrawn = k end
		way.from, way.line = from, lines[1]
		WC.Use("pins").route(lines, way.marks)
	else
		if way.from then way.from.x, way.from.y = hx, hy end
		if not a.paint then
		background(a, "paint", function(_, pace)
			if not way.later then way.later, way.marks = laterLegs(way, pace) end
			repeat
				local k, from = way.mapK, {}
				local pts = {from}
				for i=k+1,#way.path do pace(); pts[#pts+1] = way.path[i] end
				local lines = {{c=way.c,kind="walk",from=true,pts=pts}}
				for _,l in ipairs(way.later) do pace(); lines[#lines+1] = l end
				if k == way.mapK then
					local x,y,_,c = UnitPosition("player")
					if not known(x,y,c) or c ~= way.c or not target(way,x,y,foot(a,c,x,y),a.foot) then
						way.mapK = nil
						return
					end
					from.x, from.y = way.mapX,way.mapY
					way.from, way.drawn, way.line = from, k, lines[1]
					WC.Use("pins").route(lines, way.marks)
					return
				end
			until false
		end)
		end
	end
end

-- Look forward along visible legs and back around a corner when needed. A drop is followed
-- from its top to its landing. Return the needle, yards and swimming yards for this position.
local function along(way, here, more, pace, dst, joined)
	local T, path, k = WC.Travel, way.path, math.max(way.k,joined or way.k)
	if not path[k] then return end
	local cx, cy = sample(here.x), sample(here.y)
	-- If the player passed the ray's turn, try the furthest subsequent leg
	-- that actually traverses their sample. This selects a question for the
	-- surface-aware solver; XY coincidence never authorizes a steering target.
	-- Never project across a drop (including one currently in progress).
	if not path[k].drop and not target(way,here.x,here.y,here.o) then
		local j = k
		while path[j+1] and not path[j+1].drop do
			local p,q = path[j],path[j+1]
			if crossing(p.x,p.y,q.x,q.y,here.x,here.y) then k=j end
			j=j+1
			pace()
		end
	end
	local back,missed,dropping,hopped
	while true do
		local p, q = path[k], path[k + 1]
		local f, vx, vy, water
		if not q or q.drop then
			local seen, wet = T.Sight(here, p, more)
			f, water = seen and 0 or seen, wet
			if seen and q and cx == sample(p.x) and cy == sample(p.y) then f,back,dropping = 1,false,true end
		else
			f, vx, vy, water = T.Furthest(here, p, q, more)
		end
		if f == nil then
			coroutine.yield()
		elseif f == false and p.drop and (dropping or way.k == k) and falling(path[k - 1], p, cx, cy) then
			if dst then dst.n=nil end
			return k, p.x, p.y, p.x, p.y, way.rest[k], way.water[k]
		elseif f == false then
			if p.drop or vx == "nowhere" or water == "nowhere" then return end
			if not back and q and not q.drop then
				missed = missed or k
				k = k+1
			elseif not back and q and q.drop and here.o and not hopped then
				-- The top of a drop is out of reach, but they may already stand below it (came down
				-- another way). The leg after the landing is tried once: Furthest proves a wholly
				-- walkable ray from their own floor to it, so no landing is guessed.
				hopped, missed = true, nil
				k = k+1
			else
				k,back = (missed or k)-1,true
				missed = nil
				if k < 1 then return end
			end
		elseif f < 1 or back or (q and not q.drop and distance(here.x, here.y, q) > 400) then
			local hx, hy, rest, wet = p.x, p.y, way.rest[k], way.water[k]
			if q and not q.drop then
				if f == 1 then hx, hy = q.x, q.y
				else hx, hy = p.x + (q.x - p.x) * f, p.y + (q.y - p.y) * f end
				rest, wet = distance(hx, hy, q) + way.rest[k + 1], way.water[k + 1]
			end
			-- A fully visible endpoint is the next leg's start in either search direction.
			if dst and T.JoinProof then T.JoinProof(dst,not q or q.drop) end
			if f == 1 then k = k+1 end
			return k, vx or hx, vy or hy, hx, hy, rest, (water or 0) + wet
		else
			k = k + 1
		end
		pace()
	end
end

local function cost(way, x,y,hx,hy,rest,wet,run,swim,now,pace)
	local seconds = (math.sqrt((x-hx)^2+(y-hy)^2)+rest-wet)/run + wet/swim
	for i = way.walks + 1, #way.legs do
		pace()
		local l = way.legs[i]
		if l.kind == "walk" then seconds = seconds + (l.yards - l.swim) / run + l.swim / swim
		elseif l.kind == "ride" and not way.untimed then seconds = WC.Travel.RideArrival(way.legs[i - 1].to, l.to, now + seconds) - now
		elseif l.kind == "flight" then seconds = seconds + l.seconds end
	end
	return seconds
end

local function sailing(a,way,n,w,run,swim)
	if not way.dock or not known(run,swim) or run<=0 or swim<=0 then return end
	local left = math.sqrt((n-way.hx)^2+(w-way.hy)^2)+way.left
	local at = WC.Travel.RideArrival(way.dock,way.port,GetServerTime()+
		(left-way.wet+way.dry)/run+(way.wet+way.swim)/swim+way.fixed)
	if at ~= way.arrival then way.arrival,a.challenge = at,true end
end

-- Install one validated fix atomically; this is the only writer of the needle's
-- geometry. A better itinerary cannot blank the incumbent while it is evaluated.
local function publish(a,way,here,n,w,k,tx,ty,hx,hy,rest,wet,field,dstO)
	local x,y = here.x,here.y
	local liveMatch
	if n~=x or w~=y then
		local dx,dy=tx-x,ty-y
		if (tx-n)*dx+(ty-w)*dy<=0 then return end
		if field and field(n,w,a.foot.o) then
			-- certified by field
		elseif way.guides and WC.Travel.ResidentSight and WC.Travel.ResidentSight(a.foot,way.c,n,w,tx,ty,dstO) then
			liveMatch = true
		elseif not ((not way.guides or here.o and here.o==a.foot.o and sample(x)==sample(n) and sample(y)==sample(w)) and
			(n-x)*dy==(w-y)*dx and crossing(x,y,tx,ty,n,w)) then
			return
		end
	end
	if way.x then
		-- Test for a departure only AFTER proving a rejoin. Crossing the
		-- turn or landing a drop is progress, not a reason to shop for trips.
		local p,q = way.path[k],way.path[k+1]
		local prev = way.path[k-1]
		if k ~= way.k or q and not q.drop and crossing(p.x,p.y,q.x,q.y,x,y)
			or prev and not p.drop and crossing(prev.x,prev.y,p.x,p.y,x,y) then
			way.away = false
		elseif not way.away and (x~=way.hx or y~=way.hy)
			and not crossing(way.ax,way.ay,way.hx,way.hy,x,y) then
			local rx,ry = way.hx-way.ax, way.hy-way.ay
			local r2 = rx*rx+ry*ry
			local ss = WC.Travel.SAMPLE
			if not (way.field and way.field(x,y,here.o))
				or r2 == 0 or ((x-way.ax)*ry-(y-way.ay)*rx)^2 > r2*ss*ss then
				way.away,a.challenge = true,true
			end
		end
	end
	if a.way ~= way then a.way,a.paint,a.guideJob,a.fieldJob = way,nil,nil,nil end
	if WC.Rush then WC.Rush(false) end
	a.hadWalk,a.retryWait=true,nil
	way.field,way.o=field,a.foot.o
	if liveMatch then
		way.originO,way.ax,way.ay = a.foot.o,n,w
	else
		way.originO,way.ax,way.ay = here.o,x,y
	end
	if WC.Travel and WC.Travel.SAMPLE then way.steerX,way.steerY = sample(n),sample(w) end
	way.k,way.x,way.y = k,tx,ty
	way.heldX,way.heldY,way.heldHx,way.heldHy,way.heldLeft,way.heldK,way.heldAx,way.heldAy = tx,ty,hx,hy,rest,k,n,w
	way.moved = nil
	way.hx,way.hy,way.left,way.wet,way.z = hx,hy,rest,wet,here.z
	if way.dock and n==x and w==y then
		local _,run,_,swim = GetUnitSpeed("player")
		sailing(a,way,n,w,run,swim)
	end
	local _,_,mhx,mhy,_,mk = target(way,n,w,way.o,a.foot)
	paint(a,way,mk,mhx,mhy)
	warmGuides(a,way)
end

-- An initial mapped edge is usable, but not necessarily FINAL: the planner
-- can still be testing an untimed crossing to a closer endpoint.
local function finishBearing(a,n,w,noGround)
	local way = a.way
	if not (way and way.bearing and way.x)
		or a.search or a.continue or a.pending then return end
	local last = #way.path
	if way.k < last - 1 then return end
	local edge, pin = way.path[last], way.bearing
	local ss = WC.Travel and WC.Travel.SAMPLE or 1
	local dEdge = distance(n, w, edge)
	local past = (n - edge.x) * (pin.x - edge.x) + (w - edge.y) * (pin.y - edge.y) >= 0
	local near = way.k == last and dEdge <= 2 * ss and (past or target(way, n, w, way.o, a.foot))
	local steppedOff = noGround and (dEdge <= 4 * ss or (past and dEdge <= 8 * ss))
	if near or steppedOff then
		reset(a)
		a.bearing = pin
		if WC.Has("pins","route") then WC.Use("pins").route({{c=pin.c,kind="bearing",from=true,pts={pin}}}) end
	end
end

-- A long walk's field is one chunk of it. Within RENEW yards of the chunk's end the next
-- chunk is asked for calmly, while this one still proves the ray the player stands on.
local RENEW = 12
local STALE = 8
local function ending(w,x,y)
	local ends = w.field and WC.Travel.CorridorEnd
	local e = ends and ends[w.field]
	return e and (x-e[1])^2 + (y-e[2])^2 <= RENEW*RENEW
end

local function certified(w,x,y,o)
	if not w.guides then return false end
	if w.field and w.x then
		local dx,dy=w.x-w.ax,w.y-w.ay
		if (w.x-x)*dx+(w.y-y)*dy>0 and w.field(x,y,o) then return true end
	end
	return onWalk(w,x,y,o)~=nil
end

-- One immutable origin per look, taken when served, not when queued. A look may
-- yield. Its ray certificate is checked by every consumer against live position.
steer = function(a, urgent)
	if urgent == nil then urgent = true end
	if a.looking then
		if urgent and not a.lookingUrgent then
			a.looking, a.looker, a.lookingUrgent = nil, nil, nil
		else
			return
		end
	end
	a.here.c = nil -- queued; the origin is read only on service
	a.lookingUrgent = urgent
	if a.looker then
		a.looking = a.looker
		WC.Background(a.looker, nil, urgent)
		return
	end
	a.looker = background(a, "looking", function(more,pace)
		local way, here = a.way, a.here
		local x,y,_,c = UnitPosition("player")
		if not known(x,y,c) or c ~= way.c then return end
		here.x,here.y,here.c,here.z = x,y,c,(x==a.zx and y==a.zy) and a.z or nil
		local dst=a.proof
		dst.n=nil
		here.o=foot(a,c,x,y)
		x,y=stood(a,x,y)
		here.x,here.y=x,y
		if way.guides and not here.o and (a.foot.n or 0)>1 then return end
		local _,_,_,_,prior,joined=onWalk(way,x,y,here.o)
		local k,tx,ty,hx,hy,rest,wet = along(way,here,more,pace,dst,joined)
		local sighted
		if not k then
			k,tx,ty,hx,hy,rest,wet = sightLookahead(way,here,more,pace)
			if k then sighted = true end
		end
		local field
		if k and dst.n then
			-- A corridor to an earlier leg isn't a certificate for this
			-- better join. Keep the better join across changing poses, too.
			if not prior or rest<prior then
				if way.field and k==way.k and math.abs(hx-way.hx)<=1e-2 and math.abs(hy-way.hy)<=1e-2 and not ending(way,x,y) and way.field(x,y,here.o) then
					field=way.field
					hx,hy,rest=way.hx,way.hy,way.left
				else
					local span=math.max(math.abs(dst.ix-sample(x)),math.abs(dst.iy-sample(y)))
					if span<=96 or target(way,x,y,here.o) then
						field=WC.Travel.Corridor(here,dst,more,coroutine.yield)
					end
				end
			end
		end
		local n,w,_,cont = UnitPosition("player")
		if not known(n,w,cont) or cont ~= c then return end
		way.o=foot(a,c,n,w)
		if unmapped(way,a.foot) then return end
		n,w=stood(a,n,w)
		if not k then
			if target(way,n,w,way.o,a.foot) and (x~=n or y~=w or way.guides and way.o) then return end
			-- SIGHT_HOLD hysteresis: suppress replan within 12 yd of last sighted position.
			if way.sighted and way.sightX and ((n - way.sightX) ^ 2 + (w - way.sightY) ^ 2) <= SIGHT_HOLD * SIGHT_HOLD then return end
			way.sighted = nil
			if a.replan==way then return end
			if IsFalling and IsFalling() then return end
			local pk = way.k or 1
			local p1, p2 = way.path and way.path[pk], way.path and way.path[math.min(pk + 1, #way.path)]
			local nearLeg
			if p1 and p2 then
				local dx, dy = p2.x - p1.x, p2.y - p1.y
				local len2 = dx * dx + dy * dy
				local t = len2 > 0 and math.max(0, math.min(1, ((n - p1.x) * dx + (w - p1.y) * dy) / len2)) or 0
				nearLeg = (n - p1.x - dx * t) ^ 2 + (w - p1.y - dy * t) ^ 2 <= 625
			end
			-- Standing on a snapped (steep) sample beside the leg: the look retries as they move; no plan.
			if a.foot.sx and nearLeg then return end
			if not way.x and way.startX and ((n - way.startX) ^ 2 + (w - way.startY) ^ 2) <= 400 then return end
			local atStart=x==n and y==w and way.startX==n and way.startY==w and way.startO==here.o
			-- A local miss asks for a replacement; it doesn't disprove the itinerary, and an
			-- unproven candidate never takes its place: the shown way stays (and stays drawn)
			-- until a plan answers. Only target() can put its needle back on screen.
			if not atStart then
				a.search,a.continue,a.compare,a.challenge,a.pending=nil,nil,nil,nil,nil
				a.replan=way
				a.paint,way.drawn,way.mapK,way.line=nil,nil,nil,nil
				return
			end
			reset(a)
			a.none = "no way"
			return
		end
		if prior and rest >= prior and way.x and onWalk(way, n, w, way.o) then
			way.ax, way.ay, way.moved = n, w, true
			warmGuides(a, way)
			return
		end
		local dstO = dst.n==1 and dst[1] or nil
		if not field and dst.n and (not prior or rest<prior) and (n~=x or w~=y)
			and not (way.guides and WC.Travel.ResidentSight and WC.Travel.ResidentSight(a.foot,way.c,n,w,tx,ty,dstO)) then
			field = WC.Travel.Corridor(here,dst,more,coroutine.yield)
			n,w,_,cont = UnitPosition("player")
			if not known(n,w,cont) or cont ~= c then return end
			way.o=foot(a,c,n,w)
			if unmapped(way,a.foot) then return end
			n,w=stood(a,n,w)
		end
		publish(a,way,here,n,w,k,tx,ty,hx,hy,rest,wet,field,dstO)
		if sighted then
			way.sighted, way.sightX, way.sightY = true, n, w
			way.away, a.challenge = false, nil
		else
			way.sighted = nil
		end
		if not field and dst.n==1 and (not prior or rest<prior) and a.way==way and not a.fieldJob then
			local fHere={x=x,y=y,c=c,o=here.o}
			local fDst={u=dst.u,v=dst.v,ix=dst.ix,iy=dst.iy,dx=dst.dx,dy=dst.dy,n=1,dst[1]}
			background(a,"fieldJob",function(fMore)
				if a.way~=way then return end
				local f=WC.Travel.Corridor(fHere,fDst,fMore,coroutine.yield)
				if f and a.way==way and way.k==k and math.abs(way.hx-hx)<1 and math.abs(way.hy-hy)<1 then
					way.field=f
				end
			end,false)
		end
	end, urgent, true)
end

-- A comparison is ordinary work, and shares no mutable player position with
-- steering. It may replace the itinerary only with a currently validated first fix.
local function compare(a,way,candidate)
	background(a,"compare",function(more,pace)
		for _=1,2 do
			if a.pending ~= candidate or a.way ~= way then return end
			local x,y,_,c = UnitPosition("player")
			if not known(x,y,c) or not way.x then return end
			if c ~= way.c then a.pending = nil; return end
			local o = foot(a,c,x,y)
			x,y = stood(a,x,y)
			local _,_,ox,oy,left,wk = target(way,x,y,o,a.foot)
			if not ox then return end
			local water = (x==way.ax and y==way.ay or wk==way.k) and way.wet or (way.water[wk] or 0)
			local here = {x=x,y=y,c=c,z=(x==a.zx and y==a.zy) and a.z or way.z,o=o}
			local dst = {}
			local k,tx,ty,hx,hy,rest,wet = along(candidate,here,more,pace,dst)
			local _,run,_,swim = GetUnitSpeed("player")
			if not known(run,swim) or run<=0 or swim<=0 then return end
			local now = GetServerTime()
			local wins
			if k then
				local gap, oldgap = candidate.gap or 0, way.gap or 0
				if gap ~= oldgap then wins = gap < oldgap
				elseif candidate.untimed ~= way.untimed then wins = not candidate.untimed
				else
					local old = cost(way,x,y,ox,oy,left,water,run,swim,now,pace)
					wins = cost(candidate,x,y,hx,hy,rest,wet,run,swim,now,pace) + 0.2 < old
				end
			end
			local field
			if wins and k and dst.n==1 and WC.Travel.Corridor then
				field = WC.Travel.Corridor(here,dst,more,coroutine.yield)
			end
			local n,w,_,cont = UnitPosition("player")
			local _,r,_,s = GetUnitSpeed("player")
			if a.pending ~= candidate or a.way ~= way then return end
			if not known(n,w,cont,r,s) then return end
			if cont~=c or r~=run or s~=swim or (way.dock or candidate.dock) and GetServerTime()~=now then
				a.pending = nil
				return
			end
			if not wins then
				a.pending = nil
				return
			end
			local fo = foot(a,c,n,w)
			n,w = stood(a,n,w)
			local moved = n~=x or w~=y
			local dstO = dst.n==1 and dst[1] or nil
			if moved and field and field(n,w,fo) then
				local _,_,cox,coy,cleft,cwk = target(way,n,w,fo,a.foot)
				if cox then
					local _,_,chx,chy = field(n,w,fo)
					local cwater = (n==way.ax and w==way.ay or cwk==way.k) and way.wet or (way.water[cwk] or 0)
					local gap, oldgap = candidate.gap or 0, way.gap or 0
					if gap == oldgap and candidate.untimed == way.untimed then
						local old = cost(way,n,w,cox,coy,cleft,cwater,r,s,now,pace)
						local candLeft = rest + math.sqrt((chx-hx)^2+(chy-hy)^2)
						wins = cost(candidate,n,w,chx,chy,candLeft,wet,r,s,now,pace) + 0.2 < old
					end
				end
				a.pending = nil
				if wins then
					publish(a,candidate,here,n,w,k,tx,ty,hx,hy,rest,wet,field,dstO)
				end
				return
			elseif not moved or (candidate.guides and WC.Travel.ResidentSight and WC.Travel.ResidentSight(a.foot,candidate.c,n,w,tx,ty,dstO)) then
				a.pending = nil
				publish(a,candidate,here,n,w,k,tx,ty,hx,hy,rest,wet,field,dstO)
				return
			end
		end
		if a.pending == candidate then a.pending = nil end
	end)
end

local loading, entered = false, false -- between LOADING_SCREEN_ENABLED / PLAYER_LEAVING_WORLD and LOADING_SCREEN_DISABLED / PLAYER_ENTERING_WORLD
local carried, was -- moved last frame by anything but the player's own feet; the place and own speed then ({ cont, north, west, speed }, cont nil: none)
was = {}
-- Neither loading nor movement identifies a vessel. Keep the conditional landing
-- instruction until the next plan answers; never infer boarding from a clock.
local function carriedAway()
	aim.foot.c,aim.foot.o,aim.foot.pin,aim.foot.pin2,aim.z,aim.floorQuery,aim.floorWait=nil,nil,nil,nil,nil,nil,nil
	discarded(aim, loading and "loading" or "carried or position lost")
	if aim.way then aim.crossing = aim.way.crossing end
	if aim.way or aim.bearing or aim.search or aim.pending then reset(aim) end
end
-- First-direction latency stops at display. Keep only eight recent runs of
-- missing steering, with the start pose and path segment for replay.
local function missing(g,way,x,y,c,why,looking,frame)
	local e = g.runs[g.index]
	if not e or e.last ~= frame-1 or e.why ~= why then
		local k = way.k
		local p,q = way.path[k],way.path[k+1]
		g.count = g.count+1
		g.index = (g.index%8)+1
		e = g.runs[g.index]
		e.first,e.why,e.x,e.y,e.c,e.floor,e.k=frame,why,x,y,c,way.o,k
		e.px,e.py,e.qx,e.qy=p and p.x,p and p.y,q and q.x,q and q.y
		e.drop,e.looking=q and q.drop,not not looking
	end
	e.last,e.endX,e.endY=frame,x,y
	g.blank=g.blank+1
end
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
				px=false,py=false,qx=false,qy=false,drop=false,looking=false,last=false,endX=false,endY=false}
		end
		aim.steering=t.steering
	end
	WowCompanionNavTiming, aim.trace = t, nil
	if result == "first direction" and WC.StartupMark then WC.StartupMark("Route direction displayed", seconds) end
	WC.Say(("Route: %s - %s in %.1f s"):format(label:GetText(), result, seconds))
end
frame:SetScript("OnUpdate", function(_,elapsed)
	navClock = navClock + (elapsed or 0.016)
	-- seen 2026-12-08: this ran with no aim on arriving at a guided NPC (WC.Aim.Release from another frame's
	-- update lets the aim go and hides this frame); a frame without an aim stops here
	if not aim then frame:Hide() return end
	local north, west, _, cont = UnitPosition("player")
	local here = known(north, west, cont)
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
	local _, instance = IsInInstance()
	local hidden = instance == "pvp" or instance == "arena"
	local now = hidden or loading or UnitOnTaxi("player") or not here or jumped or drifting
	if aim.trace then
		local t, tick = aim.trace, GetTimePreciseSec()
		t.frames = t.frames + 1
		t.maxGap = math.max(t.maxGap, tick - (t.lastFrame or t.started))
		t.lastFrame = tick
	end
	if moved and (north~=aim.zx or west~=aim.zy) then aim.z=nil end
	if carried and not now then aim.want = true end
	carried = now
	was.cont, was.north, was.west, was.speed = here and cont or nil, north, west, speedKnown and speed or nil
	-- carried (a taxi, a boat, a lift, a loading screen), the way from where the player stood is gone
	-- (planned again when they stop being carried)
	if now then carriedAway() end
	if not aim then return end
	-- hidden on a taxi, and in a battleground or arena (the aim is kept and shows again on leaving:
	-- the player, 2026-12-07)
	if aim.trace then
		local gate = loading and "loading" or UnitOnTaxi("player") and "taxi" or hidden and "instance" or now and "position or movement" or InCombatLockdown() and "combat"
		local t = aim.trace
		if gate then
			if not t.resume then t.resume = t.phase end
			phase(aim, gate)
		elseif t.resume then
			if not aim.search and not aim.looking and aim.pending == nil then t.resume = "awaiting plan" end
			phase(aim, t.resume); t.resume = nil
		end
	end
	if UnitOnTaxi("player") or hidden then
		needle.Rest(false)
		frame:SetAlpha(0)
		return
	end
	frame:SetAlpha(1)
	local canRoute = not now and not InCombatLockdown() and known(run,swim) and run>0 and swim>0
	local waiting = aim.none and WC.Travel and aim.none == WC.Travel.NO_FOOTING
	if not now and WC.Travel and WC.Travel.Foot then
		local o=foot(aim,cont,north,west)
		if aim.way then
			aim.way.o,aim.way.ambiguous=o,not o and (aim.foot.n or 0)>1
		end
		if (aim.way or waiting) and not o and (aim.foot.n or 0)>1 then
			if canRoute then
				resolveFloor(aim,cont)
				if aim.way and aim.foot.o then aim.way.o,aim.way.ambiguous=aim.foot.o,false end
			end
		else aim.floorQuery,aim.floorWait=nil,nil end
	end
	local noGround=unmapped(aim.way,aim.foot)
	if canRoute then finishBearing(aim,north,west,noGround) end
	canRoute=canRoute and not noGround
	if canRoute and not aim.bearing then
		local a,way = aim,aim.way
		local sn,sw = stood(a,north,west)
		local changed = way and (way.ax ~= sn or way.ay ~= sw)
		if way and speedKnown and speed==0 then way.away=false end

		local cert = way and certified(way,sn,sw,way.o)
		if way and changed and not way.ambiguous then
			local nearHit = way.hx and ((north - way.hx)^2 + (west - way.hy)^2) <= 4
			if not cert or nearHit then
				-- A suspended look that began on the old ray need not finish after
				-- leaving that ray. The replacement starts outside it, so continuous
				-- movement cannot restart the replacement at each new coordinate.
				local origin = a.here
				if not cert and a.looking and origin.c and target(way,origin.x,origin.y,origin.o) and not target(way,sn,sw,way.o) then
					a.looking,a.looker,a.lookingUrgent = nil,nil,nil
				end
				steer(a, true)
			elseif (way.k < #way.path or ending(way,sn,sw)) and ((sn - way.ax)^2 + (sw - way.ay)^2) >= 0.1225 then
				steer(a, false)
			end
		end
		if way and way.x and (not changed or cert) then sailing(a,way,north,west,run,swim) end
		if a.pending and (a.want or a.replan or a.run~=run or a.swim~=swim or not way) then a.pending = nil end
		if a.pending and not a.compare and way and way.x then compare(a,way,a.pending) end
		if not (a.search or a.continue or a.pending or a.compare) then
			local reason
			if a.want then reason="request"
			elseif a.replan then reason="lost route"
			elseif a.challenge then reason="compare trips"
			elseif waiting then
				if a.foot.o then a.footTry=nil; reason="mapped footing"
				elseif not a.foot.c then
					-- Unread is not unsupported. Load only the tile under the player on service,
					-- at most once per cell so an unavailable walk part never spins per frame.
					local tryKey = ("%d:%d:%d"):format(cont, math.floor(north / 32), math.floor(west / 32))
					if a.footTry ~= tryKey then
						a.footTry = tryKey
						background(a,"search",function()
							local hold = {}
							for _ = 1, 10 do
								local x,y,_,c=UnitPosition("player")
								if not (known(x,y,c) and c==cont) then return end
								local d = WC.Travel and WC.Travel.WalkMaps and WC.Travel.WalkMaps(c)
								if d == nil then return end
								if d ~= true then
									foot(a,c,x,y,hold)
									if a.foot.c then return end
								end
								coroutine.yield()
							end
						end,true)
					end
				end
			elseif a.run~=run or a.swim~=swim then reason="speed"
			elseif not way and a.none and a.x and WC.Travel and WC.Travel.SAMPLE and
				(sample(north)~=sample(a.x) or sample(west)~=sample(a.y)) and (stopped or not a.retryWait) then
				reason="position"
				if not stopped then a.retryWait = 1 end
			end
			if reason then
				local height = a.want or a.replan and not a.foot.o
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
	if waiting and none then
		if not aim.foot.c or aim.foot.o then none=nil
		elseif aim.foot.n>1 then none="Need your floor" end
	end
	local facing = GetPlayerFacing()
	local to = aim.way
	local hx,hy,left,mapK,fallback,kind
	local c, n, w = aim.cont, aim.north, aim.west
	if to then
		if to.walks == 0 then
			needle.Rest(false)
			crown:SetAlpha(0)
			say(to.text or "cast")
			timed("first direction")
			return
		end
		c = to.c
		if here and cont == c and InCombatLockdown() and to.path and #to.path >= 2 then
			-- No look runs in a fight. With walking maps a corner counts as passed only on proof from where
			-- they stand: a walkable ray to it on its floor and, unless they stand on it, one to the leg after it.
			local see = WC.Travel and WC.Travel.ResidentSight
			local sx, sy = north, west
			if see then sx, sy = stood(aim, north, west) end
			while to.k < #to.path - 1 do
				local q = to.path[to.k + 1]
				if not q or q.drop or (north - q.x) ^ 2 + (west - q.y) ^ 2 > 225 then break end
				if see then
					if not see(aim.foot, c, sx, sy, q.x, q.y, q.o, 16) then break end
					if true then
						local r = to.path[to.k + 2]
						local dx, dy = r.x - q.x, r.y - q.y
						local len = math.sqrt(dx * dx + dy * dy)
						local f = len > 30 and 30 / len or 1
						if r.drop or not see(aim.foot, c, sx, sy, q.x + dx * f, q.y + dy * f, f == 1 and r.o or nil, 48) then break end
					end
				end
				to.k = to.k + 1
			end
		end
		if here and cont == c then n,w,hx,hy,left,mapK,kind = target(to,north,west,to.o,aim.foot) else n = nil end
		fallback = false
		if n then
			to.heldX,to.heldY,to.heldHx,to.heldHy,to.heldLeft,to.heldK = n,w,hx,hy,left,to.k
			to.heldAx,to.heldAy = stood(aim,north,west)
		elseif here and cont == c and not noGround and not to.ambiguous and to.x and to.heldX and to.heldK == to.k and not InCombatLockdown() then
			-- Proof lapsed (off the proven ray with no field, or the standing place moved). Until the look
			-- answers, the last proven target holds while they stand within STALE yards of where it was
			-- proven and it is still ahead of them; never a corner beyond it.
			local sn, sw = stood(aim, north, west)
			local tx, ty = to.heldX - sn, to.heldY - sw
			if (sn - to.heldAx) ^ 2 + (sw - to.heldAy) ^ 2 <= STALE * STALE and tx * tx + ty * ty > 9
				and (to.heldX - to.heldAx) * tx + (to.heldY - to.heldAy) * ty > 0 then
				fallback, kind = true, "held"
				n, w, hx, hy, left, mapK = to.heldX, to.heldY, to.heldHx, to.heldHy, to.heldLeft, nil
			end
		end
		if not n and here and cont == c and not noGround and not to.ambiguous and to.rest and to.path and #to.path > 0 then
			local qi = math.min((to.k or 1) + 1, #to.path)
			local q = to.path[qi]
			if q and to.x and q.x == to.x and q.y == to.y and qi < #to.path then
				qi = qi + 1
				q = to.path[qi]
			end
			if q then
				fallback, kind = to.x ~= nil, "corner"
				n, w, hx, hy, left, mapK = q.x, q.y, q.x, q.y, to.rest[qi] or 0, not to.x and math.max(1, qi - 1) or nil
			end
		end
		if not n then
			if to.line and to.line.from then to.line.from = false end
			needle.Rest(here and cont==c)
			crown:SetAlpha(0)
			local why = noGround and WC.Travel.NO_FOOTING or to.ambiguous and "Need your floor" or "Finding direction..."
			if here and aim.steering then missing(aim.steering,to,north,west,cont,why,aim.looking,aim.steering.frames) end
			-- the looks are background work, which never runs in a fight: nothing finds a direction until it ends
			say(why == "Finding direction..." and InCombatLockdown() and "Waiting for combat..." or why)
			return
		end
	elseif aim.bearing then c,n,w,kind=aim.bearing.c,aim.bearing.x,aim.bearing.y,"bearing"
	elseif aim.hadWalk and here and cont==c and not aim.none then
		-- Retain the last valid bearing (dimmed) while replanning instead of blanking the arrow.
		if not (known(facing) and needle.Hold(facing)) then needle.Rest(true) end
		crown:SetAlpha(0)
		say(InCombatLockdown() and "Waiting for combat..." or "Planning route...")
		return
	end
	if not (here and known(facing) and cont == c) then
		needle.Rest(false)
		crown:SetAlpha(0)
		say(here and cont ~= c and (none or (InCombatLockdown() and "Waiting for combat..." or "Planning route...")) or aim.where)
		if here and cont ~= c and none then timed(none) end
		return
	end
	local dn, dw = n - north, w - west
	if to then
		-- The target was proven from where they stand on the walk map (the snapped foot when the map puts them off its
		-- cells): the hand points from there, or a point a yard off is at any angle from the raw place, even behind.
		local sn, sw = stood(aim, north, west)
		if (sn ~= north or sw ~= west) and (n ~= sn or w ~= sw) then dn, dw = n - sn, w - sw end
	end
	local yards
	if to then
		if to.line then detach(to.line, fallback) end
		if not fallback and (to.mapK~=mapK or to.mapX~=hx or to.mapY~=hy or (to.drawn~=mapK and not aim.paint)) then paint(aim,to,mapK,hx,hy) end
		yards = math.sqrt((hx-north)^2+(hy-west)^2)+left
	else
		yards = math.sqrt(dn * dn + dw * dw)
	end
	if dn ~= 0 or dw ~= 0 then
		needle.kind = kind
		needle.Guide(to,math.atan2(dw,dn),facing,elapsed,to and 1 or 0.65,north,west,math.sqrt(dn*dn+dw*dw),n,w)
	else needle.Rest(to) end
	crown:SetAlpha(1)
	if crown:IsShown() then turn(facing) end
	-- no way yet: "planning" while the plan can run; in a fight no background work runs (Background.lua),
	-- so nothing plans until it ends (it said "planning" through the fight, 2026-12-09)
	if to then sayYards(yards, to.text) else sayYards(yards, aim.bearing and "unmapped" or none or (InCombatLockdown() and "waiting for combat" or "planning")) end
	if to or aim.bearing then timed("first direction") elseif none then timed(none) end
end)
function WC.Arrow.At()
	if not aim or carried then return nil end
	if aim.way then
		local n,w,_,c = UnitPosition("player")
		if known(n,w,c) and c == aim.way.c then
			if WC.Travel.Foot then
				aim.way.o=foot(aim,c,n,w)
				aim.way.ambiguous=not aim.way.o and (aim.foot.n or 0)>1
			end
			local x,y = target(aim.way,n,w,aim.way.o,aim.foot)
			if x then return c,x,y end
		end
		return nil
	end
	local to = aim.bearing
	if to then return to.c, to.x, to.y end
	if aim.hadWalk and not aim.none then return nil end
	local _,_,_,c=UnitPosition("player")
	if known(c) and c==aim.cont then return c,aim.north,aim.west end
end

-- the nodes the open flight map lists, all the character knows on its continent (Blizzard's own map's
-- read: C_TaxiMap.GetAllTaxiNodes of the continent), and loading screens (which carry the player without
-- running OnUpdate frames between start and end)
frame:RegisterEvent("TAXIMAP_OPENED")
frame:RegisterEvent("LOADING_SCREEN_ENABLED")
frame:RegisterEvent("LOADING_SCREEN_DISABLED")
frame:RegisterEvent("PLAYER_LEAVING_WORLD")
frame:RegisterEvent("PLAYER_ENTERING_WORLD")
frame:SetScript("OnEvent", function(_, event)
	if event == "LOADING_SCREEN_ENABLED" or event == "PLAYER_LEAVING_WORLD" then
		loading, entered = true, false
		if aim then
			carried = true
			carriedAway()
		end
		return
	end
	if event == "LOADING_SCREEN_DISABLED" then
		loading, entered = false, false
		return
	end
	if event == "PLAYER_ENTERING_WORLD" then
		entered = true
		return
	end
	local m = C_Map.GetBestMapForUnit("player")
	for _ = 1, 8 do
		local info = m and C_Map.GetMapInfo(m)
		if not info or info.mapType == Enum.UIMapType.Continent then break end
		m = info.parentMapID
	end
	local grew
	-- A node listed Unreachable is either undiscovered OR a genuinely known node in a
	-- disconnected graph component (Blizzard's FM_FlightPathDataProvider marks both Unreachable).
	-- Always record Current/Reachable as known; only clear a previously-known Unreachable node
	-- if the flight graph directly connects it to a node reachable from this master (proving
	-- it would have been Reachable if actually discovered).
	local list = m and C_TaxiMap.GetAllTaxiNodes(m) or {}
	local reachable, unreachable = {}, {}
	for _, n in ipairs(list) do
		if known(n.nodeID, n.state) then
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
	if grew then flightsChanged() end
end)

-- Read already-computed guidance. Never ask for a walk, a tile or a height
-- measurement on behalf of a recorder. Missing height is not zero.
function WC.Arrow.Observation()
	local a=aim
	if not a then return end
	local id,mode,hand=WC.Arrow.Display()
	local facing=GetPlayerFacing()
	local w,f,g=a.way,a.foot,a.steering
	local valid=not carried and f.c and f.c==was.cont
	local issue
	if not carried then
		if a.none and not w and not a.bearing then issue=a.none
		elseif w and not hand and (shown=="Finding direction..." or shown=="Need your floor" or WC.Travel and shown==WC.Travel.NO_FOOTING) then issue=shown
		elseif a.hadWalk and not w and not a.bearing and not a.crossing then issue="replanning" end
	end
	return id,label:GetText(),issue,g and g.blank or 0,
		{GetTimePreciseSec(),mode,hand,known(facing) and facing or nil,was.cont,
		was.cont and was.north,was.cont and was.west,was.speed,valid and f.o,valid and f.n,
		a.z,a.planWhy,a.c,a.x,a.y,a.planZ,a.planFloor,w and w.k,w and w.x,w and w.y,issue,
		nil,needle.toX,needle.toY,needle.atDist,needle.kind} -- 22: the recorder's trigger
end

local function release()
	if WC.Rush then WC.Rush(false) end
	needle.Rest(false)
	aim, carried, was.cont, was.speed = nil, nil, nil, nil
	ring(nil)
	clearMap()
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
		local start = GetTimePreciseSec()
		needle.Rest(false)
		if WC.Rush then WC.Rush(true) end
		aim = { trace = { started=start, since=start, phase="awaiting plan", wall={}, slices={}, discards={}, starts={}, discardedWork=0, attempts=0, frames=0, maxGap=0 }, cont = cont, north = north, west = west, where = info and info.name or "", want = true, here = {}, foot = {}, proof = {}, walked = {} }
		if WC.StartupMark then WC.StartupMark("Route requested") end
		ring(nil)
		clearMap()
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
