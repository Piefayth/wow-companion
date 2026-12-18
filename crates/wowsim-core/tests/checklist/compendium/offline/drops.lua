local E=C_EncodingUtil
local function payload(key)
    local text=assert(TOC[key],key)
    local n=text:match("^~(%d+)~$")
    if n then
        local parts={}
        for i=1,tonumber(n) do parts[i]=assert(TOC[key.."-"..i]) end
        text=table.concat(parts)
    end
    return E.DecodeBase64(text)
end

-- The item's own drop list is field 2, either inline or stored separately.
local items=CompendiumBaseline.item
local checked={}
for _,id in ipairs(E.DeserializeCBOR(E.DecompressString(payload("X-Item-IDS"),1))) do
    if items[id] then
        local key="X-Item-"..id.."-"
        local row=E.DeserializeCBOR(payload(key.."S"))
        local list=row[2]
        if (row.p or 0)%4>=2 then list=E.DeserializeCBOR(payload(key.."2")) end
        local mobs={}
        for _,npc in ipairs(list or {}) do mobs[npc]=true end
        local last,scale=0,1
        for ch in items[id]:match("^[^\t]*"):gmatch(".") do
            local x=ch:byte()-63
            last=last+(x%32)*scale
            if x<32 then
                assert(mobs[last], id.." has unexpected drop source "..last)
                scale=1
            else
                scale=scale*32
            end
        end
        assert(scale==1,id)
        checked[id]=true
    end
end
for id,text in pairs(items) do assert(checked[id] or text:sub(1,1)=="\t",id) end
