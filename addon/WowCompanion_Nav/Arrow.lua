-- Our own navigation's arrow (player/research/own-navigation-plan-2026-12-05.md, stage 3): the nav
-- capability's aim and release (WC.Aim's arrow; the Compendium's guide, Errands and the agents
-- aim through WC.Aim), in place of Polestar's.
--
-- A plain frame of ours over the play field, never the controller's (nothing on it is pressed): the
-- arrow turns toward the aim against the way the player faces (UnitPosition's north and west yards,
-- the aim's from C_Map.GetWorldPosFromMapPos, GetPlayerFacing: 0 north, turning toward the west), the
-- yards to it under it. Its art is tools/make_arrow_art.py's (docs/looks.md: round 1's Head, until the
-- player picks).
-- - Within HERE yards it says so ("Here"): the farthest an NPC's window opens (Harvest_Checklist's
--   T.WINDOW, measured), so the aim's thing is in reach. Whoever aimed lets it go (WC.Aim.Release),
--   never the arrow.
-- - On another continent, or where the game gives no place (an instance) or no facing, the arrow is
--   gone and the words name the aim's map; on a taxi the whole arrow is.
-- How long the way takes, and which way it goes (flights, boats), is the planner's (a later stage):
-- the arrow says only what is true of a straight line, its yards.
--   nav.aim(map, x, y, label) -> true    x, y the 0-100 map coordinates players quote
--   nav.release() -> true                the arrow lets the aim go
local Style = WC.Style
local ART = [[Interface\AddOns\WowCompanion_Nav\Art\]]
local LOOK = "Head-1"
local SIDE = 56   -- units: the arrow's texture
local HERE = 11.6 -- yards

local frame = CreateFrame("Frame", "WowCompanionNavArrow", UIParent)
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
label:SetJustifyH("CENTER")

local aim -- { cont, north, west, map, label }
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
		local info = C_Map.GetMapInfo(aim.map)
		say(info and info.name or "")
		return
	end
	local dn, dw = aim.north - north, aim.west - west
	local yards = math.sqrt(dn * dn + dw * dw)
	if yards <= HERE then
		needle:Hide()
		say("Here")
		return
	end
	needle:Show()
	needle:SetRotation(math.atan2(dw, dn) - facing)
	say(("%d yd"):format(yards))
end)

local function release()
	aim = nil
	frame:Hide()
	return true
end

WC.Provide("nav", "WowCompanion_Nav", {
	aim = function(map, x, y, text)
		local ok, cont, pos = pcall(C_Map.GetWorldPosFromMapPos, map, CreateVector2D(x / 100, y / 100))
		if not (ok and cont and pos) then return nil end
		local north, west = pos:GetXY()
		aim = { cont = cont, north = north, west = west, map = map }
		label:SetText(text or "")
		shown = nil
		frame:Show()
		return true
	end,
	release = release,
}, { addon = "WowCompanion_Nav", rank = 20 })
