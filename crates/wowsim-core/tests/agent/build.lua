local P, PB, K, S = WC.Panel, WC.PanelBuild, WC.Kept("Panels/Panel"), WC.Style
WINDOW.placeRoom()
P.Prepare(WINDOW)
DRAWING = true
assert(not pcall(CreateFrame, "Frame", nil, WINDOW), "stand-in must reject parented frames while drawing")

local function step(dt)
    local n = math.ceil(dt / 0.05)
    for _ = 1, n do WC.Motion.Step(dt / n) end
end

-- 1. Flow IDs, view IDs, and per-view lead overriding root lead
local viewSpec = {
    title = "Overview",
    lead = "Root lead text",
    views = {
        { id = "v_one", label = "First", lead = "View one lead", sections = {
            { id = "s_text", kind = "text", label = "Notes", body = "Para one.\n\nPara two.\nStill para two.", tone = "gold" },
        } },
        { id = "v_two", label = "Second", sections = {
            { kind = "text", body = "Fallback lead test", tone = "dim" },
        } },
    },
}
local b1 = PB.Build(viewSpec, 1)
assert(b1.views[1].id == "v_one" and b1.views[2].id == "v_two", "view.id must propagate onto out.views")
assert(b1.flow[1].id == "_lead" and b1.flow[1].lines[1].text == "View one lead", "per-view lead overrides root lead with id _lead")
assert(b1.flow[2].id == "s_text", "sec.id propagates onto flow part")
local t1 = b1.flow[2].lines
assert(t1[1].kind == "head" and t1[1].text == "NOTES" and t1[2].kind == "prose" and t1[2].text == "Para one."
    and t1[3].kind == "prose" and t1[3].text == "Para two.\nStill para two.",
    "unweighted text section renders open heading + prose paragraphs")

local b2 = PB.Build(viewSpec, "v_two")
assert(b2.viewKey == 2 and b2.flow[1].id == "_lead" and b2.flow[1].lines[1].text == "Root lead text",
    "view without lead falls back to root spec.lead")
assert(b2.flow[2].id == "sec:1" and b2.flow[2].lines[1].kind == "prose" and b2.flow[2].lines[1].tone == "dim", "fallback flow id is sec:i")

-- 2. Summary section, read-only & interactive tables, extended facts (text, ratio w/ and w/o bar)
local primBuilt = PB.Build({
    title = "Primitives",
    sections = {
        {
            id = "sum1", kind = "summary", label = "Metrics",
            items = {
                { id = "m1", label = "Total", value = "1,250g", sub = "+12%", role = "lead", tone = "good", sample = "9,999g" },
                { id = "m2", label = "Missing", value = "0", tone = "dim" },
            },
        },
        {
            id = "facts1", kind = "facts", label = "Checks",
            rows = {
                { kind = "text", label = "Realm", value = "Whitemane", tone = "gold" },
                { kind = "ratio", label = "Progress", n = 3, total = 5, bar = true, tone = "good" },
                { kind = "ratio", label = "Plain ratio", n = 2, total = 4, bar = false },
                { kind = "ratio", label = "Zero denom", n = 0, total = 0, bar = true },
                { kind = "text", label = "Drop", value = "High", of = "item:8170" },
                { kind = "ratio", label = "Count", n = 1, total = 2, bar = true, of = "item:8170" },
            },
        },
        {
            id = "tbl_ro", kind = "table", label = "Loot Table",
            columns = { { title = "Item", align = "left" }, { title = "Chance" }, { title = "Note", dim = true } },
            rows = {
                { id = "r1", cells = { "Rugged Leather", "45%", "" }, tone = "good" },
                { id = "r2", cells = { "Runecloth", "", "Drop" } },
            },
        },
        {
            id = "tbl_int", kind = "table", label = "Targets",
            columns = { { title = "Target", align = "left" }, { title = "Zone", align = "left" } },
            rows = {
                { id = "t1", label = "Runecloth", cells = { "Silithus" }, to = "item:14047" },
                { id = "t2", label = "Route Details", cells = { "Cenarion" }, page = { title = "Route Page", sections = {
                    { id = "rt", kind = "text", body = "Follow the ridge." },
                } } },
                { id = "t3", label = "Static Row", cells = { "" } },
            },
        },
    },
})
-- Summary checks
assert(primBuilt.flow[1].id == "sum1")
assert(primBuilt.flow[1].lines[1].kind == "head" and primBuilt.flow[1].lines[1].text == "METRICS")
local sumEntries = primBuilt.flow[1].lines[2].summary
assert(sumEntries[1][1] == "Total" and sumEntries[1][2] == "1,250g" and sumEntries[1].role == "lead" and sumEntries[1].tone == "good" and sumEntries[1].sample == "9,999g")
assert(sumEntries[2][1] == "Missing" and sumEntries[2].dim == true)
-- Facts text & ratio checks
local factLines = primBuilt.flow[2].lines
assert(factLines[1].kind == "head" and factLines[1].text == "CHECKS")
assert(factLines[2].text == "Realm" and factLines[2].value == "Whitemane" and factLines[2].kind == "title")
assert(factLines[3].text == "Progress" and factLines[3].value == "3 / 5" and factLines[3].progress == 0.6 and factLines[3].kind == "good")
assert(factLines[4].text == "Plain ratio" and factLines[4].value == "2 / 4" and factLines[4].progress == nil)
assert(factLines[5].text == "Zero denom" and factLines[5].value == "0 / 0" and factLines[5].progress == 0)
-- Read-only table checks
local roTbl
for _, part in ipairs(primBuilt.flow) do
    if part.id == "tbl_ro" then roTbl = part.lines end
