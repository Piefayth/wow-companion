local F=C.Find
local fields={"name","title","service","ware","lesson","drop","gave","quest","zone"}
local rank={name=1,title=2,service=3,ware=4,lesson=4,drop=4,gave=4,quest=5,zone=6}
local vocab={"Linen","Cloth","Light","Leather","lin","Grunt","Grunts","Mok'Nathal","Mok","Thrall","bank","Banker",
    "Stable","Master","Orgrimmar","Durotar","Ogre","Og","Silk","silken","Zul'jin","Braseroé"}
local function words(t)
    local a={}
    for w in t:lower():gmatch("[0-9a-z\128-\255']+") do a[#a+1]=w end
    return a
end
local function prefix(w,n)
    local at=1
    for _=1,n do
        at=at+1
        while w:byte(at) and w:byte(at)>=128 and w:byte(at)<192 do at=at+1 end
    end
    return w:sub(1,at-1)
end
local function sample(pool,n)
    local a,b={unpack(pool)},{}
    for i=1,n do local j=draw(#a) b[i]=a[j] a[j]=a[#a] a[#a]=nil end
    return b
end
local function expected(q,texts)
    local qs,hit,whole=words(q),{},{}
    local best,score=nil,0
    for _,v in ipairs(texts) do
        local n=0
        for i,p in ipairs(qs) do
            local found=false
            for _,w in ipairs(v.ws) do
                if w:sub(1,#p)==p then found=true hit[i]=true end
                if w==p then whole[i]=true end
            end
            if found then n=n+1 end
        end
        local r=rank[v.field]
        if n>0 and (not best or r<best.best or r==best.best and n>score) then
            best={best=r,field=v.field,why=v.text,exact=table.concat(v.ws," ")==table.concat(qs," "),whole=0}
            score=n
        end
    end
    for i=1,#qs do
        if not hit[i] then return end
        if whole[i] then best.whole=best.whole+1 end
    end
    return best
end
local function order(h)
    return {h.best,-h.whole,h.exact and 0 or 1,h.dist and 0 or h.away and 1 or 2,h.dist or 0,h.away or "",h.name,h.key}
end
for run=1,100 do
    local ix,fresh,live=F.New(),F.New(),{}
    local count=draw(1,12)
    for _=1,draw(1,40) do
        local key="npc:"..draw(0,count-1)
        if draw()<.2 then F.Remove(ix,key) live[key]=nil
        else
            local data={}
            for _,field in ipairs(sample(fields,draw(0,4))) do
                data[field]={}
                for i=1,draw(1,2) do data[field][i]=table.concat(sample(vocab,draw(1,3))," ") end
            end
            F.Set(ix,key,data)
            live[key]=data
        end
    end
    local sorted,seen,texts,queries={},{},{},{}
    for key,data in pairs(live) do
        F.Set(fresh,key,data)
        texts[key]={}
        for _,f in ipairs(fields) do
            for _,t in ipairs(data[f] or {}) do
                local ws=words(t)
                texts[key][#texts[key]+1]={field=f,text=t,ws=ws}
                for _,w in ipairs(ws) do
                    if not seen[w] then sorted[#sorted+1]=w seen[w]=true end
                    queries[#queries+1]={key,w}
                    queries[#queries+1]={key,prefix(w,draw(1,select(2,w:gsub("[^\128-\191]",""))))}
                end
            end
        end
    end
    table.sort(sorted)
    equal(ix.sorted,sorted)
    equal(ix.words,fresh.words)
    equal(ix.sorted,fresh.sorted)
    for k,e in pairs(ix.entries) do equal(e.has,fresh.entries[k].has) end
    for k in pairs(fresh.entries) do assert(ix.entries[k]) end
    local function got(q)
        local hits={}
        for _,h in ipairs(F.Query(ix,q) or {}) do hits[h.key]={best=h.best,field=h.field,why=h.why,whole=h.whole,exact=h.exact} end
        return hits
    end
    for i=1,math.min(60,#queries) do assert(got(queries[i][2])[queries[i][1]]) end
    for _=1,25 do
        local a,want={},{}
        for i=1,draw(1,3) do a[i]=prefix(vocab[draw(#vocab)]:lower(),draw(1,4)) end
        local q=table.concat(a," ")
        if draw()<.2 then q=q:upper().." " end
        for k,t in pairs(texts) do want[k]=expected(q,t) end
        equal(got(q),want,q)
    end
    equal(got("  "),{})
    local hits={}
    for i=1,draw(2,12) do
        local h={key="k"..i,best=draw(1,3),whole=draw(0,2),exact=draw()<.3,name=pick("Grunt","Thrall","Ogre")}
        local where=draw()
        if where<.5 then h.dist=pick(0,5.5,40,40) elseif where<.8 then h.away=pick("Durotar","Orgrimmar","Barrens") end
        hits[i]=h
    end
    table.sort(hits,F.Before)
    for i=2,#hits do
        local a,b=order(hits[i-1]),order(hits[i])
        for j=1,#a do if a[j]~=b[j] then assert(a[j]<b[j]) break end end
    end
end
