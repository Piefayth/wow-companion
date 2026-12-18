-- Read the top-level prototype's constant count from this VM's Lua 5.1 chunk.
local function constants(src)
    local bytes=string.dump(assert(loadstring(src)))
    local endian,int,size,instruction=bytes:byte(7,10)
    assert(endian==1)
    local pos=13
    local function read(n)
        local v=0
        for i=n-1,0,-1 do v=v*256+bytes:byte(pos+i) end
        pos=pos+n
        return v
    end
    local source=read(size)
    pos=pos+source+2*int+4
    local code=read(int)
    pos=pos+code*instruction
    return read(int)
end
assert(constants([[return { ["a"]="hello", ["b"]="hello", [1]=42, [2]=42, -- "ignored" 999
}]])==6)
local function literal(v)
    if type(v)=="string" then return ("%q"):format(v) end
    if type(v)=="number" then return ("%.17g"):format(v) end
    if type(v)=="table" then
        local t={}
        for k,x in pairs(v) do t[#t+1]="["..literal(k).."]="..literal(x) end
        return "{"..table.concat(t,",").."}"
    end
    assert(type(v)=="boolean",type(v))
    return tostring(v)
end
local files={}
for i=1,C_AddOns.GetNumAddOns() do
    local name=C_AddOns.GetAddOnInfo(i)
    if C_AddOns.IsAddOnLoaded(name) then
        local lines={}
        for _,key in ipairs({"SavedVariables","SavedVariablesPerCharacter"}) do
            for var in (C_AddOns.GetAddOnMetadata(name,key) or ""):gmatch("[^,%s]+") do
                if _G[var]~=nil then lines[#lines+1]=var.."="..literal(_G[var]) end
            end
        end
        if #lines>0 then
            local src=table.concat(lines,"\n")
            assert(constants(src)<262143,name)
            files[name]=C_EncodingUtil.EncodeBase64(src)
        end
    end
end
assert(next(files))
return files
