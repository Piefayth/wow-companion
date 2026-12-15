"""Replay the real Conversation edit-box handlers. Optional argument: installed Window.lua."""
from pathlib import Path
import sys
sys.path.insert(0, str(Path(__file__).resolve().parent))
import luagame
root = Path(__file__).resolve().parents[1]
window = Path(sys.argv[1]) if len(sys.argv)>1 else root/"addon/WowCompanion_Agent/Window.lua"
src = window.read_text(encoding="utf8")
logic = src[src.index("local editors, box"):src.index("local column, up, down = chatInsides(chatWell, messages)")]
tabcode = src[src.index('if i == 1 then\n\t\t\ttab:HookScript("OnMouseDown"'):src.index('tab:SetFrameLevel(frame:GetFrameLevel())', src.index('self.askFrom = nil'))]
lua = luagame.runtime(unpack_returned_tuples=False)
lua.execute(r"""
local scripts,events={},{}
local noop=function()end
local mouse,menu,shift,slot=true,false,false,''
local focus,hit,ack,sends,history=nil,nil,nil,0,0
local function f(kind,p)
    local r={kind=kind,parent=p}
    function r:GetParent() return self.parent end
    function r:IsForbidden() return false end
    function r:IsObjectType(k) return self.kind==k end
    return r
end
local frame=f('Frame');frame.Tabs={f('Button',frame)};frame.TabAvailable=function() return true end
local well,chatWell,askWell=f('Frame',frame),f('Frame',frame),f('Frame',frame)
local badge=f('Button',frame)
function badge:EnableMouse(on) self.mouse=on end
local function childFrame(k,parent,quiet)
    assert(k=="EditBox" and parent==askWell and quiet)
    local b=f(k,parent);b.text='';b.history={};b.shown=true
    b.SetPoint=noop;b.SetFontObject=noop;b.SetTextColor=noop;b.SetAutoFocus=noop;b.SetHistoryLines=noop
    function b:CreateFontString() return {SetPoint=noop,SetJustifyH=noop,SetWordWrap=noop,SetTextColor=noop,SetText=noop,SetShown=noop} end
    function b:IsVisible() return self.shown and parent.shown end
    function b:GetText() return self.text end
    function b:SetText(t) self.text=t; self.OnTextChanged(self) end
    function b:HasFocus() return focus==self end
    function b:SetFocus() assert(self:IsVisible());focus=self;self:OnEditFocusGained() end
    function b:ClearFocus() if self:HasFocus() then focus=nil;self:OnEditFocusLost() end end
    function b:Hide() self.shown=false;self:ClearFocus() end
    function b:Show() self.shown=true end
    function b:SetScript(e,h) self[e]=h end
    function b:AddHistoryLine(t) table.insert(self.history,t);history=history+1 end
    return b
end
function askWell:RegisterEvent(e) events[e]=true end
function askWell:UnregisterEvent(e) events[e]=nil end
function askWell:SetScript(e,h) scripts[e]=h end
function askWell:SetShown(on) if self.shown==on then return end; self.shown=on; scripts[on and 'OnShow' or 'OnHide'](self) end
function chatWell:SetPoint() end
function chatWell:ClearAllPoints() end
function askWell:SetPoint() end
function askWell:ClearAllPoints() end
local messages={scroll=f('ScrollFrame',frame)};messages.content=f('Frame',messages.scroll)
frame.convButtons={side=f('Button',well)}
local FOOT,MOUSE_FOOT,ASK_H=2,3,4
local foot,footRule,askLine={SetHeight=noop},{},{Fit=noop}
WC={ChildFrame=childFrame,Link={Unheard=function() return nil end},Problem=function()end,Style={FONT={row="row"},DIM={},BRONZE={1,1,1},CLEAR=1},
    Transcript={PAD_X=1},Mouse=function() return mouse end,ConvMenu={Open=function() return menu end},Module=function() return {On=function() end} end,
    AfterCombat=function(fn)fn()end,InCombat=function() return InCombatLockdown and InCombatLockdown()==true or false end,Conversations={Label=function(k)return k end,Wire=function(k)return k=="" and "main" or k end,Index=function() return 1 end},Window={LayoutRoom=function()end},WindowKeys={StepConversation=function()end}}
GetMouseFoci=function()return {hit}end;GetCurrentKeyBoardFocus=function()return focus end
IsModifierKeyDown=function()return shift end;IsShiftKeyDown=IsModifierKeyDown
strtrim=function(s)return s:match("^%s*(.-)%s*$") end;WowCompanion_ViewSlot=function()return slot end
WowCompanion_Strip={Command=function(request,done)lastRequest=request;ack=done;sends=sends+1 end}
""" + logic + r"""
local i,tab=1,frame.Tabs[1]
function tab:GetID() return 1 end
function tab:HookScript(k,v) self[k]=v end
function tab:SetScript(k,v) self[k]=v end
function frame.SelectTab(k) frame.currentTab=k;frame.placeRoom() end
InCombatLockdown=function() return false end
""" + tabcode + r"""
local function edge(e,b)
    if events[e] then scripts.OnEvent(askWell,e,b or 'LeftButton') end
end
local function click(target,nativeBlur)
    hit=target;edge('GLOBAL_MOUSE_DOWN'); if nativeBlur then box:ClearFocus() end;edge('GLOBAL_MOUSE_UP')
end
frame.placeRoom(); assert(box:HasFocus())
local blank=f('Frame',messages.content); click(blank,true);assert(box:HasFocus())
local outside=f('Frame');click(outside); assert(not focus)
frame.placeRoom(); assert(not focus,'layout stole focus')
local other=f('EditBox',outside);focus=other; click(frame.convButtons.side); assert(box:HasFocus(),'thread click')
click(other);focus=other; click(f('Button',messages.content));assert(focus==other)
hit=blank;edge('GLOBAL_MOUSE_DOWN'); focus=f('EditBox',outside);local popup=focus;edge('GLOBAL_MOUSE_UP');assert(focus==popup)
hit=outside;edge('GLOBAL_MOUSE_DOWN');hit=blank;edge('GLOBAL_MOUSE_UP');assert(focus==popup)
menu=true;click(blank);assert(focus==popup);menu=false
click(blank);assert(box:HasFocus()); box:OnEscapePressed();frame.placeRoom();assert(not focus)
frame.currentTab=2;frame.placeRoom();assert(not events.GLOBAL_MOUSE_DOWN)
frame.currentTab=1;frame.placeRoom();assert(box:HasFocus())
box.text='hello';box:OnEnterPressed();box:OnEnterPressed();assert(sends==1 and history==1 and box:HasFocus())
click(outside);ack(true);assert(not focus and box.text=='')
local main=box
local function selectSlot(k) slot=k;frame.selectAsk(k) end
WC.WindowKeys.StepConversation=function(dir) assert((dir==1)==not shift);selectSlot(slot=='' and 'l1' or '') end
main:SetFocus();main:SetText(' main draft  ');main:OnTabPressed()
local side=box;assert(side~=main and side:GetText()=='' and side:HasFocus() and #side.history==0)
side:SetText('side draft');shift=true;side:OnTabPressed();shift=false
assert(box==main and box:HasFocus() and main:GetText()==' main draft  ' and sends==1)
main:OnEnterPressed();local mainRead=ack;assert(lastRequest=='ask main main draft')
selectSlot('l1');side:OnEnterPressed();local sideRead=ack;assert(lastRequest=='ask l1 side draft')
mainRead(true);assert(side:GetText()=='side draft' and main:GetText()=='')
side:SetText('new draft');sideRead(true);assert(side:GetText()=='new draft')
side:OnEnterPressed();side:SetText('temporary');side:SetText('new draft');ack(true);assert(side:GetText()=='new draft')
side:OnEnterPressed();selectSlot('');ack(false);selectSlot('l1');assert(side:GetText()=='new draft')
side:ClearFocus();selectSlot('');assert(not focus);selectSlot('');assert(not focus)
mouse=false;frame.placeRoom();assert(not events.GLOBAL_MOUSE_UP)
focus=other;mouse=true;frame.placeRoom();assert(focus==other,'mouse mode stole another edit')
local function away() frame.SelectTab(2);focus=other end
away();tab:OnMouseDown('LeftButton');tab:OnClick();assert(box:HasFocus(),'real tab entry')
away();tab:OnMouseDown('LeftButton');focus=popup;tab:OnClick();assert(focus==popup,'tab stole popup editor')
away();shift=true;tab:OnMouseDown('LeftButton');tab:OnClick();assert(focus==other);shift=false
away();menu=true;focus=nil;tab:OnMouseDown('LeftButton');tab:OnClick();assert(not focus,'menu lost keyboard');menu=false
-- Combat guards: entering combat blurs Ask; tab switch / show / click / slot switch in combat never steals focus;
-- placeRoom updates unprotected askWell / chatWell synchronously in combat (needed for combat tab switches).
local combat = false
InCombatLockdown = function() return combat end
frame.SelectTab(2); frame.SelectTab(1); assert(box:HasFocus())
edge('PLAYER_REGEN_DISABLED'); assert(not box:HasFocus(),'combat start kept Ask focused')
frame.inCombat = true
frame.SelectTab(2); frame.SelectTab(1); assert(not box:HasFocus(),'combat tab switch stole focus')
combat = true
click(blank); assert(not box:HasFocus(),'mid-combat click stole focus')
selectSlot('l1'); assert(not box:HasFocus(),'mid-combat slot switch stole focus')
mouse = false; frame.placeRoom()
assert(not badge.mouse, 'model badge kept its mouse target in controller mode')
assert(askWell.shown == false, 'placeRoom did not hide unprotected askWell during combat')
combat = false; frame.inCombat = false; edge('PLAYER_REGEN_ENABLED')
assert(askWell.shown == false, 'askWell stays hidden out of mouse mode')
""")
print("Conversation focus: open, tab, thread, native blur, outside and back, drag, popup, Escape, Enter, controller, combat guards; independent drafts/history, both Tab directions, delayed and failed reads.")
