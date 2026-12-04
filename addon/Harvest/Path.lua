-- The ground walked: an "at" record (uiMapID, and the place in thousandths of the map) each time
-- the player has moved more than 0.5% of the map from the last one, and at every change of map;
-- "as" says when it was on a taxi or as a ghost; area the game's area IDs at the place (H.Areas);
-- art the map's art ID (C_Map.GetMapArtID: a phased version of a map draws other
-- art); z the height: the ground's under the player where its walking map gives one (zby
-- "ground", no ze), else a fix's with its error ze when one could be taken (Height.lua: the record
-- waits the fix's few frames; zby none). So a height is
-- read only on the move, and as often as the place is: at most 0.5% of a map (about 25 yd on
-- the largest zones) apart, under a nameplate's 45 yd reach. Each record counts in the chunk's
-- counts as "path.ground" (the ground's height), "path.free" (a fix started) or "path.<why not>" (H.Height's why: "path.fight",
-- "path.dungeonnav"...), so the journal says how much of the path could have a height. What a cell of the map is, the
-- pipeline decides from the path.
local H = Harvest

local PERIOD = 0.5 -- seconds between looks
local MOVED = 5    -- thousandths of the map

local map, x, y -- the last record's
local fixing    -- a record waits for its height
local function look()
	if fixing then return end
	local m, px, py = H.Place()
	if not m then return end
	if m == map and (not px or (x and (px - x) ^ 2 + (py - y) ^ 2 <= MOVED ^ 2)) then return end
	map, x, y = m, px, py
	local rec = { kind = "at", map = m, x = px, y = py, as = UnitOnTaxi("player") and "taxi" or UnitIsGhost("player") and "ghost" or nil,
		area = H.Areas(m, px, py), art = H.Read("path.art", C_Map.GetMapArtID(m)) }
	local gz, need = H.GroundHeight()
	if gz then
		rec.z, rec.zby = math.floor(gz * 10 + 0.5) / 10, "ground"
		H.Count("height.ground")
		H.Count("path.ground")
		return H.Write(rec)
	end
	H.Count("height.borrow." .. need)
	local why
	fixing, why = H.Height(function(z, ze)
		fixing = nil
		rec.z, rec.ze = z and math.floor(z * 10 + 0.5) / 10, ze and math.floor(ze * 100 + 0.5) / 100
		H.Write(rec)
	end)
	H.Count("path." .. (fixing and "free" or why))
	if not fixing then H.Write(rec) end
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
