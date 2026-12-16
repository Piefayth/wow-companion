"""Walk the same tool page through its bound pad buttons and its painted mouse controls."""
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from wowsim.market import load_errands_route as load


def main():
    lua = load()
    lua.execute(r'''
local mouse, clock, price, count = false, 0, 20, 0
WC.Mouse = function() return mouse end
GetTime = function() return clock end
local function terms() return "Buy for " .. price .. "c" end
local function buy()
    assert(WC.Pressing(), "purchase outside the player's press")
    count = count + 1
end
local guides, inspections = 0, 0
local function items()
    local offer = { words = terms(), expect = price, secure = true, hold = WC.HOLD, fn = buy }
    return { { kind = "thing", key = "listing", name = "Listing", action = offer,
               secondary = { words = "Guide me", fn = function() guides = guides + 1 end },
               menu = { { "Inspect", function() inspections = inspections + 1 end } } },
             { kind = "command", key = "order", name = terms(), action = offer } }
end
local reads = 0
local page = { title = "Trade", items = items, verbs = function()
    return { { label = "Refresh", run = function() reads = reads + 1 end } }
end }
local t = WC.ToolPage(PAGE, page, "Parity")
t:Draw()
local function event(button, name, ...)
    local fn = button:GetScript(name)
    if fn then fn(button, ...) end
    for _, hook in ipairs(button.hooks[name] or {}) do hook(button, ...) end
end
local function macro(button, attribute)
    local text = button:GetAttribute(attribute)
    if text and text ~= "" then assert(loadstring(assert(text:match("^/run (.+)$"))))() end
end
local function hold(seconds, change)
    if PAGE.pad.crossDown() ~= "armed" then return end
    clock = clock + seconds
    if change then price = price + 1 end
    local res = PAGE.pad.crossUp()
    if res and res.press then WC.Press(res.label or "a press", res.press) end
end
for _, key in ipairs({ "listing", "order" }) do
    t.chosen = key
    t:Draw()
    assert(PAGE.pad.prompts()[1][2] == terms())
    local before = count
    hold(0.1)
    hold(1, true)
    assert(count == before, "tap or changed terms spent")
    hold(1)
    assert(count == before + 1, "a held current quote must buy once")
end
local fight = false
InCombatLockdown = function() return fight end
hold(1, false)
local beforeFight = count
assert(PAGE.pad.crossDown() == "armed")
clock = clock + 1
fight = true
local res = PAGE.pad.crossUp()
if res and res.press then WC.Press(res.label, res.press) end
assert(count == beforeFight, "fight interrupted a hold")
fight = false
t.chosen = "order"
t:Draw()
assert(PAGE.pad.crossDown() == "armed")
clock = clock + 1
GamepadMode.FrameControlsManager.isUIFocused = false
res = PAGE.pad.crossUp()
if res and res.press then WC.Press(res.label, res.press) end
assert(count == beforeFight, "focus change spent")
GamepadMode.FrameControlsManager.isUIFocused = true
local menu = PAGE.pad.menu()
assert(#menu == 1 and menu[1][1] == "Refresh")
menu[1][2]()
t.chosen = "listing"
t:Draw()
local extras = PAGE.pad.menu()
assert(#extras == 2 and extras[1][1] == "Inspect" and extras[2][1] == "Refresh")
assert(PAGE.pad.squareLabel() == "Guide me")
PAGE.pad.square()
extras[1][2]()
mouse = true
t:Draw()
local function rowClick(row, button)
    event(row, "OnMouseDown", button)
    event(row, "OnClick", button)
end
local listing = t.list:RowOf("listing")
local before = count
local chosen, opened, menus, links = 0, 0, 0, 0
local list=WC.Style.List(PAGE, function() chosen=chosen+1 end, function() opened=opened+1 end,
    function() menus=menus+1 end)
list.onDouble=function() opened=opened+1 end
local subject={}
list.clickContext=function() return page,subject end
list:View(0,300)
local a,b=items()[1],items()[1]
a.dest = WC.Row.To("item:1")
b.key="other"
list:Lay({a},0,0,0,false,function(r,e) r:SetLines(e.name) end)
local r=list:RowOf("listing")
local link=WC.ChatLink
WC.ChatLink=function() links=links+1 return false end
for _,release in ipairs({"OnClick","OnDoubleClick"}) do
    for _,button in ipairs({"LeftButton","RightButton"}) do
        for _,change in ipairs({
            function() r.entry,list.entries[1]=b,b end,
            function() a.action.expect=a.action.expect+1 end,
            function() subject={} end,
            function() a.dest.to=a.dest.to.."2" end,
            function() event(r,"OnLeave") end,
            function() event(r,"OnHide") end,
        }) do
            event(r,"OnMouseDown",button)
            change()
            event(r,release,button)
            r.entry,list.entries[1]=a,a
        end
    end
end
assert(chosen+opened+menus+links==0, "a stale press reached a mouse operation")
rowClick(r,"LeftButton")
assert(chosen==1 and opened==0 and links==1)
event(r,"OnMouseDown","LeftButton")
event(r,"OnDoubleClick","LeftButton")
assert(opened==1 and chosen==1 and links==2)
WC.ChatLink=link
rowClick(listing, "LeftButton")
event(listing, "OnMouseDown", "LeftButton")
event(listing, "OnDoubleClick", "LeftButton")
assert(t.chosen == "listing" and not listing.surface and count == before)
local dock, header, guide, inspect
for _, button in ipairs(REGIONS) do
    if type(button.action) == "table" and button:IsVisible() then
        if button:GetText() == terms() then dock = button end
        if button:GetText() == "Guide me" then guide = button end
        if button:GetText() == "Inspect" then inspect = button end
        if button:GetText() == "Refresh" and button.parent == t.head then header = button end
    end
end
assert(dock and header and guide and inspect and #t.verbs == 3)
assert(t.verbs[1].label == terms() and t.verbs[2].label == "Guide me" and t.verbs[3].label == "Inspect")
rowClick(guide, "LeftButton")
rowClick(inspect, "LeftButton")
assert(guides == 2 and inspections == 2 and count == before)
rowClick(header, "LeftButton")
assert(reads == 2, "Refresh must be reachable from the menu and header")
MenuUtil = { CreateContextMenu = function(_, fill)
    local names = {}
    fill(nil, { CreateTitle = function() end, CreateButton = function(_, text) names[#names + 1] = text end })
    assert(#names == #extras)
    for i, name in ipairs(names) do assert(name == extras[i][1], "mouse and controller menus differ") end
end }
rowClick(listing, "RightButton")
assert(count == before)
rowClick(dock, "LeftButton")
assert(count == before, "ordinary dock click reached a protected press")
MOUSE_EVENT(dock, "OnMouseDown"); MOUSE_EVENT(dock, "OnClick")
assert(count == before + 1, "named button did not buy exactly once")
local function command(change, leave)
    local button = assert(t.list:RowOf("order").surface)
    event(button, "OnMouseDown", "LeftButton")
    if change then price = price + 1 end
    if leave then event(button, "OnLeave") end
    event(button, "PreClick", "LeftButton")
    macro(button, "macrotext1")
    event(button, "PostClick", "LeftButton")
    assert(not button:GetAttribute("macrotext1"))
end
command(true)
command(false, true)
assert(count == before + 1)
command()
WCToolClick("Parity")
assert(count == before + 2, "named command must consume exactly one release")
''')

    lua.execute(r"""
CHAT = CreateFrame("Frame", nil, UIParent)
CHAT:SetAttribute("tab", 1)
SLOT, FOCUS, MOUSE, FIGHT = "one", true, false, false
local noop = function() end
BOUND = {}
WC.Saved = function() end
WC.Companion.window = function() return CHAT end
WC.Companion.built = function() return CHAT end
WC.IsFocused = function() return FOCUS end
WC.Mouse = function() return MOUSE end
WC.PanelShown = function() return true end
InCombatLockdown = function() return FIGHT end
WC.Conversations = { Label = tostring }
WC.Drawer = { Open = function() return false end, Close = noop, CancelHold = noop }
WC.ConvMenu = WC.Drawer
WC.Window = {}
WC.FocusArt = { Sync = noop }
WC.Pad = { State = function() return nil, {} end }
WC.AimCursor = noop
WC.Perf = { Wrap = function(_, fn) return fn end }
CHAT.GetWidth = function() return 400 end
CHAT.jobsLegend = { foot = { SetShown = noop, SetWidth = noop },
    legend = { Set = function(_, p) PROMPTS = p; return 1 end,
               Hold = function(_, seconds) RING=seconds end } }
CLOCK=1
GetTime = function() return CLOCK end
ClearOverrideBindings = function() BOUND = {} end
SetOverrideBindingClick = function(_, _, k, v) BOUND[k] = v end
GetBindingAction = function(k) return BOUND[k] and ("CLICK " .. BOUND[k] .. ":LeftButton") or "" end
SecureHandlerSetFrameRef = SecureHandlerSetFrameRef or noop
SecureHandlerWrapScript = SecureHandlerWrapScript or noop
WowCompanionAgentDB = {}
local jobs = { { slot="one", id=1, state="running" }, { slot="two", id=2, state="running" },
               { slot="one", id=3, state="queued" } }
WC.JobsModel = { new = function() return { jobs=jobs, Heard=function() return true end,
    Ordered=function() return jobs end, CancelJob=function(_,id) CANCELLED=id end } end }
""")
    win_addon = os.path.join(os.path.dirname(__file__), "..", "addon", "WowCompanion_Window")
    agent = os.path.join(os.path.dirname(__file__), "..", "addon", "WowCompanion_Agent")
    with open(os.path.join(win_addon, "WindowStore.lua"), encoding="utf-8") as source:
        lua.execute(source.read())
    for name in ("AgentStore.lua", "Jobs.lua"):
        with open(os.path.join(agent, name), encoding="utf-8") as source:
            lua.execute(source.read())
    lua.execute("""
WC.WindowStore.SetBuilt(CHAT); WC.WindowStore.SetWindowBuilder(function() return CHAT end); WowCompanion_ViewSlot = function() return SLOT end
CHAT.pages = { [1] = CHAT }
CHAT.pad = {
    squarePress = function(down) WC.Jobs.CancelPress(down) end,
    cancelHold = function() WC.Jobs.ResetCancel() end,
    menu = true,
    openMenu = function() end,
    prompts = function() return { WC.Jobs.CancelPrompt() } end,
}
""")
    for path in (os.path.join(win_addon, "..", "WowCompanion", "Tap.lua"), os.path.join(win_addon, "WindowKeys.lua")):
        with open(path, encoding="utf-8") as source:
            lua.execute(source.read())
    lua.execute(r"""
WC.WindowKeys.MountLegend(CHAT)
local wk = WC.Kept("Window/Keys").keys
local function tick()
    assert(not wk:GetScript("OnUpdate"))
    WC.Kept("Window/Keys").legendTimer:fire()
end
tick()
assert(BOUND.PAD3=="WCWinSquare" and BOUND.PAD4=="WCWinTriangle" and BOUND.PAD1=="WCWinCross" and not BOUND.PADLSTICK)
assert(PROMPTS[1][1]=="PAD3" and PROMPTS[1][2]=="Hold to cancel" and PROMPTS[1][3] and PROMPTS[2][2]=="More")
local function square(down)
    for _, click in ipairs(WCWinSquare.hooks.OnClick) do click(WCWinSquare, "LeftButton", down) end
end
square(true)
assert(not CANCELLED and WC.HOLD==0.8 and RING==WC.HOLD)
CLOCK=CLOCK+WC.HOLD-.01
square(false)
assert(not CANCELLED and not RING,"short press cancelled")
local function charged()
    square(true)
    assert(RING==WC.HOLD)
    CLOCK=CLOCK+WC.HOLD+.01
    tick()
    assert(not CANCELLED and PROMPTS[1][2]==WC.Style.RELEASE)
end
charged()
SLOT="two"; square(false); SLOT="one"
assert(not CANCELLED,"retargeted to another conversation")
charged()
local queue=WC.Jobs.Model().jobs
queue[3].state="running"; square(false)
assert(not CANCELLED,"queued press survived pickup")
charged()
queue[3].state="answered"; square(false)
assert(not CANCELLED,"cancel fell through to the previous job")
queue[3].state="running"
charged()
FOCUS=false; square(false); FOCUS=true
assert(not CANCELLED,"cancel after focus loss")
local menu=true
WC.ConvMenu.Open=function() return menu end
WC.ConvMenu.Close=function() menu=false end
square(true)
assert(not menu and not RING)
CLOCK=CLOCK+1
square(false)
assert(not CANCELLED,"closing the menu armed Cancel")
FIGHT=true
tick()
charged()
square(false)
assert(CANCELLED==3 and not RING)
FIGHT=false
CANCELLED=nil
square(false)
assert(not CANCELLED,"an extra release cancelled twice")
MOUSE=true; WC.Send("INPUT_MODE"); assert(not next(BOUND) and #PROMPTS==0 and not WC.Kept("Window/Keys").legendTimer)
""")


if __name__ == "__main__":
    main()
