local P, LV, K = WC.Panel, WC.LiveValue, WC.Kept("Panels/Panel")
P.Prepare(WINDOW)
local mk = WC.Use("market")
local origLivePrice, origSearch = mk.livePrice, mk.search
local openHouse, liveState, liveRow, searches = nil, nil, nil, {}

mk.livePrice = function(id, houseName)
    if not openHouse then return nil, nil end
    local want = houseName or openHouse
    if want ~= openHouse then return nil, nil end
    if liveRow and liveRow.id == id then return liveRow, "fresh" end
    return nil, liveState
end
mk.search = function(ids)
    searches[#searches + 1] = ids[1]
    liveState = "searching"
    return true
end

-- 1. House closed: reads scan fallback, never calls mk.search
local closedSpec = { title = "Live Price", sections = {
    { id = "lp", kind = "live", label = "Market", values = { { kind = "price", id = 8170, label = "Rugged Leather" } } },
} }
PANEL(closedSpec)
assert(#searches == 0 and not K.built.waiting, "closed house must not search")

-- 2. House open, panel NOT visible (offline Read without opts.visible): never calls mk.search
openHouse, liveState = "Horde", "needed"
local offline = LV.Read({ kind = "price", id = 8170 })
assert(#searches == 0 and not offline.pending, "hidden/offline price read must not search")

-- 3. House open AND panel visible: triggers mk.search ONCE, marks waiting, does not spam while searching
P.Draw()
assert(#searches == 1 and searches[1] == 8170 and K.built.waiting == true,
    "visible panel with open house must trigger Market search")
P.Draw()
assert(#searches == 1, "already searching item must not re-search on redraw")

-- 4. AH_LOOK arrives with live look: switches to live price, clears waiting, does not re-search while fresh
liveRow = { id = 8170, house = "Horde", floor = 1850, listed = 42, bidOnly = 0, at = NOW, full = true }
liveState = "fresh"
WC.Send("AH_LOOK", 8170)
assert(#searches == 1 and not K.built.waiting, "fresh live price clears waiting without re-searching")
local sawLive = false
for _, ln in ipairs(K.built.lines) do
    if ln.text == "Rugged Leather" and ln.value == WC.Style.Money(1850) then sawLive = true end
end
assert(sawLive, "panel must show live buyout price from fresh look")

local height = #K.built.lines
for _, book in ipairs({
    { listed = 0, full = true }, { listed = 4, bidOnly = 4, full = true },
    { listed = 0, full = false }, { listed = 5, floor = 300, full = false }
}) do
    book.id, book.house, book.at = 8170, "Horde", NOW
    liveRow = book
    P.Draw()
    assert(#K.built.lines == height, "empty and bid-only books must keep the Listed field")
    local fields = LV.Read({kind="price",id=8170})
    assert(fields.rows[2].value == WC.Style.Count(book.listed))
    if not book.full then
        assert(fields.value:find("Partial") and not fields.value:find("No listings"))
    end
end
liveRow, liveState = nil, "searching"
P.Draw()
assert(#K.built.lines == height)
local both = WC.PanelBuild.Build({sections={{kind="live",values={
    {kind="price",id=8170}, {kind="price",id=2318}, {kind="scan_age"}
}}}})
local read = 0
for _, line in ipairs(both.lines) do if line.text == "Read" then read = read + 1 end end
assert(read == 1, "one age per house")

-- 5. Failed look does not re-ask; mismatched house does not search
liveRow, liveState = nil, "failed"
P.Draw()
assert(#searches == 1 and not K.built.waiting, "failed look must not spam searches")
liveState = "needed"
PANEL({ title = "Other House", sections = {
    { id = "lp2", kind = "live", values = { { kind = "price", id = 8170, house = "Neutral" } } },
} })
assert(#searches == 1, "mismatched house must not trigger live search")

P.Close()
mk.livePrice, mk.search = origLivePrice, origSearch
