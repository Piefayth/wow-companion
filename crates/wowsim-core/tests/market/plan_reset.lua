seller.press(2672,2,100,1,true)
seller.event("AUCTION_HOUSE_CLOSED")
HOUSE(false)
if reset_first then HOUSE(true) end
seller.event("AUCTION_HOUSE_SHOW")
assert(seller.m.last.how=="unknown" and not seller.outstanding())
local count=0
for _,msg in pairs(seller.said) do
 if contains(msg,"unconfirmed") then
  count=count+1
  assert(msg=="Post of |cff[Wing]|r unconfirmed. Check your listings.")
 end
end
assert(count==1 and #WC.AuctionVisit()==0)
if not reset_first then HOUSE(true) end
