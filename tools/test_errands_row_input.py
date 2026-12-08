"""Errands mouse/pad feedback, exercising the real plans and itinerary with frame fixtures."""
from pathlib import Path
import re
import sys

sys.path.insert(0, str(Path(__file__).resolve().parent))
from harness_errands import CORE, load


def main():
    lua = load()
    engine = (Path(CORE) / "Engine.lua").read_text(encoding="utf-8")
    lua.execute(re.search(r"(?ms)^(\s*)function WC\.Pointed\(.*?^\1end$", engine)[0])
    keys = (Path(CORE).parent / "WowCompanion_Agent" / "WindowKeys.lua").read_text(encoding="utf-8")
    lua.execute("""
WC.Window = WC.Window or {}
WC.Perf = WC.Perf or { Wrap = function(_, fn) return fn end }
WC.Companion = WC.Companion or {}
WC.Companion.window = WC.Companion.window or function() return nil end
WC.FocusArt = WC.FocusArt or { Sync = function() end }
WC.Pad = WC.Pad or { State = function() return nil, {} end }
WC.IsFocused = WC.IsFocused or function() return false end
WC.AimCursor = WC.AimCursor or function() end
WC.Focus = WC.Focus or function() end
WC.Mouse = function() return true end
""")
    lua.execute(keys)
    lua.execute("""
local mouse = true
WC.Mouse = function() return mouse end
C_Map.GetBestMapForUnit = function() return 1454 end
local function tick()
    for _, r in ipairs(REGIONS) do if r.scripts.OnUpdate then r.scripts.OnUpdate(r,.016) end end
end
TAB(PAGE)
TOOL.page.scroll:SetHeight(600)
for _, h in ipairs(PAGE.hooks.OnShow or {}) do h(PAGE) end
tick()
local t=TOOL
assert(#WC.Window.KeyPrompts({currentTab=3,pages={[3]=PAGE}})==0, "mouse footer duplicated Errands controls")
assert(#WC.Window.KeyPrompts({currentTab=1,pages={[3]=PAGE}})>0, "chat tab lost its prompts")
mouse = false
local padPrompts = WC.Window.KeyPrompts({currentTab=3,pages={[3]=PAGE}})
assert(#padPrompts > 0, "controller mode lost Errands prompts")
mouse = true
local function row(key) return assert(t.list:RowOf(key), key) end
local function lamps(expected)
    local found=0
    for _,b in pairs(t.list.painted) do
        if b.lamp:IsShown() then
            assert(b.entry.key==expected, ("unexpected lamp: %s (wanted %s)"):format(b.entry.key,tostring(expected)))
            found=found+1
        end
        -- the hover is the faint washed bronze (Style.RowHover), never gold or the lamp (2026-12-08)
        local h=b.hoverLight
        assert(h, "row without a hover light: "..b.entry.key)
        local c=h.vertexColor
        assert(c and c[1]==WC.Style.ROW_HOVER[1] and c[2]==WC.Style.ROW_HOVER[2] and c[3]==WC.Style.ROW_HOVER[3], "hover not the washed bronze: "..b.entry.key)
        assert((h.alpha or 1)<=0.35, "hover light too strong: "..b.entry.key)
    end
    assert(found==(expected and 1 or 0), "lamp missing: "..tostring(expected))
end
local function point(b)
    local old=HOVER
    HOVER=b
    if old and old.scripts.OnLeave then old.scripts.OnLeave(old) end
    if b and b.scripts.OnEnter then b.scripts.OnEnter(b) end
end
local function mode(value)
    mouse=value; WC.Send("INPUT_MODE",mouse); tick()
end
local plan,standing="plan:Town run","errand:9"
lamps(nil)
-- hover lights faintly (the HIGHLIGHT layer, shown with the mouse) and never takes the lamp
point(row(plan)); lamps(nil)
assert(row(plan).hoverLight:IsShown(), "no hover light with the mouse")
assert(row(plan).slabArt.sides[1].vertexColor[4]<1, "hover lit the plan slab as a selection")
for i=1,3 do tick() end
lamps(nil)
mode(false); lamps(t.chosen)
assert(not row(plan).hoverLight:IsShown(), "hover light shown with the controller")
mode(true); lamps(nil)
point(row(standing)); lamps(nil)
assert(t:Top().id=="plans" and not AIMED, "hover navigated or aimed")
point(t.detail); lamps(nil); t:Draw(); lamps(nil)
mode(false); lamps(t.chosen)
mode(true); lamps(nil)
point(row(plan)); row(plan).scripts.OnClick(row(plan),"LeftButton")
assert(t:Top().id=="plan:Town run", "one click didn't open plan")
point(nil); lamps(nil)
local done=row("step:1")
point(done); lamps(nil)
assert(done.dim and done.inert, "completed step accepts input")
assert(not done.hoverLight:IsShown(), "completed step lights under the pointer")
for _,key in ipairs({"step:3","step:4"}) do point(row(key)); lamps(nil) end
t:Draw(); lamps(nil)
assert(not PRESSING and not AIMED, "hovering on a step took an action")
point(t.detail); lamps(nil)
mode(false); lamps(t.chosen)
PAGE.pad.move(0,1); lamps(t.chosen)
assert(not t:Chosen().dim, "pad cursor on completed step")
mode(true); lamps(nil)
-- Exercise actual page handlers, not a simulated footer. No real auction or mail requests.
local E=WC.Errands
E.Get=function(id) return id==9 and STANDING or STEPS[id] end
local store={following="Town run"}
E.Store=function() return store end
E.SetTracker=function(shown) store.trackerHidden=not shown end
-- a click selects: the lamp stays on it while the pointer is on other rows or the panel, and the
-- panel stays its; a second click keeps it selected (no click-again-to-deselect)
local function click(key) local r=row(key); point(r); r.scripts.OnClick(r,"LeftButton") end
click("step:4"); lamps("step:4")
point(row("step:3")); t:Draw(); lamps("step:4")
assert(ERRAND_ACTION.errand==STEPS[4], "hover changed the selected errand's panel")
point(t.detail); lamps("step:4")
click("step:4"); lamps("step:4")
assert(ERRAND_ACTION.errand==STEPS[4], "a second click deselected")
click("step:3"); lamps("step:3")
click("step:3"); lamps("step:3") -- a step with nothing to press: the old toggle's case
assert(not PRESSING and not AIMED, "selecting a step took an action")
local function hit(k,btn)
    local r=row(k); r.scripts.OnClick(r,btn or "LeftButton")
end
-- The hardware surface is clipped independently, never anchored or parented to the scroll tree.
local action=ERRAND_ACTION
assert(action:GetParent():GetParent()==UIParent)

local marker
for _,r in ipairs(REGIONS) do
    if r.scripts.OnUpdate and r.scripts.OnHide and r.parent and r.parent.parent and r.parent.parent.parent==t.detail then marker=r end
end
assert(marker)
local panelScroll=marker.parent.parent
panelScroll.GetRect=function() return 20,80,400,360 end
panelScroll.GetFrameStrata=function() return "DIALOG" end
local my=100;marker.GetRect=function() return 36,my,1,1 end
local function event(r,k,...)
    if r.scripts[k] then r.scripts[k](r,...) end
    for _,h in ipairs(r.hooks[k] or {}) do h(r,...) end
end
local function clickAction(held)
    event(action,"OnMouseDown","LeftButton")
    if held then BASE = BASE + held end
    event(action,"PreClick","LeftButton")
end
local menu
local function node()
    local m={}
    function m:CreateTitle(title) self.title=title end
    function m:CreateButton(word,fn) local sub=node();sub.fire=fn;self[word]=sub;return sub end
    return m
end
MenuUtil={CreateContextMenu=function(owner,fn) menu=node();fn(owner,menu) end}
local removed
E.Remove=function(id) removed=id end
hit("step:4","RightButton")
assert(not removed and menu.title==STEPS[4].text)
local confirm=menu["Remove errand"]["Confirm removal"].fire
STEPS[4].doneAt=3;confirm();assert(not removed);STEPS[4].doneAt=nil
hit("step:4","RightButton");menu["Remove errand"]["Confirm removal"].fire();assert(removed==4)
local itinerary=t:Top()
hit("step:3");assert(t:Top()==itinerary and not AIMED and not action:IsShown(), "guide-only step is not another page")
hit("step:4")
point(row("step:3"));t:Draw()
assert(t:Top()==itinerary and action.errand==STEPS[4] and action:IsShown() and not PRESSING and not action:GetAttribute("macrotext1"))
event(action,"OnMouseDown","LeftButton");event(action,"OnLeave");event(action,"PreClick","LeftButton")
assert(not PRESSING and not action:GetAttribute("macrotext1"))
my=40;marker.scripts.OnUpdate(marker);assert(not action:IsShown(),"scrolled-off command intercepts clicks")
my=100;marker.scripts.OnUpdate(marker);assert(action:IsShown());clickAction();assert(PRESSING==4 and action:GetAttribute("macrotext1")==STEPS[4].press.macro)
event(action,"PostClick"); assert(not action:GetAttribute("macrotext1"))
hit("step:4","RightButton");menu["Guide here"].fire();assert(AIMED==4 and t:Top()==itinerary)
-- Simulate the client's restricted state callback on combat entry.
local fight=false;InCombatLockdown=function() return fight end
event(action,"OnMouseDown","LeftButton");fight=true
assert(loadstring("return function(self,newstate) "..action:GetAttribute("_onstate-fight").." end"))()(action,"combat")
assert(not action:IsShown() and not action:GetAttribute("macrotext1")); event(action,"OnHide")
mode(false);assert(t:Top().id=="plan:Town run" and not action:IsShown())
fight=false;mode(true)
-- An unchanged fixed post has one named commit; any altered quote must be reviewed.
local ep,can=E.PressOf,E.CanPress
local price,acted=40,0
STEPS[4].done.posted={item=7,count=1}
local function quote()
    return {words="Post",expect=tostring(price),secure=true,hold=.8,fn=function() assert(WC.Pressing());acted=acted+1 end},tostring(price)
end
E.PostOffer=quote;E.PressOf=quote;E.CanPress=function() return true end
hit("step:4");event(action,"OnMouseDown","LeftButton");BASE=BASE+1;price=41;event(action,"PreClick","LeftButton");assert(acted==0)
t:Draw();clickAction(.1);assert(not action:GetAttribute("macrotext1") and acted==0,"short click bypassed hold safety")
clickAction(1);assert(loadstring(action:GetAttribute("macrotext1"):sub(6)))();event(action,"PreClick","LeftButton");assert(acted==1)
event(action,"PostClick");t:Pop()
E.PressOf,E.CanPress=ep,can
-- Closed house: neither navigation nor spend, even on a valid shopping errand.
t:Home();hit(plan)
local buy=STEPS[5]
buy.done.bought={item=3730,count=200,got=7}
WC.Market={Open=function() return nil end}
hit("step:5");clickAction()
assert(t:Top()==itinerary or t:Top().id==itinerary.id)
assert(not action:GetAttribute("macrotext1") and PRESSING==4)
WC.Market.Open=function() return "Horde" end
LOOK={id=3730,commodity=true,rows={{each=100,units=40},{each=120,units=200}}}
t:Draw(); local initial=#PRESSED
clickAction(.1); assert(not action:GetAttribute("macrotext1"), "short click bypassed buy hold safety")
clickAction(1)
local cmd=action:GetAttribute("macrotext1")
assert(cmd=="/run WCErrandAccept()" and #PRESSED==initial)
LOOK.rows[2].each=121;assert(loadstring(cmd:sub(6)))();assert(#PRESSED==initial,"price changed before execution")
event(action,"PostClick");t:Draw();clickAction(1)
cmd=action:GetAttribute("macrotext1");assert(loadstring(cmd:sub(6)))();assert(loadstring(cmd:sub(6)))()
assert(#PRESSED==initial+1 and PRESSING==5 and PRESSED_IN[#PRESSED_IN] and t:Top().id==itinerary.id,"errand click failed, doubled or navigated")
event(action,"PostClick");LOOK=nil;WC.Market.Open=function() return nil end
buy.press.macro=buy.press.macro.."\\n/run custom()"
local ok,why=E.CanPress(buy);assert(not ok and why=="Not here","custom purchase was enabled away")
t:Pop()
-- The tracked plan can be absent, but the tracker switch must still exist.
t:Home();local front=t:Top();hit("errand:9");assert(t:Top()==front and AIMED==4)
hit("errand:9","RightButton");menu["Guide here"].fire();assert(AIMED==9 and t:Top()==front)
E.List=function() return {} end;t:Draw();assert(#t.items==0)
local toggle
for _,r in ipairs(REGIONS) do if r.GetText and r:GetText()=="Hide tracker" and r:IsVisible() then toggle=r end end
assert(toggle);toggle.scripts.OnClick(toggle);assert(store.trackerHidden and toggle:GetText()=="Show tracker")
mode(false);assert(not toggle:IsShown())
""")
    print("Errands rows: idle, slab, transfer, idle panel, mode change, click, done step, refresh, controller; native actions, stale terms, secure macro, removal, tracker, combat.")


if __name__ == "__main__":
    main()
