WorldMapFrame=CreateFrame("Frame","WorldMapFrame",UIParent)
WorldMapFrame:Hide()
WorldMapFrame.ScrollContainer=CreateFrame("Frame",nil,WorldMapFrame)
WorldMapFrame.ScrollContainer:SetSize(1000,668)
WorldMapFrame.ScrollContainer:SetPoint("CENTER")
function frameCount()
    local n=0
    local f=EnumerateFrames()
    while f do n=n+1 f=EnumerateFrames(f) end
    return n
end
function clean()
    local d=Diagnostics()
    assert(not d.errors[1],d.errors[1])
    assert(not d.problems[1],d.problems[1])
end
AddBagItem(8170,20)
function GetSubZoneText() return "Cenarion Hold" end
FIRE("ZONE_CHANGED_NEW_AREA")
Resize("medium")
WC.Pages.ShowTab("Compendium")
for i=1,4 do TICK(1/60) end
assert(_VERSION == "Lua 5.1")
C, W = HarvestChecklist, WowCompanionCompendium
P, U, S, X, R = C.BookPlaces, W.BookUI, C.BookStore, C.BookIndex, W.BookList
WC.Companion.Open("compendium", P.home())

for i=1,12 do TICK(1/60) end
draws={}
local create=CreateFrame
function CreateFrame(kind,name,parent,...)
    if parent ~= nil then
        local at=debug.getinfo(2,"Sln")
        local slash=at.source:find("/",1,true)
        if slash and C_AddOns.DoesAddOnExist(at.source:sub(2,slash-1)) then
            table.insert(draws,("frame created during draw: %s %s:%d"):format(kind,at.short_src,at.currentline))
        end
    end
    return create(kind,name,parent,...)
end
