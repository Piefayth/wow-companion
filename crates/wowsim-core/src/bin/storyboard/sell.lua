local cached={}
local function available(id)
    return cached[id] or id~=13468 and id~=15417 and id~=12363
end
for _,key in ipairs({"GetItemInfo","GetItemNameByID"}) do
    local original=C_Item[key]
    C_Item[key]=function(item)
        local id=tonumber(item) or type(item)=="string" and tonumber(item:match("item:(%d+)"))
        if available(id) then return original(item) end
    end
end
GetItemInfo=C_Item.GetItemInfo
function GetMoney() return 2500000 end
function C_AuctionHouse.GetItemCommodityStatus() return Enum.ItemCommodityStatus.Item end
local pending={}
function C_AuctionHouse.SendSearchQuery(key)
    pending[#pending+1]=key
    FIRE("AUCTION_HOUSE_THROTTLED_MESSAGE_SENT")
end
C_AuctionHouse.RefreshItemSearchResults=C_AuctionHouse.SendSearchQuery
function SellOpen()
    AddBagItem(13468,3)
    AddBagItem(15417,8)
    AddBagItem(12363,2)
    FIRE("AUCTION_HOUSE_SHOW")
    FIRE("PLAYER_INTERACTION_MANAGER_FRAME_SHOW",Enum.PlayerInteractionType.Auctioneer)
    Navigate("counter:sell")
end
function Deliver(...)
    for _,id in ipairs({...}) do
        cached[id]=true
        FIRE("GET_ITEM_INFO_RECEIVED",id,true)
    end
    WC.Send("AUCTION_PLAN_CHANGED")
end
function Resolve()
    local ah=C_AuctionHouse
    local listings={
        [13468]={1001,1,840000,885000,"HerbMaster"},
        [15417]={1002,2,160000,170000,"CraterFarm"},
        [12363]={1003,1,460000,485000,"ThoriumMiner"},
    }
    function ah.GetNumItemSearchResults(key) return listings[key.itemID] and 1 or 0 end
    function ah.GetItemSearchResultsQuantity(key) return listings[key.itemID][2] end
    function ah.GetItemSearchResultInfo(key,i)
        if i~=1 then return end
        local id,n,bid,buy,seller=unpack(listings[key.itemID])
        return {itemKey=key,auctionID=id,quantity=n,minBid=bid/n,buyoutAmount=buy/n,itemLink=select(2,GetItemInfo(key.itemID)),owners={seller},timeLeft=2,containsOwnerItem=false}
    end
    local function reply(key)
        FIRE("ITEM_SEARCH_RESULTS_UPDATED",key)
        FIRE("AUCTION_HOUSE_THROTTLED_MESSAGE_RESPONSE_RECEIVED")
        FIRE("AUCTION_HOUSE_THROTTLED_SYSTEM_READY")
    end
    function ah.SendSearchQuery(key)
        C_Timer.After(0,function()
            FIRE("AUCTION_HOUSE_THROTTLED_MESSAGE_SENT")
            reply(key)
        end)
    end
    ah.RefreshItemSearchResults=ah.SendSearchQuery
    for _,key in ipairs(pending) do reply(key) end
    WC.Companion.Open("counter",{kind="sell"})
end
function Trace()
    local ready,rows,known=0,{},{}
    for _,id in ipairs({13468,15417,12363}) do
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
