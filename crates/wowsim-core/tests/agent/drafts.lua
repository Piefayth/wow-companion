local P, K = WC.Panel, WC.Kept("Panels/Panel")
P.Prepare(WINDOW)
local scroll, offset = K.ui.scroll, 0
scroll.SetVerticalScroll = function(_, y) offset = y end
scroll.GetVerticalScroll = function() return offset end
local range=120
scroll:SetHeight(10)
scroll.GetVerticalScrollRange=function() return range end
local function show(title, found)
    PANEL_STREAM("", {title=title,lead="A summary",sections={
        {kind="facts",rows={{kind="count",label="Found",n=found or 42}}},
        {kind="list",entries={{label="Act now",macro="/reload"}}},
        {kind="actions",buttons={{label="Ready",macro="/reload"}}}
    }})
end
local modal = {}
WINDOW:SetAttribute("tab", 2)
FOCUSED_FRAME = modal
show("First")
assert(FOCUSED_FRAME==modal and not P.Frame():IsShown() and P.HistoryCount()==1)
WINDOW:SetAttribute("tab", 1)
WC.ConvMenu.Open=function() return true end
show("Second")
assert(FOCUSED_FRAME==modal and not P.Frame():IsShown() and P.HistoryCount()==1)
WC.ConvMenu.Open=function() return false end
FOCUS_LOG()
assert(P.Frame():IsShown() and FOCUSED_FRAME==WINDOW and P.Title()=="Second")
assert((K.ui.header.state:GetText() or "") == "" and (K.ui.header.age:GetText() or "") == "" and K.built.lines[1].text=="A summary")
-- Live streamed panels are first-class persisted panels with interactive rows immediately.
local interactive = 0
for _,row in ipairs(K.built.laid) do
    if WC.Row.IsStop(row) then interactive = interactive + 1 end
end
assert(interactive >= 2, "live panel rows should be interactive")
local calls=LAYOUT_CALLS
offset=37
show("Third")
assert(offset==37 and FOCUSED_FRAME==WINDOW and P.Title()=="Third" and calls==LAYOUT_CALLS)
assert(P.HistoryCount()==1 and WowCompanionPanelsDB.panels[""].open)
local content, title = K.ui.content, K.ui.header.trail.buttons[1].text
local inset = K.ui.inset
local function clip(self, on) self.clipping = on end
content.SetClipsChildren, inset.SetClipsChildren = clip, clip
local function step(dt)
    local n=math.ceil(dt/.05)
    for i=1,n do WC.Motion.Step(dt/n) end
end
local initial=title:GetAlpha()
assert(initial>0 and initial<1, "new title should fade in")
step(0.04)
assert(title:GetAlpha()>initial and title:GetAlpha()<1)
step(0.15)
assert(title:GetAlpha()==1 and not K.ui.motion:IsActive() and offset==37)
show("Third")
assert(not K.ui.motion:IsActive(), "unchanged page pulsed")
range=37
scroll.UpdateScrollChildRect=function() range=120 end
show("Third",43)
assert(title:GetAlpha()==1 and next(K.ui.fades.active), "only the changed fact should fade")
step(0.04)
assert(offset>37 and offset<120, "live panel did not follow its old end")
offset=12
step(0.2)
assert(offset==12 and not K.ui.motion:IsActive(), "scrolling up must disengage follow")
show("Third",44)
step(0.2)
assert(offset==12 and FOCUSED_FRAME==WINDOW)
range=0
scroll.UpdateScrollChildRect=function() end
local pooled=content:CreateFontString()
pooled:SetText("one")
K.ui.fades:Reveal(pooled)
pooled:SetText("two")
pooled:SetAlpha(0.55)
step(0.2)
assert(pooled:GetAlpha()==0.55 and not K.ui.motion:IsActive())
if not MOUSE then
    FOCUS_PANEL()
    local firstChosen = P.Chosen()
    assert(firstChosen, "focused live panel should choose an interactive stop")
    local _,pad=P.Page()
    pad.move(0,1)
    assert(P.Chosen() ~= firstChosen, "live panel cursor should advance across stops")
