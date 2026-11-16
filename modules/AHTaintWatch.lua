-- For a while (2026-11-15): the moment the auction house's fields turn tainted,
-- in a timeline with where the cursor was, the auction events, our favorites press
-- each "Interface action failed", and the rows (with item keys) each search found. It only reads. WowCompanionAgentDB.ahTaint.
local M = WC.Module('AHTaintWatch', {})
function M:Enable()
  local log = {}
  WowCompanionAgentDB.ahTaint = log
  local function add(s)
    log[#log + 1] = ('%.2f %s'):format(GetTime(), s)
    if #log > 150 then table.remove(log, 1) end
  end
  local seen = {}
  local function scan(t, label, where)
    if type(t) ~= 'table' then return end
    for k in pairs(t) do
      if type(k) == 'string' and not seen[label .. '.' .. k] then
        local ok, by = issecurevariable(t, k)
        if not ok then
          seen[label .. '.' .. k] = true
          add(('TAINT %s.%s by %s at %s'):format(label, k, tostring(by), where))
        end
      end
    end
  end
  local function check(where)
    local A = AuctionHouseFrame
    if not (A and A:IsShown()) then return end
    scan(A, 'AH', where)
    scan(A.SearchBar, 'Bar', where)
    scan(A.SearchBar and A.SearchBar.SearchBox, 'Box', where)
    local brf = A.BrowseResultsFrame
    scan(brf, 'BRF', where)
    local il = brf and brf.ItemList
    scan(il, 'IL', where)
    scan(il and il.ScrollBox, 'SB', where)
    scan(A.activeSearches, 'act', where)
  end
  local f = WCAHTaintWatch or CreateFrame('Frame', 'WCAHTaintWatch')
  local last
  f:SetScript('OnUpdate', function()
    local b = SmartNavigation and SmartNavigation.currentButton
    if b ~= last then
      last = b
      local ok, n = pcall(function() return b and b:GetDebugName() end)
      add('cursor ' .. tostring(ok and n))
    end
    check('frame')
  end)
  for _, e in ipairs({ 'AUCTION_HOUSE_SHOW', 'AUCTION_HOUSE_CLOSED', 'AUCTION_HOUSE_BROWSE_RESULTS_UPDATED',
    'AUCTION_HOUSE_BROWSE_RESULTS_ADDED', 'ITEM_SEARCH_RESULTS_UPDATED', 'COMMODITY_SEARCH_RESULTS_UPDATED' }) do
    self:Event(e, function(event)
      add('event ' .. event)
      check(event)
      if event == 'AUCTION_HOUSE_BROWSE_RESULTS_UPDATED' and WCAHResults then add('rows: ' .. WCAHResults()) end
    end)
  end
  if not WCAHTaintWatchHooked then
    WCAHTaintWatchHooked = true
    if WCAHFavorite then hooksecurefunc('WCAHFavorite', function() add('WCAHFavorite') end) end
    if DisplayInterfaceActionBlockedMessage then
      hooksecurefunc('DisplayInterfaceActionBlockedMessage', function() add('FAILED') end)
    end
  end
end
