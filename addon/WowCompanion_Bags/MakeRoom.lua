-- Full bags while looting (WC module): names the cheapest thing to drop for the
-- best thing on the corpse, on the board, once while the bags stay full (again
-- after a slot frees). Sends BAGS_FULL(worst, top) each time it names one.
local M = WC.Module('MakeRoom')
-- never suggested: hearthstone and profession tools (BagsEvaluate.lua's list)
local KEEP = WC.BagsEval.KEEP
-- worth: the better of a vendor's pay and an auction after the house's cut, from the
-- price capability (Engine.lua; Market's, from the house's reads)
local function each(item)
  local price = WC.Use('price')
  if not price then return select(11, C_Item.GetItemInfo(item)) or 0 end
  local sell = price.vendor(item) or 0
  local ah = price.auction(item)
  return math.max(sell, ah and WC.House.Pays(ah, WC.Market and WC.Market.Open and WC.Market.Open() or nil) or 0)
end
local function money(c) return C_CurrencyInfo and C_CurrencyInfo.GetCoinText and C_CurrencyInfo.GetCoinText(c, ' ') or (c .. 'c') end
local function cheapest()
  local best
  for b = 0, 4 do
    for s = 1, (C_Container.GetContainerNumSlots(b) or 0) do
      local info = C_Container.GetContainerItemInfo(b, s)
      if info and info.itemID and not KEEP[info.itemID] then
        local class = select(6, C_Item.GetItemInfoInstant(info.itemID))
        if not WC.BagsEval.ForQuest(b, s, info) and class ~= 12 and class ~= 1 then
          local v = each(info.hyperlink) * (info.stackCount or 1)
          if not best or v < best.v then best = { v = v, name = info.itemName or C_Item.GetItemInfo(info.itemID) or '?' } end
        end
      end
    end
  end
  return best
end
local function free() local n = 0 for b = 0, 4 do n = n + (C_Container.GetContainerNumFreeSlots(b) or 0) end return n end
local told -- the board has named one since the bags last had a free slot
local function check()
  if free() > 0 then return end
  local worst = cheapest()
  if not worst then return end
  local top
  for i = 1, (GetNumLootItems() or 0) do
    local link = GetLootSlotLink(i)
    if link then
      local qty = select(3, GetLootSlotInfo(i)) or 1
      local v = each(link) * qty
      if not top or v > top.v then top = { v = v, name = link } end
    end
  end
  if top and top.v > worst.v * 1.5 and top.v > 0 then
    local text = ('Bags full: drop %s (%s) for %s (%s)'):format(worst.name, money(worst.v), top.name, money(top.v))
    if not told then WC.Board.Post('', text) end
    told = true
    WC.Send('BAGS_FULL', worst, top)
  end
end
function M:Enable()
  self:Event('LOOT_OPENED', function() check() end)
  self:Event('UI_ERROR_MESSAGE', function(_, _, msg) if msg == ERR_INV_FULL then check() end end)
  self:Event('BAG_UPDATE_DELAYED', function() if free() > 0 then told = nil end end)
end
