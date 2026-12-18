FIRE("ZONE_CHANGED_NEW_AREA")
walk(1454,1663,-4400.1,19.4,1552.7,-4414.2,9)
Minimap:SetSize(160,160)
function WorldMapFrame:GetCanvas() return self.ScrollContainer end
function WorldMapFrame:GetMapID() return 1454 end
local k = WC.Kept("Pins")
k.mapEvents:GetScript("OnEvent")(k.mapEvents,"ADDON_LOADED","Blizzard_WorldMap")
WorldMapFrame:Show()
local function draw()
    k.draw()
    k.mapLayer:GetScript("OnUpdate")(k.mapLayer,.1)
    assert(not WCPins.lastError and not WCPins.mapError)
end
local pin = {world={x=1600,y=-4400,c=1}}
WCPins.Set({pin,pin,pin})
draw()
local hides = 0
for _,pool in ipairs({k.miniPool,k.mapPool}) do
    local dot = pool[3].dot
    assert(dot:IsShown())
    local hide = dot.Hide
    dot.Hide = function(...) hides=hides+1 return hide(...) end
end
WCPins.Set({pin})
draw()
assert(hides == 2)
draw()
assert(hides == 2, "retired pins hidden again")
local position = UnitPosition
function UnitPosition() error("hidden") end
draw()
assert(not k.miniPool[1].dot:IsShown())
UnitPosition = position
draw()
assert(k.miniPool[1].dot:IsShown())
local reported, handler = {}, geterrorhandler
function geterrorhandler() return function(err) table.insert(reported,err) end end
local bad = {world=pin.world,color=42}
WCPins.Set({pin,bad})
k.draw()
k.draw()
assert(#reported==1 and reported[1]:find("lastError"))
assert(not k.miniPool[1].dot:IsShown() and not k.miniPool[2].dot:IsShown())
geterrorhandler = handler
WCPins.Clear()
draw()
for _,pool in ipairs({k.miniPool,k.mapPool}) do
    for _,p in ipairs(pool) do assert(not p.dot:IsShown()) end
end
