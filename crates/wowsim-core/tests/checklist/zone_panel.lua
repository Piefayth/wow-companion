local c, fx = HarvestChecklist, HarvestChecklist.BookIndex
local owner = {}
local function tick(n)
    for _ = 1, n do
        TICK(0.6)
    end
end
local function hasLoading(lines)
    for _, l in ipairs(lines or {}) do
        if l.loading then return l.loading end
    end
end
-- Pause global claimWork so EG Link / Drop Tables claims are NOT loaded
local origClaim = c.BookStore.claimWork
c.BookStore.claimWork = function() return false end

-- What is placed shows at once and never a provisional order; the map and lines say what it waits on
local function waits(z, label)
    assert(z and #z.items > 0, label .. ": the zone page draws at once")
    for _, row in ipairs(z.items) do assert(row.key ~= "head:here", label .. ": a provisional order showed") end
    assert(z.map and z.map.loading and hasLoading(z.lines), label .. ": still-loading parts are marked as loading")
    assert(z.hasLive, label .. ": zone page stays live so arriving records fill in")
end
-- every row shown stays at its place; what arrives goes after it (the loading fact aside)
local function holds(previous, current, label)
    if #previous.items == 1 and previous.items[1].key == "pending" then return end
    for i, row in ipairs(previous.items) do
        assert(current.items[i] and current.items[i].key == row.key,
            ("%s: row %s at %d moved (now %s)"):format(label, row.key, i, tostring(current.items[i] and current.items[i].key)))
    end
end
local z0 = WC.Pages.Resolve("zone:" .. MAP, { owner = owner })
waits(z0, "frame 0")

-- Finish local journal read (C.Ready()) while claims remain paused (not loaded)
for _ = 1, 400 do if c.Ready() then break end tick(1) end
assert(c.Ready() and not c.BookStore.claimsReady(), "journal ready while claims are still not loaded")

-- With the journal read and claims still not loaded, the zone page says it is checking map coverage
local z = WC.Pages.Resolve("zone:" .. MAP, { owner = owner })
assert(not c.BookStore.claimsReady(), "claims must still be unloaded")
waits(z, "journal read, claims not loaded")
holds(z0, z, "journal read")
local load = hasLoading(z.lines)
assert(load and load.words == "Checking map coverage", "pending claims shown via existing loading state")
assert(z.map.loading.words == "Checking map coverage")

-- Unpause claims and let them arrive: zone fills in and clears loading state
c.BookStore.claimWork = origClaim
c.BookStore.wake()
for _ = 1, 400 do
    if c.BookStore.claimsReady() then break end
    tick(1)
end
assert(c.BookStore.claimsReady(), "claims should finish once unpaused")
local zDone
for _ = 1, 200 do
    zDone = WC.Pages.Resolve("zone:" .. MAP, { owner = owner })
    if not zDone.waiting and not zDone.hasLive then break end
    tick(1)
end
assert(zDone and not zDone.waiting and not zDone.hasLive, "zone settles completely once claims finish")
assert(not hasLoading(zDone.lines) and not (zDone.map and zDone.map.loading), "loading state clears once claims arrive")
assert(#zDone.items > 0 and zDone.items[1].key ~= "pending", "arriving claims fill the zone page")
holds(z, zDone, "claims arrived")
return "ok"
