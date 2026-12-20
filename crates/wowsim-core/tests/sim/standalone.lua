-- A full boot identifies globals. On a standalone boot, check missing reads
-- against the reading addon's declared dependencies.
local A, owners = C_AddOns, ...
local defined, missing = {}, {}
local function watch(t, prefix)
    setmetatable(t, {
        __newindex = function(self, k, v)
            rawset(self, k, v)
            if type(k) ~= "string" then return end
            local name = prefix .. k
            missing[name] = nil
            local site = debug.getinfo(2, "S")
            if site then defined[name] = defined[name] or site.source:match("^@([^/]+)/") end
            if name == "WC" then watch(v, "WC.") end
        end,
        __index = function(_, k)
            if not owners or type(k) ~= "string" then return end
            local name = prefix .. k
            local owner = owners[name]
            if not owner or A.DoesAddOnExist(owner) then return end
            local site = debug.getinfo(2, "Sl")
            local reader = site and site.source:match("^@([^/]+)/")
            if not reader or not A.DoesAddOnExist(reader) then return end
            for _, deps in ipairs({A.GetAddOnDependencies, A.GetAddOnOptionalDependencies}) do
                for _, dep in ipairs({deps(reader)}) do if dep == owner then return end end
            end
            missing[name] = ("%s:%d reads %s from %s"):format(site.source, site.currentline, name, owner)
        end,
    })
end
function CheckReads()
    local _, problem = next(missing)
    assert(not problem, problem)
end

