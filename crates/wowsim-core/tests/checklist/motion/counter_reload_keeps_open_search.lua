TAB(PAGE)
for _, fn in ipairs(PAGE.hooks.OnShow or {}) do fn(PAGE) end
local x = WC.AuctionBuying
x.query = "cloth"
x.Tool():Push(x.front)
local tab, tool, cat, front, items = TAB, x.Tool(), x.cat, x.front, x.front.items
function checkReload()
    assert(WC.AuctionBuying == x and TAB == tab and x.cat == cat and x.Tool() == tool)
    assert(tool:Top() == front and x.front == front and x.query == "cloth")
    assert(front.items ~= items)
    tool:Draw()
end
