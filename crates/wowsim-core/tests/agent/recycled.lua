local K = WC.Kept("Panels/Panel")
MOUSE = true
WC.PanelBuild.Build = function()
    return { title="Items", items={
        WC.Row.Thing({key="a",name="A",dest=WC.Row.To("item:8170")}),
        WC.Row.Thing({key="b",name="B",dest=WC.Row.To("item:14047")}),
    } }
end
PANEL({title="Items"})
local list = K.ui.list
local row = list.painted[1]
local a, b = row.entry, list.painted[2].entry
assert(a.kind=="thing" and b.kind=="thing")
local choose = WC.Panel.OnChoose
local chosen, opened
WC.Panel.OnChoose=function(it) chosen=it choose(it) end
WC.Panel.OnOpen=function(it) opened=it end
local function click(script) row:GetScript(script)(row, "LeftButton") end
click("OnMouseDown")
row.entry,list.entries[row.at]=b,b
click("OnClick")
assert(not chosen and not opened)
row.entry,list.entries[row.at]=a,a
click("OnMouseDown")
click("OnClick")
assert(chosen==a and not opened, "the selection redraw cannot dispatch a second operation")
