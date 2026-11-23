-- A mana bar on the player frame while shifted (the player, 2026-11-21), in the
-- slot and frame art Blizzard has for a third bar. Forever's table of
-- alternate power (ALT_POWER_BAR_PAIR_DISPLAY_INFO) has no druid entry for
-- Energy or Rage, and changing it would taint it, so this bar is ours. Mana
-- values may be secret in a fight: they only ever go to the StatusBar.
local M = WC.Module('DruidMana')
function M:Enable()
  if select(2, UnitClass('player')) ~= 'DRUID' then return end
  local main = PlayerFrame.PlayerFrameContent.PlayerFrameContentMain
  local box = PlayerFrame.PlayerFrameContainer
  local bar = WCDruidManaBar or CreateFrame('StatusBar', 'WCDruidManaBar', main)
  bar:SetSize(124, 9)
  bar:SetPoint('TOPLEFT', 85, -73)
  bar:SetFrameLevel(main:GetFrameLevel() + 2)
  bar:SetStatusBarTexture('UI-HUD-UnitFrame-Player-PortraitOn-Bar-Mana')
  local function power()
    bar:SetMinMaxValues(0, UnitPowerMax('player', Enum.PowerType.Mana))
    bar:SetValue(UnitPower('player', Enum.PowerType.Mana))
  end
  bar.art = function()
    local shifted = UnitPowerType('player') ~= Enum.PowerType.Mana
    bar:SetShown(shifted)
    box.FrameTexture:SetShown(not shifted)
    box.AlternatePowerFrameTexture:SetShown(shifted)
    box.FrameFlash:SetAtlas('UI-HUD-UnitFrame-Player-PortraitOn' .. (shifted and '-ClassResource' or '') .. '-InCombat', TextureKitConstants.UseAtlasSize)
    power()
  end
  if not bar.hooked then
    bar.hooked = true
    hooksecurefunc('PlayerFrame_ToPlayerArt', function() if bar.art then bar.art() end end)
  end
  self:Event('UNIT_DISPLAYPOWER', function(_, unit) if unit == 'player' then bar.art() end end)
  self:Event('UNIT_POWER_UPDATE', function(_, unit) if unit == 'player' then power() end end)
  self:Event('UNIT_MAXPOWER', function(_, unit) if unit == 'player' then power() end end)
  self:Event('PLAYER_ENTERING_WORLD', bar.art)
  bar:SetScript('OnUpdate', function() bar:SetValue(UnitPower('player', Enum.PowerType.Mana)) end)
  bar.art()
end
function M:Disable()
  local bar = WCDruidManaBar
  if not bar then return end
  bar.art = nil
  bar:SetScript('OnUpdate', nil)
  bar:Hide()
  local box = PlayerFrame.PlayerFrameContainer
  box.AlternatePowerFrameTexture:Hide()
  box.FrameTexture:Show()
  box.FrameFlash:SetAtlas('UI-HUD-UnitFrame-Player-PortraitOn-InCombat', TextureKitConstants.UseAtlasSize)
end
