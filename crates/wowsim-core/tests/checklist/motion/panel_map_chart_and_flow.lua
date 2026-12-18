local source = {key="x", kind="thing", name="Thing", dest=WC.Row.To("item:8170"),
    action={words="Act", fn=function() end}, secondary={words="Guide me", fn=function() end}}
local door = {key="door", kind="door", name="Open", dest=WC.Row.To("item:8170")}
local block = {{text="Facts"}}
local page = {title="Panel", items={source, door}, flow={{items={1,2}}, {lines=block}}}
WC.PanelBuild.Build = function() return page end
MOUSE = true
for _, kind in ipairs({"map", "chart"}) do
    page.map, page.chart = nil, nil
    page[kind] = kind=="map" and {map=1451} or {reads={}}
    PANEL_REV = (PANEL_REV or 0) + 1
    LINK_HANDLERS.panel({kind="panel", slot="", rev=PANEL_REV, page=PANEL_REV, job=0, writer=0, body={ title="Stable",to="item:8170"}})
    local k = WC.Kept("Panels/Panel")
    local ui = k.ui
    local visual = kind=="map" and ui.mapView.frame or ui.chart
    local h, dock = visual:GetHeight(), ui.dock:GetHeight()
    local function count()
        local n=0
        for _, b in ipairs(ui.dockButtons) do if b:IsShown() then n=n+1 end end
        return n
    end
    local before = count()
    WC.Panel.OnChoose(k.built.items[1])
    assert(count() > before and ui.dock:GetHeight()==dock and visual:GetHeight()==h)
    assert(ui.content:GetWidth()==ui.width - 2*WC.Style.PANEL_PAD - WC.ScrollBar.ROOM)
    assert(not source.ident and not source._mw and not door.chevron and not door.ident)
    assert(not page.laid and not page.flow[2].room and not block.room)
end
