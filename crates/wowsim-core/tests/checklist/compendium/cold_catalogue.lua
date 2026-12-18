local c = HarvestChecklist
local ui, store = WowCompanionCompendium.BookUI, c.BookStore
-- Hold only the bulk pass. The quest reads its own claims by ID.
local claimWork = store.claimWork
store.claimWork = function() return false end
WC.SLICE = 0.3
BOOKPAGE:Show()
ui.push(c.BookPlaces.thing("quest:777"))
local function reward()
    for _, row in ipairs(ui.model.items) do
        if row.key == "reward:item:2589" then return row.right end
    end
end
local shown = assert(reward())
assert(not c.Ready() and store.catalogue.npcs[901] and not store.book.npcs[901])
for i=1,10000 do
    TICK(.05,true)
    assert(reward() == shown, "quest reward changed during journal replay")
    if not ui.waiting then break end
end
assert(not ui.waiting and c.Ready() and not store.claimsReady() and reward() == shown,
    ("waiting=%s ready=%s bulk=%s reason=%s error=%s"):format(tostring(ui.waiting), tostring(c.Ready()),
        tostring(store.claimsReady()), tostring(WowCompanionCompendium.BookReader().state()), tostring(c.LoadLog.jobError)))
store.claimWork = claimWork
for i=1,10000 do
    TICK(.05,true)
    assert(not ui.waiting and reward() == shown, "bulk claims disturbed the settled quest")
    if store.claimsReady() and not ui.listDirty then break end
end
assert(store.claimsReady() and not ui.listDirty and not store.book.npcs[901])
