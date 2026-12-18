local ids={13468,15417,12363}
for _,id in ipairs(ids) do EvictItem(id) end
SetMoney(2500000)
DeferSearches()
function SellOpen()
    AddBagItem(13468,3)
    AddBagItem(15417,8)
    AddBagItem(12363,2)
    OpenHouse()
    Navigate("counter:sell")
end
function CacheItems(...)
    for _,id in ipairs({...}) do
        CacheItem(id)
        FIRE("GET_ITEM_INFO_RECEIVED",id,true)
    end
    WC.Send("AUCTION_PLAN_CHANGED")
end
function Resolve()
    Listings({1001,13468,1,840000,885000,"HerbMaster"},
        {1002,15417,2,160000,170000,"CraterFarm"},
        {1003,12363,1,460000,485000,"ThoriumMiner"})
    ResumeSearches()
    WC.Companion.Open("counter",{kind="sell"})
end
function Trace()
    local ready,rows,known=0,{},{}
    for _,id in ipairs(ids) do
        if C_Item.IsItemDataCachedByID(id) then known[#known+1]=id end
    end
    for _,e in ipairs(WC.AuctionPlan()) do if e.post then ready=ready+1 end end
    local b=EnumerateFrames()
    while b do
        local e=b.entry and b.entry.e
        if e and b:IsVisible() and tostring(b.entry.key):sub(1,5)=="sell:" then
            rows[tostring(e.id)]={right=b.right:GetText() or "",asking=b.entry.asking}
        end
        b=EnumerateFrames(b)
    end
    return {rows=rows,plan_ready=ready,cached_ids=known}
end
