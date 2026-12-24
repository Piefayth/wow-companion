C = HarvestChecklist
S = C.BookStore
function untilDone(done)
    for n=1,10000 do
        if done() then return n end
        TICK(1/60,true)
        clean()
    end
    error("work never finished")
end
untilDone(function() return C.Ready() and HarvestChecklistDB.checkpoint and S.mapsReady() end)

do
local I = WC.Inflate
local raw = ("Rugged Leather, Runecloth\n"):rep(32)
local task = I.Start(C_EncodingUtil.CompressString(raw,Enum.CompressionMethod.Zlib),#raw)
local clock, t = debugprofilestop, 0
function debugprofilestop() t=t+1 return t end
local status, body = I.Step(task,1)
assert(status=="pending")
while status=="pending" do
    status, body = I.Step(task,t+2)
    assert(t<100000)
end
debugprofilestop = clock
assert(status=="done" and body==raw,body)
local h, M, X = WC.Market.Home(), WC.Market, WC.AuctionBuying
-- A scan's catalogue is worked out once and saved for it. After a reload it is entered as it stands:
-- the same answers, and no item's history read again.
local taken = time()
local items = {[8170]="20,28000,3;10,9000,3,7;",[14047]="5,2000,3;",[2318]="4,0,2;",[4234]="1,900,3;2,1000,3;"}
WowCompanionMarketDB.history = {[h]={times={taken-7200,taken-3600,taken},items={
    [8170]=("%d,1500,,0,0,0;%d,1450,1500:3,7,9,3600;%d,900,,0,30,0"):format(taken-7200,taken-3600,taken),
    [4234]=("%d,800,,0,0,0;%d,900,800:1,3,3,3600"):format(taken-7200,taken-3600)}}}
WowCompanionMarketAPI = nil
local function own(raw) return {id=h.."@"..taken,house=h,taken=taken,items=raw} end
local function built(scan)
    WowCompanionMarketDB.scans = {scan}
    X.Reading()
    untilDone(function() return not X.Building() and X.cat.scan==scan end)
    local out = {}
    for _,id in ipairs(X.cat.orders.name) do
        local it = X.cat.items[id]
        out[#out+1] = table.concat({id,it.name,it.up,tostring(it.low),tostring(it.normal),tostring(it.perDay),tostring(it.level)},"|")
    end
    for _,o in ipairs(WC.AuctionBuy.Orders) do out[#out+1] = o[1]..":"..table.concat(X.cat.orders[o[1]],",") end
    return table.concat(out,"\n")
end
local evidence, asked = M.Evidence, 0
M.Evidence = function(...) asked=asked+1 return evidence(...) end
local first = built(own(items))
assert(asked==4 and X.cat.items[8170].normal and X.cat.items[8170].perDay, first)
local made = WowCompanionMarketDB.catalogues[h]
assert(made.scan==h.."@"..taken and made.own==taken)
local raw = {} for id,v in pairs(items) do raw[id]=v end
local again = built(own(raw))
assert(asked==4 and again==first, again)
-- an item the game names otherwise since moves to its new place in every order, the rest stand
local name = C_Item.GetItemInfo
local cached = C_Item.IsItemDataCachedByID
C_Item.IsItemDataCachedByID = function(id) return id==4234 or cached(id) end
C_Item.GetItemInfo = function(id) if id==4234 then return "Zz Hide",nil,1,1,60 end return name(id) end
built(own(items))
local orders = X.cat.orders
assert(asked==4 and orders.name[4]==4234 and orders.needs[4]==4234 and #orders.sold==4)
for _,o in ipairs(WC.AuctionBuy.Orders) do
    local ids = orders[o[1]]
    for i=2,#ids do assert(o[2](X.cat.items[ids[i-1]],X.cat.items[ids[i]]),o[1]) end
end
-- a name that comes while the orders are sorted leaves every order whole (a sort of 200 takes several slices)
local K, many = WC.Kept("AuctionBuying"), {}
for id=1,200 do many[id]="1,"..id..",3;" end
C_Item.IsItemDataCachedByID = function() return true end
for shift=0,9 do
    local first = "A"
    C_Item.GetItemInfo = function(id) return id==1 and first or ("M%03d"):format(id*77%200),nil,1,1,1 end
    WowCompanionMarketDB.catalogues = nil
    WowCompanionMarketDB.scans = {own(many)}
    X.Reading()
    untilDone(function() return K.sorting and K.sorting.c==K.nxt end)
    for _=1,shift do TICK(1/60,true) end
    assert(K.sorting and K.sorting.c==K.nxt)
    first = "Zz"
    WC.Send("ITEM_ARRIVED",{[1]=true})
    untilDone(function() return not X.Building() and not K.sorting and not next(K.arrived) end)
    assert(X.cat.items[1].name=="Zz" and #X.cat.orders.name==200)
    for _,o in ipairs(WC.AuctionBuy.Orders) do
        local ids = X.cat.orders[o[1]]
        for i=2,#ids do assert(o[2](X.cat.items[ids[i-1]],X.cat.items[ids[i]]),o[1].." after "..shift.." frames") end
    end
end
C_Item.GetItemInfo, C_Item.IsItemDataCachedByID = name, cached
WowCompanionMarketDB.catalogues = nil
built(own(items))
-- a catalogue made for another scan, or before a later read of the game's, is not this one's
assert(M.Catalogue(h,own(items)) and not M.Catalogue(h,{id=h.."@1",house=h,taken=1,items=items}))
WowCompanionMarketDB.history[h].times[4] = taken+60
assert(not M.Catalogue(h,own(items)))
WowCompanionMarketDB.history[h].times[4] = nil
M.Evidence = evidence
local doors = X.front.items()
X.cat.items[8170].perDay = 1
local sold
for _,d in ipairs(doors) do if d.key=="sold" then sold=d.dest.place end end
local prepare, calls = WC.Row.Prepare, 0
WC.Row.Prepare = function(rows,stop)
    calls=calls+1
    return prepare(rows,calls==1 and 0 or stop)
end
assert(#sold.items()==0)
untilDone(function() return #sold.items()>0 end)
assert(sold.items()[1].id==8170 and calls>=2)
WC.Row.Prepare = prepare
end
