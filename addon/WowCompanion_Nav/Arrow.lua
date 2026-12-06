-- Our own navigation's arrow (player/research/own-navigation-plan-2026-12-05.md, stage 3): the nav
-- capability's aim and release, in place of Polestar's. Its callers go through WC.Aim (the one aim:
-- the Compendium's guide, Errands, the agents), which also pins every point.
--
-- A plain frame of ours over the play field, never the controller's (nothing on it is pressed): the
-- arrow turns toward the aim against the way the player faces (UnitPosition's north and west yards,
-- the aim's from C_Map.GetWorldPosFromMapPos, as Providers/Nav.lua's world and here; GetPlayerFacing:
-- 0 north, growing toward the west, as SetRotation turns counterclockwise), the yards to it under it,
-- the aim's words under those. Its art is tools/make_arrow_art.py's (docs/looks.md: round 1's Head,
-- until the player picks). Whoever aimed lets it go (WC.Aim.Release): reaching the place is theirs.
-- On another continent, or where the game gives no place (an instance) or no facing, the arrow is
-- gone and the words name the aim's map; on a taxi the whole arrow is. An aim at a map with no
-- place in the world is refused (nil) and lets the last aim go, so the arrow never points at an aim
-- no longer anyone's.
-- How long the way takes, and which way it goes (flights, boats), is the planner's (a later stage):
-- the arrow says only what is true of a straight line, its yards.
-- The Crown (the player's pick, 2026-12-05): inside a creature's area, a ring of twelve bars round the
-- needle, each way's as the Compendium gives it (Places.lua's T.Crown through WC.Aim.Crown; the
-- addon draws, never computes it): a bar as long (five steps) and as warm (WARMTH: cold slate blue,
-- neutral, amber, hot gold, muted for the TV) as the way's warmest ground, hollow and bronze where the
-- way holds only ground looked at too seldom (unknown, never cold), a dark notch through it where its
-- warmest was gone to, nothing where the way holds none of the area; the done mark at the middle
-- while the player stands on ground gone to and found empty. The ways are bearings (way k (k - 1) * 30
-- degrees clockwise from north), turned with the player's facing as the needle is. Each new aim or
-- release clears it.
--   nav.aim(map, x, y, label) -> true | nil    x, y the 0-100 map coordinates players quote
--   nav.release() -> true
--   nav.crown(ways, centre) -> true            ways as T.Crown's, centre "done" or nil; nil ways: none
local Style = WC.Style
local ART = [[Interface\AddOns\WowCompanion_Nav\Art\]]
local LOOK = "Head-2"
local SIDE = 56   -- units: the arrow's texture
local WIDE = 240  -- units: the aim's words wrap past this

local frame = CreateFrame("Frame", nil, UIParent)
frame:SetSize(SIDE, SIDE)
frame:SetPoint("TOP", UIParent, "TOP", 0, -150)
frame:SetFrameStrata("MEDIUM")
frame:Hide()
local needle = frame:CreateTexture(nil, "ARTWORK")
needle:SetAllPoints()
needle:SetTexture(ART .. LOOK)
local words = Style.Font(frame, Style.FONT.caption, Style.PARCHMENT)
words:SetPoint("TOP", frame, "BOTTOM", 0, -2)
words:SetJustifyH("CENTER")
local label = Style.Font(frame, Style.FONT.caption, Style.LABEL)
label:SetPoint("TOP", words, "BOTTOM", 0, -2)
label:SetWidth(WIDE)
label:SetJustifyH("CENTER")

local RING = 2.2 * SIDE -- units: the Crown's square, its middle the needle's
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
done:SetSize(SIDE, SIDE)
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

local aim -- { cont, north, west, where (the aim's map's name) }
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

frame:SetScript("OnUpdate", function()
	if UnitOnTaxi("player") then
		frame:SetAlpha(0)
		return
	end
	frame:SetAlpha(1)
	local north, west, _, cont = UnitPosition("player")
	local facing = GetPlayerFacing()
	if not (known(north, west, cont, facing) and cont == aim.cont) then
		needle:Hide()
		crown:SetAlpha(0)
		say(aim.where)
		return
	end
	local dn, dw = aim.north - north, aim.west - west
	needle:Show()
	needle:SetRotation(math.atan2(dw, dn) - facing)
	crown:SetAlpha(1)
	if crown:IsShown() then turn(facing) end
	say(("%d yd"):format(math.sqrt(dn * dn + dw * dw)))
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
		shown = nil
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
