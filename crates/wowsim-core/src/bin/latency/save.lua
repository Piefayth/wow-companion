local names = ...
local out, n = {}, 0
local function put(s) n = n + 1 out[n] = s end
local function key(k)
    if type(k) == "string" then return ("[%q]"):format(k) end
    return ("[%.17g]"):format(k)
end
local function value(v)
    local t = type(v)
    if t == "string" then put(("%q"):format(v))
    elseif t == "number" then put(("%.17g"):format(v))
    elseif t == "boolean" then put(tostring(v))
    elseif t == "table" then
        put("{\n")
        for k, x in pairs(v) do
            local kt, xt = type(k), type(x)
            if (kt == "string" or kt == "number") and (xt == "string" or xt == "number" or xt == "boolean" or xt == "table") then
                put(key(k)) put(" = ") value(x) put(",\n")
            end
        end
        put("}")
    else put("nil") end
end
for _, name in ipairs(names) do
    put(name) put(" = ") value(_G[name]) put("\n")
end
return table.concat(out)
