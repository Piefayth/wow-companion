# What a data site shows, and where each field can come from on Forever

Phase 2 of the data-harvest research, 2026-12-01. Every tab and field of archived Classic
Wowhead pages, per kind of thing, classified:

- **client**: in Forever's own data tables (DB2s). No harvesting.
- **lookup**: the server answers any client that asks by ID, so one machine can sweep it; no
  player has to be anywhere. Still server data, still to be stored.
- **harvest**: only seen by a player being there. The API or event that yields it is named.
- **derived**: computed from other rows of the store.
- **not needed**: with the reason.

How each claim is known:

| Mark | Meaning |
|---|---|
| **[M]** | measured in this repository (today's table reads, or a dated measurement already in the repo) |
| **[Q]** | measured on a live Forever client by the QuestieTrace team (`docs/forever-client-findings.md` in github.com/Questie/QuestieTrace @ bc64398, build 71091, 2026-11-25); not re-measured here |
| **[D]** | read in the client's own API documentation (`docs/wow-ui-source/.../Blizzard_APIDocumentationGenerated`, build 1.60.1.70888) or `docs/api-surface.tsv`: says what is declared, not what happens |
| **[C]** | read in another addon's code that runs on Forever (see `addons.md`) |
| **[I]** | inferred; to be measured before the design leans on it |

## Sources

### Archived Wowhead pages read (Wayback Machine, raw `id_` captures, 14 pages, fetched 4-5 s apart)

The tabs are the pages' own `new Listview({...})` blocks; the quick facts are the infobox
markup; the map is `g_mapperData`. Columns named below are the keys of the first data row.

| Kind | Archived URL |
|---|---|
| Item (cloth) | http://web.archive.org/web/20201111193652/https://classic.wowhead.com/item=2589/linen-cloth |
| Item (fish) | http://web.archive.org/web/20200923011728/https://classic.wowhead.com/item=6291/raw-brilliant-smallfish |
| Item (container) | http://web.archive.org/web/20201201221110/https://classic.wowhead.com/item=5523/small-barnacled-clam |
| Item (vendor, disenchant) | http://web.archive.org/web/20201205231536/https://classic.wowhead.com/item=10940/strange-dust |
| NPC (mob) | http://web.archive.org/web/20210509101559/https://classic.wowhead.com/npc=3242/zhevra-runner |
| NPC (vendor) | http://web.archive.org/web/2020/https://classic.wowhead.com/npc=3482/tariqa (nearest 2020 capture) |
| NPC (trainer) | http://web.archive.org/web/20200810124808/https://classic.wowhead.com/npc=3355/saru-steelfury |
| NPC (quest giver) | http://web.archive.org/web/20201022173857/https://classic.wowhead.com/npc=3338/sergra-darkthorn |
| Quest | http://web.archive.org/web/20210509101613/https://classic.wowhead.com/quest=844/plainstrider-menace |
| Object (node) | http://web.archive.org/web/20211020061726/https://classic.wowhead.com/object=1731/copper-vein |
| Object (chest) | http://web.archive.org/web/20201112014654/https://classic.wowhead.com/object=2843/battered-chest |
| Zone | http://web.archive.org/web/20200204170408/https://classic.wowhead.com/zone=17/the-barrens |
| Spell (recipe) | http://web.archive.org/web/20220815010157/https://classic.wowhead.com/spell=2963/bolt-of-linen-cloth |
| Faction | http://web.archive.org/web/2020/https://classic.wowhead.com/faction=530/darkspear-trolls (nearest 2020 capture) |

One fetch failed (item=6342, a limited-stock recipe: the archive returned its own error page),
so "limited stock" is read from the Strange Dust page's `stock` column instead.

**What Wowhead's own rows carry**, which is the template for ours: every drop-like row has
`count` and `outof` (the sample), `pctstack` (how often each stack size), and `popularity`:

```
dropped-by:   {"id":12319,"name":"Burning Blade Toxicologist","minlevel":14,"maxlevel":14,"react":[null,-1],
               "count":64,"outof":86,"pctstack":"{1: 31.25,2: 43.75,3: 25}","popularity":101}
mined-from:   {"id":1731,"name":"Copper Vein","skill":1,"count":59,"outof":294012,"pctstack":"{1: 69.49,2: 30.51}"}
fished-in:    {"id":12,"name":"Elwynn Forest","count":"20044","outof":34410}
sold-by:      {"id":1318,"name":"Jessara Cordell","tag":"Enchanting Supplies","stock":4,"cost":[752],"stack":1}
npc sells:    {"id":2320,"name":"Coarse Thread", standing:0, react:[,1], stack:[1], avail:-1, cost:[10]}
npc teaches:  {"id":2018,"name":"Blacksmithing","rank":"Apprentice","skill":[164],"learnedat":9999,"trainingcost":10}
npc starts:   {"id":844,"level":12,"reqlevel":10,"money":500,"reprewards":[[76,100]],"side":2,"xp":910}
map:          g_mapperData = {"17":[{"count":147,"coords":[[41.8,23.6],[42.2,26],...]}]}     (zone id -> points at 0.1% of the map)
```

So Wowhead publishes the sample beside the percentage, and its denominators are loot events
(the Zhevra page's Drops tab has `_totalCount: 83122`, its Skinning tab 45885: two separate
denominators). It publishes no date, no build, and no agreement between contributors.

### Forever's client tables (measured today)

`https://wago.tools/db2?product=wowf` lists **619 tables** for build 1.60.1.71139 [M]. Rows
counted with the repo's source (`tools/gamedata.py`'s URL form, cached CSVs) [M]:

