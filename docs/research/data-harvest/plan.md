# Plan: the collector, the store with confidence, and the generated checklist

2026-12-01. Built on `addons.md` (what exists) and `fields.md` (what a data site shows and where
each field can come from). Scope: World of Warcraft: Forever only. Marks as in `fields.md`:
**[M]** measured in this repository, **[Q]** measured on Forever by QuestieTrace, **[D]** read
in the client's API docs, **[C]** read in another addon's code, **[I]** inferred and to be
measured. Nothing here is built; nothing existing was edited.

## 1. What is true

1. **The field is not empty.** Forever is harvested today by QuestieTrace (3.0 M sessions, no
   rates), Polestar Recorder (12,469 sessions of 388 players, desktop uploader, server), EG Link
   (desktop uploader, per-build JSON with counts, CC BY 4.0), Forever Drop Tables (counts,
   CC BY-SA 4.0), the Wowhead client, WoWDB Profiler, and six personal recorders
   (`addons.md`, "The field as a whole"). A collector that only repeats them adds nothing.
2. **What none of them has** (same section): a fact published with its confidence (sample,
   freshness, agreement); a checklist generated from the weakest facts; clean rates for
   containers, pick pocket, disenchant, fishing, nodes and coin; Forever's own modifiers
   (Bountiful Harvest rank, XP preset); vendor stock over time; negative evidence. The player's
   brief (one store, confidence on every fact, checklist generated from it) is exactly the
   unfilled part. **The evidence supports the preferred shape; I found nothing against it and
   one sharpening**: a checklist ordered by weakness alone asks for the impossible (a 0.1% drop
   is weak after 5,000 kills), so a task must be the part of a weakness one sitting can fix
   (rule T2 below).
3. **The client tables cover items, spells, recipes, talents, factions, maps and flight
   routes; nothing about creatures, world objects or quests** (`Creature` 189 rows,
   `GameObjects` 1,526 decor rows, `QuestV2` IDs only: `fields.md`) [M]. Classic's server data
   cannot stand in (`tools/farm.py calibrate`) [M]. **So what creatures and objects exist is
   unknown until someone stands near them**: the cache files hold only what this client has
   met. **The ground is known**: the map tables list every map, zone and subzone with its
   bounds [D; which tables hold the bounds is m13].
4. **The addon API on Forever** (`fields.md`, the constraints table): no combat log; kills from
   `PARTY_KILL` [M]; loot per source GUID [M][Q]; object IDs only from loot, `npc` and
   `questnpc` GUIDs [Q]; unit identity hidden in instances [Q]; only the player's own position;
   the GUID's spawn part obfuscated [C].
5. **The game reaches the PC only through SavedVariables** [M], and the PC reaches an addon
   through a Lua file the game reads at load (this repo's `Mail.lua`; Polestar's `Ack.lua`).
6. **The client keeps the server's own answers on disk**: `Cache\WDB\enUS\creaturecache.wdb`
   (432 KB here), `gameobjectcache.wdb` (51 KB), `questcache.wdb` (1.3 MB) [M: listed
   2026-12-01]. They hold each creature's name, title, type, family and rank, each object's
   type, and the whole quest template, exactly as the server sent them; EG Link uploads them and
   vanThosDB ships data read from them [C]. Their record layout for this build is not parsed
   yet [I].
7. **This repository already has the best loot denominator of the personal recorders**
   (`addon/WowCompanion_Loot/Loot.lua`: kills, opened, empty, tagged, per-kind tallies,
   quest-item denominators, Bountiful Harvest rank, no-window containers) and the PC half every
   automatic pipeline needs (a companion that reads SavedVariables: `src/savedvars.rs`).

## 2. The design in one page

```
 in game                          on the PC                               published
 ┌───────────────────┐  SavedVariables  ┌─────────────┐  raw, immutable   ┌──────────────┐
 │ Collector addon   │ ───────────────> │ reader      │ ────────────────> │ observations │
 │ (journal of what  │   Ack.lua  <──── │ (companion) │                   │  per install │
 │  was seen; IDs    │                  │             │   WDB cache files │  per build   │
 │  and numbers only)│                  │             │ ────────────────> │              │
 └───────────────────┘                  └─────────────┘                   └──────┬───────┘
 ┌───────────────────┐    Tasks.lua                                             │ pipeline (pure, rerun whole)
 │ Checklist addon   │ <──────────────────────────────────────────────── ┌──────▼───────┐
 │ (shows tasks, live│                                                    │ facts, each  │──> per-thing JSON
 │  progress)        │                                                    │ with evidence│    for the site
 └───────────────────┘                                                    └──────────────┘
```

- **One store.** Observations go in raw and are never edited. Facts are derived from them by a
  pipeline that is rerun whole when a rule changes. Every fact carries its evidence. The site's
  JSON and the checklist's tasks are both printed from the facts: neither is written by hand.
- **Two inputs, each for a different kind of truth, never the same fact twice.** What a thing
  *is* (name, title, type, quest template) comes from the client's cache files: exact, no
  counting. What *happens* (drops, prices, who offers what, where) comes from the collector's
  journal: counted. The collector therefore records **IDs and numbers only, no text at all**,
  which removes name scrubbing, locale handling and every privacy risk that free text brings.
- **The collector interprets nothing it can leave to the pipeline.** It decides only what
  cannot be decided later: which kind of window this was (from the cast that opened it), and
  what became of a corpse. Everything else (rates, places seen, quest givers, restock) is
  derived offline. Questie-Epoch's in-game rules polluted its database; Polestar could fix its
  `tapped` rule only because it had kept the events (`addons.md`, Parts B and D).
- **The checklist starts from the ground, not the things on it.** The server sends a client
  every creature and object within some radius of the character [I: m10], so ground walked is
  ground seen; ground nobody has walked is where the unknown things are. Its first tasks are
  cells of the map nobody has covered; a thing seen there becomes a fact, and its weak facts
  (kills, visits) become tasks in turn. All of it is generated as a data file, filtered in game
  by who the character is and where they stand.

Working names in this document: "the collector", "the checklist". Their real names, and whether
they sit in the Simple Controller suite, are the player's to give.

## 3. The collector addon

Standalone: needs nothing of ours, one file per job, no window, one setting (recording, on
once installed: installing it is the choice; on its own page in Options > AddOns as the suite's addons do). It reads events
and windows the player opened; it clicks, sends, opens and changes nothing.

### 3.1 Conduct (the rules it is built under)

- **Reads only.** No `SetMerchantFilter`, no trainer filter changes, no `SetSelectedQuest`, no
  replaced globals, no `hooksecurefunc` on the game's API (the Looter, the Profiler and
  Polestar Recorder each do some of these: `addons.md` Parts A, D; this repo measured an API
  hook breaking purchases for days, `docs/taint-model.md`). What a filter hides is recorded as
  hidden: the snapshot carries the filter's state, and a filtered list proves no absence.
  It asks the server one thing, what Blizzard's world map asks at each change of map: the
  map's quest lines (`C_QuestLine.RequestQuestLinesForMap`), out of a fight.
