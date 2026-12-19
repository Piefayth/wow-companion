local C = HarvestChecklist
local B, S, X, I, R = C.Book, C.BookStore, C.BookIndex, C.BookItemModel, C.BookRecipeModel
C.Read()
for i = 1, 100 do TICK(.05, true) if S.known() then break end end
assert(S.known())

-- Fishing regression (r6-review-data-packs.md): fishing catches go into b.items[id].loot,
-- NEVER into e.gave on the fishing bobber object (or FX.fields(bobber).gave).
local itemRev0 = B.ItemRev(6645)
local objRev0 = B.EntityRev("object:35591")
C.journal.fold({kind="loot", window="fish", src="object", id=35591, map=1431, x=500, y=500, items={[6645]=1}}, 200001)
C.journal.fold({kind="loot", window="open", src="object", id=175802, map=1431, x=500, y=500, items={[12638]=2}}, 200002)
local bobber = S.entry("object", 35591)
assert(bobber.fish == true and bobber.opened == 0)
assert(next(bobber.gave) == nil, "fishing catch must not populate e.gave on fishing bobber")
assert(#X.fields(bobber).gave == 0, "fishing catch must not leak into search fields.gave")
local chest = S.entry("object", 175802)
assert(not chest.fish and chest.opened == 1 and chest.gave[12638] == 2)
assert(X.hasPersonalItem(6645) and S.itemSeen(6645))
assert(S.observations(6645).loot["fish:object:35591:1431:0"] ~= nil)
local psrc = S.personalSources(6645)
assert(#psrc == 1 and psrc[1].type == "fish" and psrc[1].object == 35591 and psrc[1].map == 1431)
assert(R.itemWayShort(6645) == "fished")
assert(B.ItemRev(6645) > itemRev0 and B.EntityRev("object:35591") > objRev0)
assert(B.EntityRev("object", 35591) == B.EntityRev("object:35591"))
assert(B.EntityRev("quest:35591") == 0 and B.EntityRev("quest", 35591) == 0 and B.EntityRev("item:35591") == 0)

-- Book.items[id].trainers replaces FX.personal.byItem for trainer-taught item refs.
assert(X.personal.byItem == nil and X.personal.rewards == nil)
local trItemRev0, recRev0 = B.ItemRev(77777), B.RecipeRev()
C.journal.fold({kind="trainer", npc=901, map=1431, rows={{item=77777, spell=2660}}}, 200003)
assert(X.hasPersonalItem(77777) and S.observations(77777).trainers[901] ~= nil)
assert(B.ItemRev(77777) == trItemRev0 + 1 and B.RecipeRev() > recRev0)
local ways = I.itemWaySections(77777)
local foundTaught = false
for _, sec in ipairs(ways) do
    if sec.label == "Taught by" and sec.rows[1] and sec.rows[1].e and sec.rows[1].e.npc == 901 then
        foundTaught = true
    end
end
assert(foundTaught, "trainer-taught item must appear in Taught by via Book.items.trainers")
-- Nit 3: trainer-only item is included in personalSources, howDoorSection, and itemWayShort.
local tsrc = S.personalSources(77777)
assert(#tsrc == 1 and tsrc[1].type == "trainer" and tsrc[1].npc == 901 and tsrc[1].offer ~= nil)
local shortWay, unseen = R.itemWayShort(77777)
assert(shortWay == "taught by a trainer" and not unseen, tostring(shortWay))
local door = I.howDoorSection(77777, ways)
assert(door.rows[1].name:find("your journal", 1, true), door.rows[1].name)

-- Nit 8: pre-schema-27 shifted variant (nil suffix/bonus) witnesses sighting without rendering in Variants seen.
C.journal.fold({kind="variant", item=77778}, 200004)
assert(S.itemSeen(77778) and #S.personalSources(77778) == 1 and S.personalSources(77778)[1].type == "variant")
for _, sec in ipairs(I.craftSections(77778)) do
    assert(sec.part ~= "variants-seen", "unidentified pre-schema-27 variant must not render in Variants seen")
end

-- QuestRev, Gen, and Creatures.NpcVersion monotonic counters.
local qRev0, gen0 = B.QuestRev(448), B.Gen()
C.journal.fold({kind="turnin", quest=448, coin=100, xp=50}, 200004)
assert(B.QuestRev(448) > qRev0)
-- Whole offer list lapsing a previously-offered quest must bump B.QuestRev(q).
C.journal.fold({kind="offer", src="npc", id=902, window="gossip", rows={{quest=449, state="offer"}}}, 200005)
local q449Offer = B.QuestRev(449)
assert(q449Offer > 0 and B.Gives(S.book.npcs[902], 449))
C.journal.fold({kind="offer", src="npc", id=902, window="gossip", rows={}}, 200006)
assert(not B.Gives(S.book.npcs[902], 449))
assert(B.QuestRev(449) > q449Offer, "lapsing an offer via whole list must bump B.QuestRev")
assert(B.TouchGen() > gen0 and B.Gen() > gen0)
local v0 = C.NpcVersion(999123)
assert(C.NpcLabel(999123, { name = "Packed" }, true) == "Packed")
assert(C.NpcVersion(999123) == v0)
local origId = C.Game.CreatureIdentity
local curName, curTitle = "First Name", nil
C.Game.CreatureIdentity = function(id)
    if id == 999123 then return curName, curTitle, 9991230, true end
    return origId(id)
end
-- First live tooltip read must advance NpcVersion past the knownOnly fallback.
assert(C.NpcName(999123) == "First Name")
local v1 = C.NpcVersion(999123)
assert(v1 > v0, "initial tooltip read must advance C.NpcVersion")
assert(C.NpcVersion(999123) == v1)
-- Global TOOLTIP_DATA_UPDATE must advance NpcVersion BEFORE C.NpcTitle is called (no cache deadlock).
curTitle = "Riding Trainer"
C.NpcUpdate("TOOLTIP_DATA_UPDATE", nil, false)
local v2 = C.NpcVersion(999123)
assert(v2 > v1, "global TOOLTIP_DATA_UPDATE must advance C.NpcVersion before lazy read")
assert(C.NpcTitle(999123) == "Riding Trainer")
local v3 = C.NpcVersion(999123)
assert(v3 >= v2 and C.NpcVersion(999123) == v3)
-- Handle-specific TOOLTIP_DATA_UPDATE must also advance NpcVersion BEFORE lazy read / refresh.
curTitle = "Master Riding Trainer"
C.NpcUpdate("TOOLTIP_DATA_UPDATE", 9991230, false)
local v4 = C.NpcVersion(999123)
assert(v4 > v3, "handle TOOLTIP_DATA_UPDATE must advance C.NpcVersion before lazy read")
assert(C.NpcTitle(999123) == "Master Riding Trainer")
local v5 = C.NpcVersion(999123)
assert(v5 >= v4 and C.NpcVersion(999123) == v5)
C.Game.CreatureIdentity = origId
