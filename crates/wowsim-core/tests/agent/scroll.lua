local P, PB, K, S = WC.Panel, WC.PanelBuild, WC.Kept("Panels/Panel"), WC.Style
WINDOW.placeRoom()
P.Prepare(WINDOW)
DRAWING = true
assert(not pcall(CreateFrame, "Frame", nil, WINDOW), "stand-in must reject parented frames while drawing")

-- 1. Shared Reading Typography, Palette & Style.Rich
assert(S.FONT.title == "WowCompanionFontTitle" and S.FONT.row == "WowCompanionFontRow"
    and S.FONT.body == "WowCompanionFontBody"
    and S.FONT.caption == "WowCompanionFontCaption" and S.FONT.caps == "WowCompanionFontCaps",
    "Style.FONT faces (20/16/14/13) must exist")
assert(S.FONT.bodySmall == nil, "bodySmall must remain removed")
assert(S.SAGE and S.SAGE_TEXT and S.AMBER_TEXT, "calm semantic palette constants must exist")
assert(S.Rich("Brew **four** in `Alchemy` now.") == "Brew |cffffdfa2four|r in |cff9ad5ffAlchemy|r now.",
    "Style.Rich must format **bold** and `code`")

-- 2. Astra Unified Typography, Lead Stage Verdict vs Open/Aside Text, Ratio Meter, Open Plan, Timeline & Sculpted View Switcher
local richSpec = {
    title = "The Evening Order",
    lead = "Brew **four more** in `Alchemy` for tonight.",
    views = {
        { id = "v_ledger", label = "Overview", sections = {
            { id = "t_lead", kind = "text", weight = "lead", label = "At the workbench", meta = "19:20", tone = "good",
              body = "There are **eight** in the bank.\n\nOpen `Alchemy` and make **four** more." },
            { id = "t_open", kind = "text", label = "Reserve",
              body = "Keep **two spares** in your bag." },
            { id = "f_stock", kind = "facts", label = "Stock Check", meta = "2 items", rows = {
                { kind = "ratio", label = "Major Mana Potions", n = 8, total = 12, bar = true,
                  icon = 134851, note = "Ingredients for **four** more", status = "Ready", tone = "good" },
                { kind = "ratio", label = "Dreamfoil", n = 12, total = 12, bar = true, status = "Full" },
                { kind = "text", label = "Healers", value = "Mira, Tovan", tone = "good" },
                { kind = "count", label = "Left to brew", n = 4, tone = "gold" },
            } },
            { id = "p_work", kind = "plan", label = "Work Queue", meta = "4 steps", steps = {
                { id = "st1", label = "Check requests", state = "done", progress = { n = 2, total = 2 },
                  icon = 133741, body = "**Mira** and **Tovan** confirmed pickup spots." },
                { id = "st2", label = "Fill the order", state = "running", progress = { n = 8, total = 12 },
                  icon = 134851, body = "Brew **four** more in `Alchemy`.",
                  page = { title = "Brewing Notes", sections = { { id = "bn", kind = "text", body = "Use Dreamfoil and Icecap." } } } },
                { id = "st3", label = "Pack shares", state = "queued", status = "Next", time = "19:40",
                  body = "Split into two shares of **six**." },
                { id = "st4", label = "Confirm receipt", state = "blocked", status = "Waiting",
                  note = "Wait for trade window." },
            } },
            { id = "tl_night", kind = "timeline", weight = "aside", label = "Tonight", meta = "Raid 20:00", stops = {
                { id = "m1", time = "19:10", label = "Requests", state = "done" },
                { id = "m2", time = "19:20", label = "Brew", state = "running" },
                { id = "m3", time = "19:40", label = "Bank", state = "queued" },
                { id = "m4", time = "19:55", label = "Stone", state = "queued" },
            } },
        } },
        { id = "v_spine", label = "Spine Route", sections = {
            { id = "p_spine", kind = "plan", style = "spine", label = "Tonight", meta = "4 stops", steps = {
                { id = "sp1", label = "Confirm the order", state = "done", time = "19:15",
                  body = "**Mira** and **Tovan** each need six." },
                { id = "sp2", label = "Brew four potions", state = "running", time = "19:20",
                  body = "Open `Alchemy` and brew **four** more.",
                  page = { title = "Alchemy Drill", sections = { { id = "ad", kind = "text", body = "Recipe ready." } } } },
                { id = "sp3", label = "Orgrimmar bank", state = "queued", time = "19:40",
                  to = "item:8170", body = "Meet **Mira** on the steps." },
            } },
        } },
    },
}
K.ui.scroll:SetHeight(1200)
PANEL(richSpec)
assert(P.Frame():IsShown())

