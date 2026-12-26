local T, p, runner = WC.Travel, Player, Made[#Made]
local org = T.Data.nodes[23]
Maps[3001] = { cont=1, north0=330, west0=-4700, name="coast" }
p.cont, p.north, p.west, p.speed, p.z = 1, org.x+30, org.y+20, 0, 30.9
ARROW_FRAME.IsVisible = ARROW_FRAME.IsShown
ARROW_FRAME.GetEffectiveAlpha = function(self) return self.alpha end
PROVIDED.aim(3001, 0, 0, "coast", {z=17})
local a; for i=1,60 do local k,v=debug.getupvalue(WC.Arrow.Display,i);if k=="aim" then a=v;break end end
for i=1,1200 do
    if runner:IsShown() then runner:OnUpdate(1/60) end
    ARROW_FRAME:OnUpdate(1/60)
    if a.way and a.way.hx then break end
end
assert(a.way and a.way.hx and #a.way.path >= 12, a.way and #a.way.path)
local leg11 = a.way.path[11]
-- (the player on leg 11, the corner: a vertex of the way's corridor polygons, at the height there of the one
-- the path leaves it by, the corridor's polygon holding the point a hundredth of a yard on toward leg 12; put
-- there, its ground read by the arrow's own load)
local x, y, z = leg11.x, leg11.y
do
    local CS, CH, hold, nx = 1600 / 3 / 1024, .25, {}, a.way.path[12]
    local d = math.sqrt((nx.x - x) ^ 2 + (nx.y - y) ^ 2)
    local ox, oy = x + (nx.x - x) * .01 / d, y + (nx.y - y) * .01 / d
    while not T.Load(1, x, y, hold) do end
    for _, cell in ipairs(a.way.walk.corridor.cells) do
        local A, q = hold[4096 + math.floor(cell[1] / 65536)], cell[1] % 65536
        if A and T.Mesh.holds(A, q, (oy - A.y0) / CS, (ox - A.x0) / CS) then
            z = T.Mesh.heightAt(A, q, (y - A.y0) / CS, (x - A.x0) / CS) * CH
            break
        end
    end
end
assert(z, "leg 11 off its own corridor")
p.north, p.west, p.speed, p.z = x, y, 7, z
-- (put there, not walked: no polygon kept from where it stood, whose height a walk would carry)
a.way.k, a.stand.at = 11, nil
local function frame()
    if runner:IsShown() then runner:OnUpdate(1/60) end
    ARROW_FRAME:OnUpdate(1/60)
end
local function read(limit)
    for i = 1, limit do
        frame()
        if a.stand.at and a.stand.why ~= "unread" then return i end
        assert(a.footing or a.search or a.continue, "no place on the way and nothing queued: " .. tostring(a.stand.why))
    end
end
assert(read(600), "the arrow never read the ground at leg 11")
-- the reads of others (sixteen ADTs: the Compendium's walks, the live Silithus case of 2026-12-10) push out the
-- ground under the player when the arrow keeps none (a.held, its last load's): the arrow reads it again
local d = T.WalkMaps(1)
local function churn()
    local key, got = T.TileAt(leg11.x, leg11.y), 0
    for k = key - 200, key + 200 do
        if got == 16 then break end
        if k ~= key and math.abs(k % 64 - key % 64) > 1 then
            local A repeat A = T.Mesh.adt(1, d, k, {}, true) until A ~= nil
            if A then got = got + 1 end
        end
    end
    collectgarbage()
end
a.held = nil
churn()
assert(not T.Locate(1, p.north, p.west, p.z), "sixteen reads did not let the ground go")
assert(read(600), "the ground let go was never read again")
churn()
assert(T.Locate(1, p.north, p.west, p.z), "the ground the arrow read was let go")
-- (the way's own ground read again too, before frames are measured: the reads are a job's, not a frame's)
for i = 1, 600 do if not a.footing then break end frame() end
assert(not a.footing, "the way's ground never read again")
-- (put there, the way's corridor cannot be followed from where it was planned: planned again from leg 11, as a
-- teleport is; the frames measured are the warm way's from there)
for i = 1, 1200 do
    if a.way and a.way.hx and not (a.search or a.continue or a.replan or a.footing or a.paint) then break end
    frame()
end
assert(a.way and a.way.hx and not a.replan, ("never followed from leg 11: %s, %s, at p%s off %s"):format(
    tostring(a.none), tostring(a.stand.why), tostring(a.stand.at and a.stand.at.p), tostring(a.stand.at and a.stand.at.gap)))
collectgarbage()
local mem0 = collectgarbage("count")
local blank = 0
for i=1,40 do
    frame()
    if not select(3, WC.Arrow.Display()) then blank = blank + 1 end
    -- walking where the needle points, at the height of the path's next point
    local _, n, w = WC.Arrow.At()
    if n then
        local dn, dw = n - p.north, w - p.west
        local d = math.sqrt(dn * dn + dw * dw)
        if d > 0 then p.north, p.west = p.north + math.min(d, 7/60) * dn / d, p.west + math.min(d, 7/60) * dw / d end
    end
end
collectgarbage()
local memDelta = collectgarbage("count") - mem0
assert(blank <= 2, "Durotar leg 11 blanked for " .. blank .. " frames")
assert(memDelta < 500, "Durotar leg 11 allocated " .. memDelta .. " KB")
PROVIDED.release()
