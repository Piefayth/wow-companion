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
local e, data = C_EncodingUtil, "8170\t20\t1400\n14047\t5\t400\n"
local bytes = e.EncodeBase64(e.CompressString(data, Enum.CompressionMethod.Zlib))
local co = coroutine.create(M.CatalogueBlock)
local ok, rows = coroutine.resume(co,h,bytes,0)
assert(ok and not rows)
ok,rows = coroutine.resume(co,0)
assert(ok and not rows)
ok,rows = coroutine.resume(co,0)
assert(ok and rows[1].id==8170 and rows[2].low==400)
WowCompanionMarketDB.scans = {{house=h,taken=time(),items={[8170]="20,28000,3;",[14047]="5,2000,3;"}}}
local doors = X.front.items()
untilDone(function() return not X.Building() end)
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
