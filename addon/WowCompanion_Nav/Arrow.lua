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
-- i / FRAMES of a turn counterclockwise, FRAMES_ROW a row), the two either side of the heading
-- crossfaded, its body and over it its highlight (ADD) each so. The player picked Arrowhead or Broad and
-- judges them live: WC.Arrow.Look(name) shows that one ("Arrowhead" at load), then the other leaves.
-- Whoever aimed lets it go (WC.Aim.Release): reaching the place is theirs.
-- On another continent, or where the game gives no place (an instance) or no facing, the arrow is
-- gone and the words name the aim's map; on a taxi the whole arrow is. An aim at a map with no
-- place in the world is refused (nil) and lets the last aim go, so the arrow never points at an aim
-- no longer anyone's.
-- The way is the planner's (WowCompanion_Travel's T.Plan, loaded on the first aim out of a fight, run in
-- background slices): the arrow points at where its first walk ends (a flight master, a boat's stop, an
-- entrance), the words say the yards to it and what is done there; the planner runs again at each aim,
-- each landing and each continent the player comes to. The flight nodes the
-- character knows are the continents' flight maps' (C_TaxiMap.GetTaxiNodesForMap, readable anywhere).
-- Until the planner finds a way (it walks only once the walking maps' step search is there: T.Walk),
-- the arrow points at the aim itself, and its yards are a straight line's.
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
local Style = WC.Style
local ART = [[Interface\AddOns\WowCompanion_Nav\Art\]]
local LOOKS = { Arrowhead = true, Broad = true }
local FRAMES, FRAMES_ROW, VERSION = 64, 8, 2 -- tools/make_arrow_art.py's FRAMES, FRAMES_ROW, HEAD_VERSION
local SIDE = 96   -- units: the arrow's frame, the arrowhead about 50 across (the player, live: "kinda small"; Polestar's,
                  -- at its default scale, about 43)
local WIDE = 240  -- units: the aim's words wrap past this

local frame = CreateFrame("Frame", nil, UIParent)
frame:SetSize(SIDE, SIDE)
frame:SetPoint("TOP", UIParent, "TOP", 0, -150)
frame:SetFrameStrata("MEDIUM")
frame:Hide()
-- the needle: two frames of the body and two of the highlight. The body's: the frame below the heading at
-- full alpha under the frame above it at the heading's share of the way there (two layers at 1 - t and t
-- would let the ground through, t (1 - t) of it, the arrow pulsing as it turns); the highlight's, added,
-- at 1 - t and t, which sum.
local needle = {}
local layers = {}
for n, part in ipairs({ { "Body", "ARTWORK", 0, "BLEND" }, { "Body", "ARTWORK", 1, "BLEND" }, { "Shine", "OVERLAY", 0, "ADD" },
	{ "Shine", "OVERLAY", 1, "ADD" } }) do
	local t = frame:CreateTexture(nil, part[2], nil, part[3])
	t:SetAllPoints()
	t:SetBlendMode(part[4])
	layers[n] = { tex = t, part = part[1] }
end
local function frameOf(t, i)
	local q, r = i % FRAMES_ROW, math.floor(i / FRAMES_ROW)
	local side = 1 / FRAMES_ROW
	t:SetTexCoord(q * side, (q + 1) * side, r * side, (r + 1) * side)
end
local was, wasI -- the heading last shown, and its lower frame
-- the needle turned to heading (radians counterclockwise from up); nothing done for the heading shown
function needle.Turn(heading)
	if heading == was then return end
	was = heading
	local f = (heading / (2 * math.pi) % 1) * FRAMES
	local i = math.floor(f) % FRAMES -- a heading a hair under 0 is 1.0 of a turn: frame 0, never 64
	local t = f - math.floor(f)
	if i ~= wasI then
		wasI = i
		frameOf(layers[1].tex, i)
		frameOf(layers[2].tex, (i + 1) % FRAMES)
		frameOf(layers[3].tex, i)
		frameOf(layers[4].tex, (i + 1) % FRAMES)
	end
	layers[1].tex:SetAlpha(1)
	layers[2].tex:SetAlpha(t)
	layers[3].tex:SetAlpha(1 - t)
	layers[4].tex:SetAlpha(t)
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
local look
WC.Arrow = {}
-- the look shown (the player judging Arrowhead and Broad live, through the strip); -> the look now
function WC.Arrow.Look(name)
	if LOOKS[name] then
		for _, l in ipairs(layers) do l.tex:SetTexture(ART .. name .. l.part .. "-" .. VERSION) end
		look = name
	end
	return look
