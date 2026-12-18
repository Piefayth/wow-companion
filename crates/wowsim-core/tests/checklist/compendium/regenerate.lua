local pack=_G[PACK_NAME]
local saved=pack.index
reindex(PACK_NAME)
local index=pack.index
pack.index=saved
local function quote(v)
    return '"'..v:gsub('["\\%z\1-\31]',function(c) return ("\\%03d"):format(c:byte()) end)..'"'
end
local function literal(t,list)
    local keys,parts={},{}
    for k in pairs(t) do keys[#keys+1]=k end
    table.sort(keys)
    for _,k in ipairs(keys) do
        local v=t[k]
        local name=type(k)=="string" and k or "["..k.."]"
        parts[#parts+1]=(list and "" or name.."=")..(type(v)=="table" and literal(v,k=="tokens") or quote(v))
    end
    return "{"..table.concat(parts,",").."}"
end
return PACK_NAME..".index="..literal(index).."\n"