-- Verify 1-line calm panel header (52u tall) and bottom view strip with all view names visible
assert(K.ui.head:GetHeight() == 52, "1-line panel header must be 52u tall (12+28+12), got " .. tostring(K.ui.head:GetHeight()))
assert(K.ui.viewFoot and K.ui.viewFoot:IsShown() and K.ui.viewFoot:GetHeight() >= 34,
    "bottom view strip must be shown when panel has >1 views")
local sw = K.ui.chips
assert(sw:GetHeight() == S.CHIP_H, "plain view words must be CHIP_H tall")
assert(sw.buttons and #sw.buttons == 2, "view words must create 2 buttons")
assert(sw.buttons[1].active and not sw.buttons[2].active, "only active view is marked active")
local swTexts = {}
sw:EachText(function(fs) swTexts[#swTexts + 1] = fs:GetText() end)
assert(#swTexts == 2 and swTexts[1] == "Overview" and swTexts[2] == "Spine Route", "EachText visits view word labels")

-- Verify Lead uses Style.FONT.row (16pt FRIZQT__) + Style.Rich (strictly 20/16/13 scale)
local leadTexts = {}
K.ui.lineBlocks["_lead"]:EachText(function(fs)
    if fs:IsShown() then leadTexts[#leadTexts + 1] = fs end
end)
assert(#leadTexts == 1 and leadTexts[1].font == S.FONT.row and leadTexts[1]:GetText():find("|cffffdfa2four more|r", 1, true),
    "lead must render in Style.FONT.row with Style.Rich")

-- Verify Lead Verdict (row-face gold title, caption meta, row-face NAME_LIT body inside LeadBand)
assert(K.ui.leadBands and K.ui.leadBands[1] and K.ui.leadBands[1]:IsShown(), "lead text section must sit inside a LeadBand")
local verdictTexts = {}
K.ui.lineBlocks["t_lead"]:EachText(function(fs)
    if fs:IsShown() then verdictTexts[#verdictTexts + 1] = fs:GetText() end
end)
local verdictJoined = table.concat(verdictTexts, " | ")
assert(verdictJoined:find("At the workbench", 1, true) and verdictJoined:find("19:20", 1, true)
    and verdictJoined:find("|cffffdfa2eight|r", 1, true) and verdictJoined:find("|cff9ad5ffAlchemy|r", 1, true),
    "lead verdict must render heading, meta, and rich paragraphs via EachText: " .. verdictJoined)

-- Verify Open text section renders in Style.FONT.body with Style.Rich
local openTexts = {}
K.ui.lineBlocks["t_open"]:EachText(function(fs)
    if fs:IsShown() then openTexts[#openTexts + 1] = fs end
end)
local foundOpenBody = false
for _, fs in ipairs(openTexts) do
    if fs:GetText():find("|cffffdfa2two spares|r", 1, true) then
        assert(fs.font == S.FONT.body, "open prose must use Style.FONT.body")
        foundOpenBody = true
    end
end
assert(foundOpenBody, "open text section must render rich body paragraph")

-- Verify Ratio Meter (Style.Progress + title/caption ratio) & Open Panel Facts (Style.FONT.row)
local stockTexts = {}
K.ui.lineBlocks["f_stock"]:EachText(function(fs)
    if fs:IsShown() then stockTexts[#stockTexts + 1] = fs end
end)
local foundMeterNote, foundMeterStatus, foundQuietLabel, foundTonedVal = false, false, false, false
for _, fs in ipairs(stockTexts) do
    local tx = fs:GetText()
    if tx:find("|cffffdfa2four|r", 1, true) then foundMeterNote = true end
    if tx == "Ready" then foundMeterStatus = true end
    if tx == "Healers" then
        assert(fs.font == S.FONT.row, "panel fact label must use Style.FONT.row")
        foundQuietLabel = true
    end
    if tx == "Mira, Tovan" then
        assert(fs.font == S.FONT.row, "panel fact value must use Style.FONT.row")
        foundTonedVal = true
    end
end
assert(foundMeterNote and foundMeterStatus and foundQuietLabel and foundTonedVal,
    "ratio meter note/status and panel facts must all render and be covered by EachText")

-- Verify Ordinary Plan Ledger uses standard Style.List + Style.Container + Style.StateRow (no Astra open mode / activeWash)
assert(K.ui.list.boxes and K.ui.list.boxes[1] and K.ui.list.boxes[1].stone:IsShown(),
    "ordinary plan ledger rows must sit in standard Style.Container")
local pRows = {}
for _, row in pairs(K.ui.list.painted) do
    if row.entry and row.entry.key then pRows[row.entry.key] = row end
end
local r1, r2, r3, r4 = pRows["p_work/step:st1"], pRows["p_work/step:st2"], pRows["p_work/step:st3"], pRows["p_work/step:st4"]
assert(r1 and r2 and r3 and r4, "all 4 plan rows must be painted")
assert(r1.body and r1.body:IsShown() and r1.body:GetText():find("|cffffdfa2Mira|r", 1, true), "step 1 rich body inside row")
assert(not r2.activeWash and not r2.mark:IsShown() and r2.stateWords:GetText() == "Active" and r2.count:GetText() == "8/12",
    "running step must use Style.Lamp alone (no activeWash or left rail) while showing Active status and progress")
assert(r3.stateWords:GetText() == "Next" and r3.count:GetText() == "19:40", "status override and time must display")
assert(r4.stateWords:GetText() == "Waiting" and r4.body:GetText() == "Wait for trade window.", "blocked step status override + note")

-- Verify Aside Vertical Milestone Timeline renders stops, times, labels in natural case, covered by EachText
local tlTexts = {}
K.ui.lineBlocks["tl_night"]:EachText(function(fs)
    if fs:IsShown() then tlTexts[#tlTexts + 1] = fs:GetText() end
end)
local tlJoined = table.concat(tlTexts, " | ")
assert(tlJoined:find("Tonight", 1, true) and tlJoined:find("Raid 20:00", 1, true)
    and tlJoined:find("19:20", 1, true) and tlJoined:find("Brew", 1, true) and tlJoined:find("Stone", 1, true),
    "vertical timeline must render heading, meta, times, and labels: " .. tlJoined)

-- Switch to Spine Route view (mouse click on button 2) and verify vertical spine + drill-in!
MOUSE = true
sw.buttons[2]:GetScript("OnClick")(sw.buttons[2])
MOUSE = false
assert(K.built.viewKey == 2 and sw.buttons[2].active and not sw.buttons[1].active,
    "clicking view word must switch active view")
assert(#K.ui.list.runs == 0, "vertical spine plan must render unboxed (zero Style.Container runs)")
local spRows = {}
for _, row in pairs(K.ui.list.painted) do
    if row.entry and row.entry.key then spRows[row.entry.key] = row end
end
assert(spRows["p_spine/step:sp1"].spineArt and not spRows["p_spine/step:sp1"].spineArt.topWire:IsShown()
    and spRows["p_spine/step:sp1"].spineArt.botWire:IsShown(), "first spine node connects downward only")
assert(spRows["p_spine/step:sp2"].spineArt.topWire:IsShown() and spRows["p_spine/step:sp2"].spineArt.botWire:IsShown(),
    "active middle spine node connects both wires")
assert(spRows["p_spine/step:sp3"].spineArt.topWire:IsShown() and not spRows["p_spine/step:sp3"].spineArt.botWire:IsShown(),
    "last spine node connects upward only")
-- Drill into spine step sp2 (page) and sp3 (item:8170) in controller mode!
FOCUS_PANEL()
local _, pad = P.Page()
assert(P.Chosen() and P.Chosen().key == "p_spine/step:sp2", "read-only spine step sp1 skipped; first stop is navigable sp2")
pad.crossDown()
assert(K.nav:Depth() == 2 and K.built.title == "Alchemy Drill", "spine step with page must drill in cleanly")
pad.circle()
assert(K.nav:Depth() == 1 and P.Chosen().key == "p_spine/step:sp2", "Circle pops back to spine step")
pad.move(0, 1)
assert(P.Chosen().key == "p_spine/step:sp3", "Down moves to spine step sp3")
pad.crossDown()
assert(K.nav:Depth() == 2 and K.built.address == "item:8170", "spine step with to address must drill in cleanly")
pad.circle()

-- 3. Controller Mixed-Content Scroll-Trap Fix
local scrollSpec = {
    title = "Mixed Content Scroll",
    sections = {
        { id = "top1", kind = "text", label = "Top Brief",
          body = "Line 1.\n\nLine 2.\n\nLine 3.\n\nLine 4.\n\nLine 5.\n\nLine 6." },
        { id = "top2", kind = "facts", label = "Top Facts", rows = {
            { kind = "ratio", label = "Potions", n = 8, total = 12, bar = true, note = "Brewing", status = "Active" },
            { kind = "count", label = "Bank", n = 8 },
            { kind = "count", label = "Shortfall", n = 4 },
        } },
        { id = "plan1", kind = "plan", label = "Tasks", steps = {
            { id = "a1", label = "First Stop", state = "done" },
            { id = "a2", label = "Second Stop", state = "running" },
        } },
        { id = "mid_prose", kind = "text", label = "Long Interlude",
          body = "Para A.\n\nPara B.\n\nPara C.\n\nPara D.\n\nPara E.\n\nPara F.\n\nPara G.\n\nPara H." },
        { id = "act_bot", kind = "actions", label = "Bottom Action", buttons = {
            { label = "Last Stop", macro = "/reload" },
        } },
        { id = "bot_tl", kind = "timeline", label = "Schedule", stops = {
            { time = "19:10", label = "One", state = "done" },
            { time = "19:20", label = "Two", state = "running" },
        } },
        { id = "bot_plaque", kind = "text", label = "Footer Notes",
          body = "Footer 1.\n\nFooter 2.\n\nFooter 3.\n\nFooter 4.\n\nFooter 5." },
    },
}
PANEL(scrollSpec)
local s = K.ui.scroll
local scrollY = 0
s.SetVerticalScroll = function(_, v) scrollY = v end
s.GetVerticalScroll = function() return scrollY end
s.GetVerticalScrollRange = function() return math.max(0, K.ui.content:GetHeight() - s:GetHeight()) end
s:SetHeight(140)
local most = math.max(0, K.ui.content:GetHeight() - s:GetHeight())
assert(most > 300, "mixed content page must be tall enough to scroll, got most=" .. tostring(most))

FOCUS_PANEL()
assert(P.Chosen() and P.Chosen().key == "plan1/step:a1", "initial chosen stop is a1")
assert(scrollY > 0, "focusing stop a1 below top prose scrolls down to frame a1, got " .. tostring(scrollY))

-- Move to stop a2 then back to stop a1
pad.move(0, 1)
assert(P.Chosen().key == "plan1/step:a2")
pad.move(0, -1)
assert(P.Chosen().key == "plan1/step:a1")

-- Press Up at first stop -> scrolls smoothly up by 64 until scroll == 0, NEVER snapping back!
local prevY = scrollY
local guard = 0
while scrollY > 0 and guard < 30 do
    guard = guard + 1
    pad.move(0, -1)
    assert(K.freeScroll == true, "scrolling above first stop must engage K.freeScroll")
    assert(scrollY < prevY, "Up must decrease scroll offset")
    prevY = scrollY
end
assert(scrollY == 0, "pressing Up at first stop must reach scroll == 0, got " .. tostring(scrollY))
-- A redraw while K.freeScroll == true must NOT snap back down!
P.Draw()
assert(scrollY == 0 and K.freeScroll == true, "draw() must not snap back while K.freeScroll is active")

-- Press Down from scroll == 0 -> scrolls back toward Stop 1 and clears K.freeScroll WITHOUT skipping Stop 1!
guard = 0
while K.freeScroll and guard < 30 do
    guard = guard + 1
    pad.move(0, 1)
end
assert(not K.freeScroll, "scrolling down until Stop 1 enters view must clear K.freeScroll")
assert(P.Chosen() and P.Chosen().key == "plan1/step:a1", "returning from scroll == 0 must NOT skip Stop 1, got " .. tostring(P.Chosen() and P.Chosen().key))

-- Move to Stop 2, then press Down across tall middle prose -> free-scrolls through prose before landing on Last Stop!
pad.move(0, 1)
assert(P.Chosen().key == "plan1/step:a2")
pad.move(0, 1)
assert(K.freeScroll == true and P.Chosen().key == "plan1/step:a2",
    "pressing Down before a far-away stop must scroll through intervening prose first")
guard = 0
while P.Chosen().key ~= "act_bot/act:1:Last Stop" and guard < 30 do
    guard = guard + 1
    pad.move(0, 1)
end
assert(P.Chosen().key == "act_bot/act:1:Last Stop" and not K.freeScroll,
    "continuing Down across prose must land on Last Stop")

-- Press Down at last stop -> scrolls smoothly down to scroll == most so bottom timeline & plaque are reachable!
most = math.max(0, K.ui.content:GetHeight() - s:GetHeight())
assert(scrollY < most, "bottom read-only content must lie below Last Stop")
guard = 0
while scrollY < most and guard < 30 do
    guard = guard + 1
    pad.move(0, 1)
    assert(K.freeScroll == true, "scrolling below last stop must engage K.freeScroll")
end
assert(math.abs(scrollY - most) < 1e-6, "pressing Down at last stop must reach scroll == most")
P.Draw()
assert(math.abs(scrollY - most) < 1e-6, "draw() must not snap back from bottom read-only region")

-- Press Up from scroll == most -> returns cleanly to Last Stop without skipping it!
guard = 0
while K.freeScroll and guard < 30 do
    guard = guard + 1
    pad.move(0, -1)
end
assert(not K.freeScroll and P.Chosen().key == "act_bot/act:1:Last Stop",
    "scrolling Up from bottom read-only region must return cleanly to Last Stop without skipping it")

-- 7. Regression: switching Spine -> Ledger must update recycled row.body on frame 1 (no ghost text),
-- and plan ledger rows with item/spell icons must use 24px hairline icons (never 32px bark rims).
local switchSpec = {
    title = "Switch Check",
    views = {
        {
            id = "spine",
            label = "Spine",
            sections = {
                {
                    id = "sp",
                    kind = "plan",
                    style = "spine",
                    label = "Pipeline",
                    steps = {
                        { id = "s1", label = "Spine One", state = "done", body = "SPINE_GHOST_ALPHA" },
                        { id = "s2", label = "Spine Two", state = "active", body = "SPINE_GHOST_BETA" },
                    },
                },
            },
        },
        {
            id = "ledger",
            label = "Ledger",
            sections = {
                {
                    id = "lg",
                    kind = "plan",
                    style = "ledger",
                    label = "Work Queue",
                    steps = {
                        { id = "l1", label = "Ledger One", state = "active", icon = 134400, body = "LEDGER_REAL_ALPHA" },
                        { id = "l2", label = "Ledger Two", state = "queued", icon = 134400, body = "LEDGER_REAL_BETA" },
                    },
                },
            },
        },
    },
}
PANEL(switchSpec)
FOCUS_PANEL()
local function paintedBodies()
    local out = {}
    for _, row in pairs(K.ui.list.painted) do
        if row:IsShown() and row.entry and row.entry.key then
            out[row.entry.key] = { body = row.body and row.body:GetText() or "", iconSize = row.iconSize }
        end
    end
    return out
end
local pSpine = paintedBodies()
assert(pSpine["sp/step:s1"] and pSpine["sp/step:s1"].body == "SPINE_GHOST_ALPHA",
    "Spine view must render its own body, got " .. tostring(pSpine["sp/step:s1"] and pSpine["sp/step:s1"].body))
-- Switch to Ledger view via ViewWords click (same frame, no LIVE_TICK)
local ledgerBtn
for _, b in ipairs(K.ui.chips.buttons or {}) do
    if b:IsShown() and b.key == 2 then ledgerBtn = b end
end
assert(ledgerBtn ~= nil, "ViewWords must expose ledger view button")
ledgerBtn:GetScript("OnClick")(ledgerBtn)
local pLedger = paintedBodies()
assert(pLedger["lg/step:l1"] and pLedger["lg/step:l1"].body == "LEDGER_REAL_ALPHA",
    "Spine -> Ledger must replace body immediately on frame 1, got " .. tostring(pLedger["lg/step:l1"] and pLedger["lg/step:l1"].body))
assert(pLedger["lg/step:l2"] and pLedger["lg/step:l2"].body == "LEDGER_REAL_BETA",
    "Spine -> Ledger row 2 must replace body immediately on frame 1, got " .. tostring(pLedger["lg/step:l2"] and pLedger["lg/step:l2"].body))
assert(pLedger["lg/step:l1"].iconSize == 24 and pLedger["lg/step:l2"].iconSize == 24,
    "Ledger rows must use 24px hairline icons, got " .. tostring(pLedger["lg/step:l1"].iconSize))

-- 8. Native Panel Header, State Words, Shared Lead Bands (with Medium Vines), Full-Bleed Lead Door Row & Zero Overhang
WowCompanionPanelsDB.panels[""] = { open = false, active = nil, view = nil, history = {} }
-- Static single panel: header 44u (8+28+8), NO state text shown!
PANEL({
    title = "Static Single",
    sections = {
        { id = "f1", kind = "facts", weight = "lead", rows = {
            { kind = "ratio", label = "Controller pass", icon = 136243, n = 3, total = 4, bar = true, note = "One check left." },
        } },
        { id = "s1", kind = "summary", weight = "lead", items = {
            { label = "Tests", value = "48 / 48", tone = "good" },
            { label = "Warnings", value = "0" },
        } },
        { id = "t_aside", kind = "text", weight = "aside", label = "Footnote", body = "Quiet aside note." },
    },
})
assert(K.ui.head:GetHeight() == 52, "1-line panel header must be 52u (12+28+12), got " .. tostring(K.ui.head:GetHeight()))
assert(not K.ui.viewFoot:IsShown(), "bottom view strip must hide when panel has <=1 views")
assert((K.ui.header.state:GetText() or "") == "", "static single panel must show empty state")
-- Two adjacent leads share ONE LeadBand with 1 internal hairline divider and share header rule at top!
local shownBands = 0
for _, b in ipairs(K.ui.leadBands or {}) do if b:IsShown() then shownBands = shownBands + 1 end end
assert(shownBands == 1, "2 adjacent leads must share 1 LeadBand, got " .. tostring(shownBands))
assert(not K.ui.leadBands[1].topVine:IsShown() and K.ui.leadBands[1].botVine:IsShown(),
    "opening LeadBand must share header closing medium vine as its top rule")
assert(K.ui.leadBands[1].dividers[1] and K.ui.leadBands[1].dividers[1]:IsShown(),
    "shared LeadBand must draw quiet bronze hairline between adjacent members")
-- Inserting an open/aside section between two leads splits into TWO LeadBands; an empty lead takes no space.
PANEL_STREAM("", {
    title = "Split & Views",
    views = {
        { id = "v1", label = "Ledger", sections = {
            { id = "l1", kind = "text", weight = "lead", label = "Lead One", meta = "Call", body = "First band." },
            { id = "empty_lead", kind = "text", weight = "lead", body = "" },
            { id = "mid", kind = "text", body = "Open divider section." },
            { id = "cta", kind = "actions", weight = "lead", buttons = {
                { label = "View listings", to = "counter:buy:8170", detail = "7g 20s total, 80s under budget." },
            } },
        } },
        { id = "v2", label = "Trace", sections = {
            { id = "empty_only", kind = "text", weight = "lead", body = "" },
            { id = "plain_v2", kind = "text", body = "No lead bands here." },
        } },
        { id = "v3", label = "Brief", sections = {
            { id = "plain_v3", kind = "text", body = "Brief view." },
        } },
    },
})
assert(K.ui.head:GetHeight() == 52, "1-line header stays 52u even with 3 views")
assert(K.ui.viewFoot:IsShown(), "bottom view strip must show with 3 views")
assert((K.ui.header.state:GetText() or "") == "" and (K.ui.header.age:GetText() or "") == "",
    "live multi-view header must stay clean without Live or run caption")
shownBands = 0
for _, b in ipairs(K.ui.leadBands or {}) do if b:IsShown() then shownBands = shownBands + 1 end end
assert(shownBands == 2, "intervening open section must split leads into 2 LeadBands, got " .. tostring(shownBands))
assert(K.ui.leadBands[2].topVine:IsShown() and K.ui.leadBands[2].botVine:IsShown(),
    "second LeadBand must draw both top and bottom medium vines")
-- Lead action row is a standard bare door row (full band width so Style.Lamp fits edge-to-edge,
-- chevron shown, NO invented leadBtn in either controller or mouse mode).
local ctaRow
for _, row in pairs(K.ui.list.painted) do
    if row.entry and row.entry.key == "cta/act:1:View listings" then ctaRow = row end
end
assert(ctaRow and not ctaRow.leadBtn and ctaRow.chevron:IsShown(),
    "lead action row must be a native door row with chevron and no invented leadBtn")
assert(ctaRow.points[1][4] == 0, "lead row must span full band width from x=0 so Style.Lamp fits the band")
FOCUS_PANEL()
assert(P.Chosen() and P.Chosen().key == "cta/act:1:View listings", "lead action door must be a real controller stop")
assert(ctaRow.lamp:IsShown(), "focused controller lead action row must light with Style.Lamp")
pad.crossDown()
assert(K.nav:Depth() == 2 and K.built.address == "counter:buy:8170" and K.ui.header.back:IsShown(),
    "Cross on lead action door must drill into counter:buy:8170 with PageHeader back arrow")
pad.circle()
assert(K.nav:Depth() == 1 and P.Chosen() and P.Chosen().key == "cta/act:1:View listings",
    "Back must restore depth 1 and cursor on lead action door")
-- Switch to view 2 (empty lead only -> 0 bands, retired bands parked at 0,0 1x1!)
pad.move(1, 0)
assert(K.built.viewKey == 2, "D-pad right switches to view 2")
shownBands = 0
for _, b in ipairs(K.ui.leadBands or {}) do
    if b:IsShown() then shownBands = shownBands + 1
    else
        assert(b.ground:GetWidth() <= 1 and b.ground:GetHeight() <= 1, "retired LeadBand must park at 1x1 to avoid scroll overhang")
    end
end
assert(shownBands == 0, "empty lead run must draw 0 LeadBands")
-- Multi-record static panel omits any top-right panel counter (history lives in More)
PANEL({ title = "Final Record", sections = { { id = "fin", kind = "text", body = "Committed." } } })
assert((K.ui.header.age:GetText() or "") == "" and (K.ui.header.state:GetText() or "") == "",
    "multi-record static panel must not show a panel counter in header, got " .. tostring(K.ui.header.age:GetText()) .. " " .. tostring(K.ui.header.state:GetText()))
-- Non-lead 1-button actions section keeps authored heading
local actKeep = PB.Build({ sections = { { kind = "actions", label = "Quick Tools", buttons = { { label = "Ping", macro = "/ping" } } } } })
assert(actKeep.items[1].label == "QUICK TOOLS", "authored heading kept on single-button actions section")
-- Rejected Astra helpers must stay deleted
assert(S.ViewSwitcher == nil and S.Stage == nil and S.PanelFont == nil and S.PANEL_INK == nil,
    "deleted Astra panel helpers must not exist on WC.Style")

P.Close()
