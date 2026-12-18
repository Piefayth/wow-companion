local win = WC.Companion.window()
local owner = WC.Kept("RowOwners").Counter
assert(owner.page.scroll:IsVisible())
local left,bottom,width,height = win:GetRect()
local report = {
    chosen = owner.chosen, depth = owner.nav:Depth(), dual = false,
    side = owner.page.detail and owner.page.detail:IsVisible(),
    legend = win.legend and win.legend:IsShown() or false,
    x = left+width*0.22, top = bottom+height, height = height,
}
local lit = 0
for _,row in ipairs(owner.list.rows) do
    if row:IsVisible() and (row.chosen or (row.lit and row.lit:IsShown())) then lit = lit+1 end
end
assert(lit<=1)
for _,it in ipairs(owner.items) do
    assert(not ((it.label or it.heading) and not it.kind and WC.Row.IsStop(it)))
    local nav = it.go~=nil or it.dest~=nil or it.kind=="door"
    local press = type(it.press)=="table" and it.press
    local hold = (press and press.hold) or (type(it.action)=="table" and it.action.hold)
    if hold and (nav or (press and (press.fn or press.macro) and not press.hold)) then
        report.dual = true
    end
    if nav and it==owner:Chosen() then report.door = not WC.Row.IsDim(it) end
    for _,cell in ipairs(it.cells or {}) do
        local text = type(cell)=="table" and cell.text or cell
        assert(text~="-" and text~="--" and text~="N/A")
    end
end
return report
