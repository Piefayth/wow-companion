local T = WC.Travel
local x,y = 1753.78555322, -4317.38351367
local hold = {}
while not T.Load(1,x,y,hold) do end
local dataset = T.Dataset(1)
local function locate(x,y,z,p,was,ze)
    local at,why = T.Locate(1,x,y,z,was,ze)
    assert(at and at.p == p, (at and at.p or tostring(why)) .. " expected " .. p)
    return at
end
-- the floor at a height, located afresh: the shop's (6), its middle deck (16.35), the roof (46.22)
local function floorAt(x,y,z)
    while not T.Load(1,x,y,hold) do end
    return assert(T.Locate(1,x,y,z)).p
end
local LOW, MID, ROOF = floorAt(x,y,6), floorAt(x,y,16.35), floorAt(x,y,46.22)
assert(LOW ~= MID and MID ~= ROOF and LOW ~= ROOF, LOW .. " " .. MID .. " " .. ROOF)
-- starts around the shop, each on a floor there at its height (wc-nav floors, 2026-12-16), and the auction house's
local starts = {{x+30,y,-10.82},{x,y-30,-8},{x-30,y,29.14},{x,y+30,7.5},
                {1670.7000732422,-4436.8999023438,19.25}}
