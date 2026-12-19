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
    assert(cut == n and cp.format == 22 and cp.cut == n and cp.root == m.roots[n])
    assert(not next(chunks) and next(m.roots) == n and not next(m.roots, n))
    assert((HarvestChecklist.ReadRestored() or 0) == restored)
    assert(HarvestChecklist.Journal("book").npcs[9].kills == kills)
end

function JournalProgress()
    local r = assert(HarvestChecklist.LoadLog.read)
    assert(not (r.error or r.missing or r.kept and r.kept.error))
    if not r.ended then return r.work end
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
