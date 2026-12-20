local C = HarvestChecklist
local R, S, L, P = C.Game, C.BookStore, C.BookListModel, C.BookPlaces
local u, nav, rows, M = WowCompanionCompendium.BookUI, WowCompanionCompendium.BookNav, WowCompanionCompendium.BookList, WowCompanionCompendium.BookMap
local origMap = C_Map.GetBestMapForUnit
local curMap = NEIGHBOUR
C_Map.GetBestMapForUnit = function() return curMap end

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

-- Arrive on MAP and open Home -> current zone immediately before background prewarm solves MAP.
curMap = MAP
S.wake()
assert(S.warmedMap == MAP and S.during and not S.during.warmed)
u.push(P.list("zone", MAP, "Test Zone"))

-- The player's rule of 2026-12-09 (orderRows' header): the rows whose place is known show at once,
-- a row known later goes after every row shown under "Added since", and nothing shown ever moves.
local function keys()
    local out = {}
    for i, it in ipairs(rows.items()) do out[i] = it.key end
    return out
end
local function at(list, key)
    for i, k in ipairs(list) do if k == key then return i end end
end
local function noProvisional()
    for _, it in ipairs(rows.items()) do
        assert(it.key ~= "head:here", "provisional head:here appeared during cold first open")
    end
end
local shown, firstFrame, firstShown, pressed, cursor, sel = keys(), nil, nil, false, nil, 0
for frame = 1, 200 do
    noProvisional()
    local now = keys()
    -- every row shown stays at its index; what arrives goes after it (the loading fact aside)
    if not (#shown == 1 and shown[1] == "pending") then
        for i, k in ipairs(shown) do
            assert(now[i] == k, ("frame %d: shown row %s at %d moved (now %s)"):format(frame, k, i, tostring(now[i])))
        end
    end
    shown = now
    if #now == 1 and now[1] == "pending" then
        assert(u.model.placeholder, "loading fact reported content")
        assert(not u.motion:IsActive() and u.shift:GetAlpha() == 1, "loading fact started a slide")
    end
    if #rows.stops() > 0 then
        if not firstFrame then
            firstFrame, firstShown = frame, #now
            assert(not u.model.placeholder, "partial zone rows are readable")
            assert(rows.selected() == 1 and nav:Top().cursor == rows.ident(1), "first paint selects stop 1")
            assert(u.motion:IsActive() and u.shift.ox > 0, "first readable zone rows did not slide in")
        elseif frame >= firstFrame + 3 then
            assert(not u.motion:IsActive() and u.shift.ox == 0, "later zone rows restarted the slide")
        end
        if not pressed and #rows.stops() >= 2 then
            local second = rows.ident(2)
            BOOKPAGE.pad.move(0, 1)
            assert(rows.selected() == 2 and nav:Top().cursor == second, "Down goes to stop 2")
            pressed = true
        end
        if pressed then
            if cursor then
                assert(rows.selected() == sel and nav:Top().cursor == cursor,
                    ("frame %d: the cursor moved %d->%d %s->%s"):format(frame, sel, rows.selected(), tostring(cursor), tostring(nav:Top().cursor)))
            end
            cursor, sel = nav:Top().cursor, rows.selected()
        end
    end
    if pressed and S.during and S.during.warmed and not u.model.waiting and frame >= firstFrame + 10 then break end
    TICK(.05, true)
end
assert(firstFrame and pressed, "rows showed and Down was pressed")
local now = keys()
local later = at(now, "head:later")
assert(later and later > firstShown, "rows placed after the first paint go under Added since, after every row shown: " .. table.concat(now, ","))
-- the one reorder is the next time the list is entered: the same rows, in order, no Added since
local fresh = L.of({ place = P.list("zone", MAP, "Test Zone") })
local was, is = {}, {}
for _, k in ipairs(now) do if not k:find("^head:") then was[k] = true end end
for _, it in ipairs(fresh.items) do
    assert(it.key ~= "head:later", "a list entered again has no Added since")
    if not it.heading then is[it.key] = true end
end
for k in pairs(was) do assert(is[k], "entered again, row " .. k .. " went") end
for k in pairs(is) do assert(was[k], "entered again, row " .. k .. " was not shown before") end
assert(S.during and S.during.warmed, "expected background zone prewarm to finish cleanly")
C_Map.GetBestMapForUnit = origMap
