"""Exercise the core's contextual Square binding and the real editor through a slot press.

    python -I tools/guard.py tools/test_sc_collections.py
"""
from pathlib import Path
import sys

sys.path.insert(0, str(Path(__file__).resolve().parent))
import luagame

root = Path(__file__).resolve().parents[1] / "addon" / "SimpleController"
lua = luagame.runtime()
lua.execute("""
local function noop() end
local function one() return 1 end
local frame = {GetFrameLevel=one, GetWidth=one, GetHeight=one, GetEffectiveScale=one, GetFrameStrata=function() return "HIGH" end,
    SetScript=function(f, k, fn) f[k]=fn end, GetParent=function(f) return f.parent end,
    IsShown=function(f) return not f.hidden end, IsVisible=function(f) return not f.hidden end,
    Show=function(f) f.hidden=false end, Hide=function(f) f.hidden=true end,
    SetText=function(f, s) f.text=s end, SetTexture=function(f, i) f.texture=i end}
local frames={}
function CreateFrame(kind, name, parent)
    local f=setmetatable({parent=parent}, {__index=frame})
    if name then _G[name]=f end
    frames[#frames+1]=f
    return f
end
for k in string.gmatch([[
    SetFrameStrata SetFrameLevel SetSize SetAllPoints SetPoint SetColorTexture SetAtlas ClearAllPoints
    EnableMouse RegisterForClicks RegisterEvent SetPromptInputIconKey SetPromptText EnablePrompt
    SetPropagateKeyboardInput EnableGamePadButton SetShown SetScale SetAction SetAlpha SetDesaturation
    SetLooping SetTarget SetFromAlpha SetToAlpha SetDuration Play Stop
]], "%S+") do frame[k]=noop end
frame.CreateTexture,frame.CreateFontString,frame.CreateAnimationGroup,frame.CreateAnimation=CreateFrame,CreateFrame,CreateFrame,CreateFrame
function update()
    for _,f in ipairs(frames) do if f.OnUpdate and f:IsShown() then f:OnUpdate() end end
end
function fight()
    for _,f in ipairs(frames) do if f.OnEvent then f:OnEvent("PLAYER_REGEN_DISABLED") end end
end
function press(key)
    for _,f in ipairs(frames) do
        if f.OnGamePadButtonDown and f:IsShown() then f:OnGamePadButtonDown(key); return end
    end
    error("editor isn't listening")
end
function preview(name, icon)
    local n, i
    for _,f in ipairs(frames) do n=n or f.text==name; i=i or f.texture==icon end
    assert(n and i, "missing preview")
end
function tIndexOf(t,k) for i,v in ipairs(t) do if v==k then return i end end end
function SetOverrideBindingClick(owner, priority, key, name, mouse)
    assert(key=="PAD3" and priority and not locked)
    bound="CLICK "..name..":"..(mouse or "LeftButton")
end
function GetBindingAction(k) return bound end
function ClearOverrideBindings() bound=nil end
function IsKeyDown(k) return held==k end
function GetCursorInfo() return cursor, 13 end
function ClearCursor() cursor=nil end
function PlaceAction(slot) assert(cursor and slot==27); placed,cursor=cursor,placed end
function InCombatLockdown() return locked end
function GetCurrentKeyBoardFocus() return typing end
UIParent=CreateFrame()
GameTooltip=CreateFrame()
local m={isUIFocused=true,IsFrameSuspended=function() return suspended end}
GamepadMode={FrameControlsManager=m}
SmartNavigation={GetCurrentButton=function() return focus end,Pointer=CreateFrame()}
RegionUtil={IsDescendantOf=function(f, ancestor)
    while f.parent do if f.parent==ancestor then return true end; f=f.parent end
    return false
end}
local bars={stanceBar={IsBarActivelyOverridingActionBar=noop}}
for _,k in ipairs({"topBar","leftBar","rightBar","bottomBar"}) do
    local bar=CreateFrame()
    bar.actionButtons={}
    for i=1,8 do bar.actionButtons[i]={action=i} end
    bars[k]=bar
end
GamepadMainActionBarFrame={PageUnit={actionBars=bars}}
SC={Used=one,AfterCombat=function(fn) fn() end,CHORD_KEYS={"PADLTRIGGER"},KEYS={},bars={},
    targetActions={},onEditor={},Order=noop,Pressed=noop,Say=function(msg) refusal=msg end,
    ActionBar=function()
        local f=CreateFrame()
        f.Right={}; f.actionButtons={}; f.EditModeFocusBackground={EditFocusAllStart=CreateFrame()}
        f.CollapseActionButtons,f.ExpandActionButtons,f.HideButtonIcons=noop,noop,noop
        for i=1,4 do f.Right["ActionButton"..i]={SpecialActionIcon=CreateFrame(),icon=CreateFrame(),PermaboundOverlay=CreateFrame()} end
        return f
    end,
    Prompt=function() local f=CreateFrame(); f.SetPressable=noop; return f end,
    extras={first=25,keys=function() return {[3]="PADPADDLE4"} end,bar=CreateFrame(),
        copy=function() return {bar=CreateFrame(),buttons={}} end}}
function journal()
    CollectionsJournal=CreateFrame()
    m.focusedFrame=CollectionsJournal
    MountJournal={ScrollBox=CreateFrame(),selectedMountID=45}
    row=CreateFrame(nil,nil,MountJournal.ScrollBox)
    row.DragButton=CreateFrame(nil,nil,row)
    row.index,row.mountID=3,22
    focus=row
    display=22
    owned=true
    C_MountJournal={
        GetDisplayedMountInfo=function(i) assert(i==3); return "Pony",99,77,nil,nil,nil,nil,nil,nil,nil,owned,display end,
        GetDisplayedMountID=function(i) assert(i==3); return display end,
        NeedsFanfare=function() return wrapped end,
        Pickup=function(i) assert(i==3); cursor=display end}
end
function square()
    update()
    assert(bound=="CLICK SimpleControllerBindCollection:LeftButton")
    SimpleControllerBindCollection:OnClick()
    assert(not bound and not cursor)
    update()
    assert(not bound)
end
function idle() update(); assert(not bound) end
""")
for file in ("Collections.lua", "Editor.lua"):
    lua.execute((root / file).read_bytes(), "SimpleController", lua.globals().SC)
