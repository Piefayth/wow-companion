-- Bag swap (WC module): reshuffles everything so a bag can be switched, and
-- says so if that is impossible. WCSwapBag(what, into, dry):
--   what  the spare bag in the bags: a name ("Linen Bag"), an item ID, or nil for
--         the biggest spare
--   into  which bag slot to replace (1-4), or nil: an empty bag slot first, else
--         the smallest ordinary bag smaller than the new one
--   dry   true: only say what it would do
-- It moves the old bag's items into free slots of the other ordinary bags, one
-- at a time, waiting for each to settle; equips the new bag (PutItemInBag, as
-- Blizzard's bag slot does), and puts the old bag where the new one was. Out of
-- combat only; a fight stops it. Never clear the player’s cursor.
local M = WC.Module('BagSwap')

local function say(text)
  WC.Say('bags: ' .. text)
end

local tip
-- the tooltip's size line as a pattern, from Blizzard's localized format
-- ("%d Slot %s"), so it reads in every language
local function slotsPattern()
  local text = CONTAINER_SLOTS:gsub("%%%d*%$?([ds])", "\1%1")
  text = text:gsub("[%^%$%(%)%%%.%[%]%*%+%-%?]", "%%%0")
  text = text:gsub("\1d", "(%%d+)"):gsub("\1s", ".-")
  return "^" .. text
end
-- the slot count of a bag in the bags, from its tooltip ("10 Slot Bag")
local function sizeOf(bag, slot)
  tip = tip or CreateFrame('GameTooltip', 'WCBagSwapTip', nil, 'GameTooltipTemplate')
  tip:SetOwner(WorldFrame, 'ANCHOR_NONE')
  tip:SetBagItem(bag, slot)
  local pattern = slotsPattern()
  for i = 2, tip:NumLines() do
    local fs = _G['WCBagSwapTipTextLeft' .. i]
    local n = fs and (fs:GetText() or ''):match(pattern)
    if n then tip:Hide() return tonumber(n) end
  end
  tip:Hide()
end

local function isBag(id)
  local _, _, _, equipLoc, _, classID = C_Item.GetItemInfoInstant(id)
  return classID == 1 and equipLoc == 'INVTYPE_BAG'
end

-- spare bags in the bags: { bag, slot, id, name, size }
local function spares()
  local list = {}
  for b = 0, 4 do
    for s = 1, C_Container.GetContainerNumSlots(b) or 0 do
      local info = C_Container.GetContainerItemInfo(b, s)
      if info and info.itemID and isBag(info.itemID) then
        list[#list + 1] = { bag = b, slot = s, id = info.itemID,
          name = info.itemName or WC.ItemName(info.itemID), size = sizeOf(b, s) or 0 }
      end
    end
  end
  return list
end

local function ordinary(b) local _, fam = C_Container.GetContainerNumFreeSlots(b) return (fam or 0) == 0 end
local function equipped(b) return GetInventoryItemID('player', C_Container.ContainerIDToInventoryID(b)) ~= nil end

local function identity(bag, slot)
  local loc = slot and ItemLocation:CreateFromBagAndSlot(bag, slot)
    or ItemLocation:CreateFromEquipmentSlot(C_Container.ContainerIDToInventoryID(bag))
  if loc:IsValid() then return C_Item.GetItemGUID(loc) end
end

local function plan(what, into)
  if InCombatLockdown() then return nil, 'not in a fight' end
  if GetCursorInfo() then return nil, 'you are holding an item; put it down first' end
  local list = spares()
  if #list == 0 then return nil, 'no spare bag in your bags' end
  local new
  for _, e in ipairs(list) do
    local hit = what == nil or e.id == tonumber(what)
      or (type(what) == 'string' and e.name:lower():find(what:lower(), 1, true))
    if hit and (not new or e.size > new.size) then new = e end
  end
  if not new then return nil, ('no spare bag called %s; spares: %s'):format(tostring(what),
    table.concat((function() local t = {} for _, e in ipairs(list) do t[#t + 1] = e.name end return t end)(), ', ')) end
  -- the slot to fill
  local target
  if into then
    target = tonumber(into)
    if not target or target % 1 ~= 0 or target < 1 or target > 4 then return nil, 'bag slot must be 1 to 4' end
  else
    for b = 1, 4 do if not equipped(b) then target = b break end end
    if not target then
      for b = 1, 4 do
        local n = C_Container.GetContainerNumSlots(b) or 0
        if ordinary(b) and n < new.size and (not target or n < (C_Container.GetContainerNumSlots(target) or 0)) then target = b end
      end
    end
    if not target then return nil, ('%s (%d slots) is no bigger than any bag you wear'):format(new.name, new.size) end
  end
  new.guid = identity(new.bag, new.slot)
  if not new.guid then return nil, 'spare bag unavailable' end
  local p = { new = new, target = target, moves = {}, oldGuid = identity(target) }
  if not equipped(target) then return p end
  if not p.oldGuid then return nil, 'equipped bag unavailable' end
  p.oldID = GetInventoryItemID('player', C_Container.ContainerIDToInventoryID(target))
  -- the old bag's items, and where each goes (ordinary bags only, not the target)
  local free = {}
  for b = 0, 4 do
    if b ~= target and ordinary(b) then
      for s = 1, C_Container.GetContainerNumSlots(b) or 0 do
        if not C_Container.GetContainerItemInfo(b, s) then free[#free + 1] = { b, s } end
      end
    end
  end
  local items = 0
  for s = 1, C_Container.GetContainerNumSlots(target) or 0 do
    if C_Container.GetContainerItemInfo(target, s) then
      items = items + 1
      local to = free[items]
      local guid = identity(target, s)
      if not guid then return nil, 'item unavailable' end
      if to then p.moves[#p.moves + 1] = { target, s, to[1], to[2], guid } end
    end
  end
  p.old = C_Container.GetBagName(target) or ('bag ' .. target)
  p.oldSize = C_Container.GetContainerNumSlots(target) or 0
  if items > #free then
    return nil, ('impossible: %s holds %d items and your other bags have %d free; make room for %d more'):format(
      p.old, items, #free, items - #free)
  end
  return p
end

-- the runner: one move per settle
local run
local driver = CreateFrame('Frame')
local function stop(why)
  driver:SetScript('OnUpdate', nil)
  if why then say(why) end
  run = nil
end
-- Pickup and drop share one call stack. A cursor found on a later
-- frame belongs to the player, even if it holds the same item ID.
local function lift(b, s, guid)
  local info = C_Container.GetContainerItemInfo(b, s)
  if not info or info.isLocked or GetCursorInfo() or identity(b, s) ~= guid then return false end
  C_Container.PickupContainerItem(b, s)
  local kind, id, link = GetCursorInfo()
  return kind == 'item' and id == info.itemID and link and link == info.hyperlink
end

local function step()
  local changed = 'stopped: bags or cursor changed. Review before trying again.'
  if InCombatLockdown() or GetCursorInfo() then return stop(changed) end
  if GetTime() > run.deadline then return stop('stopped: the bags did not settle.') end
  local p = run.p
  local b, s = p.new.bag, p.new.slot
  if run.equipped then
    if identity(p.target) ~= p.new.guid or identity(b, s) ~= p.oldGuid then return stop(changed) end
    return stop(('done: bag %d is now %s, %d slots.'):format(p.target, p.new.name, C_Container.GetContainerNumSlots(p.target)))
  end
  if identity(p.target) ~= p.oldGuid then return stop(changed) end
  local last = p.moves[run.i - 1]
  if last then
    local dest = C_Container.GetContainerItemInfo(last[3], last[4])
    if dest and dest.isLocked then return end
    if C_Container.GetContainerItemInfo(last[1], last[2]) or identity(last[3], last[4]) ~= last[5] then return stop(changed) end
  end
  local m = p.moves[run.i]
  if m then
    if C_Container.GetContainerItemInfo(m[3], m[4]) or not lift(m[1], m[2], m[5])
      or C_Container.GetContainerItemInfo(m[3], m[4]) then return stop(changed) end
    C_Container.PickupContainerItem(m[3], m[4])
    if m[5] == p.new.guid then p.new.bag, p.new.slot = m[3], m[4] end
    run.i = run.i + 1
    return
  end
  for i = 1, C_Container.GetContainerNumSlots(p.target) do
    if C_Container.GetContainerItemInfo(p.target, i) then return stop(changed) end
  end
  if not lift(b, s, p.new.guid) then return stop(changed) end
  PutItemInBag(C_Container.ContainerIDToInventoryID(p.target))
  if p.oldGuid then
    local kind, id = GetCursorInfo()
    if kind ~= 'item' or id ~= p.oldID or C_Container.GetContainerItemInfo(b, s) then return stop(changed) end
    C_Container.PickupContainerItem(b, s)
  end
  run.equipped = true
end

local press = WC.Press
local function start(what, into, dry)
  if run then return say('a swap is already running') end
  local p, why = plan(what, into)
  if not p then return say(why) end
  local text = p.old
    and ('%s (%d) replaces %s (%d) in bag slot %d; %d items move to your other bags first.'):format(
      p.new.name, p.new.size, p.old, p.oldSize, p.target, #p.moves)
    or ('%s (%d) goes into the empty bag slot %d.'):format(p.new.name, p.new.size, p.target)
  if dry then return say('would do: ' .. text) end
  say(text)
  run = { p = p, i = 1, deadline = GetTime() + 30 + #p.moves }
  local wait = 0
  driver:SetScript('OnUpdate', function(_, dt)
    wait = wait + dt
    if wait < 0.15 then return end
    wait = 0
    local ok, err = pcall(step)
    if not ok then stop('stopped: ' .. tostring(err)) end
  end)
end

function WCSwapBag(what, into, dry)
  press('WCSwapBag', start, what, into, dry)
end

function M:Enable() end
function M:Disable() stop() end
