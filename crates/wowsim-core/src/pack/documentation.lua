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
local types,docs={},{}
function APIDocumentation:AddDocumentationTable(doc)
    docs[#docs+1]=doc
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
-- Keep the declaration owner. Two widgets can have identically named methods
-- with different secret argument policies (e.g. Slider and StatusBar).
function SecretRules()
    local rules={functions={},methods={},events={},predicates={},structures={},
        kinds=enums.AddOnRestrictionType,states=enums.AddOnRestrictionState}
    local function field(f)
        if f.NeverSecret then return false end
        if f.InnerType then return {array=f.InnerType} end
        return f.Type
    end
    local function aspects(list)
        if not list then return end
        local keys={}
        for i,key in ipairs(list) do keys[i]=resolve(key) end
        return keys
    end
    local function add(dst,name,f)
        local r={args=f.SecretArguments,always=f.SecretReturns or f.SecretPayloads,never=f.ReturnsNeverSecret,
            writes=aspects(f.SecretArgumentsAddAspect),reads=aspects(f.SecretReturnsForAspect)}
        for key,v in pairs(f) do
            if v==true and (key:match("^SecretWhen") or key:match("^SecretIn") or key:match("^SecretOn")) then
                rules.predicates[key]=true
                r.when=r.when or {}
                r.when[#r.when+1]=key
            end
        end
        for i,arg in ipairs(f.Arguments or {}) do
            if arg.NeverSecret then
                r.public=r.public or {}
                r.public[#r.public+1]=i
            end
            if arg.Type=="LuaValueReference" then r.references=true end
        end
        local values=f.Returns or f.Payload or {}
        local classify=r.always or r.when or r.reads
        for _,v in ipairs(values) do classify=classify or v.NeverSecret end
        if classify then
            r.results={}
            for i,v in ipairs(values) do r.results[i]=field(v) end
        end
        if next(r) or f.Name:match("^Should.*BeSecret$") then dst[name]=r end
    end
    for _,doc in ipairs(docs) do
        for _,f in ipairs(doc.Functions or {}) do
            if doc.Type=="ScriptObject" then
                local methods=rules.methods
                methods[f.Name]=methods[f.Name] or {}
                add(methods[f.Name],doc.Name,f)
            else
                local owner=f.Namespace or doc.Namespace or ""
                rules.functions[owner]=rules.functions[owner] or {}
                add(rules.functions[owner],f.Name,f)
            end
        end
        for _,e in ipairs(doc.Events or {}) do add(rules.events,e.LiteralName,e) end
        for _,t in ipairs(doc.Tables or {}) do
            if t.Type=="Structure" then
                local fields={}
                for _,v in ipairs(t.Fields or {}) do fields[v.Name]=field(v) end
                rules.structures[t.Name]=fields
            end
        end
    end
    return rules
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
