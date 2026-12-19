local WORK_INSTRUCTIONS = debug.instructions
local function span(prefix, n)
    local function sum(limit)
        local s = 0
        for i = 1, limit do s = s + i end
        return s
    end
    sum(prefix)
    local t = WORK_INSTRUCTIONS()
    sum(n)
    return WORK_INSTRUCTIONS() - t
end
local base = span(0,300)
for prefix=0,1023 do
    assert(span(prefix,300)==base)
    assert(span(prefix,500)==base+400)
end
local keys, byRef, byName = {}, {}, {}
for i = 1, 400 do keys[i] = {} end
for i = 1, 400 do byRef[keys[i]] = i; byName[tostring(keys[i])] = i end
local function until200(set)
    local n = 0
    for _, v in pairs(set) do n = n + 1 if v == 200 then return n end end
end
local t = WORK_INSTRUCTIONS()
local a, b = until200(byRef), until200(byName)
return a .. " " .. b .. " " .. (WORK_INSTRUCTIONS() - t) .. " " .. tostring(keys[1])
