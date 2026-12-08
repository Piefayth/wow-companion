-- First observed milestones of this UI run; never initiate work to obtain a timing.
-- First use includes time the player spent before asking. It isn't boot readiness.
WC = WC or {}
local clock = GetTimePreciseSec
local start, marks = clock(), {}
function WC.StartupMark(key, detail)
	if not marks[key] then marks[key] = { clock() - start, detail } end
end
-- Frame intervals, not addon charge: keep the whole world-entry to map/index cohort,
-- including its last frame. If only unavailable data remains, close and label this
-- cohort without reporting readiness or timing frames for the rest of the session.
local frames, late, long, stalled, worst, previous = 0, 0, 0, 0, 0
local cutoff
local function sample(self)
	local now = clock()
	local ms = (now - previous) * 1000
	previous, frames = now, frames + 1
	if ms > 1000/60 then late = late + 1 end
	if ms > 1000/30 then long = long + 1 end
	if ms > 50 then stalled = stalled + 1 end
	worst = math.max(worst, ms)
	if marks["Map/index awaiting zone data"] and not marks["Map and index warm"] then cutoff = "World to map/index waiting" end
	if cutoff or marks["Map and index warm"] then self:SetScript("OnUpdate", nil) end
end
local events = CreateFrame("Frame")
events:RegisterEvent("PLAYER_LOGIN")
events:RegisterEvent("PLAYER_ENTERING_WORLD")
events:RegisterEvent("ADDON_LOADED")
events:SetScript("OnEvent", function(self, event, name)
	if event == "ADDON_LOADED" and name ~= "WowCompanion" then return end
	WC.StartupMark(event)
	if event == "PLAYER_ENTERING_WORLD" and C_AddOns.IsAddOnLoaded("Harvest_Checklist") then
		previous = clock()
		self:SetScript("OnUpdate", sample)
	end
	self:UnregisterEvent(event)
end)
function WC.StartupText()
	local out = { ("Core first file @ %.3f; elapsed seconds, first observation only"):format(start) }
	for _, key in ipairs({ "ADDON_LOADED", "PLAYER_LOGIN", "PLAYER_ENTERING_WORLD", "Journal folded",
		"Pack claims ready", "Item and recipe index ready", "Map/index awaiting zone data", "Map and index warm", "Search answered", "Walk map complete", "Auction orders published",
		"Auction names settled", "Route requested", "Route direction displayed" }) do
		local m = marks[key]
		out[#out + 1] = key .. ": " .. (m and ("%.3f%s"):format(m[1], m[2] and (" | " .. m[2]) or "") or "not observed")
	end
	if previous then
		out[#out+1] = ("%s: %d frame intervals; over 16.7/33.3/50 ms: %d/%d/%d; worst %.1f ms"):format(cutoff or "World to map/index", frames, late, long, stalled, worst)
	end
	return table.concat(out, "\n")
end
