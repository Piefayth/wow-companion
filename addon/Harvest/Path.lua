-- The ground walked: an "at" record (uiMapID, and the place in thousandths of the
-- map) each time the player has moved more than 0.5% of the map from the last one,
-- and at every change of map; "as" says when it was on a taxi or as a ghost. What
-- a cell of the map is, the pipeline decides from the path.
local H = Harvest

local PERIOD = 0.5 -- seconds between looks
local MOVED = 5    -- thousandths of the map

local map, x, y -- the last record's
local function look()
	local m, px, py = H.Place()
	if not m then return end
	if m == map and (not px or (x and (px - x) ^ 2 + (py - y) ^ 2 <= MOVED ^ 2)) then return end
	map, x, y = m, px, py
	H.Write({ kind = "at", map = m, x = px, y = py, as = UnitOnTaxi("player") and "taxi" or UnitIsGhost("player") and "ghost" or nil })
end

local wait = 0
local frame = CreateFrame("Frame")
frame:SetScript("OnUpdate", function(self, elapsed)
	wait = wait + elapsed
	if wait < PERIOD or not H.model then return end
	wait = 0
	local ok, err = pcall(look)
	if not ok then
		-- once, not twice a second
		self:SetScript("OnUpdate", nil)
		error(err, 0)
	end
end)
