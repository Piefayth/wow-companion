-- Every host supplies TOCs, files and event dispatch: the reload harness, and WoWSim booted or headless.
local specs, files, event = ...
local A, names, loaded, loading = C_AddOns, {}, {}, {}
for name, spec in pairs(specs) do
    names[#names+1] = name
    local meta = {}
    for k, v in pairs(spec.meta) do meta[k:lower()] = v end
    spec.meta = meta
    local lod = (meta.loadondemand or ""):lower()
    spec.lazy = lod == "1" or lod == "true" or lod == "yes"
    if spec.enabled == nil then spec.enabled = meta.defaultstate ~= "disabled" end
end
table.sort(names, function(a,b) return a:lower() < b:lower() end)

-- Each request gets its own traversal. A rejected root contributes no dependencies.
-- A required edge requests its target even when that target is load-on-demand.
local function resolve(root, demand)
    local seen = {}
    local function visit(name)
        if seen[name] == true then return end
        if seen[name] == false or loading[name] then return "DEP_CIRCULAR", name end
        if not loaded[name] then
            local spec = specs[name]
            local prefix = name == root and "" or "DEP_"
            if not spec then return prefix.."MISSING", name end
            if not spec.enabled then return prefix.."DISABLED", name end
            if name == root and spec.lazy and not demand then return "DEMAND_LOADED", name end
            seen[name] = false
            for _, dep in ipairs(spec.requires) do
                local why, bad = visit(dep)
                if why then return why, bad end
            end
        end
        seen[name] = true
    end
    local why, bad = visit(root)
    if why then return nil, why, bad end
    return seen
end

-- Optional edges only order accepted members. Defer an optional member if
-- placing it here would put it ahead of a requirement.
local function ordered(wanted, roots)
    local active, order = {}, {}
    local function visit(name)
        if not wanted[name] then return true end
        if active[name] then return false end
        active[name] = true
        for _, dep in ipairs(specs[name].requires) do
            if not visit(dep) then active[name] = nil return false end
        end
        for _, dep in ipairs(specs[name].optional) do visit(dep) end
        active[name], wanted[name] = nil, nil
        order[#order+1] = name
        return true
    end
    for _, name in ipairs(roots) do visit(name) end
    return order
end

local function execute(name)
    if loaded[name] then return end
    loading[name] = true
    local ok, err = pcall(files, name)
    loading[name] = nil
    if not ok then error(err, 0) end
    loaded[name] = true
    event("ADDON_LOADED", name)
end

local function specOf(n) return specs[names[n] or n] end
function A.GetNumAddOns() return #names end
function A.GetAddOnInfo(i)
    local name = names[i] or i
    local spec = specs[name]
    if spec then
        local ok, why = A.IsAddOnLoadable(name)
        return name, spec.meta.title or name, spec.meta.notes or "", ok, why, "INSECURE", false
    end
end
function A.GetAddOnMetadata(n,k)
    local spec = specOf(n)
    return spec and spec.meta[k:lower()]
end
function A.DoesAddOnExist(n) return specOf(n) ~= nil end
function A.GetAddOnDependencies(n)
    local spec = specOf(n)
    if spec then return unpack(spec.requires) end
end
function A.GetAddOnOptionalDependencies(n)
    local spec = specOf(n)
    if spec then return unpack(spec.optional) end
end
function A.IsAddOnDefaultEnabled(n)
    local spec = specOf(n)
    return spec ~= nil and spec.meta.defaultstate ~= "disabled"
end
function A.GetAddOnEnableState(n)
    local spec = specOf(n)
    return spec and spec.enabled and 2 or 0
end
function A.IsAddOnLoadOnDemand(n)
    local spec = specOf(n)
    return spec and spec.lazy or false
end
function A.DisableAddOn(n)
    local spec = specOf(n)
    if spec then spec.enabled = false end
end
function A.EnableAddOn(n)
    local spec = specOf(n)
    if spec then spec.enabled = true end
end
function A.DisableAllAddOns() for _, spec in pairs(specs) do spec.enabled = false end end
function A.EnableAllAddOns() for _, spec in pairs(specs) do spec.enabled = true end end
A.ResetAddOns, A.ResetDisabledAddOns = A.EnableAllAddOns, A.EnableAllAddOns
function A.IsAddOnLoaded(n)
    local name = names[n] or n
    return not not (loaded[name] or loading[name]), not not loaded[name]
end
function A.IsAddOnLoadable(n, _, demand)
    local wanted, why = resolve(names[n] or n, demand)
    return wanted ~= nil, why
end
function A.LoadAddOn(n)
    local name = names[n] or n
    local wanted, why = resolve(name, true)
    if not wanted then return false, why end
    for _, member in ipairs(ordered(wanted, {name})) do execute(member) end
    return true
end

-- Hosts can reject a broken boot graph before advancing the first step.
return function(roots, demand)
    local wanted, problem = {}, nil
    for _, root in ipairs(roots) do
        local members, why, bad = resolve(root, demand)
        if members then
            for name in pairs(members) do wanted[name] = true end
        elseif why ~= "DISABLED" and why ~= "DEP_DISABLED" and why ~= "DEMAND_LOADED" and not problem then
            problem = root.." requires "..bad.." ("..why..")"
        end
    end
    local order, i = ordered(wanted, names), 0
    return function()
        i = i + 1
        local name = order[i]
        if name then execute(name) end
        return name
    end, problem
end
