local ah=C_AuctionHouse
local listings,searches={},{}
local function matches(kind,key)
    local rows={}
    for _,a in ipairs(listings) do
        if (kind~="owner" or a.containsOwnerItem) and (not key or a.itemKey.itemID==key.itemID) then
            rows[#rows+1]=a
        end
    end
    return rows
end
local function listing(id,item,count,bid,buy,seller)
    local _,link=GetItemInfo(item)
    return {auctionID=id,itemKey=ah.MakeItemKey(item),itemLink=link,quantity=count,minBid=bid,buyoutAmount=buy,
        timeLeft=2,timeLeftSeconds=28800,status=0,owners={seller or "Trader"},containsOwnerItem=seller==UnitName("player")}
end
function Listings(...)
    listings={}
    for i,fields in ipairs({...}) do listings[i]=listing(unpack(fields)) end
    FIRE("AUCTION_ITEM_LIST_UPDATE")
    FIRE("AUCTION_OWNED_LIST_UPDATE")
end
function OpenHouse()
    FIRE("AUCTION_HOUSE_SHOW")
    FIRE("PLAYER_INTERACTION_MANAGER_FRAME_SHOW",Enum.PlayerInteractionType.Auctioneer)
end
function CloseHouse()
    searches={}
    FIRE("AUCTION_HOUSE_CLOSED")
    FIRE("PLAYER_INTERACTION_MANAGER_FRAME_HIDE",Enum.PlayerInteractionType.Auctioneer)
end
function ah.GetItemCommodityStatus() return Enum.ItemCommodityStatus.Item end
function ah.GetItemKeyInfo(key)
    local name,_,q,_,_,_,_,_,_,icon=GetItemInfo(key.itemID)
    if name then return {itemName=name,quality=q,iconFileID=icon,isCommodity=false,isEquipment=false} end
end
function ah.GetNumItemSearchResults(key) return #matches("list",key) end
function ah.GetItemSearchResultsQuantity(key)
    local n=0
    for _,a in ipairs(matches("list",key)) do n=n+a.quantity end
    return n
end
function ah.GetItemSearchResultInfo(key,i)
    local a=matches("list",key)[i]
    if not a then return end
    local row=CopyTable(a)
    row.buyoutAmount=floor(a.buyoutAmount/a.quantity)
    row.minBid=floor(a.minBid/a.quantity)
    return row
end
function ah.GetOwnedAuctions() return matches("owner") end
function ah.GetBids() return {} end
function ah.GetNumBids() return 0 end
function Pending()
    local out={}
    for i,k in ipairs(searches) do out[i]=k.itemID end
    return table.concat(out,",")
end
local function reply(key)
    FIRE("ITEM_SEARCH_RESULTS_UPDATED",key)
    FIRE("AUCTION_HOUSE_THROTTLED_MESSAGE_RESPONSE_RECEIVED")
    FIRE("AUCTION_HOUSE_THROTTLED_SYSTEM_READY")
end
function Deliver()
    local result=Pending()
    local batch=searches
    searches={}
    for _,key in ipairs(batch) do
        reply(key)
    end
    return result
end
local function schedule(key)
    C_Timer.After(0,function()
        FIRE("AUCTION_HOUSE_THROTTLED_MESSAGE_SENT")
        reply(key)
    end)
end
local send=schedule
function ah.SendSearchQuery(key) send(key) end
ah.RefreshItemSearchResults=ah.SendSearchQuery
function DeferSearches()
    send=function(key)
        searches[#searches+1]=key
        FIRE("AUCTION_HOUSE_THROTTLED_MESSAGE_SENT")
    end
end
function ResumeSearches()
    send=schedule
    return Deliver()
end
function GetNumAuctionItems(kind) return #matches(kind) end
function PlaceAuctionBid(kind,i,price)
    assert(IsHardwareEvent(),"ADDON_ACTION_FORBIDDEN: PlaceAuctionBid")
    local a=matches(kind)[i]
    if not a or GetMoney()<price then return end
    SetMoney(GetMoney()-price)
    if a.buyoutAmount>0 and price>=a.buyoutAmount then
        table.remove(listings,i)
        local id=a.itemKey.itemID
        ReceiveMail("Auction House","Auction won: "..GetItemInfo(id),0,{{id=id,count=a.quantity}})
    end
    FIRE("AUCTION_ITEM_LIST_UPDATE")
end
local bag,slot
function ClickAuctionSellItemButton()
    bag,slot=CursorSlot()
    ClearCursor()
end
function StartAuction(bid,buy,duration,size,n)
    assert(IsHardwareEvent(),"ADDON_ACTION_FORBIDDEN: StartAuction")
    local id=assert(C_Container.GetContainerItemID(bag,slot))
    RemoveBagItem(bag,slot,size*n)
    for i=1,n do
        listings[#listings+1]=listing(#listings+1,id,size,bid,buy,UnitName("player"))
    end
    FIRE("AUCTION_OWNED_LIST_UPDATE")
end
function CancelAuction(i)
    assert(IsHardwareEvent(),"ADDON_ACTION_FORBIDDEN: CancelAuction")
    local a=matches("owner")[i]
    for j,v in ipairs(listings) do if v==a then table.remove(listings,j) break end end
    FIRE("AUCTION_OWNED_LIST_UPDATE")
end