| Table | Rows | What it means for harvesting |
|---|---:|---|
| `ItemSparse` | 19,404 | every item's tooltip: name, quality, level, stats, `SellPrice`, `BuyPrice`, `Bonding`, `RequiredLevel`, `StartQuestID`, `ItemSet`, `LockID`, `PageID`, `MinFactionID`, `Stackable` |
| `ItemEffect`, `ItemXItemEffect`, `ItemSet` (545) | | on-use and taught spells, sets |
| `Spell*`, `SpellName`, `SpellEffect`, `SpellReagents`, `SkillLineAbility` (7,854), `SkillLine` (154) | | every spell and recipe: reagents, product, skill colours |
| `Trait*` | | Legacy talents |
| `Faction` (253), `FactionTemplate` | | reputation names, descriptions, base standings |
| `AreaTable` (1,404), `UiMap`, `UiMapAssignment` (61) | | zones, subzones, map geometry (world <-> map fraction) |
| `TaxiNodes` (101), `TaxiPath` (328, 286 with a cost), `TaxiPathNode` | | flight points, their world positions, routes and costs |
| `QuestXP` (100), `QuestMoneyReward` (100), `QuestFactionReward` (2) | | the value tables a quest's XP, coin and reputation snap to |
| `ItemExtendedCost` (1,102) | | the cost bundles vendors use; not which vendor uses which |
| `ItemDisenchantLoot` (54), `ItemSalvageLoot` (527) | | which bucket an item disenchants into; **no items or odds** (the loot is the server's) |
| `Lock` (315) | | skill needs of locks; not which object carries which lock |
| `LevelExperience` (123) | | XP per level |
| **`Creature`** | **189** | **pets and a few others only. No creature names, levels or types in the client** |
| `CreatureDifficulty` | 189 | same 189 |
| **`GameObjects`** | **1,526** | **1,521 are type 5 (decor: signs, named buildings). No nodes, chests or quest objects** |
| **`QuestV2`** | 6,626 | **IDs only** (`ID, UniqueBitFlag, UiQuestDetailsThemeID`). No title, text, level, giver, objectives, rewards |
| `QuestPOIBlob` / `QuestPOIPoint` | 57 / 121 | almost nothing: quest map areas are sent by the server per quest |
| `QuestLineXQuest` | 22 | no chains |
| `BroadcastText` | 12 | no NPC speech |
| `Vignette` | 2 | no rare or treasure list |
| `QuestObjective`, `JournalEncounter`, `WorldSafeLocs` | absent | wago returns 400 |

The split is sharp: **items, spells, recipes, talents, factions, maps and flight points are
client data; everything about creatures, world objects, quests and who gives, sells, teaches or
drops what is the server's.** Classic's server data cannot stand in (`tools/farm.py calibrate`:
Forever's coin 2.2x Classic, recipes at half; `tools/farm.py:27-29`: no Turtle Scale in 12 skins
where Classic says 25%) [M].

## What Forever's API allows a collector (the constraints)

| Constraint | Evidence |
|---|---|
| **The combat log is closed to addons.** `COMBAT_LOG_EVENT(_UNFILTERED)` are `HasRestrictions` callback events; `C_CombatLog` has no `GetCurrentEventInfo` (`CombatLogDocumentation.lua:120-137`; the name is absent from the 10,957 in `docs/api-surface.tsv`) | [D]; and Wowhead Looter, WoWDB Profiler, Polestar Recorder and FarmLog-Forever all drop it on this API [C] |
| Kill signals that remain: `PARTY_KILL` (attacker GUID, target GUID), `UNIT_DIED` (unit GUID), both `SecretWhenUnitIdentityRestricted` (`UnitDocumentation.lua:3726`, `:4226`); the XP chat line | [D]; `PARTY_KILL` has given this repo's recorder every kill in its log (thousands, open world, mid-fight) [M] |
| **Unit identity can be secret**: `UnitGUID`, `UnitName`, `UnitCreatureType`, `UnitCreatureFamily`, `UnitSex`, `UnitNameFromGUID` are tier `secret` (`SecretWhenUnitIdentityRestricted`). GUIDs of non-group units are secret in instances [Q]; Polestar Recorder's code says "in combat and in instances" [C] | [D][Q][C]. In open-world fights, solo, **never** on Forever: `PARTY_KILL` plain for 68 kills of 68, nameplate GUIDs plain for 12,081 plates in and out of fights (plan.md m1, m11, 2026-12-02) [M]; groups and dungeons not yet measured |
| `UnitLevel`, `UnitClassification`, `UnitReaction`, `UnitIsTapDenied`, `UnitIsDead`, `UnitCanAttack` are tier `read`, no secret flag | [D] |
| `UnitHealthMax`, `UnitPowerMax` are secret "when restricted"; out of a fight on a full-health target they are plain on retail 12.x (WoWDB Profiler stores them only when not secret). **On Forever `UnitHealthMax` is secret out of a fight too**: 2,898 reads of creatures not fighting, every one hidden (plan.md m6, 2026-12-02) | [D][C]; [M] |
| Loot window: `GetNumLootItems`, `GetLootSlotType`, `GetLootSlotInfo`, `GetLootSlotLink`, `IsFishingLoot`, `CanLootUnit` are `read`; `GetLootSourceInfo` is undocumented and uncalled by Blizzard ("dormant") but works: per slot, (source GUID, quantity) pairs | [D]; [M] `addon/WowCompanion_Loot/Loot.lua:379`; [Q] |
| **An object's ID exists only in a GUID**, from three calls: `GetLootSourceInfo`, `UnitGUID("npc")`, `UnitGUID("questnpc")`. `target` and `mouseover` never hold an object; object tooltips have no ID; `unit:GameObject-...` hyperlinks answer nothing. `UnitNameFromGUID(lootSourceGUID)` names it | [Q] |
| Clicking an object without loot gives its **name only** (`UNIT_SPELLCAST_SENT` target) | [Q] |
| `C_TooltipInfo.GetHyperlink("unit:Creature-0-0-0-0-<id>-0000000000")` answers name, title, creature type and Elite/Boss for an NPC never met (level `??`, no rarity); `quest:<id>:<level>` gives title, text, requirements. Each asks the server: throttle, and not on every player's client | [Q] |
| **The spawn part of a creature GUID is obfuscated**: the NPC ID (6th part) is kept, the rest is a per-session label. So no spawn time from the GUID, and no stable spawn-point ID | [C] Polestar Recorder `Recorder.lua:118-119`; RareScanner 12.1.7 says the same of retail. **Not measured here** |
| Position: `C_Map.GetPlayerMapPosition` (the player only; nil in instances, tagged `noinstance`). Nothing gives a creature's or object's own position except a vignette (`C_VignetteInfo.GetVignettePosition`), and the map's lists: an offered quest's giver (`C_QuestLine.GetAvailableQuestLines`), flight masters (`C_TaxiMap.GetTaxiNodesForMap`), area POIs (`C_AreaPoiInfo`). Harvest records each (`vignette`, `questline`, `taxi`, `poi`); whether Forever supplies them is plan m15-m18 | [D][C] |
| `CheckInteractDistance` (the "within ~28 yd" test other collectors use) is `nocombat` | [D] |
| Merchant: `GetMerchantNumItems`, `C_MerchantFrame.GetItemInfo`, `GetMerchantItemID/Link`, `GetMerchantItemCostInfo/CostItem` all `read`. About 4 in 10 rows have no name at `MERCHANT_SHOW`; they arrive by `MERCHANT_UPDATE` | [D]; [Q]; [M] `addon/Harvest/Vendors.lua` |
| Trainer: `GetNumTrainerServices`, `GetTrainerServiceInfo/Cost/SkillReq/SkillLine` are `read`. Rows for services the player already knows are wrong (level 0; 23 of 47 carried another service's name) | [D]; [Q] |
| Quest dialogs: `GetQuestID`, `GetTitleText`, `GetQuestText`, `GetObjectiveText`, `GetProgressText`, `GetRewardText`, `GetRewardXP`, `GetRewardMoney`, `GetNumQuestRewards/Choices`, `GetQuestItemInfo/Link`, `C_QuestLog.*`, `C_GossipInfo.*` are `read`. `QUEST_DETAIL` reports the starting item as 0; it comes from `C_Item.GetItemIDByGUID(UnitGUID("questnpc"))` | [D]; [Q] |
| Chat-message events (`CHAT_MSG_COMBAT_XP_GAIN`, `..._FACTION_CHANGE`, `CHAT_MSG_LOOT`, `CHAT_MSG_SKILL`) are secret in "chat messaging lockdown" | [D] |
| `CHAT_MSG_OPENING` carries other players' names in its text: never record it | [Q] |
| Forever has XP presets (`C_GameRules.GetForeverExperiencePreset`, tier `read`, 3 Blizzard uses) | [D]; so an XP figure means nothing without the preset beside it [I] |
| Gathering is changed by a Legacy talent (Bountiful Harvest, node 110291), read from `C_Traits` | [M] `Loot.lua:66-70, 216-221` |
| Native encoding exists: `C_EncodingUtil.SerializeCBOR`, `CompressString`, `EncodeBase64` are `read` (Blizzard calls them) | [D] |
| Game to PC is SavedVariables only, at `/reload` and logout | [M] `CLAUDE.md`, The channel |

## Item

| Field / tab (Wowhead) | Columns | Class | Source on Forever |
|---|---|---|---|
| Tooltip: name, quality, level, slot, stats, bind, requirements, effects, set, description, sell price | | client | `ItemSparse`, `ItemEffect`, `ItemSet` [M] |
| Quick facts: icon, side | | client | `ItemSparse`, `Item` |
| Quick facts: cost (the range sellers ask) | `money=640-800` | derived | from Sold by rows |
| Added in patch | | derived | the first build an observation of it carries |
| **Dropped by** | npc, level, react, count, outof, pctstack | **harvest** | loot window per source GUID (`LOOT_READY`, `GetLootSourceInfo`); denominator = corpses of that NPC with a known result, empty ones included (`CanLootUnit` false after the kill). `Loot.lua` does this today [M] |
| **Skinned from / Mined from / Gathered from (corpse)** | same | **harvest** | same window, kind from the cast that opened it (`UNIT_SPELLCAST_SUCCEEDED`), its own denominator; on Forever also per Bountiful Harvest rank [M] |
| **Pick pocketed from** | count, outof | **harvest** | same, kind `pick` [M]. Polestar Recorder does not record this kind [C] |
| **Contained in (object)** / Mined from / Gathered from (node) | object, skill, count, outof | **harvest** | loot window whose source GUID is a `GameObject` [M][Q] |
| **Contained in (item)** | count, outof, pctstack | **harvest** | container opened from the bags: loot window with an `Item` source, or the slot-lock path for containers that pay with no window (Forever's Coin Pouches) [M] `Loot.lua:426-520`. Polestar's Codex has **no chance on any of its 4,298 container rows** [C] |
| **Fished in** | zone, count, outof | **harvest** | `IsFishingLoot()`; keyed by map, subzone and the pool's object ID (a school is a `GameObject` source) [M] |
| **Disenchanted from** / Disenchants into | count, outof | **harvest** | loot window after the Disenchant cast; the source GUID is the item. `Loot.lua:369` drops this kind today. `ItemDisenchantLoot` gives the bucket (quality, level band), not the odds [M] |
| **Sold by** | npc, stock, stack, cost | **harvest** | `MERCHANT_SHOW`/`MERCHANT_UPDATE` [M] |
| Currency for / extended cost | | harvest + client | which vendor asks it: harvest; what the bundle is: `ItemExtendedCost` |
| Reagent for, Created by, Teaches | | client | `SpellReagents`, `SpellEffect`, `ItemEffect` [M] `tools/gamedata.py` |
| Starts quest | | client | `ItemSparse.StartQuestID` |
| **Reward from quest** | | **harvest** | quest dialog reward APIs |
| **Objective of** | | **harvest** | `C_QuestLog.GetQuestObjectives` of quests in a log (text only: `Loot.lua:157-171` parses names out of it) [M] |
| Random suffix ("of the Monkey") spread | | harvest | the suffix in looted item links; low priority |
| Can be placed in, Shared cooldown, Same model as, See also | | client / derived | `ItemSparse.BagFamily`, spell categories |
| Guides, News, Screenshots, Videos | | not needed | editorial; not data |
| Comments | | not needed here | the site's own feature, later |

## NPC

| Field / tab | Class | Source on Forever |
|---|---|---|
| Name, title ("Trade Goods"), type (Beast...), Elite/Boss | **lookup** | the creature hyperlink [Q]; also seen on the unit (`UnitName`, tooltip); and in the client's `creaturecache.wdb` for every creature it was sent, title, type, family and classification decoded by `tools/wdb.py` [M] |
| Level range | **harvest** | `UnitLevel` over sightings (target, mouseover, nameplate) |
| Classification incl. rare | **harvest** | `UnitClassification` (the lookup hides rarity [Q]) |
| React (Alliance / Horde) | **harvest** | `UnitReaction` with the observer's faction; needs both factions' observers |
| Faction (reputation) | **harvest**, weak | no API names an NPC's faction. The reputation line after a kill names it for mobs that give reputation; the vendor tooltip's "Requires" names it for sellers. Otherwise unknown |
| Family (pets) | harvest | `UnitCreatureFamily`, secret-flagged |
| Health, mana | **combat log** | `UnitHealthMax` is secret on Forever even out of a fight (m6 [M]), so Harvest's `unit` record holds no health. A creature's max health comes from the game's combat log file, read on the PC by `tools/combatlog.py` (Advanced Combat Logging's unit block, exact; else summed over a kill followed from full, a bound), when the player ticks Harvest's "Write the combat log" |
| Worth (average coin) | **harvest** | coin slots of the loot window, over opened corpses [M] |
| Location map | **harvest** | the player's position when the unit was killed, looted or spoken to (never the unit's own: no API). Precision is interaction range |
| **Drops / Skinning / Pickpocketing / Herbalism / Mining** tabs | **harvest** | as under Item |
| **Sells** (price, stack, stock, standing) | **harvest** | merchant APIs; raw price with the buyer's standing beside it, never a "de-discounted" price |
| Restock time of limited stock | harvest, hard | two readings of `numAvailable` on the same vendor at known times; nobody collects it |
| **Teaches** (spell, cost, skill need) | **harvest** | trainer APIs, unknown-to-the-player rows only [Q] |
| **Starts / Ends** quests | **harvest** | `UnitGUID("questnpc")` at `QUEST_DETAIL` / `QUEST_COMPLETE` |
| Services (innkeeper, banker, flight master, auctioneer, stable, mailbox, repair) | **harvest** | which window opened on `UnitGUID("npc")` |
| Gossip text and options | harvest | `C_GossipInfo.GetText/GetOptions` |
| Abilities (spells it casts) | **impossible for the addon**; the PC reads them | `UNIT_SPELLCAST_START` on a watched unit is secret-flagged. The combat log *file* (Harvest's "Write the combat log") has them: `tools/combatlog.py` |
| Reputation per kill | harvest | reputation line right after a `PARTY_KILL`, with the raw amount and the player's race and buffs left to the pipeline |
| XP per kill | harvest | XP line after the kill, with level difference, rested state and the **XP preset** |
| Respawn time | harvest, bounded | only "died at T, next seen alive at T2" in one session and layer: an upper bound. No spawn time in the GUID [C] |
| Patrol path, exact spawn point | **impossible** | no unit position API (`ClosestUnitPosition` gives the nearest creature of an ID, out of a fight: m19); a sniff has them, an addon cannot |
| Outfit, sounds, model, "same model as" | not needed | cosmetic; and the client has no display row for most creatures (189 `Creature` rows) |
| Quotes (say, yell) | not needed now | `CHAT_MSG_MONSTER_*`; low value, privacy scrub needed |

## Quest

| Field | Class | Source on Forever |
|---|---|---|
| Title, description, requirements text | **lookup** | the quest hyperlink [Q]; also `QUEST_DETAIL` |
| Progress and completion text | **harvest** | `GetProgressText`, `GetRewardText` at the dialogs, the player's name replaced |
| Level, required level | **harvest** | `C_QuestLog.GetInfo`, the offer seen or refused at a level |
| Side, required race and class | **harvest**, by agreement | who was offered it; only with observers of both factions (QuestieTrace's rule) |
| Start, End (NPC, object or item) | **harvest** | `questnpc` GUID at accept and turn-in |
| Objectives (kill N, collect N, go to) and where | **harvest** | `C_QuestLog.GetQuestObjectives`; the position at each tick of progress; `C_QuestLog.GetQuestsOnMap` for the server's own map area while the quest is in a log |
| Rewards: items, choices, coin, XP, reputation, spell | **harvest** | reward APIs at `QUEST_COMPLETE`; XP snapped to `QuestXP` rows (client), with the XP preset |
| Sharable, type (elite, dungeon, group), repeatable, timer | **harvest** | `C_QuestLog.IsPushableQuest`, `GetQuestTagInfo` |
| Series, prerequisites, exclusive groups | **harvest**, hard | order of accepts over many characters; the refusal's error constant (`ERR_QUEST_NEED_PREREQS`) is how Polestar learns one [C]. Derived offline, never in game |
| Difficulty colours | derived | from the level |
| Comments, screenshots | not needed here | |

## Object (node, chest, quest object, mailbox...)

| Field | Class | Source on Forever |
|---|---|---|
| Name | **harvest** | `UnitNameFromGUID` of the loot source, `UnitName("npc")` [Q]. Names are not unique (8 "Solid Chest") |
| ID | **harvest** | a GUID from loot, `npc` or `questnpc`, nothing else [Q] |
| Kind and skill need ("Requires Mining (1)") | harvest | kind from the cast that opened it; the skill need only from the game's own refusal text, low priority |
| Locations | **harvest** | the player's position at the loot or dialog |
| **Contains / Mining / Herbalism** tabs (count, outof) | **harvest** | loot window; `outof` = openings of that object, by Bountiful Harvest rank [M] |
| Starts / Ends quest | harvest | `questnpc` GUID is a `GameObject` |
| Objects that are clicked and give nothing (levers, tracks) | **name only** | `UNIT_SPELLCAST_SENT` target; no ID exists [Q] |
| Respawn time | harvest, bounded | as creatures; a node gone and seen again |
| Same model as | not needed | |

## Zone

| Field | Class | Source |
|---|---|---|
| Name, parent, subzones, territory | client | `AreaTable`, `UiMap` |
| Level range | derived | from the creatures and quests seen there |
| NPCs, Objects, Quests, Quest rewards tabs | derived | from positions in the store |
| **Fishing** (item, count, outof) | **harvest** | fishing loot per map and subzone; open water and each school apart |
| Flight points | client | `TaxiNodes`, `TaxiPath` [M]. Who the flight master is: harvest (`TAXIMAP_OPENED` + `npc` GUID). Each map's nodes with their place and faction, as the map shows them: Harvest's `taxi` [D] |
| Instances, factions | client + derived | |
| Music, ambience | not needed | |

## Spell, recipe, profession

| Field | Class | Source |
|---|---|---|
| Everything on the spell page: effect, reagents, product, skill colours, cast time, range | client | `Spell*`, `SkillLineAbility` [M] |
| **Taught by** (trainer, cost, skill need) | **harvest** | trainer window |
| Taught by item, and where that item comes from | client + harvest | `ItemEffect` learn trigger; the item's own sources |
| Skill-up odds at each colour | harvest, optional | `CHAT_MSG_SKILL` after a craft; not on Wowhead |
| Craft output count and procs | harvest, optional | bag change after a craft |

## Faction

| Field | Class | Source |
|---|---|---|
| Name, description, side, base standing | client | `Faction` (253 rows; Forever's own, e.g. Powderfuse) [M] |
| Quests that give reputation, and how much | harvest | reputation change at turn-in |
| Kills that give reputation | harvest | as under NPC |
| Members | harvest, weak | as "Faction" under NPC |
| Rewards by standing | harvest | vendor rows' "Requires" lines (tooltip text: the companion's VendorLog read them until 2026-12-01; the journal holds no text) [M] |

## Prices (auction house)

Already harvested by `WowCompanion_Market` (every replicate scan kept; `tools/market.py`). It
is the one harvest here that is per realm and faction rather than per game.

## What this adds up to

1. **Must harvest, high value, and this repo already half does it**: every loot table with a
   true denominator (kill, skin, herb, mine, pickpocket, node, chest, container, fishing,
   disenchant), coin, positions.
2. **Must harvest, simple, one visit each**: vendors, trainers, quest givers and enders,
   quest text and rewards, services.
3. **Lookup, no player needed**: creature names, titles and types; quest titles and text.
4. **Client, no work**: items, spells, recipes, talents, factions, maps, flight routes.
5. **Bounded or impossible for an addon**: respawn times (upper bounds only), creature
   abilities, patrol paths, exact spawn points, anything inside instances that needs a unit's
   identity, objects that are clicked without loot (name only).
