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
local function items()
    local offer = { words = terms(), expect = price, secure = true, hold = WC.HOLD, fn = buy }
    return { { kind = "thing", key = "listing", name = "Listing", press = offer },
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
local menu = PAGE.pad.menu()
assert(#menu == 1 and menu[1][1] == "Refresh")
menu[1][2]()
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
local dock, header
for _, button in ipairs(REGIONS) do
    if button.action and button:IsVisible() then
        if button.label == terms() then dock = button end
        if button.label == "Refresh" and button.parent == t.head then header = button end
    end
end
assert(dock and header and #t.verbs == 1)
rowClick(header, "LeftButton")
assert(reads == 2, "Refresh must be reachable from the menu and header")
MenuUtil = { CreateContextMenu = function(_, fill)
    local names = {}
    fill(nil, { CreateTitle = function() end, CreateButton = function(_, text) names[#names + 1] = text end })
    assert(#names == 1 and names[1] == "Refresh", "cost appeared in the context menu")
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


if __name__ == "__main__":
    main()
