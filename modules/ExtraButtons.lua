-- Extra pad buttons (WC module). PADBACK is left alone: the controller UI uses
-- it as Focus UI. Autorun goes off the stick: an L3 click nudges the stick and
-- cancels it, so PAD5 toggles it instead. PADPADDLE4 is the Switch pad's RSL
-- rail button (measured 2026-11-22): the macro Mount, since a mount is not in
-- the spellbook for a SPELL binding to find.
local M = WC.Module('ExtraButtons', { combat = 'wait' })
local function bind(owner)
  ClearOverrideBindings(owner)
  SetOverrideBinding(owner, false, 'PAD5', 'TOGGLEAUTORUN')
  SetOverrideBindingMacro(owner, false, 'PADPADDLE4', 'Mount')
end
function M:Enable()
  self.owner = self.owner or WCExtraButtonsOwner or CreateFrame('Frame', 'WCExtraButtonsOwner')
  bind(self.owner)
  self:Event('UPDATE_MACROS', function()
    WC.AfterCombat(function() bind(self.owner) end)
  end)
end
function M:Disable()
  WC.AfterCombat(function() ClearOverrideBindings(self.owner) end)
end
