-- Full bags while looting (WC module): names the cheapest thing to drop for the
-- best thing on the corpse, on the board, once while the bags stay full (again
-- after a slot frees). Sends BAGS_FULL(worst, top) each time it names one.
local M = WC.Module('MakeRoom')
local money = WC.Style.Money
local function worth(link, n, bound)
  local price = WC.Use('price')
  if not price or not link or not n or n <= 0 then return end
  local vendor = price.vendor(link)
  if not vendor then return end
  if bound then return vendor > 0 and vendor * n or nil end
  local ah = price.auction(link)
  if ah then return math.max(vendor * n, WC.House.Pays(ah * n, WC.BagsEval.House())) end
end
local function cheapest()
  local best
  for b = 0, 4 do
    for s = 1, C_Container.GetContainerNumSlots(b) do
      local info = C_Container.GetContainerItemInfo(b, s)
      if info and not info.isLocked then
        local verdict = WC.BagsEval.Verdict(b, s)
        if verdict == 'sell' or verdict == 'auction' then
          local v = worth(info.hyperlink, info.stackCount, info.isBound)
          if v and (not best or v < best.v) then
            best = { v = v, name = info.hyperlink, n = info.stackCount }
          end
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
      local qty = select(3, GetLootSlotInfo(i))
      local v = worth(link, qty)
      if v and (not top or v > top.v) then top = { v = v, name = link, n = qty } end
    end
  end
  if top and top.v > worst.v and top.v > 0 then
    local text = ('Bags full: drop %s x%d (%s) for %s x%d (%s)'):format(worst.name, worst.n, money(worst.v), top.name, top.n, money(top.v))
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
