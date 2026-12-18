WC.Mouse = function() return true end
local page, term, count = {}, "A", 0
local owner = {name="TestConfirm", Top=function() return page end, Later=function() end}
WC.RowOwner(owner.name, owner)
local dock = WC.VerbDock(PAGE, owner, {wrap=true})
assert(dock:Reserve(0)==0 and dock:Reserve(1)<dock:Reserve(2))
function owner:Draw()
    dock:Lay({{label="Spend", secure=true, confirm="Spend gold?", token=term,
        run=function() count=count+1 end}}, "item", 240)
end
owner:Draw()
local b = dock.buttons[1]
local function click()
    MOUSE_EVENT(b, "OnMouseDown")
    MOUSE_EVENT(b, "OnClick")
end
click()
assert(count==0 and owner.confirming and b.surface:IsVisible())
MOUSE_EVENT(b, "OnMouseDown")
term = "B"
MOUSE_EVENT(b, "OnClick")
assert(count==0 and not owner.confirming)
click()
assert(count==0 and owner.confirming)
click()
assert(count==1 and not owner.confirming)
