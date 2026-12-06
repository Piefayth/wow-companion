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
--   nav.aim(map, x, y, label) -> true | nil    x, y the 0-100 map coordinates players quote
--   nav.release() -> true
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
		say(aim.where)
		return
	end
	local dn, dw = aim.north - north, aim.west - west
	needle:Show()
	needle:SetRotation(math.atan2(dw, dn) - facing)
	say(("%d yd"):format(math.sqrt(dn * dn + dw * dw)))
end)

local function release()
	aim = nil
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
		label:SetText(text or "")
		shown = nil
		frame:Show()
		return true
	end,
	release = release,
}, { addon = "WowCompanion_Nav", rank = 20 })
