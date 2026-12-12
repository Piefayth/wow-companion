"""Home Search via a real painted row in the planted full-window fixture, not FX.search().
Only the EditBox's native focus/text notifications and optional keyboard close are simulated.
"""
from pathlib import Path
import sys
from unittest.mock import patch
sys.path.insert(0, str(Path(__file__).resolve().parent))
import harness_compendium as window

KEYBOARD = """
SimpleControllerKeyboard = {
    OnClosed=function(fn) assert(not keyboardClosed); keyboardClosed=fn end,
    Edit=function() error("Search opened the optional keyboard") end,
}
"""

def case(mouse, keyboard):
    with patch.object(window, "GAME", window.GAME + (KEYBOARD if keyboard else "")):
        lua, _ = window.setup(480815610, plant=True, claims=True)
    lua.globals().MOUSE = mouse
    return lua.execute(r"""
local c,p=HarvestChecklist,BOOKPAGE
local u,n,fx=c.BookUI,c.BookNav,c.BookIndex
local box=WowCompanionFindBox
GameTooltip.SetItemByID=function() end -- native tooltip method missing from the frame stand-in
local focused, caret
box.SetFocus=function(self) assert(self:IsVisible()); focused=self end
box.ClearFocus=function(self)
    if focused then focused=nil; self:GetScript("OnEditFocusLost")(self) end
end
box.SetCursorPosition=function(_,pos) caret=pos end
local set=box.SetText
box.SetText=function(self,t)
    local changed=self:GetText()~=t
    set(self,t)
    if changed then self:GetScript("OnTextChanged")(self,false) end
end
local function input(t)
    assert(focused==box and box:IsVisible() and u.editor.typing,"no focused editor for native input")
    caret=#t; set(box,t); box:GetScript("OnTextChanged")(box,true)
end
local function tick()
    for _,f in ipairs(FRAMES) do
        local fn=f:GetScript("OnUpdate")
        if fn and f:IsVisible() then fn(f,0.05) end
    end
    local due=TIMERS; TIMERS={}; for _,fn in ipairs(due) do fn() end
end
local function row(key)
    for _,b in ipairs(u.rowPool) do if b:IsVisible() and b.entry.key==key then return b end end
end
local function home() assert(c.BookSet()=="home" and n:Depth()==1) end
local function activate(b)
    assert(b and b.stop,"painted row not actionable")
    if MOUSE then
        -- a thing found: a click selects it, a double-click opens it (a door's one click goes in)
        b:GetScript("OnEnter")(b)
        b:GetScript("OnClick")(b,"LeftButton")
        if b.stop and b.stop==u.sel then b:GetScript("OnDoubleClick")(b,"LeftButton") end
    else
        for i=1,8 do
            if b.isLit then break end
            p.pad.move(0,b.stop<u.sel and -1 or 1)
        end
        assert(b.isLit and HarvestChecklist.BookList.padStop()==b.stop,"target is not the lit row")
        if b.entry.kind=="field" then
            local prompt
            for _,v in ipairs(p.pad.prompts()) do if v[1]=="PAD1" then prompt=v[2] end end
            assert(b.field.lit[1]:IsShown() and prompt=="Search")
        end
        p.pad.crossDown()
    end
end
local function edit()
    home()
    local r=assert(row("home:find"),"Home lacks painted Search")
    activate(r)
    assert(focused==box and u.editor.typing and box:IsVisible() and u.editor.boxRow==r)
end
local function released()
    assert(not focused and not u.editor.typing and not box:IsShown(),"editor did not release")
end
local fieldTop
local function pending(q)
    home(); assert(fx.want==q and box:GetText()==q and u.editor.typing and focused==box)
    local r=assert(row("home:find"))
    assert(r.oy==fieldTop and box.anchor==r and caret==#q,"editing position changed")
    assert(r==u.editor.boxRow and box.covers==r.name and r.name:GetText()==q and (MOUSE or r.isLit))
    for _,it in ipairs(u.items) do assert(it.note~="0 matches","false miss while pending") end
end
WINDOW=CreateFrame("Frame"); p:Show(); p:GetScript("OnShow")(p)
edit(); fieldTop=row("home:find").oy; assert(not fx.built,"fixture already warm")
input("unmatched old words"); input("claimed cloth")
local waited=0
for i=1,6000 do
    if row("item:159") and fx.query=="claimed cloth" then break end
    pending("claimed cloth")
    assert(not row("item:159"),"published a hit for the wrong query")
    if u.header.progress:IsVisible() then waited=waited+1 end
    tick()
end
assert(waited>0 and row("item:159") and fx.query=="claimed cloth","cold hit never published")
pending("claimed cloth")
-- A new warm query keeps the previous answer whole until its replacement publishes.
input("ware 200"); pending("ware 200"); assert(fx.job and row("item:159"))
for i=1,400 do
    if not fx.job then break end
    pending("ware 200"); assert(row("item:159")); tick()
end
for i=1,20 do if row("item:200") and not row("item:159") then break end; tick() end
assert(row("item:200") and not row("item:159") and fx.query=="ware 200","second query did not replace the first")
box:GetScript("OnEnterPressed")(box); released()
activate(row("item:200")); assert(n:Top().place.key=="item:200" and n:Depth()==2)
tick()
if MOUSE then assert(u.header.back:IsVisible()); u.header.back:GetScript("OnClick")(u.header.back) else p.pad.circle() end
tick(); home(); assert(row("item:200") and fx.want=="ware 200")
edit(); assert(box:GetText()=="ware 200" and caret==#"ware 200")
box:ClearFocus(); released()
if SimpleControllerKeyboard then
    assert(keyboardClosed,"optional keyboard close not registered")
    edit(); keyboardClosed(p); assert(focused==box); keyboardClosed(box); released()
end
edit()
p:Hide(); p:GetScript("OnHide")(p); released()
p:Show(); p:GetScript("OnShow")(p); tick(); home()
assert(row("home:find").name:GetText()=="ware 200")
if MOUSE then
    assert(u.clearFind:IsVisible()); u.clearFind:GetScript("OnClick")(u.clearFind,"LeftButton")
else
    p.pad.circle()
end
tick(); assert(fx.want=="" and row("home:nearby"))
edit(); input("claimed cloth")
if MOUSE then
    assert(u.clearFind:IsVisible()); u.clearFind:GetScript("OnClick")(u.clearFind,"LeftButton")
    assert(focused==box and box:GetText()=="" and row("home:nearby")); input("claimed cloth")
end
box:GetScript("OnEscapePressed")(box); released()
for i=1,50 do tick() end
home(); assert(fx.want=="" and fx.query=="" and not fx.job and row("home:nearby") and not row("item:159"))
-- A stale, still-painted action may not start editing after combat begins.
local r=row("home:find")
InCombatLockdown=function() return true end
if MOUSE then r:GetScript("OnClick")(r,"LeftButton") else
    assert(r.isLit)
    for _,v in ipairs(p.pad.prompts()) do assert(v[1]~="PAD1") end
    p.pad.crossDown()
end
released(); home()
return waited
""")

if __name__ == "__main__":
    errors=[]
    for m in (False,True):
        for k in (False,True):
            try: print("mouse",m,"keyboard",k,"pending frames with status",case(m,k))
            except Exception as e: errors.append(f"mouse={m} keyboard={k}: {e}")
    if errors: raise AssertionError("\n".join(errors))