local serial, sample = 0, 0
local function zoneMaps(count)
    local maps = {}
    for id = 1, 3000 do
        local info = C_Map.GetMapInfo(id)
        local w, h = C_Map.GetMapWorldSize(id)
        if info and info.mapType == 3 and w > 0 and h > 0 then maps[#maps + 1] = id end
        if #maps == count then break end
    end
    assert(#maps == count, "expected " .. count .. " zone maps")
    return maps
end

-- Record one synchronous pass per map at fixed coordinates with `species` NPCs
-- per map. Switching maps between records breaks the pass epoch cleanly.
function RecordPass(mapCount, species, withKills)
    local H, M = Harvest, Harvest.Model
    local maps, kills = zoneMaps(mapCount), 0
    local function ms() return math.floor(GetTime() * 1000) end
    for zi, map in ipairs(maps) do
        local rows, lives = {}, {}
        for j = 1, species do
            serial = serial + 1
            local npc = 200000 + zi * 10 + j
            local guid = ("Creature-0-1-%d-1-%d-%010X"):format(map, npc, serial)
            lives[j] = { life = serial, npc = npc, guid = guid }
            H.Write({ kind = "life", life = serial, npc = npc, guid = guid })
            rows[j] = {
                life = serial, npc = npc, dead = false, combat = false, tap = false,
                threat = -1, near = 10, range = {}, mine = false, speed = 0, runspeed = 8,
            }
        end
        sample = sample + 1
        local rec = {
            kind = "at", map = map, x = 500, y = 500, z = 10, ze = 0.5, art = map,
            ms = ms(), sample = sample, mounted = false, eligible = true, loading = false,
            restricted = false, complete = true, missing = 0, rows = rows,
        }
        H.PlateSettings(rec)
        rec.nameplateMaxDistance = "45"
        rec.nameplateShowAll, rec.nameplateShowEnemies, rec.nameplateShowFriendlyNpcs = "1", "1", "1"
        rec.nameplateShowEnemyMinus, rec.nameplateShowOffscreen = "1", "1"
        H.Write(rec)
        if withKills then
            local l = lives[1]
            assert(M.Kill(H.Session(), l.guid, GetServerTime(), {
                npc = l.npc, group = 0, map = map, x = 500, y = 500, ms = ms(),
            }))
            local repeats = M.Window(H.Session(), GetServerTime(), 0, { {
                window = "kill", src = "npc", id = l.npc, guid = l.guid, group = 0,
                map = map, x = 500, y = 500, copper = 100, items = { [10001] = 1 },
            } })
            assert(repeats == 0)
            kills = kills + 1
        end
    end
    return kills
end

function RecordChunks(chunks, mapCount, species, withKills)
    local tick = debug.getregistry().dispatch.tick
    local kills = 0
    for c = 1, chunks do
        if c > 1 then
            tick(900)
            while Harvest.HeightBusy() do tick(1 / 60) end
        end
        kills = kills + RecordPass(mapCount, species, withKills)
    end
    return kills
end

function CheckJournal(n, restored, kills)
    local cut, chunks, _, m = Harvest.Chunks()
    local cp = HarvestChecklistDB.checkpoint
    assert(cut == n and cp.format == HarvestChecklist.Checkpoint.FORMAT and cp.cut == n and cp.root == m.roots[n])
    assert(not next(chunks) and next(m.roots) == n and not next(m.roots, n))
    assert((HarvestChecklist.ReadRestored() or 0) == restored)
    local C, total = HarvestChecklist, 0
    for _, row in C.Checkpoint.Each(C.Journal("book").npcs) do total = total + (row.kills or 0) end
    assert(total == kills, total.." kills, expected "..kills)
end

-- Supply the shipped place index for the recorded population. Request each
-- map overlay so the logout file includes every species' matched passes.
function Survey()
    local C = HarvestChecklist
    local facts, jobs = C.Facts(), C.BookStore.jobs
    local pack = {schema=4, step=4, maps={}, entries={}}
    local entry = ENTRY("",0,0)
    local species = {}
    for map, n in C.Checkpoint.Each(facts.passCount) do
        local m = C.Map(map)
        pack.maps[map] = {nx=math.ceil(m.w/4), ny=math.ceil(m.h/4), exposure="", protocol="none"}
        species[map] = {}
        for i=1,n do
            for _, row in ipairs(C.Places.Pass(facts,map,i)) do
                local key = row.npc..":"..map
                species[map][row.npc], pack.entries[key] = key, entry
            end
        end
    end
    CompendiumPlaces = {shipped=pack}
    -- These jobs run to completion without a frame deadline.
    debug.counter(false)
    for map, npcs in pairs(species) do
        local exposure
        for id, key in pairs(npcs) do
            local e = {npc=id,maps={[map]=1}}
            C.BookLayers.resolveFused(e, map, "map")
            for _, slot in ipairs({"fused:"..key, "passes:"..key}) do
                while jobs[slot] do WC.Step(jobs[slot], math.huge) end
            end
            assert(not C.LoadLog.jobError, C.LoadLog.jobError)
            local grid = assert(C.BookLayers.peekFused(e,map)).E
            assert(not exposure or grid == exposure, key)
            exposure = grid
        end
    end
    debug.counter()
end

-- Snapshot encoded exposure (one per source:map, no Y) and passes (one per
-- npc:map, no E/open) from HarvestChecklistDB.later.places.
function GridSnapshot(wantMaps, wantSpecies, wantCursor)
    local K = HarvestChecklist.Checkpoint
    local exposures, passes = {}, {}
    local maps, species = 0, 0
    for key, row in pairs(HarvestChecklistDB.later.places) do
        if row.exposure then
            assert(key:match("^shipped:%d+$"), "exposure stored under non-source:map key " .. key)
            assert(not row.passes, "exposure key also holds passes: " .. key)
            local grid = K.Decode("exposure", key, row.exposure).value
            assert(next(grid.E) and grid.open and not grid.Y, key)
            assert(grid.cursor == wantCursor, ("%s cursor %s, expected %d"):format(key, tostring(grid.cursor), wantCursor))
            local cells = {}
            for j, line in pairs(grid.E) do
                for i, count in pairs(line) do cells[j .. ":" .. i] = count end
            end
            exposures[key] = cells
            maps = maps + 1
        end
        if row.passes then
            assert(key:match("^%d+:%d+$"), "passes stored under non-npc:map key " .. key)
            assert(not row.exposure, "passes key also holds exposure: " .. key)
            local delta = K.Decode("passes", key, row.passes).value
            assert(next(delta.Y) and not delta.E and not delta.open, key)
            assert(delta.cursor == wantCursor, ("%s cursor %s, expected %d"):format(key, tostring(delta.cursor), wantCursor))
            local cells = {}
            for j, line in pairs(delta.Y) do
                for i, count in pairs(line) do cells[j .. ":" .. i] = count end
            end
            passes[key] = cells
            species = species + 1
        end
    end
    assert(maps == wantMaps and species == wantSpecies,
        ("%d maps, %d species (expected %d, %d)"):format(maps, species, wantMaps, wantSpecies))
    return { exposures = exposures, passes = passes }
end

function WaitJournal()
    local tick = debug.getregistry().dispatch.tick
    local last, stall = nil, 0
    for _ = 1, 36000 do
        local r = assert(HarvestChecklist.LoadLog.read)
        assert(not (r.error or r.missing or r.kept and r.kept.error),
            r.error or HarvestChecklist.LoadLog.checkpointError or r.kept and r.kept.error or r.missing)
        if r.ended then return end
        if r.work == last then
            stall = stall + 1
            assert(stall < 60, "journal stalled")
        else
            last, stall = r.work, 0
        end
        tick(1/60)
    end
    error("journal did not finish within 36000 frames")
end

function Page()
    local w = WC.Window.Get()
    assert(w:IsShown() and w:GetAttribute("tab") == "Compendium")
    assert(not w.pages.Compendium.failed)
    return WowCompanionCompendium.BookNav:Top().place.id
end

function Standalone()
    local absent = {WowCompanion_Agent=true, WowCompanion_Link=true, WowCompanion_Mailbox=true, Harvest_Archive=true}
    local function available(name)
        if absent[name] or not A.DoesAddOnExist(name) then return false end
        for _, dep in ipairs({A.GetAddOnDependencies(name)}) do
            if not available(dep) then return false end
        end
        return true
    end
    local installed = {}
    local function variables(name, scope)
        local names = {}
        for var in (A.GetAddOnMetadata(name, scope) or ""):gmatch("[%w_]+") do
            names[#names+1] = var
        end
        return names
    end
    local function include(name)
        if installed[name] then return end
        assert(available(name), name)
        installed[name] = {
            account = variables(name, "SavedVariables"),
            character = variables(name, "SavedVariablesPerCharacter"),
            eager = not A.IsAddOnLoadOnDemand(name),
        }
        for _, dep in ipairs({A.GetAddOnDependencies(name)}) do include(dep) end
        for _, dep in ipairs({A.GetAddOnOptionalDependencies(name)}) do
            if A.GetAddOnMetadata(dep, "Group") == "WowCompanion" and available(dep) then
                include(dep)
            end
        end
    end
    include("WowCompanion_Compendium")
    assert(installed.Harvest and installed.Harvest_Checklist)
    assert(defined["WC.Companion"] == "WowCompanion_Agent")
    return {installed=installed, owners=defined}
end
watch(_G, "")
