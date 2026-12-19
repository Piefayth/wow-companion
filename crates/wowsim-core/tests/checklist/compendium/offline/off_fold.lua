local b=C.Book
local book=b.Facts()
C.OnRecord(function(r,t,who) b.Add(book,r,t,who) end,b.RECORD_KINDS)
C.Read() RUN() NOW=2 RUN()
local function state() return CANON({C.Facts(),C.Whole(7),book}) end
local before=state()
local records={
    {kind="session",schema=SCHEMA,time=5000,start="login",character="c1",instance="none",nameplateShowFriendlyNpcs="1",
        nameplateShowEnemies="1",nameplateShowEnemyMinus="1",nameplateShowAll="1",nameplateShowOffscreen="1",nameplateMaxDistance="45"},
    {kind="at",map=7,x=500,y=500},
    {kind="unit",via="target",npc=3100,level=12,near=3,map=7,x=500,y=500,tap=false,combat=false,target=false,threat=-1},
    {kind="kill",k=1,npc=3100,group=0,map=7,x=500,y=500}
}
for _,written in ipairs({false,true}) do
    for i,r in ipairs(records) do NOW=4999+i LIVE(r,written) end
    NOW=5010 RUN()
    assert((state()~=before)==written)
end
