-- Counts from 1,587 chunks of play on 2026-12-16. Spread each kind's
-- cumulative total over three ticks per chunk, with kills before loot.
debug.counter(false)
local H, M = Harvest, Harvest.Model
local tick = debug.getregistry().dispatch.tick
local steps, population, zones = 3, 1399, 36
local duration = 1587 * steps
local rates = {life=16461, edge=180961, soft=152153, at=74859, unit=45408,
    craft=33151, speed=10423, kill=2936, loot=5731}
local maps = {}
for id = 1, 3000 do
    local info = C_Map.GetMapInfo(id)
    local w,h = C_Map.GetMapWorldSize(id)
    if info and info.mapType == 3 and w > 0 and h > 0 then maps[#maps+1] = id end
    if #maps == zones then break end
end
assert(#maps == zones)
local rng, serial, sample, x, y = 1, 0, 0, 500, 500
local zone, map, group, survey, lives, killed
local function rand(n)
    rng = rng * 48271 % 2147483647
    return rng % n
end
local function where()
    x = math.min(990, math.max(10, x + rand(21) - 10))
    y = math.min(990, math.max(10, y + rand(21) - 10))
    return map, x + rand(1000)/1000, y + rand(1000)/1000
end
local function ms() return math.floor(GetTime() * 1000) end
local write = {}
function write.life()
    serial = serial + 1
    local count = 1 + math.floor((population-zone)/#maps)
    local id = 200000 + zone + #maps * ((group*3 + #lives) % count)
    local guid = ("Creature-0-1-%d-1-%d-%010X"):format(map, id, serial)
    lives[#lives+1] = {life=serial, npc=id, guid=guid}
    H.Write({kind="life", life=serial, npc=id, guid=guid})
end
function write.edge()
    local l, m, x, y = lives[rand(#lives)+1], where()
    H.Write({ kind = "edge", edge = rand(2) == 0 and "in" or "out", npc = l.npc, life = l.life, near = rand(40),
        dead = false, loading = false, map = m, x = x, y = y, ms = ms(), alpha = 1, range = {}, tap = false,
        combat = false, target = false, threat = -1, speed = 0, runspeed = 8, mine = false })
end
function write.unit()
    local l, m, x, y = lives[rand(#lives)+1], where()
    H.Write({ kind = "unit", via = "plate", npc = l.npc, level = 1 + rand(60), class = "normal", reaction = 2 + rand(4),
        map = m, x = x, y = y, dead = false, attack = false, near = rand(40), tap = false, them = 5, sex = 2, pvp = false,
        uclass = 1, behind = false, ctype = 7, related = false, combat = false, target = false, threat = -1, life = l.life })
end
function write.soft()
    local l, m, x, y = lives[rand(#lives)+1], where()
    H.Write({ kind = "soft", soft = "interact", src = "npc", id = l.npc, life = l.life, map = m, x = x, y = y,
        facing = rand(6283) / 1000, arc = 1, reach = 20, near = rand(40), combat = false, target = false, threat = -1 })
end
function write.at()
    local m, x, y = where()
    sample = sample + 1
    local rows = {}
    for i = 1, 3 do
        local l = lives[i]
        rows[i] = { life = l.life, npc = l.npc, dead = false, combat = false, tap = false, threat = -1, near = rand(40),
            range = {}, mine = false, speed = 0, runspeed = 8 }
    end
    local rec = { kind = "at", map = m, x = x, y = y, z = rand(1000) / 10, ze = 0.5, art = m, ms = ms(), sample = sample,
        mounted = false, eligible = true, loading = false, restricted = false, complete = true, missing = 0, rows = rows }
    H.PlateSettings(rec)
    if survey then
        -- Revisit the same survey points with all plates visible. The number
        -- of visits grows, but the covered cells and species stay fixed.
        rec.x, rec.y = 200 + 50 * survey, 500
        rec.nameplateShowAll, rec.nameplateShowEnemies, rec.nameplateShowFriendlyNpcs = "1", "1", "1"
        rec.nameplateShowEnemyMinus, rec.nameplateShowOffscreen = "1", "1"
        survey = nil
    end
    H.Write(rec)
end
function write.craft()
    local m, x, y = where()
    H.Write({ kind = "craft", spell = 2000 + rand(114), color = "grey", line = 164, rank = 1 + rand(300), map = m, x = x, y = y })
end
function write.speed()
    H.Write({ kind = "speed", run = 7, swim = 4.72, mounted = false, ghost = false })
end
function write.kill()
    local l, m, x, y = lives[1], where()
    assert(M.Kill(H.Session(), l.guid, GetServerTime(), { npc = l.npc, group = 0, map = m, x = x, y = y, ms = ms() }))
    killed = l
end
function write.loot(i)
    local l, m, x, y = killed or lives[i+1], where()
    killed = nil
    local repeats = M.Window(H.Session(), GetServerTime(), 0, { { window = "kill", src = "npc", id = l.npc, guid = l.guid, group = 0,
        map = m, x = x, y = y, copper = rand(500), items = { [10000 + rand(400)] = 1 } } })
    assert(repeats == 0)
end
local order = {"life","edge","soft","at","unit","craft","speed","kill","loot"}
local function advance(step)
    if step > 1 then
        tick(900/steps)
        while H.HeightBusy() do tick(1/60) end
    end
    local chunk = math.floor((step-1)/steps)
    zone = chunk % #maps + 1
    map = maps[zone]
    group = math.floor(chunk/#maps) % math.ceil(population/#maps/3)
    if (step-1)%steps == 0 then survey = group end
    lives = {}
    for _,kind in ipairs(order) do
        local rate = rates[kind]
        local due = math.floor(rate*step/duration) - math.floor(rate*(step-1)/duration)
        for i = 1, due do write[kind](i) end
    end
end
local recorded = 0
function Record(chunks)
    for step = recorded+1, chunks*steps do advance(step) end
    recorded = chunks*steps
    return math.floor(rates.kill * recorded / duration)
end
