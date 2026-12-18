local legend = WC.Style.Legend(U.page,0,0)
local held = {{"PAD1","Hold to open",true}}
assert(legend:Set(held,1)==0)
assert(legend:Set(held,300)>0)
assert(legend:Set({},300)==0)
local house = WC.Market.Home()
local db = WowCompanionMarketDB
db.scans = {{house=house,taken=time(),items={[8170]="20,28000,3;"}}}
db.history = {[house]={times={time()},items={[8170]=""}}}
WowCompanionLootDB.session = {at=time(),k=1,g={kill={n=1,c=80,i={[8170]={n=1,q=2}}}}}
WC.LootData.Changed()
C.journal.fold({kind="vendor",npc=15174,rows={{item=17020},{item=117}}},time())
C.journal.fold({kind="trainer",npc=3407,type=C.BookFormat.TRAINER.pet,filtered=false,rows={}},time())
local giver = assert(S.entry("npc",15176))
giver.offers[8318] = {[C.BookFormat.me()]="offer"}
pages = {P.home(), P.list("zone",1451,"Silithus"), P.list("zone",1454,"Orgrimmar"),
    P.list("nearby",nil,"Nearby"), P.list("zones",nil,"Zones"),
    P.list("services",nil,"Services"), P.list("dungeons",nil,"Dungeons"),
    P.list("recipes",nil,"Professions"), P.list("recipes",171,"Alchemy"),
    P.list("todo",nil,"To do"), P.list("recording",nil,"Recording"),
    P.list("haul",nil,"Haul"), P.list("market",nil,"Market"),
    P.list("browse",nil,"Browse"), P.list("session",nil,"Session"), P.spells(),
    P.thing("item:8170"), P.thing("npc:15174"), P.thing("quest:8318"),
    P.thing("recipe:2329"), P.spell(2329)}
for _,p in ipairs(X.PICKS) do pages[#pages+1] = P.list("pick",p.key,p.name) end
local map = P.map(W.BookNav:Top())
map.map = 1451
pages[#pages+1] = map
C.journal.tx.restored = true
-- Expire every slice, including catalogue publication before the next paint.
local function drain(slot)
    local n = 0
    local fmt = C.BookFormat
    while S.jobs[slot] do
        local readerObj = W.BookReader()
        local wants, reader, awaited = fmt.wants, S.reader(), readerObj.awaited
        local done = WC.Step(S.jobs[slot],0)
        assert(S.reader() == reader, "reader leaked "..slot)
        if not done then
            assert(fmt.wants == wants, "suspended reader leaked "..slot)
            assert(readerObj.awaited == awaited, "suspended dependencies leaked")
        end
        n = n+1
        assert(n < 50000, slot)
    end
    return n
end
resumes = 0
function inspect(page)
    local readerObj = W.BookReader()
    local slot = "model:"..tostring(readerObj)
    for i=1,600 do
        resumes = resumes + drain(slot)
        local q = readerObj.spell
        if q then drain(q.slot) end
        resumes = resumes + drain("Compendium paint")
        local pending = U.model.pendingModel
        for _,row in ipairs(R.items()) do if row.key == "pending" then pending = true end end
        if not pending then break end
        TICK(1/60,true)
        assert(i<600,"stuck on "..page.id)
    end
    assert(W.BookNav:Top().place.id == page.id, page.id)
    assert(U.page:IsVisible() and not U.model.pendingModel, page.id)
    local function preview(b)
        b:GetScript("OnEnter")(b)
        R.rowTip(b)
        if b.stop then
            local stop = b.stop
            R.choose(stop)
            assert(R.selected() == stop)
            b = assert(R.painted()[stop])
            W.BookPreview.draw()
            if WC.Mouse() then
                b:GetScript("OnMouseDown")(b,"RightButton")
                b:GetScript("OnClick")(b,"RightButton")
            else
                U.showMore(b,U.padMenu())
            end
        end
        b:GetScript("OnLeave")(b)
    end
    if page.kind == "map" then
        U.drawShown()
        U.showMore(W.BookMap.frame(),U.more())
        assert(W.BookMap.frame():IsVisible())
        return 0
    end
    local targets = {}
    for _,b in ipairs(R.pool()) do
        if b:IsVisible() and b.entry then targets[#targets+1] = b.entry end
    end
    local function visit(it)
        for _,b in ipairs(R.pool()) do
            if b:IsVisible() and b.entry == it then return preview(b) end
        end
        error(("lost row %s on %s, index %d, scroll %s, same list %s"):format(
            it.key, page.id, it.index, R.scroll(), tostring(it.entries == R.items())))
    end
    local top=R.scroll()
    for _,it in ipairs(targets) do R.setScroll(top) visit(it) end
    if page.kind=="home" then
        R.layAll()
        local items, slotOf = R.items(), R.slotOf()
        for stop,i in ipairs(R.stops()) do
            if items[i].tile then
                R.setScroll(slotOf[stop].top)
                visit(items[i])
            end
        end
    end
    return #targets
end

for _,mouse in ipairs({false,true}) do
    Mode(mouse)
    assert(WC.Mouse()==mouse)
    local count=0
    for _,page in ipairs(pages) do
        WC.Companion.Open("compendium",page)
        local n=inspect(page)
        count=count+n
        assert(page.kind=="map" or n>0,page.id)
        clean()
    end
    assert(count>#pages)
end
assert(resumes>0)
