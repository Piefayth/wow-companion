-- A recorder (2026-11-27): what a fight lets addon code learn about nameplates
-- and units, for the party-target marks. Out of a fight the game already refuses
-- party<n>target, targettarget and focustarget in C_NamePlate.GetNamePlateForUnit
-- (measured), so a plate is found only by comparing a unit with each
-- nameplate<n>. This writes, in fights: does GetNamePlateForUnit("target")
-- answer, can a frame of ours anchor to the plate, and are UnitName, UnitGUID
-- and UnitIsUnit secret then. Only reads, every call under pcall; our own hidden
-- frame is the only thing touched. Kept in WowCompanionAgentDB.plateProbe:
-- solo and group fights apart (the last 10 solo, the last 20 grouped), so solo
-- fights never push out the grouped ones. It stops sampling once 10 grouped
-- samples saw party1target.
-- The mark trial (2026-11-28): ImprovedForever's notes say reaching into a
-- nameplate tainted the gamepad interact button (SetPreferredGamepadInteractTarget);
-- that was an insecure probe of the plate itself. This measures what the marks
-- would do, only anchoring a shown frame of ours to the target's plate, in and out
-- of fights, and logs each anchor, clear and blocked action in plateProbe.marks
-- (the last 200), to read beside taint.log. Run from a module (ForceTaint_Strong),
-- a stricter case than the addon the marks would ship in. Remove once read.
local M = WC.Module('PlateProbe')

local function sec(fn, ...)
  local ok, v = pcall(fn, ...)
  if not ok then return 'err' end
  if v == nil then return 'nil' end
  return issecretvalue(v) and 'secret' or 'plain'
end

local function db()
  local d = WowCompanionAgentDB
  d.plateProbe = d.plateProbe or {}
  local p = d.plateProbe
  p.solo, p.group, p.groupWithP1t = p.solo or {}, p.group or {}, p.groupWithP1t or 0
  return p
end

local function sample(why)
  local p = db()
  if p.groupWithP1t >= 10 then return end
  local grouped = IsInGroup()
  local p1t = UnitExists('party1target')
  local s = { date('%m-%d %H:%M:%S'), why, 'zone=' .. (GetRealZoneText() or '?'), 'p1t=' .. tostring(p1t) }
  local ok, plate = pcall(C_NamePlate.GetNamePlateForUnit, 'target', false)
  s[#s + 1] = 'plate(target)=' .. (ok and (plate and 'frame' or 'nil') or 'err')
  if ok and plate then
    local mark = WCPlateProbeMark or CreateFrame('Frame', 'WCPlateProbeMark', UIParent)
    mark:Hide()
    mark:SetSize(8, 8)
    local a = pcall(function() mark:ClearAllPoints() mark:SetPoint('BOTTOM', plate, 'TOP') end)
    -- Anchored to a plate in a fight, our frame becomes a restricted region and
    -- measuring it is refused (measured 2026-11-27): that refusal is a result.
    local m, x = pcall(mark.GetCenter, mark)
    s[#s + 1] = 'anchor=' .. tostring(a) .. ' measure=' .. (m and tostring(x ~= nil) or 'refused')
    pcall(mark.ClearAllPoints, mark)
  end
  s[#s + 1] = 'name(target)=' .. sec(UnitName, 'target')
  s[#s + 1] = 'guid(target)=' .. sec(UnitGUID, 'target')
  s[#s + 1] = 'is(target,np1)=' .. sec(UnitIsUnit, 'target', 'nameplate1')
  s[#s + 1] = 'name(p1t)=' .. sec(UnitName, 'party1target')
  s[#s + 1] = 'is(p1t,np1)=' .. sec(UnitIsUnit, 'party1target', 'nameplate1')
  local fs = WCPlateProbeText or UIParent:CreateFontString('WCPlateProbeText', 'OVERLAY', 'GameFontNormalSmall')
  fs:Hide()
  s[#s + 1] = 'settext(secret name)=' .. tostring(pcall(fs.SetText, fs, UnitName('target')))
  pcall(fs.SetText, fs, '')
  local list, keep = grouped and p.group or p.solo, grouped and 20 or 10
  table.insert(list, table.concat(s, ' '))
  while #list > keep do table.remove(list, 1) end
  if grouped and p1t then p.groupWithP1t = p.groupWithP1t + 1 end
end

-- Where it was: the instance kind (a dungeon is 'party') and every addon
-- restriction active then (Combat, Encounter, Map...), since a dungeon may add
-- restrictions or forbidden plates that the open world never shows.
local function where()
  local _, kind = IsInInstance()
  local on, active = {}, C_RestrictedActions and C_RestrictedActions.IsAddOnRestrictionActive
  if active then
    for name, v in pairs(Enum.AddOnRestrictionType) do
      local ok, a = pcall(active, v)
      if ok and a then on[#on + 1] = name end
    end
  end
  table.sort(on)
  return (kind or '?') .. (#on > 0 and ('[' .. table.concat(on, ',') .. ']') or '')
end

local function note(what)
  local p = db()
  p.marks = p.marks or {}
  table.insert(p.marks, date('%H:%M:%S') .. ' ' .. (InCombatLockdown() and 'fight ' or 'out ') .. where() .. ' ' .. what)
  while #p.marks > 200 do table.remove(p.marks, 1) end
end

local markedOn
local function mark(why)
  local f = WCPlateMarkTrial or CreateFrame('Frame', 'WCPlateMarkTrial', UIParent)
  if not f.icon then
    f:SetSize(20, 20)
    f.icon = f:CreateTexture(nil, 'OVERLAY')
    f.icon:SetAllPoints()
    f.icon:SetTexture('Interface\\TargetingFrame\\UI-RaidTargetingIcon_1')
  end
  local ok, plate = pcall(C_NamePlate.GetNamePlateForUnit, 'target', false)
  plate = ok and plate or nil
  if not plate and why == 'target' and UnitExists('target') then note('target has no plate') end
  if plate == markedOn then return end
  pcall(f.ClearAllPoints, f)
  f:Hide()
  if markedOn then note('cleared') end
  markedOn = nil
  if not plate then return end
  local a = pcall(f.SetPoint, f, 'BOTTOM', plate, 'TOP', 0, 4)
  if a then f:Show() markedOn = plate end
  note('anchored=' .. tostring(a))
end

local lastP1 = 0
function M:Enable()
  M:Event('NAME_PLATE_UNIT_ADDED', function() mark() end)
  M:Event('NAME_PLATE_UNIT_REMOVED', function() mark() end)
  M:Event('ADDON_ACTION_BLOCKED', function(_, who, fn) note('BLOCKED ' .. tostring(who) .. ' ' .. tostring(fn) .. (markedOn and ' (mark up)' or '')) end)
  M:Event('ADDON_ACTION_FORBIDDEN', function(_, who, fn) note('FORBIDDEN ' .. tostring(who) .. ' ' .. tostring(fn) .. (markedOn and ' (mark up)' or '')) end)
  M:Event('PLAYER_REGEN_DISABLED', function() C_Timer.After(1, function() if UnitAffectingCombat('player') then sample('fight') end end) end)
  M:Event('PLAYER_TARGET_CHANGED', function()
    mark('target')
    if UnitAffectingCombat('player') then sample('target') end
  end)
  M:Event('UNIT_TARGET', function(_, unit)
    if unit ~= 'party1' or not UnitAffectingCombat('player') or GetTime() - lastP1 < 2 then return end
    lastP1 = GetTime()
    sample('p1target')
  end)
end