- **Secret values**: every read goes through one boundary function (as `Loot.lua:72`); a secret
  is "unknown", never 0, and the sample that needed it is dropped. Each read site counts its
  secret results in the session header, so the store itself says how much the API hides (a
  measurement nobody has).
- **Privacy by construction**: a GUID is parsed only if it is a Creature, Vehicle, GameObject
  or Item, and only its kind and ID are kept (server, instance, zone and spawn parts are
  dropped before anything is written). No unit names, no chat, no text. No character, realm,
  account or guild name anywhere. Identity is a random install ID made at first run.
  `CHAT_MSG_OPENING` is never registered (it carries other players' names [Q]).
  **The layer is not in a GUID** (measured 2026-12-02, build 71139): four creatures in
  Orgrimmar had four server parts and four zone parts, two of them of one creature ID, each
  steady over a read 6 s later; LayerSwap found the same from build 71037 (every creature
  "carries a number of its own"). So those parts stay dropped, and a sighting's layer is
  told by time: a `layer` line at each move the game makes (`SHARD_TRANSFER`), the records
  between two moves on one layer (`harvest.py`'s `layered`). Still to measure: whether every
  move fires it (a zone's border, a group joined, an instance left), and which layer a login
  lands on (unknown: a stretch begins at every login and reload).
- **The character's own state, under its random ID**: completed quests, the quest log,
  level and reputation standings are recorded (the player, 2026-12-02), as IDs and numbers.
  The completed set and the standings are written as changes against what the journal last
  held for the character (`HarvestCharacterDB.held`), so the whole set is written once.
- **Nothing in a fight that can wait**: positions and the kill line are written at once (cheap);
  corpse results are settled at `PLAYER_REGEN_ENABLED`, as `Loot.lua:331` does.
- **A pure model under it**: the corpse state machine and the window reader's bookkeeping are a
  Lua file with no game calls, property-tested from Python (`lupa`), as `JobsModel.lua` and
  Simple Controller's `Model.lua` are. Both big collectors ship latent bugs in exactly this
  code (`addons.md`, Part A).

### 3.2 What it records

One journal line per observation. Every line has a time offset from its chunk's start; every
chunk starts with a header. `P` = uiMapID and the player's position at 0.1% of the map (the
precision Wowhead publishes; nothing gives the unit's own position).

| Kind | Written when | Read from | Fields | Evidence the API works |
|---|---|---|---|---|
| `session` | login, and each new chunk | `GetBuildInfo`, `GetLocale`, region, faction, race, class, level, professions and ranks, Bountiful Harvest rank (`C_Traits`), XP preset (`C_GameRules.GetForeverExperiencePreset`), game mode, group size, schema and addon version, install ID, server time, secret-read counts | | [M] `Loot.lua:212`; [D] |
| `kill` | `PARTY_KILL` by the player or pet | target GUID | npc ID, P, group size | [M] thousands in the log |
| `corpse` | once per kill, when known | `CanLootUnit(guid)`, `UnitIsTapDenied` | npc ID, result: `lootable`, `empty`, `tagged`, `unknown` | [M] `Loot.lua:281-343`; [C] Drop Tables |
| `loot` | `LOOT_READY`, else `LOOT_OPENED`; one line per source GUID | `GetLootSourceInfo`, `GetLootSlotType/Link`, `IsFishingLoot`, the cast before it | window kind (`kill`, `skin`, `herb`, `mine`, `pick`, `fish`, `open`, `item`, `disenchant`), source kind and ID, items `id:count`, copper, P, harvest rank, the item objectives open in the quest log (IDs), group size | [M] `Loot.lua:347-424`; [Q] |
| `container` | a bag item opened that pays with no window | slot lock, coin and bag changes | item ID, items, copper, `mixed` when several opened at once | [M] `Loot.lua:426-520` |
| `cell` | the player enters a map cell (the grid of §6.1), once per cell per session | the player's position | uiMapID, cell, time of day on the server, phase if the API names one [I] | [M] position |
| `unit` | a creature seen (target, mouseover, nameplate, soft target), once per creature and way of seeing per session, and again after quests are added to the completed set (a sighting per quest state) | `UnitGUID`, `UnitLevel`, `UnitClassification`, `UnitReaction` | npc ID, level, classification, reaction, P, dead or not; out of a fight, the nearest creature of that ID's own place and yards off (`ClosestUnitPosition`, m19) (no health: hidden even out of a fight, m6; the combat log file has it) | [D]; [M] m6, m11 |
| `vendor` | `MERCHANT_SHOW`, completed by `MERCHANT_UPDATE` | `C_MerchantFrame.GetItemInfo`, `GetMerchantItemID`, `GetMerchantItemCostInfo/CostItem`, `GetMerchantFilter` | npc ID, P, filter state, complete or not, per row: item ID, raw price, stack, `numAvailable`, extended cost (item or currency IDs and counts), usable | [M] `addon/Harvest/Vendors.lua`; [Q] rows arrive late |
| `trainer` | `TRAINER_SHOW` | `GetTrainerService*`, filter state | npc ID, P, filters, per row: spell or skill line, cost, level and skill need, state (available, unavailable, known) | [M] `addon/Harvest/Trainers.lua`; [Q] known rows are wrong, so the pipeline ignores them |
| `offer` | a giver's quest window shows its quests (`GOSSIP_SHOW`, and `QUEST_LOG_UPDATE` while it is open; `QUEST_GREETING`; `QUEST_DETAIL`), once per change per giver and window in a session | `C_GossipInfo.GetAvailableQuests/GetActiveQuests`, `GetAvailableQuestInfo`, `GetActiveQuestID`, `GetQuestID`, `UnitGUID("npc"/"questnpc")` | giver kind and ID, window (`gossip`, `greeting`, `detail`), per quest: quest ID, `offer`, `active` or `ready` (the player's and complete, schema 7); hidden IDs counted | [M] `addon/Harvest/Offers.lua` (schema 6) |
| `accept` / `progress` / `complete` / `turnin` | the quest dialogs and log events | `GetQuestID`, `UnitGUID("questnpc")`, `C_QuestLog.GetInfo/GetQuestObjectives/GetQuestTagInfo/IsPushableQuest`, reward APIs, XP, coin and reputation deltas around the turn-in | quest ID, giver or ender kind and ID, P, level, objectives as type:target:count, each tick of progress with P, rewards and choices as IDs, coin, XP, reputation by faction ID | [D]; [Q] |
| `refuse` | a quest refused by the game | `UI_ERROR_MESSAGE`'s error number | quest ID if a dialog is open, the error's number | [C] Polestar; [I] here |
| `service` | a service window opens on an NPC or object | which event (`BANKFRAME_OPENED`, `MAIL_SHOW`, `TAXIMAP_OPENED` with its node, `CONFIRM_BINDER`, `PET_STABLE_SHOW`, `AUCTION_HOUSE_SHOW`...) and `UnitGUID("npc")` | kind and ID, service, P | [C] Looter, Profiler |
| `gain` | XP or reputation changed with exactly one kill since the last reading | `UnitXP`, `GetXPExhaustion`, `C_Reputation.GetFactionDataByID` deltas | npc ID, its level, the player's level, XP, rested or not, faction ID and amount | [D]; attribution [I] |
| `vignette` | a vignette the game lists (`VIGNETTES_UPDATED`, `VIGNETTE_MINIMAP_UPDATED`), once per vignette GUID per session, out of a fight | `C_VignetteInfo.GetVignettes`, `GetVignetteInfo`, `GetVignettePosition` on the player's map (Blizzard's `VignetteDataProvider`) | vignette ID, the creature or object ID of its GUID, type, reward quest, uiMapID and its own place (the one API giving a thing's position); one standing for a player is skipped | [D]; whether Forever lists any is m15 |
| `questline` | a map's list of offered quests changed, out of a fight: the server asked at each change of map (`C_QuestLine.RequestQuestLinesForMap`, as Blizzard's map does), read at `QUESTLINE_UPDATE` and quest log changes | `C_QuestLine.GetAvailableQuestLines` (Blizzard's `QuestOfferDataProvider`) | uiMapID; per quest: quest ID, quest line ID, its giver's place | [D]; m16 |
| `taxi` | a map's flight masters, at each change of map and `TAXI_NODE_STATUS_CHANGED`, when the list changed; out of a fight | `C_TaxiMap.ShouldMapShowTaxiNodes`, `GetTaxiNodesForMap` (Blizzard's `FlightPointDataProvider`) | uiMapID; per node: TaxiNodes ID, place, faction, known by this character | [D]; m17 |
| `poi` | a map's points of interest, at each change of map and `AREA_POIS_UPDATED`, when the list changed; out of a fight | `C_AreaPoiInfo.GetAreaPOIForMap`, `GetAreaPOIInfo` (Blizzard's `AreaPOIDataProvider`) | uiMapID; per POI: AreaPOI ID, place, texture index, faction, the map it leads into | [D]; m18 |
| `back` | a GUID killed this session (or before a reload) seen alive again | the model's live GUIDs | the kill's k, npc ID | whether a creature comes back under its old GUID (m3); the respawn listing (`harvest.py respawns`) is read from `kill` and `unit` lines, by place: bounds only, see §7 |
| `log` | the quest log changed, and at each chunk's start (schema 7, in place of `quest`, the item objectives open) | `C_QuestLog.GetInfo`, `IsFailed`, `ReadyForTurnIn`, `GetQuestObjectives` | per quest: ID, `held`, `ready` or `failed`, its item objectives still open (numbers) | [D] `addon/Harvest/Quests.lua` |
| `done` | out of a fight: each chunk's start, a second after `QUEST_TURNED_IN`, the log's quests changing | `C_QuestLog.GetAllCompletedQuestIDs` (answers on Forever: m20) | `base` (the whole set: the character's first line in this journal), the quest IDs added and dropped since the journal last held its set | [M] m20 |
| `level` | `PLAYER_LEVEL_UP` | its payload | the level | [D] |
| `rep` | out of a fight: each chunk's start and `UPDATE_FACTION`, when a reaction changed | `C_Reputation.GetFactionDataByIndex` (Blizzard's list), `GetFactionDataByID` for factions held before (a collapsed header hides rows) | `base`; per faction new or at another reaction: faction ID, reaction (1 hated to 8 exalted), points | [M] m24 |
| `layer` | `SHARD_TRANSFER` | the player's place | P | [D]; whether every move fires it is unmeasured |
| `recipes` | a profession window of the character's own opens, and whenever what it says changes in the session | `C_TradeSkillUI.GetBaseProfessionInfo`, `GetFilteredRecipeIDs`, `GetRecipeInfo`, `GetRecipeCooldown`, the window's filters (Blizzard's `Professions.IsUsingDefaultFilters`) | skill line, rank, whether a filter was on; per learned recipe: spell ID, when it is ready if it cools; the character by the session header's random `character` ID | [D] `addon/Harvest/Recipes.lua` |

Numbers, not strings, for everything the game localizes: XP and reputation from deltas, never
from the chat line; coin from the slot type and the money change, never from text
(`Loot.lua` already does both).

**The loot denominator, stated exactly.** For a creature, in one bucket (solo, or group):
`K` kills; each resolves to `lootable`, `empty`, `tagged` or `unknown`; `O` corpses opened, of
which `k_i` held item `i`. The pipeline's rate is

    P(item i per kill) = lootable / (lootable + empty)  x  k_i / O

so a corpse left unopened is neutral and an empty one counts (Drop Tables' estimator,
`addons.md` Part D). Today's readers divide by opened + empty (`LootData.lua:125`,
`tools/farm.py:504`), which reads low whenever lootable corpses are left behind, since every
empty one is counted and an unopened full one is not; the per-kill `corpse` line fixes that at
the source.
`empty` is only ever written solo: in a group an unlootable corpse may be another player's.
Quest items are counted only over corpses opened while their objective was open (`Loot.lua:164-203`).
Skinning, herbs and ore from corpses, pick pocket, nodes, chests, fishing, containers and
disenchanting each have their own denominator: their own windows.

