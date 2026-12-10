"""Walk the same tool page through its bound pad buttons and its painted mouse controls."""
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from harness_errands import load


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
    return { { kind = "thing", key = "listing", name = "Listing", press = offer,
               square = { words = "Guide me", fn = function() guides = guides + 1 end },
               menu = { { "Inspect", function() inspections = inspections + 1 end } } },
             { kind = "command", key = "order", name = terms(), press = offer } }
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
    local button = assert(_G[PAGE.pad.crossButton()])
    event(button, "PreClick", "LeftButton", true)
    clock = clock + seconds
    if change then price = price + 1 end
    event(button, "PreClick", "LeftButton", false)
    macro(button, "macrotext")
    event(button, "PostClick", "LeftButton", false)
end
for _, key in ipairs({ "listing", "order" }) do
    t.chosen = key
    t:Draw()
    assert(PAGE.pad.prompts()[1][2] == terms())
    local before = count
    PAGE.pad.cross()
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
local button = assert(_G[PAGE.pad.crossButton()])
event(button, "PreClick", "LeftButton", true)
clock = clock + 1
fight = true
event(button, "PreClick", "LeftButton", false)
macro(button, "macrotext")
assert(count == beforeFight, "fight interrupted a hold")
fight = false
event(button, "PreClick", "LeftButton", true)
clock = clock + 1
GamepadMode.FrameControlsManager.isUIFocused = false
event(button, "PreClick", "LeftButton", false)
macro(button, "macrotext")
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
rowClick(listing, "LeftButton")
event(listing, "OnDoubleClick", "LeftButton")
assert(t.chosen == "listing" and not listing.surface and count == before)
local dock, header, guide, inspect
for _, button in ipairs(REGIONS) do
    if button.action and button:IsVisible() then
        if button.label == terms() then dock = button end
        if button.label == "Guide me" then guide = button end
        if button.label == "Inspect" then inspect = button end
        if button.label == "Refresh" and button.parent == t.head then header = button end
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
CHAT.currentTab = 1
SLOT, FOCUS, MOUSE, FIGHT = "one", true, false, false
local noop = function() end
BOUND = {}
WC.Companion.window = function() return CHAT end
WC.IsFocused = function() return FOCUS end
WC.Mouse = function() return MOUSE end
WC.PanelShown = function() return true end
InCombatLockdown = function() return FIGHT end
WowCompanion_ViewSlot = function() return SLOT end
WC.Conversations = { Label = tostring }
WC.ConvMenu = { BUTTON = "More", Open = function() return false end }
WC.Window = { KeyPrompts = function() return {} end }
WC.RowPrompt = noop
WC.Perf = { Wrap = function(_, fn) return fn end }
CHAT.GetWidth = function() return 400 end
CHAT.jobsLegend = { foot = { SetShown = noop, SetWidth = noop },
    legend = { Set = function(_, p) PROMPTS = p; return 1 end } }
GetTime = function() return 1 end
ClearOverrideBindings = function() BOUND = {} end
SetOverrideBindingClick = function(_, _, k, v) BOUND[k] = v end
WC.Keys = function(_, map)
    if InCombatLockdown() then return end
    ClearOverrideBindings()
    for k, v in pairs(map or {}) do SetOverrideBindingClick(nil, true, k, v) end
end
WowCompanionAgentDB = {}
local jobs = { { slot="one", id=1, state="running" }, { slot="two", id=2, state="running" },
               { slot="one", id=3, state="queued" } }
WC.JobsModel = { new = function() return { jobs=jobs, Heard=function() return true end,
    Ordered=function() return jobs end, CancelJob=function(_,id) CANCELLED=id end } end }
""")
    agent = os.path.join(os.path.dirname(__file__), "..", "addon", "WowCompanion_Agent")
    with open(os.path.join(agent, "Jobs.lua"), encoding="utf-8") as source:
        lua.execute(source.read())
    lua.execute(r"""
local function tick() WCJobsKeys:GetScript("OnUpdate")(WCJobsKeys, 1) end
tick()
assert(BOUND.PAD3=="WCJobsCancelKey" and BOUND.PAD4=="More" and not BOUND.PAD1 and not BOUND.PADLSTICK)
assert(PROMPTS[1][2]=="Cancel" and PROMPTS[2][2]=="More")
WCJobsCancelKey:GetScript("OnClick")(); assert(CANCELLED==3)
CHAT.currentTab=2; tick(); assert(not next(BOUND))
CHAT.currentTab=1; tick(); assert(BOUND.PAD4=="More")
MOUSE=true; tick(); assert(not next(BOUND) and #PROMPTS==0)
""")


if __name__ == "__main__":
    main()
