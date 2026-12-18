-- References in generated declarations can cross files or point into the same table.
-- Evaluate them after registration, including arithmetic on named enum constants.
local engine=...
local enums,constants=engine.extra_enums,engine.extra_constants
local function resolve(v)
    if type(v)=="table" then return v.read() end
    return v
end
local expr={}
local function defer(fn) return setmetatable({read=fn},expr) end
function expr.__add(a,b) return defer(function() return resolve(a)+resolve(b) end) end
function expr.__sub(a,b) return defer(function() return resolve(a)-resolve(b) end) end
function expr.__mul(a,b) return defer(function() return resolve(a)*resolve(b) end) end
local function namespace(dst)
    return setmetatable({}, {__index=function(_,name)
        return setmetatable({}, {__index=function(_,field)
            return defer(function()
                return resolve(dst[name][field])
            end)
        end})
    end})
end
Enum,Constants=namespace(enums),namespace(constants)
APIDocumentation={}
local types={}
function APIDocumentation:AddDocumentationTable(doc)
    for _,t in ipairs(doc.Tables or {}) do
        if t.Type=="Enumeration" then
            local values=enums[t.Name] or {}
            enums[t.Name]=values
            for _,v in ipairs(t.Fields or {}) do values[v.Name]=v.EnumValue end
            if t.NumValues then
                enums[t.Name.."Meta"]={MinValue=t.MinValue,MaxValue=t.MaxValue,NumValues=t.NumValues}
            end
        elseif t.Type=="Constants" then
            local values=constants[t.Name] or {}
            constants[t.Name]=values
            for _,v in ipairs(t.Values or {}) do
                if v.Value~=nil then values[v.Name]=v.Value end
                if type(v.Value)=="string" then types[#types+1]={values,v} end
            end
        end
    end
end
function Documentation()
    for _,t in ipairs(types) do
        local values,v=t[1],t[2]
        if enums[v.Type] then values[v.Name]=assert(enums[v.Type][v.Value],v.Value) end
    end
    for _,values in pairs(constants) do
        for k,v in pairs(values) do values[k]=resolve(v) end
    end
    return {enums=enums,constants=constants,le_globals=engine.le_globals}
end
FontColors={}
for _,c in ipairs(engine.ui_colors) do FontColors[c[1]]={c[2],c[3],c[4],c[5]} end
