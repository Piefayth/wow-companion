WC.Mouse = function() return true end
local R, long, working, old = WC.Row, false, false, "now"
local thing = R.Thing {key="x", name="Selected", menu={{"Open notes", function() end}}}
local specs = {thing}
local place = {title="Stability", items=function() return specs end,
    head=function() return "1g", old end,
    progress=function() if working then return 1, 2 end end,
    panel=function(t)
        t:ShowChart(true)
        if long then t:Form("x", "Details", {R.Field {key="amount", name="Amount"}}) end
        t:Lines(long and {{text="New information"}, {text="Another line"}} or {})
    end}
local t = WC.ToolPage(PAGE, place, "Stability")
t.body:SetHeight(500)
t.page.scroll:SetHeight(150)
t:Draw()
assert(t.page.content:GetHeight() <= t.page.scroll:GetHeight())
local w, h, dock = t.page.content:GetWidth(), t.chart:GetHeight(), t.verbHeight
assert(w == t.page.rows:GetWidth() - WC.ScrollBar.ROOM and h > 0 and dock > 0)
local room, lay = nil, t.header.trail.Lay
t.header.trail.Lay = function(self, names, x, width) room = width; return lay(self,names,x,width) end
t:Draw()
local firstRoom = room
for i=2,100 do specs[i] = R.Fact {name="Overflow", key=i} end
t.chosen, long, working, old = "x", true, true, "several hours ago"
t:Draw()
assert(t.page.content:GetHeight() > t.page.scroll:GetHeight())
assert(#t.verbs == 1 and t.chart:GetHeight() == h and t.verbHeight == dock)
assert(t.page.content:GetWidth() == w and room == firstRoom)
specs[1], specs[2] = specs[2], R.Thing {key="replacement", name="Replacement"}
for i=#specs,3,-1 do specs[i]=nil end
t:Draw()
assert(#t.items==2 and t.items[2].key=="replacement" and t.page.content:GetWidth()==w)
assert(not thing.ident and not thing._mw and not thing.chevron)
for k in pairs(thing) do assert(k=="key" or k=="kind" or k=="name" or k=="menu") end
