local game, frame = {}, getmetatable(UIParent)
for k in pairs(_G) do game[k] = true end
local nodes, tables, parents, keys, starts, fields = {}, {}, {}, {}, {}, {}
local function trim(array, count)
    for i = count + 1, #array do array[i] = nil end
end
local refreshed = setmetatable({}, {__mode = "k"})
local function source(fn)
    return (debug.getinfo(fn, "S").source:gsub("\\", "/"):gsub("^@Interface/AddOns/", "@"))
end
return function(file)
    for _, t in ipairs(tables) do nodes[t] = nil end
    local roots, count, n = {}, 0, 0
    local function add(t, parent, key)
        if nodes[t] or t == _G or (frame and getmetatable(t) == frame) then return end
        count = count + 1
        nodes[t], tables[count], parents[count], keys[count] = count, t, parent, key
    end
    for k, t in pairs(_G) do
        if not game[k] and type(t) == "table" then
            roots[k] = t
            add(t, _G, k)
        end
    end
    -- Store edges contiguously. A populated journal can publish millions of small tables.
    local i = 1
    while i <= count do
        local t = tables[i]
        starts[i] = n + 1
        for k, v in pairs(t) do
            fields[n+1], fields[n+2] = k, v
            n = n + 2
            if type(v) == "table" then add(v, t, k) end
        end
        i = i + 1
    end
    starts[count+1] = n + 1
    trim(tables, count)
    trim(parents, count)
    trim(keys, count)
    trim(fields, n)
    local function path(t, k)
        local node = nodes[t]
        local name = type(k) == "table" and "<table key>" or tostring(k)
        return node and (path(parents[node], keys[node]) .. "." .. name) or name
    end
    return function()
        -- Resolve object keys through their published bindings too: a module re-registers
        -- under its name and its new object is the key in the bus's listener table.
        local current = {}
        local function locate(t)
            local node = nodes[t]
            if not node then return t end
            if current[node] ~= nil then return current[node] end
            current[node] = false
            local p = locate(parents[node])
            local k = keys[node]
            local v = type(p) == "table" and (rawget(p, k) or (nodes[k] and rawget(p, locate(k))))
            current[node] = type(v) == "table" and v or false
            return current[node]
        end
        local comparing = {}
        local function matches(was, now)
            if rawequal(was, now) then return true end
            if nodes[was] then return type(now) == "table" and rawequal(locate(was), now) end
            if type(was) == "function" and type(now) == "function" then
                if source(was) == "@" .. file and source(now) == "@" .. file then
                    refreshed[was] = now
                    return true
                end
                if refreshed[was] == now then return true end
                -- A factory (e.g. a timing wrapper) can make this file's callback. Its
                -- code and every captured value must still match, including the callback.
                if debug.getinfo(was, "S").what == "C" or debug.getinfo(now, "S").what == "C"
                    or string.dump(was) ~= string.dump(now) then return false end
                if comparing[was] then return comparing[was] == now end
                comparing[was] = now
                local i, equal, changed = 1, true, false
                while equal do
                    local name, old = debug.getupvalue(was, i)
                    if not name then break end
                    local _, new = debug.getupvalue(now, i)
                    equal = matches(old, new)
                    changed = changed or not rawequal(old, new)
                    i = i + 1
                end
                comparing[was] = nil
                return equal and changed
            end
            return false
        end
        local lost = {}
        local function field(t, k, v, now)
            if not matches(v, now) then lost[#lost+1] = {t, k, v} end
        end
        for k, t in pairs(roots) do field(_G, k, t, rawget(_G, k)) end
        for node = 1, count do
            local t = tables[node]
            local now = locate(t)
            if now then
                for i = starts[node], starts[node+1]-1, 2 do
                    local k, v = fields[i], fields[i+1]
                    local value = rawget(now, k)
                    if value == nil and nodes[k] then value = rawget(now, locate(k)) end
                    if not rawequal(v, value) then field(t, k, v, value) end
                end
            end
        end
        -- Only reconsider differences caused by the file itself. A module's Enable runs
        -- on the next frame, and unrelated work done during those frames is not a loss.
        return function()
            current = {}
            local first
            for _, loss in ipairs(lost) do
                local t, k, v = unpack(loss)
                local p = locate(t)
                local value
                if p then
                    value = rawget(p, k)
                    if value == nil and nodes[k] then value = rawget(p, locate(k)) end
                end
                if not matches(v, value) then
                    local name = path(t, k)
                    if not first or name < first then first = name end
                end
            end
            return first
        end
    end
end
