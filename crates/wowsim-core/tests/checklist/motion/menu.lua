-- A parked pointer must leave the controller selection alone.
local chosen = 0
local parent = CreateFrame("Frame", nil, UIParent)
local list = WC.Style.List(parent, function() chosen = chosen + 1 end, function() end)
list.clickContext = function() return "page" end
list:View(0, 300)
list:Lay({ { key="a", name="Item A", tip="item:123", dim=true } }, 0, 0, 0, false, function(row, e)
    row:SetLines(e.name)
    row:SetDim(true)
    row:SetInert(true)
end)
local r = list:RowOf("a")
SET_MOUSE(false)
if r.scripts.OnEnter then r.scripts.OnEnter(r) end
assert(chosen == 0, "Style.List OnEnter hijacked controller selection")

-- Shift-click still links a dim, inert Counter row.
SET_MOUSE(true); LINK_ON = true
r.scripts.OnMouseDown(r, "LeftButton")
r.scripts.OnClick(r, "LeftButton")
assert(#LINKED == 1 and LINKED[1] == "item:123", "Shift-click failed on dim/inert row")
LINK_ON = false

BIND_CALLS = 0
WC.ConvMenu.Show({ { "Action", function() end } }, UIParent)
assert(BIND_CALLS == 0, "ConvMenu set pad override bindings in mouse mode")
assert(WC.ConvMenu.Open())
SET_MOUSE(false)
WC.Send("INPUT_MODE", false)
assert(not WC.ConvMenu.Open(), "ConvMenu stayed open across INPUT_MODE transition")

-- Only the gamepad intercepts the Blizzard bags.
local bags = CreateFrame("Frame", "SCBagsTest", UIParent)
bags:Hide()
SET_PAD(false)
SimpleControllerBags.Open(bags)
assert(SimpleControllerBagsRider:GetAttribute("padMode") == false)
assert(ContainerFrameCombinedBags.alpha == 1, "Blizzard bags hidden in mouse mode")
assert(SimpleControllerBagsRider:GetAttribute("_onshow"):find('GetAttribute("padMode")', 1, true))
local function edge(f, attr, name, value)
    local fn = assert(loadstring(f:GetAttribute(attr)))
    setfenv(fn, setmetatable({ self=f, name=name, value=value }, { __index=_G }))
    fn()
end
SET_PAD(true)
FIRE("INPUT_DEVICE_INTERFACE_TRANSITION")
CharacterFrame:Hide()
SimpleControllerBagsPanelRider:Hide()
edge(SimpleControllerBagsRider, "_onshow")
SET_PAD(false)
FIRE("INPUT_DEVICE_INTERFACE_TRANSITION")
edge(SimpleControllerBagsClock, "_onattributechanged", "state-tick", 0)
assert(not bags:IsShown() and ContainerFrameCombinedBags:IsShown(), "mouse inherited a controller bag opening")
