-- Navigate through the window and page APIs available in standalone installs.
local manager=GamepadMode.FrameControlsManager
local function window()
    return assert(WC.Window.Get())
end
local function refresh()
    local w=window()
    WC.Window.LayoutRoom(w)
    TRIGGER(w,"OnSizeChanged",w:GetSize())
end
local sizes={small={1,560,340},medium={2,760,520},large={3,980,700}}
function Resize(size)
    local w=window()
    local preset=sizes[size]
    local i,x,y
    if preset then i,x,y=unpack(preset)
    else i=2 x,y=size:match("^(%d+)x(%d+)$") end
    WC.WindowStore.Set("windowSize",i)
    w:SetSize(assert(tonumber(x)),assert(tonumber(y)))
    w:ClearAllPoints()
    w:SetPoint("CENTER",UIParent)
    ShowUIPanel(w)
    refresh()
end
function Mode(mouse)
    SetMouseMode(mouse)
    FIRE("INPUT_INTERFACE_STYLE_CHANGED")
    FIRE("INPUT_METHOD_CHANGED")
    WC.Send("INPUT_MODE_CHANGED",WC.Mouse())
    manager:SetFocus(window())
    refresh()
end
function PanelFocus(right)
    local panel=WC.Panel.Frame()
    manager:SetFocus(right and panel and panel:IsShown() and panel or window())
    if panel and panel:IsShown() then WC.Panel.Draw() end
end
local function book(key,arg)
    local P=HarvestChecklist.BookPlaces
    local names={browse="Browse",services="Services",recipes="Professions",spells="Spells"}
    local things={item=8170,npc=11737,spell=8921,quest=8318,recipe=10621}
    if key=="professions" then key="recipes" end
    local function open(place) WC.Pages.Open("compendium",place) end
    if things[key] then WC.Pages.Open("thing",key..":"..(arg or things[key]))
    elseif names[key] then open(P.list(key,nil,names[key]))
    elseif key=="home" then open(P.home())
    elseif key=="nearby" then open(P.list("here",1454,"Nearby"))
    elseif key=="chart" then open(P.chart(arg or 8170))
    elseif key=="zone" or key=="map" or key=="silithus" then
        local id=arg or (key=="silithus" and 1451 or 1454)
        open(P.list("zone",id,C_Map.GetMapInfo(id).name))
        if key=="map" then
            local m=P.map(WowCompanionCompendium.BookNav:Top())
            m.map=id
            open(m)
        end
    else error("Unknown Compendium page "..key) end
end
function Navigate(screen,arg)
    if _UI_ACTIVE_MENU then _UI_ACTIVE_MENU:Hide() _UI_ACTIVE_MENU=nil end
    GameTooltip:Hide()
    local editor=GetCurrentKeyBoardFocus()
    if editor then editor:ClearFocus() end
    local family,key=screen:match("^([^:]+):(.+)$")
    if family=="agent" then screen=key end
    local show=WC.Pages.ShowTab
    if screen=="chat" or screen=="panel" or screen=="more" then
        WC.Panel.Close("")
        if screen=="panel" then
            -- R2 measures focus paging on a restored page. The saved history
            -- is the same input for both revisions of the addons under test.
            local spec={title="Rugged Leather",lead="Silithus skinning and Horde AH snapshot",sections={
                {kind="chart",item=8170},
                {kind="facts",label="Market",rows={{label="Lowest buyout",kind="money",copper=1435},{label="Listed now",kind="count",n=2198}}},
                {kind="list",label="Items and spots",entries={{to="item:8170",note="20 in bags"},{to="npc:11737",note="Silithus"}}}
            }}
            WowCompanionPanelsDB.panels[""]={rev=1,open=true,active=1,history={{at=time(),page=1,spec=spec}}}
        end
        show("Chat")
        refresh()
        if screen=="panel" then assert(WC.Panel.Frame():IsShown()) end
    elseif screen=="settings" then show("Settings")
    elseif family=="compendium" then
        if WC.Panel then WC.Panel.Close("") end
        show("Compendium")
        book(key,arg)
    elseif family=="counter" or family=="mailbox" then
        show("Counter")
        if key=="buy_item" then arg=arg or 8170 end
        WC.Pages.Open("counter",{kind=key:match("^buy_") and "buy" or key,arg=arg})
        if key=="buy_shelf" then
            local tool=WC.AuctionBuying.Tool()
            for _,item in ipairs(tool.items) do
                if item.dest and item.dest.place then tool:Push(item.dest.place) break end
            end
        end
    elseif family=="errands" then
        show("Errands")
        WC.Pages.Open("errands",{kind=key,arg=key=="plan" and "Orgrimmar Prep" or nil})
    else error("Unknown screen "..screen) end
    ShowUIPanel(window())