end
local focus=FOCUSED_FRAME
local _,pad=P.Page()
range=120
offset=35
local counts={}
for n=1,8 do counts[n]={kind="facts",rows={{kind="count",label="Found",n=n}}} end
PANEL({title="Committed",sections=counts})
assert(P.HistoryCount()==1 and P.Title()=="Committed" and not P.IsLive())
assert(FOCUSED_FRAME==focus and P.Frame():IsShown() and offset==35 and K.ui.header.state:GetText() ~= "Live")
local function switch(slot)
    local previous=VIEW_SLOT
    VIEW_SLOT=slot
    P.OnConversation(slot,previous)
end
switch("l1")
PANEL({title="Other",sections=counts},"l1")
offset=91
switch("")
assert(offset==35 and P.Title()=="Committed","panel borrowed the other conversation's position")
switch("l1")
assert(offset==91)
switch("")
show("Temporary")
assert(P.HistoryCount()==2 and P.Title()=="Temporary" and P.IsLive())
PANEL_STREAM("", nil)
assert(not P.IsOpen() and P.HistoryCount()==2)
P.Close()
assert(not P.IsOpen())
COMBAT=true
show("Deferred")
assert(not P.Frame():IsShown())
COMBAT=false
WC.Send("COMBAT_CHANGED",false)
assert(P.Frame():IsShown() and P.Title()=="Deferred")
COMBAT=true
PANEL_STREAM("", nil)
assert(P.Frame():IsShown())
COMBAT=false
WC.Send("COMBAT_CHANGED",false)
local hist = WowCompanionPanelsDB.panels[""].history
assert(not P.Frame():IsShown() and hist[#hist].spec.title=="Deferred")

-- Stream four revisions through the panel handler with no running job,
-- including a burst inside a fade, then finalize in-place via Mail.
local baseHist = P.HistoryCount()
local function grow(n)
    local spec = {title="Investigation",sections={}}
    for i=1,n do
        spec.sections[i]={kind="facts",rows={{kind="count",label="Find "..i,n=i}}}
    end
    if n==4 then spec.sections[5]={kind="actions",buttons={{label="Open",to="item:8170"}}} end
    PANEL_STREAM("", spec)
    assert(P.Frame():IsShown() and P.HistoryCount()==baseHist+1)
    return spec
end
local function label(n)
    local found
    local id = K.built.laid[n].blockId
    assert(id == "sec:"..n)
    K.ui.lineBlocks[id]:EachText(function(fs)
        if fs:IsShown() and fs:GetText()=="Find "..n then found=fs end
    end)
    return assert(found,"missing fact "..n)
end
grow(1)
assert(content.clipping and content:GetHeight()==1)
step(0.18)
local h1=content:GetHeight()
assert(h1>1 and not content.clipping)
local first, layouts = label(1), LAYOUT_CALLS
P.Frame().Hide=function() error("panel flashed closed") end
offset=17
grow(2)
assert(content:GetHeight()==h1 and content.clipping)
local second=label(2)
assert(second:GetAlpha()>0 and second:GetAlpha()<1 and first:GetAlpha()==1)
step(0.06)
local mid=second:GetAlpha()
local h2=content:GetHeight()
assert(h2>h1)
grow(3)
assert(content:GetHeight()==h2, "a burst jumped to the last target")
local third=label(3)
assert(second:GetAlpha()==mid and third:GetAlpha()<mid)
step(0.12)
assert(second:GetAlpha()==1 and third:GetAlpha()<1)
step(0.06)
assert(third:GetAlpha()==1 and not next(K.ui.fades.active))
assert(content:GetHeight()>h2 and not content.clipping)
local final=grow(4)
assert(label(1)==first and first:GetAlpha()==1 and label(4):GetAlpha()<1)
assert(K.built.items[1].name=="Open")
-- An older revision, from either carrier, is one already shown.
LINK_HANDLERS.panel({kind="panel",slot="",rev=PANEL_REV-1,page=PANEL_PAGE[""],job=0,writer=0})
assert(P.Frame():IsShown())
PANEL(final)
assert(P.HistoryCount()==baseHist+1 and not P.IsLive() and K.built.items[1].name=="Open")
assert(not content.clipping and K.ui.progress:Settled(), "a committed action was still clipped")
assert(first:GetAlpha()==1 and title:GetAlpha()==1 and offset==17 and LAYOUT_CALLS==layouts)
step(0.18)
assert(label(4):GetAlpha()==1 and not next(K.ui.fades.active))

local function views(n)
    local spec={title="Views",views={}}
    for i=1,n do spec.views[i]={label="View "..i,sections={final.sections[i]}} end
    PANEL_STREAM("",spec)
    return spec
end
views(2)
local chips={}
K.ui.chips:EachText(function(fs) chips[#chips+1]=fs end)
assert(#chips==2 and chips[1]:GetAlpha()<1 and K.ui.viewFoot:IsShown())
pad.move(1,0)
assert(chips[1]:GetAlpha()==1)
offset=21
local page=views(3)
chips={}
K.ui.chips:EachText(function(fs) chips[#chips+1]=fs end)
assert(chips[1]:GetAlpha()==1 and chips[2]:GetAlpha()==1 and chips[3]:GetAlpha()<1)
assert(K.built.viewKey==2 and offset==21)
local histBeforeViews = P.HistoryCount()
PANEL(page)
assert(K.built.viewKey==2 and offset==21 and P.HistoryCount()==histBeforeViews)

-- A map arrives above a settled section. Only the two edges move;
-- viewport redraws cannot restart the motion, and map pins stay interactive.
local spec={title="Survey",sections={final.sections[1]}}
PANEL_STREAM("",spec)
step(0.2)
assert(offset==0)
local base=inset:GetHeight()
local map=K.ui.mapView
spec.sections[2]={kind="map",map=1451,marks={{x=50,y=40,label="Camp"}}}
PANEL_STREAM("",spec)
assert(map.frame:IsVisible() and map.pins[1]:IsShown())
assert(inset.clipping and inset:GetHeight()==base and label(1):GetAlpha()==1)
local mh=map.frame:GetHeight()
local prior=map.Draw
map.Draw=function() error("map repainted in a tick") end
step(0.09)
local halfway=inset:GetHeight()
assert(halfway>base and halfway<base+mh+WC.Style.PANEL_PAD and map.frame:GetHeight()==mh)
map.Draw=prior
PANEL_STREAM("",spec)
assert(inset:GetHeight()==halfway)
step(0.09)
assert(inset:GetHeight()==base+mh+WC.Style.PANEL_PAD and not inset.clipping)
assert(not K.ui.motion:IsActive(), "a duplicate publication restarted the clock")
PANEL(spec,"")
assert(not MOUSE or map.hits[1]:IsVisible())
step(0.05)
switch("l1")
assert(not inset.clipping and not content.clipping and not K.ui.motion:IsActive())
switch("")
assert(not inset.clipping and map.frame:IsVisible())

-- Use a real height-derived range. Follow a growing end until the reader
-- takes the scroll, then finish the same reveal through a read-only commit.
local facts={title="Tally",sections={}}
for i=1,3 do facts.sections[i]=final.sections[i] end
scroll:SetHeight(40)
scroll.GetVerticalScrollRange=function() return math.max(0,content:GetHeight()-scroll:GetHeight()) end
scroll.UpdateScrollChildRect=function() end
PANEL_STREAM("",facts)
step(0.2)
offset=scroll:GetVerticalScrollRange()
local endAt=offset
assert(endAt>0)
facts.sections[4]=final.sections[4]
PANEL_STREAM("",facts)
step(0.06)
assert(offset>endAt and offset==scroll:GetVerticalScrollRange())
offset=9
step(0.03)
local seen=content:GetHeight()
PANEL(facts,"")
assert(content.clipping and content:GetHeight()==seen and offset==9)
step(0.1)
assert(not content.clipping and content:GetHeight()>seen and offset==9)
assert(not K.ui.motion:IsActive())

-- The map reduces the viewport while sections arrive below it. Reverse
-- both sizes before they settle, then shrink and regrow across the pin.
local room=base+mh+WC.Style.PANEL_PAD+40
scroll.GetHeight=function() return room-inset:GetHeight() end
local function pageWith(n,withMap)
    local sections={}
    for i=1,n do sections[i]=counts[i] end
    if withMap then sections[n+1]=spec.sections[2] end
    PANEL_STREAM("",{title="Survey",sections=sections})
end
local function covered()
    local sc=K.ui.scroller
    assert(sc:Mode()=="bottom" and sc:Slack()==0 and sc.gap:Settled())
    local h,view=content:GetHeight(),scroll:GetHeight()
    assert(offset==math.max(0,h-view) and offset==sc:VisualScroll())
    assert(h<view or h-offset>=view-1e-6)
    local page=K.ui.page
    local point=page.points[#page.points]
    local top=-point[5]-offset
    assert(point[2]==content and top<=0)
    assert(top+page:GetHeight()>=math.min(view,page:GetHeight())-1e-6,"exposed panel below rows")
    assert(math.abs(K.ui.list.at-(-top))<1e-6,"virtual rows lagged the page")
    assert(not K.ui.host.fade:IsShown())
end
pageWith(7,true)
step(.2)
offset=scroll:GetVerticalScrollRange()
assert(offset>0)
local function resize(n,withMap,frames)
    local h,y,top=content:GetHeight(),offset,inset:GetHeight()
    pageWith(n,withMap)
    covered()
    assert(content:GetHeight()==h and offset==y and inset:GetHeight()==top)
    local endAt=math.max(0,K.ui.body+K.ui.top-room)
    for i=1,frames do
        step(1/120)
        covered()
        assert((offset-y)*(endAt-y)>=-1e-6 and (endAt-offset)*(endAt-y)>=-1e-6)
        y=offset
        if i==4 then WINDOW.placeRoom(); covered() end
    end
    if frames>=22 then
        assert(math.abs(y-endAt)<1e-6 and not K.ui.motion:IsActive())
    end
end
resize(5,false,7)
resize(8,true,24)
resize(1,false,24)
assert(offset==0)
resize(7,true,24)
assert(offset>0)
scroll.GetHeight=nil
PANEL(facts,"")

-- The chart is plotted once at full size. Its frame must not stretch
-- the axes as the reveal travels, even with a very short live update.
local chart=K.ui.chart
PANEL_STREAM("",{sections={{kind="chart",item=8170}}})
assert(inset.clipping and chart:IsVisible() and not map.frame:IsShown())
local height=chart:GetHeight()
chart.Plot=function() error("chart replotted in a tick") end
step(0.05)
assert(chart:GetHeight()==height and inset:GetHeight()>base and inset:GetHeight()<base+height+WC.Style.PANEL_PAD)
content:Hide()
for _, hook in ipairs(content.hooks.OnHide) do hook(content) end
assert(not content.clipping and not inset.clipping and not K.ui.motion:IsActive())

-- the saved revision is reached only through the two carriers, never a public call (review N4)
assert(P.Apply == nil and P.ApplyStream == nil and P.Open == nil)
-- A cancel freezes what the cancelled turn sends (the player's rule, 2026-12-16): the
-- revisions its job wrote, from either carrier, are taken (their revision saved) and not
-- shown, and a reload's replay of one stays unshown; any other revision shows, during the
-- freeze too: an idle patch to the cancelled job's own page, an idle draft, a later job's page
PANEL_NEW("")
PANEL_STREAM("", {title="Before cancel",sections={counts[1]}})
local cancelled = PANEL_TURN[""]
P.Freeze("", cancelled)
PANEL_STREAM("", {title="After cancel",sections={counts[2]}})
local taken, takenPage = PANEL_REV, PANEL_PAGE[""]
assert(P.Title()=="Before cancel" and WowCompanionPanelsDB.panels[""].rev==taken)
LINK_HANDLERS.panel({kind="panel",slot="",rev=taken,page=takenPage,job=cancelled,writer=cancelled,body={title="After cancel",sections={counts[2]}}})
assert(P.Title()=="Before cancel", "a replay of a revision taken while frozen stays unshown")
-- Mail can carry a newer revision from the same frozen writer.
PANEL_REV = PANEL_REV + 1
LINK_HANDLERS.panel({kind="panel",slot="",rev=PANEL_REV,page=takenPage,job=cancelled,writer=cancelled,body={title="Held after cancel",sections={counts[3]}}})
assert(P.Title()=="Before cancel" and WowCompanionPanelsDB.panels[""].rev==PANEL_REV, "the cancelled turn's held revision shows")
PANEL_REV = PANEL_REV + 1
LINK_HANDLERS.panel({ kind = "panel", slot = "", rev = PANEL_REV, page = takenPage, job = cancelled, writer = 0, body = {title="Idle patch",sections={counts[2]}} })
assert(P.Title()=="Idle patch", "an idle patch to the cancelled job's page shows during the freeze")
PANEL_STREAM("", {title="Late on its page",sections={counts[1]}})
assert(P.Title()=="Idle patch", "the cancelled turn's late revision on its page stays unshown")
PANEL_REV = PANEL_REV + 1
LINK_HANDLERS.panel({ kind = "panel", slot = "", rev = PANEL_REV, page = PANEL_REV, job = 0, writer = 0, body = {title="Idle draft",sections={counts[3]}} })
assert(P.Title()=="Idle draft", "an idle draft made during a freeze shows")
PANEL_STREAM("", {title="Late from the cancelled turn",sections={counts[1]}})
assert(P.Title()=="Idle draft", "the cancelled turn's late page stays unshown")
PANEL_NEW("")
PANEL_STREAM("", {title="Next ask",sections={counts[2]}})
assert(P.Title()=="Next ask", "a later job's page shows")
-- live follows the job whose page it is (B2): it ends with the job, panel or not
assert(P.IsLive() and K.drawnLive)
PANEL_RUNNING[PANEL_TURN[""]] = nil
assert(not P.IsLive())
-- the job's end, with no revision of the panel's own, redraws its live state once
local placed, place = {}, WINDOW.placeRoom
WINDOW.placeRoom = function(publication) placed[#placed + 1] = publication return place(publication) end
WC.Send("JOBS_CHANGED")
assert(#placed == 1 and placed[1].live == false and K.drawnLive == false, "the page still drawn live after its job ended")
WC.Send("JOBS_CHANGED")
assert(#placed == 1, "a job change that changes nothing for the page redrew it")
WINDOW.placeRoom = place
-- a turn that closes its panel and writes again opens a new page (B3)
P.Frame().Hide = nil
PANEL_NEW("")
PANEL_STREAM("", {title="Before close",sections={counts[1]}})
local hist = WowCompanionPanelsDB.panels[""].history
local before = hist[#hist].page
PANEL_STREAM("", nil)
assert(not P.IsOpen())
PANEL_STREAM("", {title="After close",sections={counts[2]}})
assert(P.IsOpen() and P.Title()=="After close" and hist[#hist].page > before)
-- the player closing a page while its turn still writes it: it stays closed through the
-- turn's end write (reopening on that write was offered to the player, not taken)
PANEL_NEW("")
PANEL_STREAM("", {title="Writing",sections={counts[1]}})
P.Close()
PANEL_STREAM("", {title="Still writing",sections={counts[2]}})
PANEL({title="Answered",sections={counts[3]}})
assert(not P.IsOpen() and hist[#hist].spec.title=="Answered")
PANEL_NEW("")
PANEL_STREAM("", {title="Next turn",sections={counts[1]}})
assert(P.IsOpen() and P.Title()=="Next turn")
