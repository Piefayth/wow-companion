local frames = {}
FRAMES_ = frames
STAGE_TIME = 0
function CreateFrame()
	local f = { scripts = {}, shown = true }
	function f:SetScript(k, fn) self.scripts[k] = fn frames[self] = true end
	function f:RegisterEvent() end
	function f:UnregisterAllEvents() end
	function f:Show() self.shown = true end
	function f:Hide() self.shown = false end
	return f
end
function RUN(untilFrame)
	for _ = 1, 10000 do
		STAGE_TIME = STAGE_TIME + 0.01
		local any = false
		for f in pairs(frames) do
			local fn = f.scripts.OnUpdate
			if fn and f.shown then any = true fn(f, 0.01) end
		end
		if not any or (untilFrame and untilFrame()) then return end
	end
end
WC = { Problem = function(text) error(text, 0) end, Saved = function(_, global) _G[global] = _G[global] or {} end }
GetTime = function() return STAGE_TIME end
InCombatLockdown = function() return false end
GetServerTime = function() return NOW end
geterrorhandler = function() return error end
CreateVector2D = function(x, y) return { x = x, y = y } end
C_CVar = { GetCVar = function(k) return k == "nameplateMaxDistance" and "45" or "1" end }
C_Map = { GetMapWorldSize = function() return 600, 600 end, GetMapInfo = function(map) return { mapID = map, mapType = 3 } end,
	GetWorldPosFromMapPos = function() return 1, { x = 5000, y = 5000 } end,
	GetMapInfoAtPosition = function(map) return { mapID = map } end }
local takers = {}
Harvest.On = function(fn) takers[#takers + 1] = fn end
Harvest.Chunks = function() return HarvestDB and HarvestDB.seq or 0, HarvestDB and HarvestDB.chunks, HarvestDB and HarvestDB.install end
Harvest.Covered = function(cut, root)
	local saved = HarvestChecklistDB.checkpoint
	assert(saved.cut == cut and saved.root == root)
end
Harvest.CharacterID = function() return HarvestCharacterDB and HarvestCharacterDB.id or "?" end
local headTime
function LIVE(rec, written)
	if rec.kind == "session" then headTime = rec.time end
	local line = Harvest.Model.Line(rec, rec.kind == "session" and 0 or GetServerTime() - (headTime or GetServerTime()))
	for _, fn in ipairs(takers) do fn(rec, written ~= false, line) end
end
HarvestCharacterDB={id="c1"}
HarvestDB={seq=0,chunks={}}
NOW=1000
function chunk(events,cut)
    local start,lines
    for i=1,cut do
        local t,r=unpack(events[i])
        if r.kind=="session" then
            if lines then HarvestDB.chunks[#HarvestDB.chunks+1]=table.concat(lines,"\n") end
            start,lines=t,{}
        end
        lines[#lines+1]=Harvest.Model.Line(r,t-start)
    end
    if lines then HarvestDB.chunks[#HarvestDB.chunks+1]=table.concat(lines,"\n") end
    HarvestDB.seq=#HarvestDB.chunks
end
GetBuildInfo = function() return "1.60.1", "71309", "Dec 1 2026", 16001 end