end
assert(roTbl and roTbl.wrap == true and roTbl.striped == true and #roTbl.cols == 3)
assert(roTbl[1].kind == "head" and roTbl[1].text == "LOOT TABLE" and roTbl[1].cols == true)
assert(roTbl[2].cells[1] == "Rugged Leather" and roTbl[2].cells[2] == "45%" and roTbl[2].cells[3] == nil and roTbl[2].kind == "good")
assert(roTbl[3].cells[1] == "Runecloth" and roTbl[3].cells[2] == nil and roTbl[3].cells[3] == "Drop")
-- Interactive table checks (clickable/focusable doors + subId)
local foundLeather, foundRoute, foundStatic
for _, it in ipairs(primBuilt.items) do
    if it.key == "tbl_int/tbl:t1" then foundLeather = it
    elseif it.key == "tbl_int/tbl:t2" then foundRoute = it
    elseif it.key == "tbl_int/tbl:t3" then foundStatic = it end
end
assert(foundLeather and foundLeather.kind == "door" and foundLeather.dest.to == "item:14047")
assert(foundRoute and foundRoute.kind == "door" and foundRoute.dest.place.subId == "t2")
assert(foundStatic and foundStatic.kind == "fact" and foundStatic.cells[1] == nil)

-- Render primitives panel to verify zero parented CreateFrame and WC.Lines layout
PANEL({
    title = "Primitives Render",
    sections = {
        { id = "sum1", kind = "summary", label = "KPIs", items = { { label = "Gold", value = "50g", role = "lead", tone = "good" } } },
        { id = "facts1", kind = "facts", rows = { { kind = "ratio", label = "Done", n = 3, total = 5, bar = true } } },
        { id = "tbl_ro", kind = "table", label = "Loot", columns = { { title = "Name", align = "left" }, { title = "Qty" } },
          rows = { { cells = { "Ore", "" } } } },
    },
})
assert(P.Frame():IsShown())

-- 3. Upgraded plan (id, state, progress, body, page drill-in) & upgraded list (plain text, id, state, right, tone)
local planListSpec = {
    title = "Mission",
    sections = {
        {
            id = "p_main", kind = "plan", label = "Steps",
            steps = {
                { id = "st_done", label = "Gather ore", state = "done", progress = { n = 10, total = 10 } },
                { id = "st_run", label = "Smelt bars", state = "running", progress = { n = 4, total = 10 },
                  body = "Visit the forge in Ironforge.\n\nKeep spare coal handy.",
                  page = { title = "Smelt Details", sections = { { id = "sub_t", kind = "text", body = "Forge instructions v1" } } } },
                { id = "st_blk", label = "Craft hilt", state = "blocked", note = "Need bars" },
                { id = "st_fail", label = "Enchant", state = "failed" },
                { id = "st_q", label = "Deliver", state = "queued" },
            },
        },
        {
            id = "l_info", kind = "list", label = "Log",
            entries = {
                { id = "e_plain", text = "Read-only info row", detail = "Extra detail", right = "42", tone = "dim" },
                { id = "e_state", text = "Tracked entry", state = "done", right = "5/5" },
                { id = "e_sub", label = "Sub Entry", page = { title = "List Sub", sections = { { id = "ls", kind = "text", body = "List sub v1" } } } },
            },
        },
    },
}
local pb = PB.Build(planListSpec)
local byKey = {}
for _, it in ipairs(pb.items) do byKey[it.key] = it end
local sDone = byKey["p_main/step:st_done"]
assert(sDone and sDone.done == true and sDone.icon == "common-icon-checkmark" and sDone.state.words == "Done" and sDone.state.tone == "sage" and sDone.state.count == "10/10")
local sRun = byKey["p_main/step:st_run"]
assert(sRun and sRun.kind == "door" and sRun.dest.place.subId == "st_run" and sRun.state.words == "Active" and sRun.state.tone == "active" and sRun.mark == nil and sRun.state.count == "4/10")
assert(sRun.state.body == "Visit the forge in Ironforge.\n\nKeep spare coal handy.", "plan step body lives inside the row, never breaking the container")
local sBlk = byKey["p_main/step:st_blk"]
assert(sBlk and sBlk.state.tone == "amber" and sBlk.state.words == "Blocked" and sBlk.state.body == "Need bars")
local sFail = byKey["p_main/step:st_fail"]
assert(sFail and sFail.state.words == "Failed" and sFail.state.tone == "bad")
local sQ = byKey["p_main/step:st_q"]
assert(sQ and sQ.state.words == "Queued" and sQ.state.tone == "dim" and sQ.icon == "talents-node-circle-gray")
-- All plan steps live in ONE unbroken flow part (no separate :body block splitting the container)!
local planFlowCount = 0
for _, part in ipairs(pb.flow) do
    assert(part.id ~= "p_main:st_run:body", "step body must never split into a separate flow block")
    if part.id == "p_main" then planFlowCount = planFlowCount + 1 end
end
assert(planFlowCount == 1, "all plan steps belong to one unbroken flow part")
-- List plain text row is non-clickable (not a stop)
local ePlain = byKey["l_info/item:e_plain"]
assert(ePlain and ePlain.kind == "fact" and not WC.Row.IsStop(ePlain) and ePlain.name == "Read-only info row" and ePlain.right == "42" and ePlain.tone == "dim")
local eState = byKey["l_info/item:e_state"]
assert(eState and eState.done == true and eState.state.words == "Done" and eState.state.count == "5/5")
local eSub = byKey["l_info/item:e_sub"]
assert(eSub and eSub.kind == "door" and eSub.dest.place.subId == "e_sub")

-- 4. Registered Widget Host (validation, fallback, mount, update, height, live, error isolation, unregister)
assert(not pcall(P.RegisterWidget, "", { create = function() end, layout = function() return 10 end }))
assert(not pcall(P.RegisterWidget, "bad", { create = function() end }))
local widgetSpec = {
    title = "Widget Host",
    sections = {
        { id = "w1", kind = "widget", label = "Telemetry", name = "demo_meter", data = { pct = 40 }, fallback = "Install telemetry widget" },
        { id = "w2", kind = "widget", name = "missing_default" },
    },
}
local wb = PB.Build(widgetSpec)
assert(wb.hasWidgets == true and wb.flow[1].id == "w1" and wb.flow[1].widget.name == "demo_meter")
PANEL(widgetSpec)
local function hostText(bid)
    local found = {}
    local slot = K.ui.widgetHosts[bid]
    if slot and slot.fallbackLines then
        slot.fallbackLines:EachText(function(fs) if fs:IsShown() then found[#found + 1] = fs:GetText() end end)
    end
    return table.concat(found, " | ")
end
assert(hostText("w1"):find("Install telemetry widget", 1, true), "unregistered widget shows custom fallback")
assert(hostText("w2"):find("Widget unavailable: missing_default", 1, true), "unregistered widget shows default fallback")

local creates, layouts, releases, lastData, lastCtx = 0, 0, 0, nil, nil
P.RegisterWidget("demo_meter", {
    live = true,
    create = function(host, ctx)
        creates = creates + 1
        lastCtx = ctx
        assert(host and host.SetHeight, "widget create receives isolated frame host")
        local fs = host:CreateFontString(nil, "OVERLAY")
        return { fs = fs }
    end,
    layout = function(state, data, width, ctx)
        layouts = layouts + 1
        lastData = data
        assert(type(width) == "number" and width > 0)
        state.fs:SetText("Meter " .. tostring(data and data.pct or 0))
        return 48 + (data and data.extra or 0)
    end,
    release = function()
        releases = releases + 1
    end,
})
assert(creates == 1 and layouts == 1 and lastData.pct == 40, "RegisterWidget mounts and draws open panel immediately")
assert(lastCtx.style == WC.Style and lastCtx.motion == K.ui.motion and lastCtx.inCombat == WC.InCombat
    and type(lastCtx.open) == "function" and type(lastCtx.requestLayout) == "function")
assert(K.built.hasLive == true, "def.live == true marks built.hasLive")
assert(K.ui.widgetHosts["w1"].inner:GetHeight() == 48)

-- Updating data reuses mounted widget without re-calling create
PANEL_STREAM("", {
    title = "Widget Host",
    sections = {
        { id = "w1", kind = "widget", label = "Telemetry", name = "demo_meter", data = { pct = 85, extra = 20 } },
    },
})
assert(creates == 1 and layouts >= 2 and lastData.pct == 85 and K.ui.widgetHosts["w1"].inner:GetHeight() == 68)

local meter, oldInner = K.widgets.demo_meter, K.ui.widgetHosts.w1.inner
P.RegisterWidget("demo_meter", { create = meter.create, layout = meter.layout, release = meter.release })
assert(releases == 1 and creates == 2 and not oldInner:IsShown())
local host = K.ui.widgetHosts.w1.host
PANEL_STREAM("", { sections = { { id = "w1", kind = "widget", name = "missing_default" } } })
assert(releases == 2 and K.ui.widgetHosts.w1.host == host and host:IsShown())
assert(hostText("w1"):find("Widget unavailable: missing_default", 1, true))

-- Only a successfully created instance owns a release, even if layout throws.
local layoutReleases, createReleases = 0, 0
P.RegisterWidget("broken_layout", {
    create = function(host) return { host = host } end,
    layout = function() error("boom layout") end,
    release = function() layoutReleases = layoutReleases + 1 end,
})
P.RegisterWidget("broken_create", {
    create = function() error("boom create") end,
    layout = function() return 20 end,
    release = function() createReleases = createReleases + 1 end,
})
PANEL({
    title = "Error Isolation",
    sections = {
        { id = "err_c", kind = "widget", name = "broken_create" },
        { id = "err_l", kind = "widget", name = "broken_layout" },
    },
})
assert(hostText("err_c"):find("Widget error: broken_create", 1, true))
assert(hostText("err_l"):find("Widget error: broken_layout", 1, true))
assert(not (K.ui.widgetHosts["err_l"].inner and K.ui.widgetHosts["err_l"].inner:IsShown()), "broken inner host must be hidden")

-- Unregister releases mounted instances and switches open panel back to fallback
PANEL(widgetSpec)
assert(K.ui.widgetHosts["w1"].created == true)
local relBefore = releases
P.UnregisterWidget("demo_meter")
assert(releases == relBefore + 1, "UnregisterWidget releases mounted instance")
assert(hostText("w1"):find("Install telemetry widget", 1, true), "UnregisterWidget redraws fallback")
P.UnregisterWidget("broken_layout")
P.UnregisterWidget("broken_create")
assert(layoutReleases == 1 and createReleases == 0 and releases == 3)

-- 5. Keyed Live Update Preservation (view.id, drilled subId in-place update & pop-on-removal, address kept, K.chosen kept)
MOUSE = false
PANEL_STREAM("", {
    title = "Live Plan",
    views = {
        { id = "v_a", label = "Alpha", sections = {
            { id = "sec_a", kind = "text", body = "Alpha body" },
        } },
        { id = "v_b", label = "Beta", sections = {
            { id = "p_live", kind = "plan", label = "Tasks", steps = {
                { id = "s1", label = "First", state = "done" },
                { id = "s2", label = "Second", state = "running", page = {
                    title = "Second Details",
                    sections = { { id = "d1", kind = "text", body = "Version 1" } },
                } },
            } },
        } },
    },
})
step(0.2)
FOCUS_PANEL()
local _, pad = P.Page()
-- Switch to view "v_b" (index 2) and select step "s2"
pad.move(1, 0)
assert(K.built.viewKey == 2 and K.built.viewId == "v_b")
pad.move(0, 1)
assert(P.Chosen() and P.Chosen().key == "p_live/step:s2")

-- Stream update inserts a NEW view BEFORE v_a/v_b AND inserts a new step BEFORE s2:
-- active view MUST stay on "v_b" (now index 3) AND K.chosen MUST stay on "p_live/step:s2"!
PANEL_STREAM("", {
    title = "Live Plan",
    views = {
        { id = "v_new", label = "New", sections = { { id = "sn", kind = "text", body = "New" } } },
        { id = "v_a", label = "Alpha", sections = { { id = "sec_a", kind = "text", body = "Alpha body" } } },
        { id = "v_b", label = "Beta", sections = {
            { id = "p_live", kind = "plan", label = "Tasks", steps = {
                { id = "s0", label = "Inserted Zero", state = "done" },
                { id = "s1", label = "First", state = "done" },
                { id = "s2", label = "Second", state = "running", page = {
                    title = "Second Details",
                    sections = { { id = "d1", kind = "text", body = "Version 1" } },
                } },
            } },
        } },
    },
})
step(0.2)
assert(K.built.viewKey == 3 and K.built.viewId == "v_b", "active view preserved by view.id across insertion")
assert(P.Chosen() and P.Chosen().key == "p_live/step:s2", "K.chosen stays anchored on step:s2 across row insertion")

-- Drill into step s2's sub-page (depth 2) and stream an update to s2's page: stays at depth 2 and updates in place!
pad.crossDown()
assert(K.nav:Depth() == 2 and K.built.title == "Second Details" and K.built.lines[1].text == "Version 1")
PANEL_STREAM("", {
    title = "Live Plan",
    views = {
        { id = "v_new", label = "New", sections = { { id = "sn", kind = "text", body = "New" } } },
        { id = "v_a", label = "Alpha", sections = { { id = "sec_a", kind = "text", body = "Alpha body" } } },
        { id = "v_b", label = "Beta", sections = {
            { id = "p_live", kind = "plan", label = "Tasks", steps = {
                { id = "s2", label = "Second", state = "done", page = {
                    title = "Second Updated",
                    sections = { { id = "d1", kind = "text", body = "Version 2 live!" } },
                } },
            } },
        } },
    },
})
step(0.2)
assert(K.nav:Depth() == 2 and K.built.title == "Second Updated" and K.built.lines[1].text == "Version 2 live!",
    "drilled-in subId page updates in place on live stream")

-- Remove s2 in the next stream update -> pops cleanly back to root (depth 1)!
PANEL_STREAM("", {
    title = "Live Plan",
    views = {
        { id = "v_b", label = "Beta", sections = {
            { id = "p_live", kind = "plan", label = "Tasks", steps = {
                { id = "s9", label = "Replacement", state = "queued" },
            } },
        } },
    },
})
step(0.2)
assert(K.nav:Depth() == 1 and K.built.title == "Live Plan", "popped back to root when drilled subId disappears")

-- Drill into a canonical address (item:8170), stream a root update -> address stays intact!
P.Navigate("item:8170", "Rugged Leather")
assert(K.nav:Depth() == 2 and K.built.address == "item:8170")
PANEL_STREAM("", {
    title = "Live Plan v3",
    sections = { { id = "s_root", kind = "text", body = "Updated root" } },
})
step(0.2)
assert(K.nav:Depth() == 2 and K.built.address == "item:8170", "drilled-in address stays intact on root stream update")
pad.circle()
assert(K.nav:Depth() == 1 and K.built.title == "Live Plan v3", "popping back reveals updated root spec")

-- 6. Unified Motion Block Offset Tracking & Semantic Ink (non-teleporting lower blocks + unchanged text no re-fade)
P.Close()
PANEL_NEW("")
local function frameY(frame)
    local p = frame.points[#frame.points]
    return p and p[5] or 0
end
PANEL_STREAM("", {
    title = "Smooth Layout",
    sections = {
        { id = "top_blk", kind = "facts", rows = { { kind = "count", label = "Top", n = 1 } } },
        { id = "bot_blk", kind = "facts", rows = { { kind = "count", label = "Bottom", n = 99 } } },
        { id = "bot_list", kind = "list", entries = {
            { id = "keep_row", text = "Unchanged Row", right = "OK" },
        } },
    },
})
step(0.2)
local botHost = K.ui.lineBlocks["bot_blk"].host
local yBefore = frameY(botHost)
local listTargetBefore = K.ui.blockTargets["bot_list"].toY
-- Insert a tall new block ABOVE bot_blk and a new row ABOVE keep_row!
PANEL_STREAM("", {
    title = "Smooth Layout",
    sections = {
        { id = "top_blk", kind = "facts", rows = {
            { kind = "count", label = "Top", n = 1 },
            { kind = "count", label = "Extra 1", n = 2 },
            { kind = "count", label = "Extra 2", n = 3 },
            { kind = "count", label = "Extra 3", n = 4 },
        } },
        { id = "bot_blk", kind = "facts", rows = { { kind = "count", label = "Bottom", n = 99 } } },
        { id = "bot_list", kind = "list", entries = {
            { id = "new_row", text = "Inserted Above", right = "NEW" },
            { id = "keep_row", text = "Unchanged Row", right = "OK" },
        } },
    },
})
local targetY = K.ui.blockTargets["bot_blk"].toY
local listTargetAfter = K.ui.blockTargets["bot_list"].toY
assert(targetY < yBefore and listTargetAfter < listTargetBefore, "lower blocks moved downward when top_blk grew")
assert(math.abs(frameY(botHost) - yBefore) < 1e-6, "bot_blk must start at old y, not teleport")
-- Semantic ink: bot_blk and keep_row must stay at alpha 1 (no blink!), while new_row fades in (< 1)!
K.ui.lineBlocks["bot_blk"]:EachText(function(fs)
    if fs:IsShown() then assert(fs:GetAlpha() == 1, "unchanged lower block must not re-fade: " .. tostring(fs:GetText())) end
end)
local newRowAlpha, keepRowAlpha, keepRowFrame
for _, row in pairs(K.ui.list.painted) do
    if row.entry and row.entry.key == "bot_list/item:new_row" then newRowAlpha = row.text:GetAlpha() end
    if row.entry and row.entry.key == "bot_list/item:keep_row" then
        keepRowAlpha = row.text:GetAlpha()
        keepRowFrame = row
    end
end
assert(keepRowAlpha == 1, "unchanged row shifted to a new pool slot must stay at alpha 1, got " .. tostring(keepRowAlpha))
assert(newRowAlpha and newRowAlpha < 1, "newly inserted row must fade in, got " .. tostring(newRowAlpha))
local keepFinalY = K.ui.list.tops[keepRowFrame.at].y
local keepStartY = frameY(keepRowFrame)
assert(keepStartY > keepFinalY, "lower list row must start above its final y rather than teleporting")
-- Mid-flight glide check: both bot_blk and bot_list smoothly interpolate
step(0.06)
local yMid = frameY(botHost)
local keepMidY = frameY(keepRowFrame)
assert(yMid < yBefore and yMid > targetY, ("bot_blk should glide smoothly: yBefore=%.2f yMid=%.2f target=%.2f"):format(yBefore, yMid, targetY))
assert(keepMidY < keepStartY and keepMidY > keepFinalY, "lower list row should glide smoothly")
step(0.2)
assert(math.abs(frameY(botHost) - targetY) < 1e-6, "bot_blk must settle cleanly at targetY")
assert(math.abs(frameY(keepRowFrame) - keepFinalY) < 1e-6, "lower list row must settle cleanly at keepFinalY")
assert(not K.ui.motion:IsActive())

-- Constant total body height while an interior block moves (top grows +1 row, bottom shrinks -1 row)
PANEL_STREAM("", {
    title = "Constant Height Glide",
    sections = {
        { id = "a", kind = "facts", rows = { { kind = "count", label = "A1", n = 1 } } },
        { id = "b", kind = "facts", rows = { { kind = "count", label = "B1", n = 2 } } },
        { id = "c", kind = "facts", rows = {
            { kind = "count", label = "C1", n = 3 },
            { kind = "count", label = "C2", n = 4 },
        } },
    },
})
step(0.2)
local bHost = K.ui.lineBlocks["b"].host
local bY0, body0 = frameY(bHost), K.ui.body
PANEL_STREAM("", {
    title = "Constant Height Glide",
    sections = {
        { id = "a", kind = "facts", rows = {
            { kind = "count", label = "A1", n = 1 },
            { kind = "count", label = "A2", n = 10 },
        } },
        { id = "b", kind = "facts", rows = { { kind = "count", label = "B1", n = 2 } } },
        { id = "c", kind = "facts", rows = { { kind = "count", label = "C1", n = 3 } } },
    },
})
assert(K.ui.body == body0, "total body height stayed constant")
local bTarget = K.ui.blockTargets["b"].toY
assert(bTarget < bY0 and math.abs(frameY(bHost) - bY0) < 1e-6, "middle block glides even when total body height is unchanged")
step(0.06)
local bMid = frameY(bHost)
assert(bMid < bY0 and bMid > bTarget, "middle block must be mid-glide")
step(0.2)
assert(math.abs(frameY(bHost) - bTarget) < 1e-6 and not K.ui.motion:IsActive())

-- Clip a heading halfway, then insert a section above it while its row stays in view.
local list, scroll, sections = K.ui.list, K.ui.scroll, {}
for i = 1, 7 do
    sections[i] = { id = "group"..i, kind = "list", label = "Group "..i,
        entries = { { text = "First" }, { text = "Second" } } }
end
scroll:SetHeight(96)
local offset = 0
scroll.GetVerticalScroll = function() return offset end
scroll.SetVerticalScroll = function(_, y) offset = y end
scroll.GetVerticalScrollRange = function() return K.ui.body - 96 end
PANEL_STREAM("", { title = "Groups", sections = sections })
step(0.2)
local before = K.ui.blockTargets.group4.toY
offset = -before + 8
list:View(offset, 96)
assert(list.paintedLabels[7].points[1][5] == before)
table.insert(sections, 1, { id = "intro", kind = "text", body = "New" })
PANEL_STREAM("", { title = "Groups", sections = sections })
local heading = list.paintedLabels[8]
assert(heading.points[1][5] == before and heading.y < before)
step(0.06)
assert(heading.points[1][5] < before and heading.points[1][5] > heading.y)
step(0.2)
assert(heading.points[1][5] == heading.y and not list.paintedLabels[7])
P.Close()
