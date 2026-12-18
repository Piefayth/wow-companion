local c=HarvestChecklist
local fx,store=c.BookIndex,c.BookStore
local mk,query=WC.Market,{}
WowCompanionItems.data="\n25\tWorn Shortsword\t\t\t0\n26\tJournal Trinket\t\t\t0\n27\tAuction Trinket\t\t\t0\n28\tArchived Trinket\t\t\t0\n"
WowCompanionItems.evidence="\n"
local scan={house="Alliance",taken=1000,items={}}
mk.Home=function() return "Alliance" end
local neutral
mk.Latest=function(h) if h=="Neutral" then return neutral elseif h=="Alliance" then return scan end end
mk.Archived=function(h) return h=="Neutral" and {[28]=999} or {} end
mk.Items=function(h) return h=="Horde" and {25,29} or {} end
mk.HasItem=function(h,id) return h=="Horde" and (id==25 or id==29) end
local liveName,asked
local load=c.Game.LoadItem
c.Game.LoadItem=function(id) if id==29 then asked=true end return load(id) end
c.Game.ItemName=function(id) if id==29 then return liveName end end
local function settle()
    store.wake()
    for i=1,4000 do
        TICK(.05,true)
        if store.known() and fx.indexIdle() and not query.job then return end
    end
    error(c.LoadLog.jobError or "catalogue did not settle")
end
local function hit(name,id)
    for _,key in ipairs(fx.match(name).keys) do if key=="item:"..id then return true end end
end
c.Read()
settle()
assert(not c.Claims.ItemIds()[25] and not c.Claims.ItemIds()[26])
c.journal.fold({kind="loot",src="object",id=3,window="open",items={[26]=1},map=MAP,x=100,y=200},1000)
fx.search("Worn Shortsword",query)
settle()
assert(hit("Worn Shortsword",25) and query.hits["item:25"] and store.itemSeen(25))
assert(asked and hit("Item 29",29))
assert(hit("Archived Trinket",28) and store.itemSeen(28))
local past=assert(PROVIDED.compendium.thing("item",28).sources[1])
assert(past.type=="auction" and past.house=="Neutral" and past.at==999)
liveName="Auction Buckler"
WC.Send("ITEM_ARRIVED",{[29]=true})
settle()
assert(hit("Auction Buckler",29) and not hit("Item 29",29))
assert(hit("Journal Trinket",26) and store.itemSeen(26))
assert(c.BookRecipeModel.itemWayShort(26)=="found in objects")
fx.search("Auction Trinket",query)
settle()
assert(not hit("Auction Trinket",27))
neutral={house="Neutral",taken=1999,items={[27]="1,0,3"}}
WC.Send("MARKET_SCAN",neutral)
settle()
assert(hit("Auction Trinket",27) and store.itemSeen(27))
local row=assert(PROVIDED.compendium.thing("item",27).sources[1])
assert(row.house=="Neutral" and row.at==1999)
neutral=nil
scan={house="Alliance",taken=2000,items={[27]="1,0,3"}}
WC.Send("MARKET_SCAN",scan)
settle()
assert(hit("Auction Trinket",27) and query.hits["item:27"] and store.itemSeen(27))
assert(c.BookRecipeModel.itemWayShort(27)=="seen at the auction house")
scan={house="Alliance",taken=3000,items={}}
WC.Send("MARKET_SCAN",scan)
settle()
assert(not hit("Auction Trinket",27) and not query.hits["item:27"])
assert(hit("Worn Shortsword",25) and hit("Journal Trinket",26))
scan={house="Alliance",taken=4000,items={[27]="1,0,3"}}
WC.Send("MARKET_SCAN",scan)
settle()
c.journal.fold({kind="loot",src="object",id=3,window="open",items={[27]=1},map=MAP,x=100,y=200},4001)
scan={house="Alliance",taken=5000,items={}}
WC.Send("MARKET_SCAN",scan)
settle()
assert(hit("Auction Trinket",27) and c.BookRecipeModel.itemWayShort(27)=="found in objects")
