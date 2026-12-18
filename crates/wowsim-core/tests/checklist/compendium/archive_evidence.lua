local d=HarvestDB
d.manifest={cut=0,bytes=0,roots={}}
for i=1,d.seq do
    local s=d.chunks[i]
    Harvest.Model.Commit(d.manifest,i,#s,Harvest.Model.Digest(s))
end
d.chunks[1]=nil
local I, R = C.BookItemModel, C.BookRecipeModel
WowCompanionItems.data="\n"
for i=1,15 do
    local id=424240+i
    WowCompanionItems.data=WowCompanionItems.data..id.."\tWitness "..id.."\t\t\t0\n"
end
WowCompanionItems.baked="shared"
WowCompanionItems.evidence="\n1\tOther\tobserved:eglink-use=Used by a player\n"
local tally={type="fish",item=424241,map=7,object=444,drops=1,of=97,denominator="windows"}
WC.LootData.ItemSamples=function(id) return id==424241 and {tally} or {} end
-- The first read or the scan before releasing the journal must hash each archived payload once.
assert(HarvestArchiveDB.blocks["book.items"][424241], "missing archived fish")
local digest,hashed=C.Sources.Digest,{}
C.Sources.Digest=function(text,sum,pause)
    local result=digest(text,sum,pause)
    if sum then hashed[result]=(hashed[result] or 0)+1 end
    return result
end
C.Read()
finish()
assert(C.LoadLog.read.restoredFrom=="archive" and C.ReadRestored()==1)
local q={}
X.search("Witness",q)
local function settle()
    S.wake()
    untilDone(function() return S.known() and X.namesDone and X.indexIdle() and not q.job end)
    assert(not C.LoadLog.jobError,C.LoadLog.jobError)
end
settle()
assert(X.ix.entries["recipe:19049"] and X.knownBy(19049)=="you")
local function check(id,kind,t)
    assert(q.hits["item:"..id] and S.itemSeen(id),id)
    local ways
    untilDone(function() ways=I.itemWays(id) return ways and not ways.localPending end)
    assert(not select(2,R.itemWayShort(id)),id)
    assert(I.getItSection(id,ways).rows[1].note~=I.NO_WAY,id)
    local how=I.howSections(id)[1].rows
    assert(#how==1 and how[1].note:find("2 Jan"),how[1].note)
    local rec=PROVIDED.compendium.thing("item",id)
    assert(not rec.pending and #rec.sources==1 and rec.sources[1].type==kind and rec.sources[1].at==t,id)
    return rec.sources[1]
end
local kinds={"fish","inside","open","vendor","reward","made","variant"}
for i,kind in ipairs(kinds) do
    local r=check(424240+i,kind,100000+i)
    if i==1 then assert(r.drops==1 and r.of==97 and r.object==444 and not tally.at) end
    if i==5 then assert(r.quest==448 and r.choice) end
end
check(424248,"made",100001)
C.Sources.Digest=digest
local function checked(address,blob)
    local hash=tonumber(blob:match("^(%d+):"))
    assert(hashed[hash]==1,address.." hashed "..(hashed[hash] or 0).." times")
    hashed[hash]=nil
end
checked("head",HarvestArchiveDB.head)
for name,blocks in pairs(HarvestArchiveDB.blocks) do
    for key,blob in pairs(blocks) do checked(name..":"..key,blob) end
end
C.journal.fold({kind="vendor",npc=447,rows={}},100010)
assert(not check(424244,"vendor",100004).offer)
for i,r in ipairs({
    {kind="loot",window="fish",src="object",id=444,map=7,items={[424249]=1}},
    {kind="container",id=445,items={[424250]=1}},
    {kind="loot",window="open",src="object",id=446,items={[424251]=1}},
    {kind="vendor",npc=447,rows={{item=424252,price=100}}},
    {kind="handin",quest=448,rewards={[424253]=1}},
    {kind="made",item=424254,quantity=2},
    {kind="variant",item=424255,suffix=3},
}) do C.journal.fold(r,100010+i) end
C.journal.fold({kind="craft",spell=18244},100020)
settle()
assert(X.ix.entries["recipe:18244"] and not X.knownBy(18244))
for i,kind in ipairs(kinds) do check(424248+i,kind,100010+i) end