lua.execute("""
idle()
journal()
owned=false; idle(); owned=true
wrapped=true; idle(); wrapped=false
typing=true; idle(); typing=false
held="PADLTRIGGER"; idle(); held=nil
suspended=true; idle(); suspended=false
locked=true; idle(); locked=false
GamepadMode.FrameControlsManager.isUIFocused=false; idle()
GamepadMode.FrameControlsManager.isUIFocused=true
cursor=8; idle(); assert(cursor==8); cursor=nil
placed="Mount macro"
square(); preview("Pony",77); press("PAD2"); assert(placed=="Mount macro")
focus=row.DragButton
square(); display=42; press("PADPADDLE4"); assert(refusal and placed=="Mount macro" and not cursor)
display=22; square(); press("PADPADDLE4"); assert(placed==22 and not cursor)
update(); assert(bound); fight(); assert(not bound)
square(); fight(); assert(placed==22 and not cursor)
PetJournal={ScrollBox=CreateFrame()}
local pet=CreateFrame(nil,nil,PetJournal.ScrollBox)
pet.dragButton=CreateFrame(nil,nil,pet)
pet.owned,pet.petID=true,"id"
C_PetJournal={PetIsRevoked=function() return revoked end,PetNeedsFanfare=function() return false end,
    GetPetInfoByPetID=function() return 3,"Milo",nil,nil,nil,nil,nil,"Cat",78 end,
    PickupPet=function(id) cursor=id end}
focus=pet.dragButton
revoked=true; idle(); revoked=false
square(); preview("Milo",78); press("PADPADDLE4"); assert(placed=="id" and not cursor)
ToyBox={iconsFrame=CreateFrame(),fanfareToys={}}
focus=CreateFrame(nil,nil,ToyBox.iconsFrame); focus.itemID=50
function PlayerHasToy(id) return id==50 and owned end
C_ToyBox={GetToyInfo=function(id) return id,"Ball",79 end,PickupToyBoxItem=function(id) cursor=id end}
owned=false; idle(); owned=true
square(); preview("Ball",79); press("PADPADDLE4"); assert(placed==50 and not cursor)
update(); assert(bound); CollectionsJournal:Hide(); idle()
-- Square on Blizzard's editor must still hand a normal macro to the same slot.
InputFunctionBindingButton_PAD2=CreateFrame()
GamepadActionBarEditFrame=CreateFrame()
GamepadActionBarEditFrame.activeMode="BIND_ACTION"
GamepadActionBarEditFrame.pickupFunc=function(index) assert(index==13); cursor="macro" end
GamepadActionBarEditFrame.pickupParams={13}
function GetMacroInfo(i) assert(i==13); return "Ride",80 end
update(); assert(bound=="CLICK InputFunctionBindingButton_PAD2:LeftButton")
held="PAD3"; GamepadActionBarEditFrame:Hide(); update(); held=nil
preview("Ride",80); press("PADPADDLE4"); assert(placed=="macro" and not cursor)
""")
print("Collections: focus, mounts, pets, toys, cancel, stale index, combat and Extra 3 passed")
