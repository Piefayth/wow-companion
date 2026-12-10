# Gear

Read before any gear advice: what to wear, an upgrade, a set for another spec, a bag
as an upgrade. Gear advice that includes a crafted piece is a profession plan too
(`agent/profession-plans.md`).

**Read what is equipped first** (GetInventoryItemLink('player', 1..19), and the bag slots
via C_Container.GetContainerNumSlots(1..4)) and check every suggestion against it. A
two-hand weapon in the main hand means no off-hand or shield can be worn; gear addons'
off-hand picks may ignore that. A bag in the bags is a spare, not an upgrade, unless a
bag slot is empty. Never advise from item data alone. Read professions too
(GetProfessions(), then GetProfessionInfo(index) for name and skill): a gathering tool is
never junk when its profession is known. Before any advice about the character, gather
the facts it rests on; a wrong claim that they lack something is worse than asking.

Each conversation keeps its last character export beside the one named in your request
(`character.txt` and `character-*.txt`). For an alt, the `character` section identifies
whose gear was read. The `equipped` section gives the slots, item IDs and its own read
time. Use that date when quoting an alt's worn piece. An `equip:<slot>` panel address
always reads the character currently in game.

**Gear for another spec (a tank set, a healer set): GearQuest, when installed, has a
row per spec** (`GearQuest.ScoringWeights[class][spec]`; its tooltip ranks each). Score by hand:
`C_Item.GetItemStats(link)` x that row's weights (RESISTANCE0_NAME is armor, the item's
whole armor), and show the sums. With the game out of reach, `GearQuestForever_ItemStats`
in the saved variables has the same stats. Never `GQ.Compare:ScoreItemLinkStats`: its
armor part came out as the worn piece's armor, so armor never differed between two
pieces. Never Polestar's scorer (`Polestar.Gear`): its weights carry a table from a
private server's database, which the project bans.

**Any gear advice that includes a crafted piece is a profession plan**:
`agent/profession-plans.md` and `tools/plan.py` first, and every vendor by its name
(`WC.Use('itemSource').npcName(id)`: the journal, `tools/harvest.py vendors`, holds IDs
only), never an id to the player.

Forever has no 2H tanking enchant (no Stamina, Defense or armor ones; the game's own
SpellItemEnchantment data).