end
WC.Arrow.Look("Arrowhead")
local words = Style.Font(frame, Style.FONT.caption, Style.PARCHMENT)
words:SetPoint("TOP", frame, "BOTTOM", 0, -2)
words:SetJustifyH("CENTER")
local label = Style.Font(frame, Style.FONT.caption, Style.LABEL)
label:SetPoint("TOP", words, "BOTTOM", 0, -2)
label:SetWidth(WIDE)
label:SetJustifyH("CENTER")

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

local aim -- { cont, north, west (the aim's), where (the aim's map's name), way ({ c, x, y, text }: the waypoint) }
local secret = issecretvalue or function() return false end
local function known(...)
	for i = 1, select("#", ...) do
		local v = select(i, ...)
		if v == nil or secret(v) then return false end
	end
	return true
end

local shown -- the words last set, so a frame sets them only when they change
local function say(text)
	if text ~= shown then
		shown = text
		words:SetText(text)
	end
end

local CONTINENTS = { 1414, 1415 } -- Kalimdor, the Eastern Kingdoms: their flight maps hold every node
local DOING = { flight = "fly to %s", ride = "board", enter = "enter" } -- what is done where the walk ends

local function knows()
	local set = {}
	for _, m in ipairs(CONTINENTS) do
		for _, n in ipairs(C_TaxiMap.GetTaxiNodesForMap(m) or {}) do
			if known(n.nodeID, n.isUndiscovered) and not n.isUndiscovered then set[n.nodeID] = true end
		end
	end
	return function(n) return set[n] == true end
end

-- the planner run from here to the aim, its waypoint the aim's when it is done; an aim gone stops it
local function plan()
	local a = aim
	if not a or InCombatLockdown() then return end
	if not WC.Travel then C_AddOns.LoadAddOn("WowCompanion_Travel") end
	local T = WC.Travel
	local north, west, _, cont = UnitPosition("player")
	if not (T and T.Walk and known(north, west, cont)) then return end
	local job = T.Plan({ c = cont, x = north, y = west }, { c = a.cont, x = a.north, y = a.west }, GetServerTime(), knows())
	WC.Background(function(stop)
		if aim ~= a then return true end
		if not job.Step(function() return debugprofilestop() < stop end) then return false end
		local legs, i = job.legs, 1
		if not legs then return true end
		while legs[i] and legs[i].kind == "walk" do i = i + 1 end
		local walked, after = legs[i - 1], legs[i]
		local to = walked and walked.to or { c = cont, x = north, y = west }
		local name = after and after.node and T.Data.nodes[after.node].name or ""
		a.way = { c = to.c, x = to.x, y = to.y, text = after and DOING[after.kind]:format(name) }
		shown = nil
		return true
	end)
end

local flying, on -- on a taxi last frame; the continent last frame
frame:SetScript("OnUpdate", function()
	if UnitOnTaxi("player") then
		flying = true
		frame:SetAlpha(0)
		return
	end
	if flying then
		flying = false
		aim.way = nil
		plan()
	end
	frame:SetAlpha(1)
	local north, west, _, cont = UnitPosition("player")
	local facing = GetPlayerFacing()
	if known(cont) and cont ~= on then
		if on ~= nil then
			aim.way = nil
			plan()
		end
		on = cont
	end
	local way = aim.way
	local c, n, w = aim.cont, aim.north, aim.west
	if way then c, n, w = way.c, way.x, way.y end
	if not (known(north, west, cont, facing) and cont == c) then
		needle.Hide()
		crown:SetAlpha(0)
		say(aim.where)
		return
	end
	local dn, dw = n - north, w - west
	local yards = math.sqrt(dn * dn + dw * dw)
	needle.Show()
	needle.Turn(math.atan2(dw, dn) - facing)
	crown:SetAlpha(1)
	if crown:IsShown() then turn(facing) end
	say(way and way.text and ("%d yd, %s"):format(yards, way.text) or ("%d yd"):format(yards))
end)

local function release()
	aim = nil
	ring(nil)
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
		aim = { cont = cont, north = north, west = west, where = info and info.name or "" }
		ring(nil)
		label:SetText(text or "")
		shown, on = nil, nil
		frame:Show()
		plan()
		return true
	end,
	release = release,
	crown = function(ways, centre)
		if not aim then return nil end
		ring(ways, centre)
		return true
	end,
}, { addon = "WowCompanion_Nav", rank = 20 })
