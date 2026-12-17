"""The actual Compendium page, with changing details over shared, immutable list specs."""
from wowsim.compendium import setup


if __name__ == "__main__":
    lua, _ = setup(17, plant=True, claims=True)
    lua.execute(r"""
local c, p, S = HarvestChecklist, BOOKPAGE, WC.Style
local u, rows, list, P, pv, M = WowCompanionCompendium.BookUI, WowCompanionCompendium.BookList, c.BookListModel, c.BookPlaces, WowCompanionCompendium.BookPreview, WowCompanionCompendium.BookMap
MOUSE = true
p:Show()
for i = 1, 150 do TICK(.6) end
u.shift:SetSize(968, 612)
pv.frame():SetSize(600, 500)
rows.scrollFrame():SetHeight(500)
-- Push, pop, push again before the previous flight finishes. No measuring
-- viewport may be driven by a translated layer or a stale navigation entry.
local before=u.draws
local w,h=u.shift:GetWidth(),u.shift:GetHeight()
assert(not u.shift:GetScript("OnSizeChanged"))
for _,dir in ipairs({1,-1,1}) do
    u.slide(dir)
    assert(u.shift:GetAlpha()>=.65 and u.shift.ox*dir>0)
    WC.Motion.Step(.025)
end
for i=4,18 do
    WC.Motion.Step(1/120)
    local px=S.Pixel(u.shift)
    local expected=math.floor(24*(1-i/18)^3/px+.5)*px
    assert(math.abs(u.shift.ox-expected)<1e-6 and u.shift:GetAlpha()>=.65)
end
assert(u.draws==before and u.shift:GetWidth()==w and u.shift:GetHeight()==h)
assert(not u.motion:IsActive() and u.shift.ox==0 and u.shift:GetAlpha()==1)
u.slide(-1);u.body:Hide()
assert(not u.motion:IsActive() and u.shift.ox==0 and u.shift:GetAlpha()==1)
u.body:Show()
-- A remote spell caster and its map must retain the creature and its evidence.
local store, originalMap = c.BookStore, c.Map
local flayer = {}
for k,v in pairs(store.book.npcs[4]) do flayer[k] = v end
flayer.npc, flayer.name, flayer.maps = 11737, "Stonelash Flayer", { [1451] = NOW }
store.book.npcs[11737] = flayer
flayer = assert(store.entry("npc",11737))
local habitat = { spots = { { x = 100, y = 100, r = 0 } }, areas = {} }
c.Facts().rev["11737:1451"] = {n=1}
store.places["11737:1451"] = habitat
store.answers["place:npc:11737:1451"] = { facts = c.Facts(), rev = 1, value = habitat }
local function showsHabitat(subject)
    return subject.e==flayer and subject.map==1451 and subject.placed.source=="range"
        and subject.placed.spots[1]==habitat.spots[1]
end
c.Map = function(id) return originalMap(id == 1451 and MAP or id) end
local casters = c.Spells.CastersOf
c.Spells.CastersOf = function(id)
    assert(id == 5416)
    return { { npc=11737, start=1, cast=1, aura=0 }, { npc=999999, start=1, cast=0, aura=0 } }
end
u.push(P.spell(5416))
rows.layAll()
local function hover(key)
    local items = rows.items()
    for i, j in ipairs(rows.stops()) do if items[j].key == key then rows.hover(i) return end end
    error(key)
end
hover("npc:11737")
assert(showsHabitat(pv.subject()))
hover("npc:999999")
assert(not pv.subject() and not M.isShown() and pv.facts()[1]:GetText()=="Location unknown")
c.Spells.CastersOf = casters
MOUSE = false
local worth = c.BookLootModel.killWorth
c.BookLootModel.killWorth = function() return 1788, {worth=1978}, 0, 762, 0 end
flayer.kills = 992
u.push(P.thing("npc:11737"))
assert(rows.items()[rows.stops()[1]].key=="zone:1451")
assert(showsHabitat(pv.subject()))
assert(pv.factSummary().layout and pv.factSummary().layout.leads==1, "initial habitat must show the creature card")
assert(pv.factSummary().items[1].label:GetText()=="Est. kill worth")
c.BookLootModel.killWorth = worth
MOUSE = true
for _, a in ipairs(u.more()) do if a[1]=="Map" then a[2]() break end end
assert(WowCompanionCompendium.BookNav:Top().place.map == 1451 and showsHabitat(M.chosen()))
u.pop()
u.openSubjectMap(MAP, { travel=true, map=MAP, placed=habitat, key="route", name="Flight" })
assert(M.chosen().travel and not WowCompanionCompendium.BookGuide.label())
u.pop()
u.pop()
u.pop()
c.Map = originalMap
u.push(P.thing("npc:10162"))
assert(not M.isShown() and not pv.subject())
u.pop()
u.push(P.thing("quest:7461"))
assert(not M.isShown() and not pv.subject())
u.pop()
local loot = c.Sources.Loot
c.Sources.Loot = function() return {Haul=function() return {runs={}} end} end
u.push(P.list("haul"))
assert(not M.isShown() and not pv.subject() and rows.items()[1].note=="Nothing yet this session.")
u.pop()
c.Sources.Loot = loot
local hasAtlas = WC.HasAtlas
WC.HasAtlas = function(name) return name==S.QUEST.ready end
assert(rows.rowLead({atlas=S.QUEST.log})==rows.rowLead({atlas=S.QUEST.ready}))
assert(rows.rowLead({atlas=S.QUEST.log})>S.PANEL_PAD)
WC.HasAtlas = hasAtlas
for _, mouse in ipairs({true,false}) do
    MOUSE = mouse
    pv.frame():SetSize(244, 300)
    u.push(P.chart(101))
    local height = pv.chart():GetHeight()
    for _, index in ipairs({1,2,3}) do
        WowCompanionCompendium.BookNav:Top().read = index
        u.drawShown()
        assert(pv.chart():GetHeight()==height and height>0)
        local bottom, count = height, 0
        for _, f in ipairs(pv.facts()) do
            if f:IsShown() then
                local y = -f.pts.TOPLEFT[2]
                assert(y>=bottom, f:GetText())
                bottom, count = y + f:GetStringHeight(), count + 1
            end
        end
        assert(bottom<=pv.frame():GetHeight() and count==(mouse and 2 or 3), count)
    end
    u.pop()
end
MOUSE = true
pv.frame():SetSize(600,500)
local door = WC.Row.Door{key="door", name="Zones", dest=WC.Row.Place(P.list("zones")), whyLines={"First", "Second"}}
local chart = WC.Row.Door{key="prices", name="Prices", item=101, dest=WC.Row.Place(P.chart(101)), whyLines={"Prices here"}}
local item = list.marketRow(101, {cheapest=42})
local shared = {key="shared", name="Repeated row name", cols={"1", "1 yd"}, source="caller",
                where=2, map=MAP, placed={}, dest=WC.Row.Place(P.thing("npc:4"))}
local specs = {door, chart, item, {heading="Sources", cols={"Count", P.WHERE}}, shared, shared}
local originals = {}
local function remember(t)
    local before = {}
    for k,v in pairs(t) do before[k]=v end
    originals[t]=before
end
remember(specs)
for _,spec in ipairs(specs) do remember(spec); if spec.cols then remember(spec.cols) end end
list.of = function() return {items=specs, count=#specs} end
local details = {{"Level","12"}}
c.BookEntityModel.thingFactRows = function() return details end
c.BookMarket.priceRows = function() return details end
u.push(P.thing("npc:3"))
local mapH, chartH = M.height(), pv.chart():GetHeight()
local function buttons(pool)
    local labels = {}
    for _, b in ipairs(pool) do
        if b:IsShown() then labels[#labels+1] = b.action.label end
    end
    return table.concat(labels, "|")
end
local head = buttons(u.header.buttons)
assert(head:find("Map") and not head:find("Guide"))
local function stable()
    assert(M.height()==math.floor(pv.baseMapH()) and pv.chart():GetHeight()==chartH and mapH>0 and chartH>0)
    assert(pv.frame().pts.BOTTOMRIGHT[2]==S.PANEL_PAD+u.dock.height)
    assert(u.dock.frame:IsShown() and u.dock.frame:GetHeight()==u.dock.height)
    assert(buttons(u.header.buttons)==head)
end
local function resizeDetails()
    local before = pv.factSummary():Plan(details, 500).totalH
    details = #details==1 and {{"Level","12"},{"Type","Beast"},{"Reaction","Friendly"}} or {{"Level","12"}}
    assert(before~=pv.factSummary():Plan(details, 500).totalH)
    u.drawShown()
    stable()
end
local function event(i, name)
    local b = assert(rows.painted()[i])
    b:GetScript(name)(b,"LeftButton")
    stable()
end
assert(M.isShown() and pv.factSummary().box.stone:IsShown())
resizeDetails()
event(1,"OnEnter")
assert(not pv.factSummary().box.stone:IsShown() and pv.facts()[2]:GetText()=="Second")
event(1,"OnLeave")
event(3,"OnClick")
assert(pv.chart():IsShown() and buttons(u.dock.buttons):find("Open"))
resizeDetails()
event(2,"OnEnter")
assert(pv.chart():IsShown() and buttons(u.dock.buttons)=="")
event(2,"OnLeave")
assert(pv.chart():IsShown() and buttons(u.dock.buttons):find("Open"))
event(1,"OnEnter")
assert(M.isShown() and not pv.chart():IsShown())
event(1,"OnLeave")
assert(rows.items()[3].name~="" and not rows.items()[3].resolve)
assert(rows.items()[5]~=rows.items()[6] and rows.slots()[5].group==rows.slots()[4].group and rows.slots()[6].columns)
local group, h = rows.slots()[5].group, rows.slots()[5].h
local far = S.COUNT_SAMPLE .. "-" .. S.YARD_SAMPLE
c.BookFormat.whereWords = function() return far end
assert(u.wordsMoved(MAP, 0, 0))
u.retext(MAP, 0, 0)
assert(rows.painted()[4].words==far and not u.wordsMoved(MAP, 0, 0))
rows.layRows()
assert(rows.slots()[5].group~=group and rows.slots()[5].group.w[2]==group.w[2] and rows.slots()[5].h==h)
for t,before in pairs(originals) do
    for k,v in pairs(t) do assert(before[k]==v, "wrote "..k) end
    for k,v in pairs(before) do assert(t[k]==v, "removed "..k) end
end
u.push(P.thing("recipe:16729"))
rows.choose(3)
assert(pv.chart():IsShown() and pv.factSummary().head.text:GetText()==P.thingName("item:101"):upper())
u.pop()
u.push(P.list("nearby"))
local room = u.header.trail.room
assert(room and room>0 and u.header.state:GetText()==tostring(#specs))
u.waiting=true
u.drawShown()
assert(u.header.state:GetText()=="", "pending list still shows a count")
assert(room==u.header.trail.room, "waiting moved the trail")
local bar = u.header.progress
u.wait:Update(WowCompanionCompendium.BookNav:Top(),1,2,"Working out where it walks",1,1,true,true)
u.drawShown()
assert(bar:IsShown() and u.header.state:GetText()=="" and room==u.header.trail.room)
assert(bar.text:GetText()=="50%" and bar.text:GetStringWidth()<=bar:GetWidth())
assert(u.header.trail.x + room < p.host.head:GetWidth() + bar.pts.RIGHT[1] - bar:GetWidth())
u.wait:Cancel()
MOUSE=false
WowCompanionCompendium.BookRedraw()
assert(not u.dock.frame:IsShown() and pv.frame().pts.BOTTOMRIGHT[2]==S.PANEL_PAD)

-- Finding 1: Retexting on player movement must never mutate Rows.kept[specs].items in place.
-- Walking away, switching away, walking back, and switching back must show the cached distance.
while #WowCompanionCompendium.BookNav.stack > 1 do u.pop() end
local origPlace = c.Game.PlayerPlace
local px1, py1 = 0.25, 0.25
local px2, py2 = 0.75, 0.75
c.Game.PlayerPlace = function(m) if m == MAP then return px1, py1 end end
p:Hide(); p:Show()
for i = 1, 150 do TICK(.05, true) end
local tile, tileStop
for stop, idx in ipairs(rows.stops()) do
    local it = rows.items()[idx]
    if it and it.tile and it.placed and it.map == MAP then
        tile, tileStop = it, stop
        break
    end
end
assert(tile, "expected a measured Home tile on MAP")
local d1 = tile.right
rows.choose(tileStop)
local m = c.Map(MAP)
c.Game.PlayerPlace = function(m2) if m2 == MAP then return px2, py2 end end
assert(u.wordsMoved(MAP, px2 * m.w, py2 * m.h), "expected tile distance to change on move")
u.retext(MAP, px2 * m.w, py2 * m.h)
local d2 = rows.painted()[tileStop].right:GetText()
assert(d2 ~= d1, "expected painted tile distance to update on move")
assert(tile.right == d1, "retext mutated cached Home tile right in place: " .. tostring(tile.right))
assert(pv.facts()[1]:GetText():find(d2, 1, true), "preview did not show moved distance: " .. tostring(pv.facts()[1]:GetText()))
p:Hide()
c.Game.PlayerPlace = function(m2) if m2 == MAP then return px1, py1 end end
p:Show()
local dBack = rows.painted()[tileStop].right:GetText()
assert(dBack == d1, "move-and-return painted stale distance " .. tostring(dBack) .. " instead of " .. tostring(d1))
c.Game.PlayerPlace = origPlace

-- Finding 8: A freshly created unlit fallback bronze pin (all look fields nil) must be sized and colored.
M.drawMap({ map = MAP, whole = true })
local freshIdx = #M.pins + 1
local origCreate = M.marks.CreateTexture
local colored, sized = 0, 0
M.marks.CreateTexture = function(self, ...)
    local tex = origCreate(self, ...)
    local origColor, origSize = tex.SetColorTexture, tex.SetSize
    tex.SetColorTexture = function(t, ...) colored = colored + 1; return origColor(t, ...) end
    tex.SetSize = function(t, ...) sized = sized + 1; return origSize(t, ...) end
    return tex
end
M.E.marks = {}
for i = 1, freshIdx do M.E.marks[i] = { x = 100 + i, y = 100 + i } end
M.E.laid = nil
M.E.paint(M.E.motion)
M.marks.CreateTexture = origCreate
local pin = assert(M.pins[freshIdx], "expected fresh pin texture")
assert(pin:GetWidth() == c.BookLayers.LOOK.dimSize and pin:GetHeight() == c.BookLayers.LOOK.dimSize, "fresh fallback bronze pin rendered wrong size")
assert(colored == 2 and sized == 2, "fresh fallback bronze pin and shadow were not colored/sized: " .. colored .. "," .. sized)

-- Finding 6d: BookPreview must label partial tile coverage honestly as 'Nearest so far'.
local partialLines = pv.factLines({ tile = true, partial = true, e = tile.e, map = tile.map, placed = tile.placed, right = tile.right, pick = tile.pick })
assert(partialLines[1] and partialLines[1]:find("^Nearest so far: "),
    "BookPreview showed partial tile as complete: " .. tostring(partialLines[1]))
local completeLines = pv.factLines({ tile = true, e = tile.e, map = tile.map, placed = tile.placed, right = tile.right, pick = tile.pick })
assert(completeLines[1] and completeLines[1]:find("^Nearest: "),
    "BookPreview lost complete tile label: " .. tostring(completeLines[1]))
local noMapLines = pv.factLines({ tile = true, noMap = true, right = "--", pick = tile.pick })
assert(noMapLines[1] == "No map known", "BookPreview mislabelled no-map tile: " .. tostring(noMapLines[1]))
""")
    # Pin pool prewarm: creates current zone's hidden pre-laid pins out of combat, never in combat.
    lua2, _ = setup(17, plant=True, claims=True)
    lua2.execute(r"""
local C, S, M = HarvestChecklist, HarvestChecklist.BookStore, WowCompanionCompendium.BookMap
local origCombat = InCombatLockdown
local inFight = false
InCombatLockdown = function() return inFight end
BOOKPAGE:Show()
S.wake()
for i = 1, 500 do
    TICK(.05, true)
    if S.during and S.during.warmed then break end
end
assert(S.during and S.during.warmed, "expected current zone to prewarm")
-- Reset pin pool and re-trigger under combat: no pins may be created while fighting.
for i = #M.pins, 1, -1 do M.pins[i], M.shadows[i], M.pinMeta[i] = nil, nil, nil end
M.pinWarm.warmedFor = nil
inFight = true
for _, l in ipairs(S.zoneWarmListeners) do l.fn(S.warmedMap) end
for i = 1, 30 do TICK(.05, true) end
assert(#M.pins == 0, "pin prewarm must not run during combat, got " .. #M.pins)
-- Out of combat, background slices create all hidden pre-laid pins.
inFight = false
for i = 1, 200 do
    TICK(.05, true)
    if M.pinWarm.specs and M.pinWarm.idx > #M.pinWarm.specs then break end
end
assert(M.pinWarm.specs and #M.pinWarm.specs > 0, "expected warmed zone to have pin specs")
local totalPins = #M.pinWarm.specs
assert(#M.pins == totalPins, "expected all zone pins prewarmed: " .. #M.pins .. " vs " .. totalPins)
for i = 1, #M.pins do
    assert(not M.pins[i]:IsShown() and not M.shadows[i]:IsShown(), "prewarmed pin " .. i .. " must start hidden")
    assert(M.pinMeta[i] and M.pinMeta[i].laid and M.pinShown[i] == false, "prewarmed pin meta missing")
end
-- Interrupt mid-warm by hiding the page: warm must resume and finish on next OnShow without duplicating pins.
assert(totalPins >= 2, "expected at least 2 zone pins to test mid-warm interruption, got " .. totalPins)
for i = #M.pins, 1, -1 do M.pins[i], M.shadows[i], M.pinMeta[i] = nil, nil, nil end
M.pinWarm.warmedFor, M.pinWarm.specs, M.pinWarm.idx = nil, nil, 1
M.warmPins()
-- Advance exactly one pin by letting step hit its deadline after the first pin.
local origStop = debugprofilestop
local calls = 0
debugprofilestop = function()
    calls = calls + 1
    return calls == 1 and 0 or 1e12
end
local doneEarly = M.pinWarm.step(1)
debugprofilestop = origStop
assert(not doneEarly and #M.pins == 1, "expected exactly 1 pin before interruption, got " .. #M.pins)
BOOKPAGE:Hide()
for i = 1, 10 do TICK(.05, true) end
assert(#M.pins == 1 and M.pinWarm.warmedFor == nil,
    "interrupted pin warm should clear warmedFor without creating hidden pins, pins=" .. #M.pins)
BOOKPAGE:Show()
for i = 1, 200 do
    TICK(.05, true)
    if M.pinWarm.specs and M.pinWarm.idx > #M.pinWarm.specs then break end
end
assert(#M.pins == totalPins and M.pinWarm.warmedFor == S.warmedMap,
    "resumed pin warm did not reach exact pin count: " .. #M.pins .. " vs " .. totalPins)
InCombatLockdown = origCombat
""")
    # Cold first open of current zone (Home -> current zone before prewarm finishes), pressing DOWN
    # during settling: no provisional order appears, no rows insert above the cursor, and the
    # cursor's row never changes identity because of a re-sort.
    lua3, _ = setup(17, plant=True, claims=True)
    lua3.execute(r"""
local C = HarvestChecklist
local R, S, L, P = C.Game, C.BookStore, C.BookListModel, C.BookPlaces
local u, nav, rows, M = WowCompanionCompendium.BookUI, WowCompanionCompendium.BookNav, WowCompanionCompendium.BookList, WowCompanionCompendium.BookMap
local origMap = C_Map.GetBestMapForUnit
local origObj, origPresent = C.Claims.Object, C.Claims.Present
local curMap = NEIGHBOUR
C_Map.GetBestMapForUnit = function() return curMap end
-- Add two objects on MAP: a single-point object farther away (immediate answer) and a
-- multi-window object right next to the player (must solve asynchronously, so any
-- provisional sort would put the farther object at stop 1 and re-sort above it).
local px, py = R.PlayerPlace(MAP)
local nearX, nearY = math.floor(px * 1000), math.floor(py * 1000)
local farX, farY = math.min(990, nearX + 40), math.min(990, nearY + 40)
local nearClaim = { points = { [MAP] = { { x = nearX, y = nearY }, { x = nearX + 1, y = nearY + 1 } } } }
local farClaim = { points = { [MAP] = { { x = farX, y = farY } } } }
C.Claims.Object = function(id)
    if id == 998001 then return nearClaim end
    if id == 998002 then return farClaim end
    return origObj(id)
end
C.Claims.Present = function(c)
    return c == nearClaim or c == farClaim or origPresent(c)
end

MOUSE = false
BOOKPAGE:Show()
u.shift:SetSize(968, 612)
rows.scrollFrame():SetHeight(500)
-- Finish journal read and claims while on NEIGHBOUR so MAP has not prewarmed yet.
for _ = 1, 500 do
    TICK(.05, true)
    if S.mapsReady() then break end
end
assert(S.mapsReady(), "claims did not finish on NEIGHBOUR")
assert(S.warmedMap == NEIGHBOUR)
S.applyClaim("object", 998001, nearClaim)
S.applyClaim("object", 998002, farClaim)

-- Arrive on MAP and open Home -> current zone immediately before background prewarm solves MAP.
curMap = MAP
S.wake()
assert(S.warmedMap == MAP and S.during and not S.during.warmed)
u.push(P.list("zone", MAP, "Test Zone"))

-- Must start in the single honest loading state: no provisional 'Here' heading, no provisional stops.
assert(u.model and u.model.waiting, "cold first open must start waiting while MAP places solve")
assert(#rows.stops() == 0 and rows.selected() == 0 and nav:Top().cursor == nil,
    "unsettled zone must not expose a provisional cursor stop")
assert(#rows.items() == 1 and rows.items()[1].key == "pending",
    "unsettled zone must show only the single pending row")
assert(not M.isShown(), "unsettled zone must not flash a provisional empty whole-zone map")

local settledFrame, downDuringWait = nil, 0
local lastCursor, lastSel = nil, 0
local function checkNoProvisionalHere()
    for _, it in ipairs(rows.items()) do
        assert(it.key ~= "head:here", "provisional head:here appeared during cold first open")
    end
end
for frame = 1, 200 do
    checkNoProvisionalHere()
    if u.model.waiting then
        -- Press DOWN during settling: must not land on a provisional row or corrupt cursor identity.
        downDuringWait = downDuringWait + 1
        BOOKPAGE.pad.move(0, 1)
        assert(#rows.stops() == 0 and rows.selected() == 0 and nav:Top().cursor == nil,
            "DOWN during settling moved onto a provisional stop")
    else
        if not settledFrame then
            settledFrame = frame
            lastSel = rows.selected()
            lastCursor = nav:Top().cursor
            assert(lastSel == 1 and lastCursor ~= nil,
                "settled cold open must select stop 1, got sel=" .. tostring(lastSel) .. " cur=" .. tostring(lastCursor))
            -- Stop 1 must be the closer multi-window object (object:998001), never pushed down from stop 1.
            local fresh = L.of({ place = P.list("zone", MAP, "Test Zone") })
            local firstStopKey
            for _, it in ipairs(fresh.items) do
                if not it.heading and not it.note then firstStopKey = it.key; break end
            end
            assert(lastCursor == firstStopKey,
                "cold open stop 1 (" .. tostring(lastCursor) .. ") disagreed with fresh settled stop 1 (" .. tostring(firstStopKey) .. ")")
            -- Press DOWN once settled and verify cursor moves to stop 2 and never jumps afterwards.
            local expectedSecond = rows.ident(2)
            assert(expectedSecond and expectedSecond ~= lastCursor)
            BOOKPAGE.pad.move(0, 1)
            assert(rows.selected() == 2 and nav:Top().cursor == expectedSecond,
                "DOWN after settle moved to unexpected row: sel=" .. tostring(rows.selected()) .. " cur=" .. tostring(nav:Top().cursor))
            lastSel, lastCursor = rows.selected(), nav:Top().cursor
        else
            -- Subsequent frames (including background prewarm completion) must never shift cursor identity or index.
            assert(rows.selected() == lastSel and nav:Top().cursor == lastCursor,
                ("cursor shifted after settling on frame %d: sel %d->%d cur %s->%s"):format(
                    frame, lastSel, rows.selected(), tostring(lastCursor), tostring(nav:Top().cursor)))
        end
        if S.during and S.during.warmed and frame >= settledFrame + 10 then break end
    end
    TICK(.05, true)
end
assert(downDuringWait > 0 and settledFrame ~= nil,
    "expected settling frames with DOWN pressed and clean transition to settled")
assert(S.during and S.during.warmed, "expected background zone prewarm to finish cleanly")
C_Map.GetBestMapForUnit = origMap
C.Claims.Object, C.Claims.Present = origObj, origPresent
""")
    print("Stable map, chart, dock and trail through detail and input changes. Shared specs unchanged.")
