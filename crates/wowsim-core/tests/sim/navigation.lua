WC.Pages.ShowTab('Chat')
WaitSettled(1/60, 600)
clean()
do
local P, attempts = WC.Panel, 0
local k = WC.Kept("Panels/Panel")
P.RegisterWidget("fault", {
    live=true,
    create=function() attempts=attempts+1 error("broken constructor") end,
    layout=function() error("not constructed") end,
})
PANEL_REV = (PANEL_REV or 0) + 1
WC.Link.Dispatch({kind="panel", slot="", rev=PANEL_REV, page=PANEL_REV, job=0, writer=0, body={ title="Test",sections={{kind="widget",name="fault",id="w"}}}}, "Mail.state", "panel")
clean()
assert(k.ui.widgetHosts.w.fallbackLines)
local frames = frameCount()
for i=1,10 do TICK(.5,true) end
assert(attempts==1 and frameCount()==frames, attempts)
local layouts = 0
P.RegisterWidget("fault", {
    create=function(h) return h end,
    layout=function() layouts=layouts+1 return 3000 end,
})
assert(k.ui.widgetHosts.w.inner:IsVisible())
assert(layouts==1,"overflow repeated layout "..layouts)
end
local P = WC.Panel
layouts = 0
P.RegisterWidget("position", {
    live=true, create=function(frame) return frame:CreateFontString(nil,"OVERLAY") end,
    layout=function(label)
        layouts = layouts+1
        label:SetText(("%.2f, %.2f"):format(UnitPosition("player")))
        return 20
    end
})
PANEL_REV = (PANEL_REV or 0) + 1
WC.Link.Dispatch({kind="panel", slot="", rev=PANEL_REV, page=PANEL_REV, job=0, writer=0, body={ title="Walking",sections={{id="here",kind="widget",name="position"},
    {kind="list",entries={{to="item:8170"},{to="npc:15174"}}}}}}, "Mail.state", "panel")
local panel = WC.Kept("Panels/Panel")
assert(panel.ui.panel:IsVisible() and panel.built.hasLive)
Minimap:SetSize(160,160)
local route = WCPins.Route
local calls = 0
WCPins.Route = function(...) calls=calls+1 return route(...) end
local north, west, z, speed
function UnitPosition() return north, west, z, 1 end
function GetUnitSpeed() return speed, 7, 0, 4.72 end
Harvest.Height = function(cb) cb(z,.1) return true end
local k = WC.Kept("Route")
function walk(map,x,y,h,gx,gy,gh)
    north,west,z,speed = x,y,h,0
    local goal = {world={c=1,x=gx,y=gy},z=gh}
    assert(WC.Use("nav").aim(map,50,50,"Walk",goal) == "accepted")
    local pool = k.miniPool
    for i=1,200 do
        TICK(1/60,true)
        local a,mode,angle = WC.Arrow.Display()
        if mode=="route" and angle and pool.shownSegs>0 then break end
        clean()
        assert(i<200,mode)
    end
    local function check()
        local a,mode,angle = WC.Arrow.Display()
        assert(mode=="route" and angle and a.height==(speed==0 and "measured" or "continuous"), mode.." "..tostring(a.height))
        assert(not WCPins.routeError and not WCPins.routeMapError, WCPins.routeError)
        assert(k.route.lines and pool.shownSegs>0)
        return a.way.path
    end
    -- Sample the moving dashes over a full cycle before measuring pool reuse.
    for i=1,120 do TICK(1/60,true) check() end
    local frames, segments, marks, ticks = frameCount(), #pool.segs, #pool.marks, layouts
    calls = 0
    for i=1,600 do
        TICK(1/60,true)
        check()
        assert(calls==0, "republished idle route at "..i)
        assert(frameCount()==frames and #pool.segs==segments and #pool.marks==marks,
            ("frame %s, widgets %d -> %d, segments %d -> %d, marks %d -> %d"):format(i, frames, frameCount(), segments, #pool.segs, marks, #pool.marks))
    end
    assert(layouts>ticks)
    local path = check()
    local dx,dy = path[2].x-x, path[2].y-y
    local length = math.sqrt(dx*dx+dy*dy)
    assert(length>0)
    speed = math.min(7,length*30/200)
    for i=1,200 do
        north,west = x+dx/length*speed*i/60, y+dy/length*speed*i/60
        TICK(1/60,true)
        check()
    end
end

walk(1451,-6863.2,725,45.66211,-6858.8,755.1)
