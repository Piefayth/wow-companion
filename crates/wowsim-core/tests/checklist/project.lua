local function project(...)
local C,pack,reference=HarvestChecklist,...
local B,X,cl=C.Book,C.BookIndex,C.Claims
local out={byMap={},byQuest={},services={},professions={},tokens={},members={},items={}}
local function post(index,key,addr)
    local row=index[key] or {}
    index[key],row[addr]=row,true
end
local function words(text,addr)
    for _,word in ipairs(C.Find.Words(text)) do post(out.tokens,word,addr) end
end
for _,kind in ipairs({"npc","object","quest"}) do
    local rows=pack[kind] or kind=="npc" and pack.mob or {}
    for id,row in pairs(rows) do
        local addr=kind:sub(1,1)..id
        if not pack.mob then words(row:match("^[^\t]+"),addr) end
        if kind~="quest" then
            local function maps(t)
                for m in pairs(t or {}) do post(out.byMap,m,addr) end
            end
            if reference then
                local b=(kind=="npc" and cl.BaselineNpc or cl.BaselineObject)(id)
                maps(b.points)
                if kind=="npc" then
                    words(b.title,addr)
                    for key,label in pairs(X.serviceHints(B.blank(id),b)) do
                        post(out.services,key,addr)
                        words(label,addr)
                    end
                end
            else
                local raw=(kind=="npc" and cl.Npc or cl.Object)(id)
                -- A skinning-only report can add map evidence to a member
                -- established by a different addon or the personal journal.
                if raw.drops then maps(raw.drops.cells); maps(raw.drops.maps) end
                if cl.Present(raw) then
                    local e=B.blank(kind=="npc" and id or nil,kind=="object" and id or nil)
                    e.unseen,e.claims=true,raw
                    post(out.members,kind,addr)
                    maps(raw.points); maps(raw.near); maps(raw.died)
                    for q in pairs(raw.offers) do post(out.byQuest,q,addr) end
                    for q in pairs(raw.takes) do post(out.byQuest,q,addr) end
                    words(raw.title,addr)
                    for _,label in ipairs(X.serviceWords(e)) do words(label,addr) end
                    if B.Holds(e,"trainer") then
                        post(out.services,"trainer",addr)
                        for line in pairs(X.professionsOf(e)) do post(out.professions,line,addr) end
                    end
                    for _,p in ipairs(X.PICKS) do
                        if not p.sells and X.answers(e,p)~="no" then
                            post(out.services,p.key,addr)
                        end
                    end
                end
            end
        end
    end
end
for id in pairs(pack.item or {}) do
    if reference or cl.ItemSeen(id) then post(out.items,1,"i"..id) end
end
return out
end
function reindex(name)
    local pack=_G[name]
    local env=setmetatable({[name]=pack,HarvestChecklist={},WC={Style={QUEST={}},Kept=function() return {} end,Perf={Wrap=function(_,fn) return fn end}}},{__index=_G})
    local function module(key)
        return setfenv(assert(loadstring(PROJECT[key],"@"..key)),env)()
    end
    if name=="CompendiumEGLink" then pack.reverse=module("Claims").BuildReverse(pack) end
    env.HarvestChecklist={Places={},NpcTitle=function(_,c) return c and c.title end,Sources={
        EGLink=function() return rawget(env,"CompendiumEGLink") end,Baseline=function() return rawget(env,"CompendiumBaseline") end,
        DropTables=function() return rawget(env,"CompendiumDropTables") end,Professions=function() return {} end}}
    for _,key in ipairs({"Book","Claims","Find","BookFormat","BookIndex"}) do module(key) end
    local out=setfenv(project,env)(pack,name=="CompendiumBaseline")
    for field,index in pairs(out) do
        local tokens={}
        for key,ids in pairs(index) do
            local row={}
            for id in pairs(ids) do row[#row+1]=id end
            table.sort(row)
            index[key]=table.concat(row)
            if field=="tokens" then tokens[#tokens+1]=key.."\t"..index[key] end
        end
        if field=="tokens" then table.sort(tokens) out.tokens=tokens end
    end
    pack.index=out
end
