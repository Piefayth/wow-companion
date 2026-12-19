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

function GridCells(chunks)
    local K = HarvestChecklist.Checkpoint
    local maps, species, visits, cells = 0, 0, 0, {}
    for key, row in pairs(HarvestChecklistDB.later.places) do
        if row.exposure then
            local grid = K.Decode("exposure", key, row.exposure).value
            assert(next(grid.E) and grid.open and not grid.Y)
            maps, visits = maps+1, visits+grid.cursor
            local n = 0
            for _, line in pairs(grid.E) do for _ in pairs(line) do n=n+1 end end
            cells[key] = n
        end
        if row.passes then
            local delta = K.Decode("passes", key, row.passes).value
            assert(next(delta.Y) and not delta.E and not delta.open, key)
            species = species+1
        end
    end
    assert(maps == 36 and species == 1399 and visits == chunks, ("%d maps, %d species, %d visits"):format(maps,species,visits))
    return cells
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