end
function VerifyArchive()
    if not C_AddOns.DoesAddOnExist("Harvest_Archive") then return end
    local db = HarvestArchiveDB
    assert(C_AddOns.IsAddOnLoaded("Harvest_Archive") and type(db) == "table",
        "Harvest_Archive did not load HarvestArchiveDB")
    local expected = HarvestChecklist and HarvestChecklist.Checkpoint and HarvestChecklist.Checkpoint.FORMAT
    if expected and db.format ~= expected then
        error(("Harvest_Archive format %s does not match expected %s"):format(tostring(db.format), expected))
    end
end
local start
-- The Problems list is kept through reloads (Board.lua), so a save brings the past's: they are not this session's.
function SavesLoaded()
    local saved=WowCompanionDB and WowCompanionDB.problems
    start=saved and saved[1]
end
function Diagnostics(clear)
    local problems={}
    local all=WC and WC.Problems() or {}
    for _,entry in ipairs(all) do
        if entry==start then break end
        problems[#problems+1]=entry.text
    end
    local errors=LUA_ERRORS
    if clear then start=all[1] LUA_ERRORS={} end
    return {errors=errors,problems=problems}
end
local dispatch=debug.getregistry().dispatch
local settle=debug.getregistry().settle
function WaitForScreen(pending, dt, limit)
    local frames = settle.run({
        dt = dt,
        limit = limit,
        step = function(_, d) dispatch.tick(d) end,
        pending = function()
            return settle.pending() or (pending and pending())
        end,
        state = ScreenFingerprint,
    })
    local d = Diagnostics()
    assert(not d.errors[1], d.errors[1])
    assert(not d.problems[1], d.problems[1])
    return frames
end
function WaitSettled(dt, limit)
    return WaitForScreen(dispatch.pendingTimer, dt, limit)
end
function Live()
    local w=window()
    local top=WowCompanionCompendium.BookNav:Top()
    local tool=WC.AuctionBuying.Tool()
    local c=tool and tool:Top()
    local counter=WC.Kept("RowOwners").Counter
    local edit=GetCurrentKeyBoardFocus()
    local m=w.usageMeters
    return {meters=m and {w.modelBadge:IsVisible(),m.context,m.five,m.week},tab=w:GetAttribute("tab"),comp_top=top and top.place.id or "",counter_top=c and (c.title or c.name or c.key) or "",
        counter_id=c and c.id,counter_rows=counter and counter.items and #counter.items or 0,
        panel_open=not not WC.Panel.IsOpen(),panel_focused=not not WC.Panel.Focused(),
        menu_open=not not (WC.Drawer.Open() or _UI_ACTIVE_MENU),tooltip_shown=GameTooltip:IsShown(),
        comp_query=HarvestChecklist.BookIndex.query or "",buy_query=WC.AuctionBuying.query or "",
        posted_count=#_UI_POSTED,bought_count=#_UI_BOUGHT,focused_editbox=edit~=nil,editbox_text=edit and edit:GetText() or "",
        win_w=math.floor(w:GetWidth()+0.5),win_h=math.floor(w:GetHeight()+0.5)}
end
