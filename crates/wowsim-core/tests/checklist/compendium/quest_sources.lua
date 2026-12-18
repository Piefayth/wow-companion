local claims = HarvestChecklist.Claims
local group = claims.Loot("npc:9033|group")
local drops
for _, item in ipairs(group.items) do
    if item.item == 11816 then drops = item.drops end
end
assert(drops and drops > 0 and group.windows >= drops)
local cold = PROVIDED.compendium.thing("npc",9033)
assert(cold.pending and cold.kills==nil and cold.corpses==nil)
HarvestChecklist.Read()
for i=1,200 do TICK(.05,true); if HarvestChecklist.Ready() then break end end
local npc = PROVIDED.compendium.thing("npc", 9033)
assert(npc.kills==0 and npc.corpses==0)
local same
for _, r in ipairs(npc.drops) do
    if r.item == 11816 and r.group then same = r.drops == drops and r.of == group.windows end
end
assert(same, "General Angerforge's NPC summary lost his grouped sample")
assert(npc.atlas == "vignettekill" and npc.claimed and npc.claimed.kills == 4 and npc.claimed.windows == group.windows and npc.claimed.place == "Blackrock Depths",
    "General Angerforge summary must expose real claimed kills, loot windows and instance place")
local emp = PROVIDED.compendium.thing("npc", 9019)
assert(emp and emp.claimed and emp.claimed.kills == 2 and emp.claimed.windows == claims.Loot("npc:9019|group").windows and emp.claimed.place == "Blackrock Depths",
    "Emperor Dagran Thaurissan summary must expose real claimed kills, loot windows and instance place")
local raw = claims.Encounter(236)
local enc = PROVIDED.compendium.thing("encounter", 236)
assert(enc and enc.name == "General Angerforge" and enc.kills == raw.kills and enc.kills > 0 and enc.place == "Blackrock Depths")
-- the encounter's pull spots (EG Link's positions), placed as a creature's spots are, with no yards
assert(#enc.spots == #raw.positions and #enc.spots > 0, "encounter summary must carry each pull position as a spot")
for _, sp in ipairs(enc.spots) do
    assert(sp.pulled and sp.instance == 230 and sp.zone == "Blackrock Depths" and sp.yards == nil)
end
-- a boss's claimed places are its encounters' pull spots, beside Harvest's own (none here)
assert(#npc.spots == 0 and npc.claimed.spots and npc.claimed.spots[1].pulled and npc.claimed.spots[1].zone == "Blackrock Depths",
    "a boss summary must carry its encounters' pull spots as claimed spots")
-- one source of a thing's place words: the summary, the encounter page's row and a boss's row say it alike
local words = HarvestChecklist.BookFormat.placeWords(enc.spots)
assert(words and words:match(" in Blackrock Depths$") and enc.where == words and npc.where == words,
    "the encounter's and its boss's place words must be one: " .. tostring(enc.where) .. " / " .. tostring(npc.where))
local e = HarvestChecklist.BookStore.entry("npc", 9033)
if e then
    local _, seen = HarvestChecklist.BookFormat.lastSeen(e)
    assert(seen == words, "a boss's row says where its pulls put it, got " .. tostring(seen))
end
local inst = PROVIDED.compendium.thing("instance", 230)
assert(inst and inst.name == "Blackrock Depths")
local sources = PROVIDED.itemSource.sources(11816)
for _, r in ipairs(sources or {}) do
    if r.npc == 9033 and r.group and r.source.name == "Efficient Games" then
        assert(r.drops == drops and r.of == group.windows and r.denominator == "windows" and r.source.build)
        return
    end
end
error("Missing General Angerforge's grouped Hand of Justice windows")
