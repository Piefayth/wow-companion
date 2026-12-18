local row = {setting='left'}
CB={Bars=function() return {row} end, Enabled=function() return false end,
    Layout=function() return {[row]=true}, {} end}
Enum={EditModeSystem={GamepadMainActionBar=3},EditModeGamepadMainActionBarSetting={ShowButtonPrompts=4},
      EditModeLayoutType={Account=1},InputDeviceInterfaceType={Gamepad=1}}
SimpleController={}; SimpleControllerBarsDB={}
function noop() end
function CreateFrame()
    local f={RegisterEvent=noop}
    function f:SetScript(k, fn) if k=="OnEvent" and not loginEvent then loginEvent=fn end end
    return f
end
function InCombatLockdown() return false end
EditModeManagerFrame={IsEditModeActive=function() return false end}
C_InputInterfaceStyle={GetCurrentStyle=function() return style end}
function layout(v) return {systems={{system=3,settings={{setting=4,value=v}}}}} end
info={activeLayout=2,layouts={layout(0)}}; preset=layout(0)
EditModePresetLayoutManager={GetCopyOfPresetLayouts=function() return {preset} end}
Constants={EditModeConsts={EditModeMaxLayoutsPerType=5}}
saves,activation=0,0
C_EditMode={GetLayouts=function() return info end, SaveLayouts=function() saves=saves+1 end,
    SetActiveLayout=function() activation=activation+1 end,OnLayoutAdded=function() activation=activation+1 end}