### 3.3 What it deliberately does not record

| Not recorded | Why |
|---|---|
| Names, titles, quest and gossip text | the cache files have them exactly; text is where privacy leaks |
| Creature abilities, auras | the combat log is closed [D]; unit casts are secret-flagged. The log *file* has them: `tools/combatlog.py`, on the PC |
| Anything keyed by a GUID's spawn part | obfuscated per session [C] |
| Other players, in any form | not game data |
| Instance content that needs unit identity | hidden [Q]; loot whose source GUID is readable is still recorded, with the instance in P |
| Auction prices | `WowCompanion_Market` has them; they are per realm, a different store key |

### 3.4 Storage

`CollectorDB = { install, schema, seq, acked, chunks = { [n] = "line\nline..." } }`, account
wide. A chunk closes every 15 minutes of play or at logout. The reader's `Ack.lua` (in the
collector's folder, read at load) names the highest chunk safely stored; the addon deletes up
to it. Plain text lines: about 25 bytes a kill and 50 a loot window, so an hour of heavy
grinding (500 kills) is about 40 KB [I, from the line shapes; this player's whole tally file is
590 KB after ~3,000 logged kills [M], so the journal is smaller than what it replaces].
Compression is the reader's job, not the game's. With no reader running the journal grows
without limit and the addon says so in its settings row once it passes 20 MB; it never drops
data silently.

## 4. The PC side

