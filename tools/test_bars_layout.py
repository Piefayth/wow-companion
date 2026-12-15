"""Edit Mode notifications must settle even when the controller UI isn't built."""
from pathlib import Path
import sys
sys.path.insert(0, str(Path(__file__).resolve().parent))
import luagame

lua = luagame.runtime(unpack_returned_tuples=False)
lua.execute("""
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
""")
lua.execute((Path(__file__).resolve().parents[1]/"addon/SimpleController_Bars/Shared.lua").read_text(), "Bars", lua.globals().CB)
lua.execute("""
loginEvent(nil, "PLAYER_LOGIN")
style=0; CB.Reconcile(); assert(saves==0 and not SimpleControllerBarsDB.hidePrompts, 'mouse reconciled hidden bars')
style=1; info.layouts[1]={systems={}}; CB.Reconcile(); assert(saves==0, 'missing system resaved')
info.layouts[1]=layout(0); CB.Reconcile(); assert(saves==1 and activation==1)
CB.Reconcile(); assert(saves==1 and activation==1, 'layout notification wrote unchanged setting')
CB.SetEditMode({[4]=false}); assert(saves==2 and info.layouts[1].systems[1].settings[1].value==0)
info.activeLayout=1; CB.SetEditMode({[4]=false}); assert(saves==2 and #info.layouts==1,'cloned unchanged preset')
CB.Say=noop; CB.SetEditMode({[4]=true}); assert(saves==3 and activation==3 and #info.layouts==2)
""")
print("bars: mouse, absent system, repeated notification, both prompt values and presets passed")
