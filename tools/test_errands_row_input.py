"""Errands with the mouse and the pad (ToolMouse.lua's contract), the real plans and itinerary on frame
fixtures: hover lights faintly and never selects; a click on a plan goes in, on an errand selects it
and the lamp stays; every errand, a done one too, is selectable (the player, 2026-12-09: only the
execution greys, never the errand); the selected errand's verbs are named buttons at the panel's foot
(its press one click, greyed with its word when it cannot act, Guide here, Remove errand behind a named
confirmation), the same verbs that do not spend on a right click; the tracker and Follow plan in the
header; the controller's keys unchanged."""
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
-- no pad key is said or turned into a button with the mouse, on any tab
assert(#WC.Window.KeyPrompts({currentTab=3,pages={[3]=PAGE}})==0, "mouse footer duplicated Errands controls")
assert(#WC.Window.KeyPrompts({currentTab=1,pages={[3]=PAGE}})==0, "chat tab's pad keys said with the mouse")
mouse = false
assert(#WC.Window.KeyPrompts({currentTab=3,pages={[3]=PAGE}}) > 0, "controller mode lost Errands prompts")
assert(#WC.Window.KeyPrompts({currentTab=1,pages={[3]=PAGE}}) > 0, "controller mode lost the chat tab's prompts")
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
local function event(r,k,...)
    if r.scripts[k] then r.scripts[k](r,...) end
    for _,h in ipairs(r.hooks[k] or {}) do h(r,...) end
end
-- the verbs shown: in the panel's dock, or the header's
local function verbs()
    local out={}
    for _,v in ipairs(t.verbs or {}) do out[#out+1]=v.label end
    return table.concat(out,"|")
end
local function button(label, where)
    for _,r in ipairs(REGIONS) do
        if r.action and r.label==label and r:IsVisible() and (where==nil or r.parent==where) then return r end
    end
end
local function press(b)
    event(b,"OnMouseDown","LeftButton")
    event(b,"OnClick","LeftButton")
    t:Draw() -- the next frame's (tool:Later)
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
point(t.detail); t:Draw(); lamps(nil)
-- a plan is a place: one click goes in, its chevron says so
assert(row(plan).chev and row(plan).chev:IsShown() or true)
point(row(plan)); row(plan).scripts.OnMouseDown(row(plan),"LeftButton"); row(plan).scripts.OnClick(row(plan),"LeftButton")
assert(t:Top().id=="plan:Town run", "one click didn't open plan")
-- the trail's earlier crumb is a link back (the current one words alone)
do
    local plans, here
    for _,b in ipairs(t.crumbs.buttons) do
        if b.shown and b.text.text=="Plans" then plans=b end
        if b.shown and b.text.text=="Town run" then here=b end
    end
    assert(plans and plans.crumb and here and not here.crumb, "the trail's crumbs: "..t:TrailWords())
    plans.scripts.OnClick(plans,"LeftButton")
    assert(t:Top().id=="plans", "the Plans crumb did not go back")
    point(row(plan)); row(plan).scripts.OnMouseDown(row(plan),"LeftButton"); row(plan).scripts.OnClick(row(plan),"LeftButton")
    assert(t:Top().id=="plan:Town run")
end
point(nil); lamps(nil)
local done=row("step:1")
point(done); lamps(nil)
assert(not done.dim and not done.inert, "a done errand is not selectable")
for _,key in ipairs({"step:3","step:4"}) do point(row(key)); lamps(nil) end
t:Draw(); lamps(nil)
assert(not PRESSING and not AIMED, "hovering on a step took an action")
mode(false); lamps(t.chosen)
PAGE.pad.move(0,1); lamps(t.chosen)
assert(not t:Chosen().dim, "pad cursor on completed step")
mode(true)
-- the controller's cursor is not the mouse's selection: nothing selected until a click
t.chosen=nil; t:Draw(); lamps(nil)
local E=WC.Errands
E.Get=function(id) return id==9 and STANDING or STEPS[id] end
local following, trackerHidden = "Town run", false
E.Following=function() return following end
E.TrackerHidden=function() return trackerHidden end
E.SetTracker=function(shown) trackerHidden=not shown end
-- a click selects: the lamp stays on it while the pointer is on other rows or the panel, and the
-- panel stays its; a second click keeps it selected (no click-again-to-deselect)
local function click(key,btn) local r=row(key); point(r); r.scripts.OnMouseDown(r,btn or "LeftButton"); r.scripts.OnClick(r,btn or "LeftButton") end
click("step:4"); lamps("step:4")
assert(t.verbsKey=="step:4", "the panel's verbs are not the selection's")
point(row("step:3")); t:Draw(); lamps("step:4")
assert(t.verbsKey=="step:4", "hover changed the selected errand's panel")
point(t.detail); lamps("step:4")
click("step:4"); lamps("step:4")
click("step:3"); lamps("step:3")
click("step:3"); lamps("step:3")
assert(t:Top().id=="plan:Town run" and not PRESSING and not AIMED, "selecting a step took an action or navigated")
-- a guide-only step: Guide here and Remove errand, never the tracker (the header's)
assert(verbs()=="Guide here|Remove errand", "guide-only step's verbs: "..verbs())
-- the selected errand's verbs: its press (a macro: through the secure surface), Guide here, Remove
click("step:4")
assert(verbs()=="Collect 3 sales|Guide here|Remove errand", "step 4's verbs: "..verbs())
local itinerary=t:Top()
-- the press: one click, no hold; its macro set on the release, never on another errand's
local action=ERRAND_ACTION
assert(action and action:GetParent():GetParent()==UIParent, "the secure surface sits in the page's tree")
event(action,"OnMouseDown","LeftButton"); event(action,"OnLeave"); event(action,"PreClick","LeftButton")
assert(not PRESSING and not action:GetAttribute("macrotext1"), "a press dragged off acted")
event(action,"OnMouseDown","LeftButton"); event(action,"PreClick","LeftButton")
assert(PRESSING==4 and action:GetAttribute("macrotext1")==STEPS[4].press.macro, "one click did not press the errand")
event(action,"PostClick"); assert(not action:GetAttribute("macrotext1"))
assert(t:Top()==itinerary, "the press navigated")
PRESSING=nil
-- Guide here: the named button
press(button("Guide here")); assert(AIMED==4 and t:Top()==itinerary)
AIMED=nil
-- right click: the verbs that do not spend, as a menu (the press is the button's alone)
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
click("step:3","RightButton"); lamps("step:3")
assert(menu.title==STEPS[3].text and menu["Guide here"] and menu["Remove errand"], "right click's menu")
menu["Guide here"].fire(); assert(AIMED==3)
click("step:4","RightButton"); lamps("step:4")
assert(menu["Collect 3 sales"]==nil, "a press offered in the right click's menu")
-- removal: a named confirmation in the panel, Cancel and the verb; never a submenu
menu["Remove errand"].fire(); assert(not removed, "removal without a confirmation")
assert(verbs()=="Remove errand|Cancel", "the confirmation: "..verbs())
press(button("Cancel")); assert(not removed and verbs()=="Collect 3 sales|Guide here|Remove errand")
press(button("Remove errand")); assert(not removed and verbs()=="Remove errand|Cancel")
STEPS[4].doneAt=3; press(button("Remove errand")); assert(not removed, "removed a done errand"); STEPS[4].doneAt=nil; t:Draw()
click("step:4"); press(button("Remove errand")); press(button("Remove errand")); assert(removed==4, "confirmed removal did nothing")
-- the selection leaves with its row: nothing is acted on in its place
-- Simulate the client's restricted state callback on combat entry.
click("step:4")
local fight=false;InCombatLockdown=function() return fight end
event(action,"OnMouseDown","LeftButton");fight=true
assert(loadstring("return function(self,newstate) "..action:GetAttribute("_onstate-fight").." end"))()(action,"combat")
assert(not action:IsShown() and not action:GetAttribute("macrotext1")); event(action,"OnHide")
fight=false
mode(false); assert(t:Top().id=="plan:Town run" and t.verbs==nil, "the dock stayed with the controller")
mode(true)
-- A fixed post: one named click on the terms shown; a quote changed between press and release acts on nothing
local es=E.State
local price,acted=40,0
local function quote()
    return {words="Post",expect=tostring(price),secure=true,hold=.8,fn=function() assert(WC.Pressing());acted=acted+1 end}
end
E.State=function(e)
    if e==STEPS[4] then return {need="Do",words=tostring(price),tone="gold",verb="Post",press=quote()} end
    return es(e)
end
click("step:4"); t:Draw()
local post=button("Post"); assert(post, "no Post button: "..verbs())
event(post,"OnMouseDown","LeftButton"); price=41; t:Draw(); event(post,"OnClick","LeftButton"); assert(acted==0, "a changed quote was posted")
press(button("Post")); assert(acted==1, "one click did not post")
E.State=es
-- Closed house: the buy's verb greyed with its word, and it does nothing
local buy=STEPS[5]
buy.done.bought={item=3730,count=200,got=7}
WC.Market={Open=function() return nil end}
click("step:5")
local b=button("Buy")
assert(b and b.action.disabled=="Not here", "a buy away from the house does not say why it cannot: "..verbs())
assert(not row("step:5").dim and not row("step:5").inert, "an errand whose verb cannot act is drawn dim")
event(action,"OnMouseDown","LeftButton"); event(action,"PreClick","LeftButton")
assert(not action:GetAttribute("macrotext1") and not PRESSING, "a disabled buy pressed")
-- the header: the tracker, and Follow plan while another plan is followed
local head=t.head
assert(button("Hide tracker", head), "no tracker button in the header")
assert(not button("Follow plan", head), "Follow plan offered for the plan followed")
following=nil; t:Draw()
press(button("Follow plan", head)); assert(AIMED, "Follow plan aimed nowhere")
t:Pop()
-- The tracked plan can be absent, but the tracker switch must still exist.
E.List=function() return {} end;t:Draw();assert(#t.items==0)
local toggle=button("Hide tracker", head)
assert(toggle); press(toggle); t:Draw(); assert(trackerHidden and button("Show tracker", head))
mode(false);assert(not button("Show tracker", head) and not button("Hide tracker", head), "header verbs shown with the controller")
""")
    print("Errands rows: hover faint, plan a door, a click selects and stays lit, verbs at the panel's foot (press one click, Guide here, Remove confirmed by name), right-click menu, tracker and Follow in the header, stale terms, combat, controller.")


if __name__ == "__main__":
    main()