- **The reader** is part of the companion (it already reads SavedVariables and runs while the
  game does) and also a small program of its own from the same crate, for players without the
  companion. After each save it copies new chunks into the raw store (`raw/<install>/<seq>`,
  compressed, never rewritten), reads the three cache files into `raw/cache/<build>/`, writes
  `Ack.lua`, and writes `Tasks.lua` for the checklist. It is the only way out of the game:
  there is no export string, no in-game message, no second path.
- **The pipeline** (`tools/harvest.py`, beside `market.py` and `farm.py`) reads the whole raw
  store and prints the facts. Pure and rerun whole: when a rule changes, every fact is rebuilt
  from the same observations. Its rules are a tested module, the same discipline as
  `Ledger.lua`.
- **Uploading to a shared store** is the same reader sending the same chunk files to an
  endpoint that only appends. It comes last (§9): everything before it works on this player's
  own files, and a second contributor changes nothing but the number of `raw/<install>`
  folders.

## 5. The data model

### 5.1 A fact and its evidence

A fact is `subject, predicate, object` (npc 3242 drops item 2589; npc 3482 sells item 2320;
quest 844 starts at npc 3338) with a value where it has one, and always this evidence:

| Field | Meaning |
|---|---|
| `n`, `k` | trials and hits (rates); or times seen (lists, attributes) |
| `installs` | how many independent contributors saw it |
| `per` | each contributor's own `k/n` (capped list), so agreement can be read, not asserted |
| `first`, `last` | dates first and last observed |
| `builds` | first and last client build observed |
| `against` | observations that contradict it (a complete vendor list without the item; a level outside the range) |
| `source` | `measured` (our journal), `cache` (the server's own answer), or a named import |

The site's per-thing JSON is these facts as they are. For agents this is the point: they get
`k`, `n`, `installs`, `last` and decide for themselves; no score is computed for them
(the project's own terms: facts, not verdicts).

Kinds of fact and what evidence means for each:

| Kind | Examples | Value | Weak when |
|---|---|---|---|
| Definition | name, type, quest template, object type | from the cache, per build | not in any cache yet |
| Rate | drops, skins, node yields, fishing, containers, disenchant | `k/n` with its interval, stack histogram, coin sum | `n` small; one install; not seen in the current build |
| List membership | vendor sells, trainer teaches, quest starts/ends, service | present, with price or cost | seen once; one install; a later complete list lacks it |
| Attribute | level range, classification, reaction per faction, health per level | values with counts | few sightings; values disagree; one faction's observers only |
| Place | where a creature, node, NPC stands | points with their kind (loot, dialog, kill) and counts | few points; no dialog-range point |
| Bound | respawn "back by", vendor restock | lower and upper bounds | one sample |
| Coverage | a map cell walked | walks, with builds, installs and server hours | never walked; walked in one build only; walked only by day or only by night |

### 5.2 Rules that need the player's approval

Each is a rule with its reason. None is hidden in code; each is a named constant in the
pipeline; changing one rebuilds every fact. **These are judgement calls, flagged as such.**

| | Rule | Reason | What is arbitrary in it |
|---|---|---|---|
| C1 | A rate is shown with a 95% Wilson interval over the pooled trials | the standard interval for a proportion; honest at small `n` and near 0 | the 95% |
| C2 | Before pooling, one install counts its latest 300 kills (or windows) per source | one contributor cannot own a number: a bad actor, a bug in one install, or one player's own circumstances (a Bountiful Harvest rank) would otherwise set it alone; the latest, so the pooled number is the freshest | the 300 |
| C3 | A fact is **confirmed** when 2 installs hold it in the same build; until then it is **seen** | one player's addon bug or edited file should not look like knowledge | the 2: approved for the first few contributors (2026-12-01), to be measured once there are more |
| C4 | A fact is **current** if observed in the newest build that has at least 7 days of data, else **stale**; nothing decays by age alone | loot and vendors change by patch and hotfix, not by time; a build stamp is the only signal we have | the 7 days; hotfixes inside a build are invisible to this rule |
| C5 | A fact is **disputed** when one install's rate lies outside the 99.7% interval of the others' pooled rate (each with 30 or more trials), or when lists or attributes disagree in one build. Disputed facts are published as disputed, with both sides | disagreement is information: a hotfix, a faction difference, or a bad contributor | the 99.7% and the 30. **A heuristic, approved by the player (2026-12-01).** |
| C6 | Solo and group observations are never pooled | a group cannot tell empty from someone else's | none |
| C7 | A sample that needed a value the game hid is dropped, never guessed | a wrong attribution is worse than a lost one | none |
| C8 | Places are published as the observed points with counts; grouping them (a radius in yards) is a display step of the site, not a fact, and never called spawns: the points are where it was seen, not where the server places it | the points are the player's position, up to interaction range off | the radius, when the site picks one. **A heuristic, kept out of the store.** |
| C9 | XP and reputation are credited to a kill only when it was the single kill between two readings | no time window to tune | none; loses samples in area fights |
| C10 | With one contributor (the first months), C3 and C5 cannot fire; facts are `seen`, and the site says "one observer" | honest about what one player's data is | none |

### 5.3 Other people's data

EG Link (CC BY 4.0) and Drop Tables (CC BY-SA 4.0) publish counts, which fit this evidence
model as named imports; Polestar's forever-db (GPL tables, CC BY recordings) has spawn points
and vendor lists without counts. What I would build: imports enter the same store as their own
`source`, **never added into measured `k/n`**, and are used first as *leads* for the checklist
("said to stand at 51.6, 30.0": where to look) and as a second opinion beside our figure
("we measure 31% of 240; EG Link has 44% of 55"), which is exactly the disagreement an agent
wants to see. Whether they are also *published* on the site is a licence decision (§8, Q2).
Polestar stays an integration that is called, never copied, in the addons.

## 6. The checklist addon

### 6.1 Generated, not written

A task is one weak fact turned around. The Walk tasks need no pooled facts: the first
version computes them in game, from the map sizes the game gives and the journal's own path
(stage 6 below). The tasks from pooled facts (Sample, Visit, Other side, Return) need the store,
and how they reach the game is decided when there is pooled data.

**The ground comes first.** Creatures and objects are not in the client's tables, so no list
can name what is still unseen; the map tables do name every piece of ground. Each map is cut
into square cells whose side is the radius in which the server sends a client what stands
there (m10: measured, not chosen), over the square root of two, so standing anywhere in a cell
is within that radius of all of it. A cell nobody has
walked is the checklist's first kind of task; walking it puts whatever stands there into the
cache and the journal, and that thing's own weak facts become the next tasks. The ground is
finite: this part of the list can be finished.

| Task kind | From which weakness | Done when (counted live from the collector) |
|---|---|---|
| Walk | a cell never walked, or walked in an older build only | a `cell` line for it |
| Enter | a dungeon or raid nobody has recorded inside | a `cell` line inside its map |
| Sample | a rate whose source has few resolved trials: kill and loot X, skin X, mine or pick node Y, fish in zone Z, open container C, disenchant an item of bucket B, pick X's pocket | the collector has written the missing number of `corpse`/`loot` lines for it |
| Visit | a vendor, trainer, quest giver or service that is seen but never opened, opened by one install, stale, or disputed | one complete snapshot written |
| Other side | a reaction or quest offer seen by one faction only | a line from a character of the other faction |
| Return | a cell walked only by day or only by night; a limited-stock row or a named creature with one bound | a second reading at the other time |

What walking cannot find, and the list says so rather than pretending: things that appear only
at times nobody has walked a cell (rare spawns, events: Return covers day and night, not the
rest), ground behind a phase a character has not unlocked (a quest changes what a cell shows),
and anything no cell walked so far has hinted at.

Rules (for approval, as §5.2):

| | Rule | Reason |
|---|---|---|
| T1 | A Sample task aims at 100 resolved trials per source and bucket | at 100, an item dropping 10% of the time has a 95% interval of about 5 to 17%: enough to rank sources. **The 100 is the player's number to set.** |
| T2 | A task is offered only if one sitting can finish it: at most 100 trials, or one visit. No task chases a rare drop's interval | a list of the impossible is a list nobody opens; the site shows the wide interval instead |
| T3 | Order: tasks the character can do where they stand first (same zone, by distance), then by fewest observations; ties by ID. No weighting by gold value or popularity | the order must be explainable in one line; value weighting would be a heuristic about what matters |
| T4 | A task is shown only to a character who can do it: faction, level against the creature's, class (a trainer's own class; Pick Pocket), profession and rank (from the node's or corpse's known need) | nothing class- or player-specific ships; the filter runs on the character, from data in the file |
| T5 | A task never asks for anything the game makes a player's own choice in a way that costs them: no "disenchant your gear", no "buy from this vendor". Disenchant and container tasks are counted when the player does them anyway | the checklist observes; it spends nothing |

The checklist as built (stage 6) asks these as questions, never "done": a cell is never complete
(the player, 2026-12-02). Progress is live (the collector's records) and survives reloads because the journal does. There is no hand-written task, no quest-like reward, no tutorial.

### 6.2 The window, on a standard controller

- A tab of the Companion window (Explore), no key of its own: the player allows no new binding
  without agreeing first, and the Companion button opens everything.
- One window on our own frames: a list beside the chosen task's details (what to do, how many,
  where, why it is weak: "6 corpses, one observer, last seen build 70888"). One column of
  rows, each one controller stop; up and down move, cross on a task sets it as the tracked
  one, square aims the map (and Polestar's arrow when Polestar is installed, guarded:
  `integrations/Polestar.md`), circle closes. L1/R1 turn between "Here" (this zone, by
  distance), "Near my level" and "All".
- An unprotected window, focused through `SmartNavigation_MarkFrameFocusable`, a
  `UIPanelWindows` entry and `ShowUIPanel`, its `OnHide` calling `FrameHidden`: the measured
  recipe in `docs/game-code-rules.md`. It leaves the controller's focus when a fight starts and
  never writes a field on a Blizzard frame.
- The tracked task shows as one line under the minimap on a frame of ours ("Mudrock
  Spikeshell 14 / 40 corpses"), updated as the collector writes. Nothing in Blizzard's chat
  frame.
- Its first row, when recording is off, says so and opens the collector's setting.

## 7. What Forever makes impossible or hard

| Thing | Verdict | Why |
|---|---|---|
| Creature abilities and their timers | impossible for an addon | combat log closed [D]; the PC reads them from the log file (`tools/combatlog.py`) |
| A creature's or node's own position, patrol paths, orientation | impossible | only the player's position exists; a vignette is the one exception |
| A stable spawn-point identity, exact respawn time | impossible; bounds only | the GUID's spawn part names a life, not its spawn point (m3 [M]). A kill and the creatures of its ID first seen after it (`harvest.py respawns`) give an upper bound, and only for creatures with one spawn in a map cell; where several of an ID share a cell the bound is worthless and the pipeline discards it |
| Anything needing unit identity inside instances | hidden | [Q]; boss loot is recorded only where the loot source GUID is readable (the Looter relies on this on retail; on Forever untested) |
| Empty corpses in a group | unknowable | group rates use opened corpses only and are published as a separate, biased-high bucket |
| An object that is clicked and gives no loot or dialog | name only, no ID | [Q]; it reaches the store only through the object cache, by name |
| A vendor's or NPC's faction template; quest conditions; loot groups | not exposed | reaction per observer faction and refusals are the reachable shadows |
| Trainer lists for classes nobody plays with the addon | needs that class | a task for that class (T4) |
| What exists on ground nobody has walked | unknowable until walked | creatures and objects are not in the client's tables; the Walk tasks of §6.1 are the answer |
| Hotfixes inside one build | invisible to C4 | only disagreement over time (C5) shows them; a `since` date per fact is then set by hand, as Drop Tables does |
| Tampered uploads | not preventable on the client | SavedVariables are plain files; defence is C2, C3, C5 and nothing stronger until there are many contributors |

## 8. Open questions for the player

- **The reader opens the client's cache files** (the player, 2026-12-01): the three files the
  game writes in its own `Cache` folder, for names, types and quest templates; no memory
  reading, no network capture.
- **Q2. Other projects' data and our licence.** Publishing imports binds the site: CC BY-SA
  (Drop Tables, Everloot) makes the merged data share-alike; GPL tables likewise. Using them
  only as leads and as a shown second opinion with credit is lighter. What licence do you want
  on our own measurements?
- **Q3. Where the shared store lives and who runs it.** One append-only endpoint and a bucket
  is all the design needs, but someone owns it, and its accept rules (size, rate, shape) are a
  small server to keep alive. Not needed until a second contributor exists.
- **Q4. Times in raw uploads.** Restock and respawn bounds need seconds; published facts need
  only dates. Raw chunks would carry server time to the second under a random install ID, never
  published. Acceptable, or should the reader coarsen to the hour and give up those bounds?
- **Q5. The numbers in C1-C5 and T1.** Especially T1's 100 and C3's 2.
- **Recording is on once the collector is installed** (the player, 2026-12-01): it is its own
  addon, so installing it is the choice.
- **The combat log file is the player's choice, made in Harvest's settings** (the player,
  2026-12-01: some keep it off for performance; 2026-12-02: a setting to write it). "Write the
  combat log", off until ticked: ticked, Harvest calls `LoggingCombat(true)` at each login and
  reload; unticked it leaves logging alone. `LoggingCombat` makes the client write a text log
  that EG Link reads for creature casts, health and creature positions (reported, `addons.md`
  Part D), the only route to abilities and true positions. `tools/combatlog.py` reads it on the
  PC when asked: each creature's max health (Advanced Combat Logging's unit block, exact; else
  summed per kill followed from full, a bound) and the spells it casts or applies, with counts.
  Nothing of it goes back into the game. Built from retail's documented layout (versions 20-22);
  unverified until the player's first Forever log.
- **Later: signed data packages passed between players in game** (the player's idea,
  2026-12-01). A newer `Tasks.lua` or facts snapshot, signed by us, handed over an addon
  channel to opted-in players whose addon is older, so they stay current without updating.
  The addon channel carries about 255 bytes a message at about one a second per prefix
  (retail's measured throttle; Forever's is m14), so a 100 KB package is minutes of trickle.
  Open: a schema version an older addon can refuse cleanly; a signature check in the game's
  Lua; whether Forever's custom channels carry addon messages, across factions, in fights and
  instances (m14). Parked by the player for now.
- **Q8. Names.** The two addons' names and whether they join the Simple Controller suite.

## 9. Build order

Each stage ends with something that works on this player's own data. Timeliness: every test
here is a Python run over files or a `lupa` model test, seconds each; nothing needs the game
restarted except new addon folders (once, at stages 2 and 7).

**0. Measure first (one evening, a module and the strip; no design depends on a guess after it).**

| | Question | How |
|---|---|---|
| m1 | How often is a `PARTY_KILL` GUID secret in open-world fights, and in a dungeon? | count plain and secret payloads |
| m2 | Is a loot source GUID readable after a dungeon fight? | one dungeon run |
| m3 | Is the GUID's spawn part stable within a session, across a reload, across a relog? | log parts 5-7 for one named NPC |
| m4 | Does a Forever loot window ever have two source corpses? (vanThosDB says never; five addons handle it) | area-loot a pile |
| m5 | `CanLootUnit` after a kill: when is it final (1.5 s, 4 s, end of fight)? What does it return in a group? | log it at each |
| m6 | `UnitHealthMax` on an unfought creature: plain? | read it out of a fight |
| m7 | Can the three WDB files be parsed for build 71139, and does a hyperlink lookup by ID add a row to them? | parse on the PC; look up ten unmet IDs, log out, parse again |
| m8 | XP and reputation deltas around a single kill and a turn-in: exact? | compare with the chat line once, by eye |
| m9 | Which API gives the subzone as an ID (for fishing)? | read Blizzard's callers first |
| m10 | The radius in which the server sends a client what stands there (the cell size) | walk straight at a lone NPC: the player's position when its nameplate appears and when its dialog opens give the distance; the cache files' new rows after a walk through unvisited ground say whether objects arrive at the same range |
| m11 | Does `NAME_PLATE_UNIT_ADDED` give a plain GUID out of a fight, for friendly and hostile units, and how far does it reach at the player's own nameplate setting (read, never changed)? | count plain and secret GUIDs over a walk |
| m12 | Do the cache files grow while playing or only at logout? | their sizes before and after a walk, then after a logout |
| m13 | Which map tables hold every map's and zone's bounds, for the grid? | `tools/gamedata.py table`, and Blizzard's callers |
| m15-m18 | Does Forever supply the map's lists beyond sight: vignettes (m15), offered quest lines (m16), flight masters (m17), area POIs (m18)? | Harvest counts each list read (`mNN.calls`) and each holding anything (`mNN.some`); `harvest.py measure` |
| m19 | Does `ClosestUnitPosition(npcID)` give a creature's place out of a fight (secret-flagged; in a fight never asked)? | asked at each `unit` sighting out of a fight, counted (`m19.calls`, `.some`, `.placed`, `.fight`); the place against the player's and its yards say whether x and y are read the right way round; `harvest.py measure` |

Measured on the PC, 2026-12-01 (build 71139):
- **m13: `UiMapAssignment` holds the bounds.** Each row: `UiMin`/`UiMax` (the part of the map
  drawn, 0..1) and `Region_0..5` (world min x, y, z, then max x, y, z, in yards); the map's x
  runs along world Y (`Region_1`..`Region_4`), its y along world X. Forever has 60 UiMaps in
  61 assignment rows: every zone, city and battleground drawn whole from one region (Moonglade
  2308 by 1540 yards, Felwood 5750 by 3833, Orgrimmar 1403 by 935), the two continents, and
  Azeroth from two. Its own lands are in it (Mount Hyjal 2482, Zephras Isle 2521 and 2665,
  Darkspear Islands 2524, Riverglades 2548, Shen'dralas 2652). **No dungeon or cave has a
  UiMap**: their ground has no bounds in the tables, so the grid covers the outdoor maps and
  an instance is a task by name. `harvest.py measure` turns m10 into yards with it.
- **m10 (a lower bound, 45 yards, not yet the radius):** by 2026-12-02, 40 creatures with a
  plate and a dialog; a lone one's plate first showed 40 to 51 yards from where its dialog
  later opened (npcs 2137, 4731, 4773, 10468, 10837, 10839, 11057, 11184, 12740, 256222,
  276793), never further, and the player's `nameplateMaxDistance` is 45. A plate proves the
  creature was sent and cannot show one sent from further, so the radius is at least about
  45 and unmeasured above it. The checklist's cells use 45 (`Grid.lua`'s RADIUS): a
  bound below the radius makes cells smaller than they need be, never one called seen that
  was not. Measuring above it needs plates reaching further (the player's own setting) or the
  cache files' new rows after a walk.
- **m12: the WDB files are written when the game closes, not while it runs.** With the game
  running since 14:48 and played through 16:50, every `Cache\WDB\enUS\*.wdb` still had its
  14:48 time and size (creature 436,091 bytes, gameobject 33,344, quest 201,649, pagetext
  6,588, npc and petition 32, empty); the `ADB` hotfix caches (`DBCache.bin<pid>.tmp`, 9.5 MB)
  are written during play. A logout before and after a walk is still to be compared.
- **m7: the WDB files parse** (`python -I tools/wdb.py`): a 24-byte header (magic, build 71139,
  locale, a size, version: 4 creatures and objects, 12 quests), then (ID, length, payload)
  records ending in ID 0. This install's: 3,108 creatures, 176 gameobjects, 177 quests, 17
  pages. A gameobject's payload begins type, display ID, name; a creature's is bit-packed
  and decoded (2026-12-02: all 3,321 records to their exact length, 871 with a title such as
  "General Goods" or "Wind Rider Master"; its type, family, classification, health multiplier
  and quest items too; the layout in `tools/wdb.py`). Every creature and object the client has kept from the server is listed by
  ID, across this install's characters: ground already walked. Whether a hyperlink
  lookup adds a row needs the game (look ten IDs up, log out, read again).
- **m9: the subzone as an ID** is `C_MapExplorationInfo.GetExploredAreaIDsAtPosition(uiMapID,
  position)`: AreaTable IDs at a map position, explored ones only (Blizzard's own use,
  `MapUtil.FindBestAreaNameAtMouse`, then names them with `C_Map.GetAreaInfo`); where the
  character stands is explored by standing there. `GetSubZoneText` gives only the name, and
  a name is no key: AreaTable (1,404 areas) has 28 names used twice under one parent. Not
  yet called in game.
- **m3: a GUID is `Kind-0-server-map-zone-ID-spawn`** (`Creature-0-25458-1-2068005-9464-62C3EBF190`:
  server 25458, map 1 Kalimdor, zone 2068005, npc 9464, spawn 62C3EBF190; Harvest's `Parse`
  takes only the kind and the ID). The server and zone parts are not one per zone: two
  objects of 164798 opened 16 s apart, about 8 yards apart in Feralas carried server 35964 zone
  3678593 and server 38611 zone 6539192. Whether one creature's spawn part survives a reload
  or a relog needs one named NPC's GUID logged across both in game; the journal keeps no
  GUID (only Harvest's in-session `live` table holds them).
  **The spawn part names a life, not a spawn point** (the combat log file of 2026-12-02, 427
  creature deaths over six hours, 3,730 creature GUIDs): no GUID died twice, and no killed
  GUID acted again beyond auras it left running; the spawn part's low 23 bits climb through
  the day (median 0FB4C5 among the GUIDs first met at 08h, 107B42 at 14h), a counter given at
  spawning, and creatures spawned together share it (one camp of 1783, 1784 and 1791 all
  ...104022, differing only in the bits above, dying over five minutes). So a death pairs
  with its spawn's next creature by place only: `harvest.py respawns` lists, per kill, the
  creatures of its ID first plated after it, nearer and nearer the kill's spot, and Harvest's
  `back` line says whether a killed GUID is ever seen alive (none yet). Advanced Combat
  Logging (the player's option) would put each creature's own position in the file.

Measured in game by Harvest's own counts, 2026-12-02 (build 71139; the journal's 71 chunks
since 2026-11-30, 68 kills, all solo in the open world; `harvest.py measure` printed them, and
the code that counted them is gone):
- **m1: `PARTY_KILL` gave plain GUIDs for all 68 kills** (solo, open world). Nothing
  in a group or a dungeon yet; m2 is still that question.
- **m4: a loot window held one creature corpse or none, never two**: 58 windows of one, 7 of
  none (objects, items, fishing). The window code still
  records each source GUID of a window, so a window of two would be read right.
- **m5: `CanLootUnit` at the kill never says yes** (0 of 68; every one no). At 1.5 s 35 yes,
  31 no, 2 no answer; at 4 s 26 yes, 40 no, 2 none; at the fight's end 43 yes, 22 no, 18 none
  (83 reads: a corpse given no answer is asked again at the next fight's end). From the kill
  to 1.5 s, 35 changed no to yes; from 1.5 s to 4 s, 9 changed, all yes to no (none no to
  yes). So the answer is there by 1.5 s, and a later yes can turn to no (the corpse looted
  meanwhile, most likely; not checked); the first answer is the one to take. Harvest asks at the fight's end, or 4 s after a kill with no
  fight around it, and the first answer decides (Model.lua): the corpses came out lootable by
  that read 37, lootable by opening 23, empty 5, unknown 3, and none was called empty and then
  opened.
- **m6: `UnitHealthMax` out of a fight is hidden, always**: 2,898 reads of creatures not in a
  fight, every one secret. The `unit` record's health is dropped (journal schema 2); a
  creature's health comes from the combat log file (`tools/combatlog.py`).
- **m11: every nameplate's GUID is plain**: 12,081 plates, friendly and hostile (reactions 1,
  2, 4, 5 and 6), creatures and players, in a fight (425) and out of one, none hidden. A plate is as
  good a sighting as a target. How far plates reach is m10's question.

**1. The collector's core, from `WowCompanion_Loot`.** New standalone addon: journal, session
header, the privacy boundary, `cell` (so coverage accrues from the first day), `kill`, `corpse`,
`loot`, `container`; the pure model and its
tests. `WowCompanion_Loot` then **stops reading the game's events** and is fed by the
collector (below). `tools/harvest.py` reads the journal from SavedVariables and prints this
player's rates with intervals; compare them against `farm.py`'s for the same creatures as the
acceptance test.

**2. The reader and the raw store.** In the companion: copy chunks, write `Ack.lua`, keep
`raw/`. The addon deletes acknowledged chunks.

**3. Snapshots and quests.** `vendor`, `trainer`, `service`, the quest kinds, `unit`, `gain`.
Done for `vendor` and `trainer`, with a `handin` record (a quest's items asked and currencies
given), on 2026-12-01: the module `TrainerLog`, the module `FavorLog` and Errands' `VendorLog.lua`
removed, their saved tables converted once into records with their own dates (`tools/harvest.py
carry`, chunk 0 of the PC's store), their readers moved to the journal: agents and `tools/plan.py`,
`gamedata.py` through `tools/harvest.py`, Errands through `Harvest.On` (`Sellers.lua`). VendorLog's
"Requires" lines (tooltip text) are not carried: the journal holds no text.

**4. The cache reader** (the player's yes, 2026-12-01): definitions per build. Items and
quests can be asked for by ID, so a throttled sweep on this one machine may fill them whether
visited or not (m7 says whether it adds rows); creatures and objects come only by walking.

**5. Facts with evidence, and the per-thing JSON.** Rules C1-C10 as approved; imports as
leads; a report of where our measured rates disagree with others' figures (the first finding
the store pays back).

**6. The checklist.** The window, live progress; the grid from m10 and the map's size, the
Walk tasks first. From here the player's own play is steered by the store's gaps.
First version built 2026-12-02 (`addon/Harvest_Checklist`, the Companion window's Explore tab):
Walk tasks only, this install's path only, all computed in game. A map's grid is from its size
as the game gives it (`C_Map.GetMapWorldSize`; none for a map with no size or a continent). A
cell's side is RADIUS / sqrt(2), so a point anywhere in it is within RADIUS of all of it; a path
point (on foot or a ghost, not a taxi) sees each cell wholly within RADIUS of it, less the half
thousandth the point is rounded by. The seen cells come from every chunk the save keeps (76
chunks, 431 KB on 2026-12-02: 28 ms in plain Lua 5.1 here, at most 2 ms a chunk, so read 4 ms a
frame when the tab first shows) and the live path. Not yet, against 6.2: the views (L1/R1), the tracked line
under the minimap, the builds and day or night of a walk; the Record-off line says where the
setting is rather than opening Blizzard's Settings (never opened from our code). Ground that
cannot be walked (sea, cliffs) is listed like any other: the client's tables do not say which
it is.
Each cell's questions built 2026-12-02 (`QuestionRules.lua`, pure and property-tested;
`Questions.lua`: `C.CellQuestions(map, cell)`, `C.Things(map)`, `C.Counts(map)`; shown in the
Explore tab's band, open first, and as a pin where each thing with open questions stands: the
bronze dots sized by a cell's open ones covered the map and went, 2026-12-02). First built as
tasks that blocked a "complete" cell; the player, 2026-12-02: "maybe 'complete' was never a good idea
and we should just offer everything that could theoretically be filled in or disproven". So a cell is
never complete: it has facts (walked or not, no ground, unreachable, water, stacked levels) and
questions. A question is open until Harvest records an answer, said only by Harvest's records, never
by the database, and then stays listed as a fact with what the record said and when ("sells 12
items, 12-01"). Nothing is ranked or weighed. The kinds, and what answers each:
- **Which creatures stand here** (the ground's own): a walk that sees the cell whole, friendly and
  enemy nameplates on and reaching all of it. **What stands on its other levels**, on a cell whose
  ground lies on levels more than RADIUS apart: a walk with every nameplate whose points, with their
  height (schema 8, Height.lua), came within the nameplates' reach of each level in 3D; unknown while
  the walking maps give no level's height (a Polestar before our nav-ground fork's floors, 854b1b596b,
  gives the spread alone).
- **Does the database's creature stand here**: its nameplate showing from within the nameplates'
  reach (the session header's) of where the database places it, the nearest such sighting said in
  yards. A creature's own place is never given (§7), so this is the most a record can say.
- **What it sells / teaches / which quests it offers**: a creature with a vendor, trainer or quest role
  (from the database of spawns, else from Harvest's own windows of it), placed where the database puts
  it on the map, else where a window of it opened, else the cells it was sighted or killed from (the
  player's place: m19 gave nothing in 5,005 sightings). Vendor: a list read with no row hidden.
  Trainer: a list with nothing hidden and its available and unavailable services shown (Harvest schema
  5). Giver: a window listing its quests recorded with no quest ID hidden (schema 6's `offer` line,
  `Offers.lua`; a detail window's one quest is not the list); an empty list counts, as what this
  character was offered then. The quest-state questions (checklist-quest-states.md §6.5) join these
  when the recording lands. T4: the other side's creatures, other classes' class trainers, and vendors
  selling only after a quest not done are not asked about.
- **Whether it has a window**: a friendly creature no database knows, answered by a window of it
  opening (its cached title, `C_TooltipInfo.GetHyperlink("unit:Creature-0-0-0-0-<id>-0")`'s second
  line, reads "Fishing Supplier" in game: a hint, never a role).
- **Whether the object stands here / the node spawns here**: a database object that a window of
  Harvest's can answer for (treasure, loot, a quest's, a gathering node), answered when one of that ID
  was opened from this cell or its vignette stood in it; every object Harvest opened is listed,
  answered. Mailboxes and other objects no record of Harvest's names make no question. A node is an
  object whose ID Polestar's gathering data names (`Polestar.Gather`), or one Harvest saw opened by a
  gathering cast (a loot window `herb` or `mine`).
- **What it drops**: a creature with no role or side and not seen friendly, or one killed from the
  cell: open until T1's resolved solo corpses.
- No Return question (the player, 2026-12-02: "collect the data every time and figure out later").
Without the database (`Sources.lua` answers nothing) the questions are those of what Harvest saw. On
this install's PC store (93 chunks, 2026-12-02), Mount Hyjal (2482) from Harvest alone: 60 creatures'
drops open; 2 vendors answered; 19 givers open (no `offer` line had reached the PC store yet); 20
unknown creatures, 3 answered with a window. Costs as before: the journal
read into records and facts 94 ms in plain Lua 5.1 here (the longest chunk 4 ms, read in parts within
4 ms a frame); a map's lists 2.3 ms on The Barrens at Polestar's counts there (1,036 spawns), made again
only when asked after a change; the database read once (in game: 342 ms of creatures, 42 of objects,
222 of quests), over frames, out of a fight.

**7. A second contributor.** The reader as its own program; the endpoint (Q3); C3 and C5
start to mean something.

**8. The site.** Static pages and JSON printed from the facts. Not this plan's work; its
input is finished at stage 5.

## 10. What happens to what exists

### `addon/WowCompanion_Loot`

| Part | Verdict | Detail |
|---|---|---|
| The boundary `clean` and GUID parser (`Loot.lua:71-98`) | **move** to the collector | the parser keeps kind and ID only |
| Kill from `PARTY_KILL` by player or pet (`:296-318`) | **move** | add group size |
| Tap and empty-corpse settling (`:281-343`) | **move, change** | write a `corpse` line for *every* kill (lootable too), so the rate is the two-step estimator of §3.2; never `empty` in a group |
| The window reader: kind from the cast, per-source split, coin by slot type (`:245-262`, `:347-424`) | **move** | `disenchant` is recorded instead of dropped (`:354`); match the cast by its cast GUID rather than "the last cast" |
| No-window containers (`:426-520`) | **move** as is | measured on Coin Pouches; nobody else has it |
| Quest-item denominators (`:157-203`) | **move, change** | the journal carries the open item objectives as the game gives them; matching objective text to items moves to the pipeline, where the cache has item names |
| Bountiful Harvest rank (`:212-221`) | **move** | into each gathering line and the session header |
| GUID dedupe across reloads, 30 minutes, "seen alive is a new life" (`:57`, `:229-243`, `:266-279`) | **move** | stays local; never uploaded |
| Spots on a 1% grid (`:103-113`) | **change** | 0.1% in the journal |
| Creature names by ID (`:126-133`) | **drop** from the collector | names come from the cache; the Loot tab asks the pack |
| The tallies `WowCompanionLootDB`, `WowCompanion_LootText`, `LootData.lua`, `LootTab.lua`, `LootTips.lua` | **keep**, in `WowCompanion_Loot` | they are this player's own view for the Loot tab, tooltips and agents; written from the collector's records by subscription, at the same moment as the journal line. The addon then needs the collector and has no event code of its own |
| The kill `log` (`:312-313`, read by `farm.py` for the pace) | **drop at stage 5** | the journal's `kill` lines are the log; it goes when `farm.py` reads the store |
| The `coin` check list (the last 20 windows' coin against the money gained) | **drop** | a development check, now the model's test |
| `tools/farm.py` reading the tallies (`farm.py:169-174`) | **change at stage 5** | reads this install's facts from the store, so the PC has one source |

Its correctness gaps as a seed, to fix on the way in: rates over "opened + empty" are biased
low when lootable corpses are left unopened, and `empty` is counted in groups too
(`Loot.lua:289-294` has no group check) [read in code; the size of either bias in this
player's record is not measured].

### `addon/WowCompanion_Market`

Unchanged. Its scans are already complete observations with times. The store's item pages take
prices from `tools/market.py`'s archive, keyed by realm and faction; the collector records no
prices.

### Module `TrainerLog`, Errands' `VendorLog.lua`

Replaced by the collector's `vendor` and `trainer` records and removed in that change,
2026-12-01, with the `FavorLog` module (the `handin` record). TrainerLog's hard-coded recipe
watch and its chat line, and FavorLog's matching of a crate leaving the bags with Favor arriving
within 5 seconds, went with them: the hand-in is read from the quest windows alone.

### Polestar

Stays an integration: its arrow for "aim", its Codex as the Loot tab's fallback. Its open
tables are a candidate import (Q2). We do not copy its code or ship its data in our addons.
