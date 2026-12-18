local curX, curY = 1666.6, -4421.5
local trueZ = 20
Harvest.World = function() return 1, curX, curY end
Harvest.Anchors = { [1] = {
    23, 1600, -4400, 30,
    35, 1750, -4350, 10,
    64, 1500, -4600, 45,
    44, 1800, -4200, 5,
} }
local reads = 0
C_Navigation.GetDistance = function()
    reads = reads + 1
    local list = Harvest.Anchors[1]
    for i = 1, #list, 4 do
        if list[i] == PIN then
            return math.sqrt((curX - list[i+1])^2 + (curY - list[i+2])^2 + (trueZ - list[i+3])^2)
        end
    end
end
local navZ, navSample
assert(Harvest.Height(function(z, _, s) navZ, navSample = z, s end))
assert(reads == 0, "the new pin has no range until the next frame")
for _ = 1, 6 do
    NOW = NOW + 0.016
    curX = curX + 0.22
    local frame = Harvest.Frame("Height")
    if frame:IsShown() then frame:GetScript("OnUpdate")() end
end
assert(reads == 4, "read each tracked pin once")
assert(navZ and math.abs(navZ - trueZ) < 0.05,
    "moving nav height failed: " .. tostring(navZ) .. " reason=" .. tostring(navSample and navSample.reason))
assert(navSample and navSample.reason == nil and navSample.x > 1666.6, "moving nav sample must carry final moving x")

-- Journal height fix (rec ~= nil) must still abort on movement
local jReason
local rec = { kind = "at", x = 500, y = 500 }
assert(Harvest.Height(function(_, _, s) jReason = s.reason end, rec))
NOW = NOW + 0.016
curX = curX + 0.5
Harvest.Frame("Height"):GetScript("OnUpdate")()
assert(jReason == "moved", "journal rec height must still abort on move, got " .. tostring(jReason))
