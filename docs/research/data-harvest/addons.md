# Existing data-harvesting addons and tools: what they record and how

Phase 1 of the data-harvest research, 2026-12-01. About forty addons and tools were downloaded
and read. **Nothing downloaded was run, built or installed**; each download sits in its own
directory under `%TEMP%\data-harvest\` (listed in each part), outside this repository. Polestar
was read in place in the game's AddOns folder, read only.

How this file is built. The reading was split over four readers (sub-agents of this session),
each of which wrote one part below with its own file:line citations; the last section, "The
field as a whole", is the synthesis across them and is what `plan.md` builds on. I read all
four parts' summaries and the sections the plan leans on (QuestieTrace, Polestar and its
Recorder, Drop Tables, EG Link, Wowhead Looter, WoWDB Profiler, GatherLite, RareScanner) and
read QuestieTrace's `docs/forever-client-findings.md` myself; I did not re-check every line
number in the parts. Some sections inside the parts were read by a further sub-reader and say
so.

Marks used in the parts (each part repeats its own legend): **[code]** / **[read]** = read in
the source at the file:line given; **[doc]** / **[reported ...]** = stated by that project's own
documentation or a web page, not verified in code; **[inferred]** = the reader's reasoning;
**[memory]** = recollection only. Nothing in this file is measured in the game by us; where a
project measured something on a live Forever client (QuestieTrace), it is their measurement.

| Part | Covers |
|---|---|
| A | Crowd-sourced database harvesters: Wowhead Looter, WoWDB Profiler, MobInfo2, LootCollector, a pfQuest-turtle capture fork |
| B | Quest and world databases: Questie, **QuestieTrace** (on Forever), QuestieDB, Questie-Epoch's collector, pfQuest and its extractor, pfQuest-turtle, pfQuest-epoch, ClassicCodex, AutoQuestLearner |
| C | Nodes, rares, loot lists, prices: GatherMate2 and its data, Gatherer, **GatherLite** (Forever), Routes, Rarity, AtlasLootClassic, SilverDragon, RareScanner, Auctionator, TradeSkillMaster, HereBeDragons |
| D | Forever's own: **Polestar** and its Codex, **Polestar Recorder**, MobLootGuide, FarmLog-Forever, Command Center and its forever-db, Questicus, LootInsight, vanThosDB, Blackthornes Farmer, **Forever Drop Tables**, **EG Link**, Wowhead's Forever section, and packet sniffs (WowPacketParser, the Forever emulator database) |

Not obtained, so nothing is claimed about their insides: the Wowhead Client (the uploader) and
Wowhead's server side; EG Link's addon and desktop app (only its published data and its
dataset notes); Everloot (identified as another Forever loot recorder, not read); the
QuestieTrace intake server; TradeSkillMaster 4.x and its app; Auctionator's own repository (a
mirror zip was read; it is all rights reserved); AllTheThings; NPCScan.

The parts name a third party's public save file (Part A); its character names were replaced
there by `<Char>` and are not in this file.

---

# Part A. Group A: crowd-sourced database harvesters

Read-only source analysis, 2026-12-01. Nothing downloaded was run, built or installed.
Claim tags: **[code]** = read in code (file:line given), **[inferred]** = my reasoning from the code, **[reported]** = stated by a named source, not verified.

Sources and where they are on disk (`%TEMP%\data-harvest\`):

| Short name used below | What | Source | Local directory |
|---|---|---|---|
| `R:` | Wowhead Looter, retail. Header "Patch: 12.1.0", `WL_VERSION = 120100`, `WL_ADDON_UPDATED = "2026-09-30"`, toc Interface 120105 | github.com/luhao007/WoW-Addons `AddOns/+Wowhead_Looter`, last commit on that path c661af6 (2026-11-04) | `wowhead-looter-luhao-retail\` |
| `C:` | Wowhead Looter, Classic (MoP Classic). "Patch: 5.5.1", `WL_VERSION = 50501`, updated 2025-09-23 | github.com/luhao007/WoW-Classic-Addons `AddOns/+Wowhead_Looter`, 8b44708 (2025-11-01) | `wowhead-looter-luhao-classic\` |
| (history) | Unofficial version history of the retail Looter, 134 commits 2017-04-21 .. 2023-05-10 (`WL_VERSION = 100100`) | github.com/erorus/wowhead-looter @ b1295c9 | `wowhead-looter\repo\` |
| `SV:` | A real account-wide Looter SavedVariables file (4.45 MB, `wlVersion = 20504`, TBC/Wrath Classic era) committed in a public backup repo. Third party's character names: anonymised below as `<Char>` | github.com/burned05/Classic-Addons `WTF/Account/…/SavedVariables/+Wowhead_Looter.lua` | `wowhead-looter-sample-savedvariables\sv.lua` |
| `P:` | WoWDB Profiler `Main.lua` at HEAD | github.com/MMOSimca/WoWDBProfiler @ 2d193ac (2026-11-28, "Actual fixes for WoW Forever, probably.") | `WoWDBProfiler\repo\` |
| `P11:` | The same file at commit c2c7baa (11.0.2, 2024-08-20), extracted with `git show` for comparison | same repo | `WoWDBProfiler\Main-11.0.2.lua` |

Not obtained: the Wowhead Client itself (the desktop uploader) and any server-side code. Everything about upload and server aggregation is inferred from the addon side. wowhead.com/client returned a script-rendered page with no readable description, so there is no [reported] claim from it.

---

## Wowhead Looter

One 7,197-line file (`R:`), one frame, a table mapping events to handlers (R:5484-5609), a 0.2 s `OnUpdate` throttle (R:6087-6157). The design is an **event journal**: every loot/quest occurrence is appended as its own record under the character and login session, and aggregation is left to the server. NPC, object and vendor facts are stored as **keyed aggregates** (counts, min/max, running-average coordinates).

### How it behaves on 12.0 ("Midnight") secret values — the directly relevant part

- `local issecretvalue = issecretvalue or function() return false end` (R:796); 20 call sites guard chat text, unit tokens, GUIDs, names, spell ids before any string operation (R:1034, 1065, 1102, 1302, 1340, 1774, 1998, 2709, 3129, 3146, 3163, 3276, 3345, 3683, 3769, 6539, 6784). [code]
- **`COMBAT_LOG_EVENT_UNFILTERED` is not registered at all on 12.0+**: `if not wlHasMidnight then wlEvents["COMBAT_LOG_EVENT_UNFILTERED"] = … end` (R:5607-5609; `wlHasMidnight = wlGetClientVersion() >= 120000`, R:270). Everything that hung off the combat log is therefore dead on 12.x: NPC spell lists (R:1874, 1899), kill-reputation attribution (`wlCheckUnitForRep` is only called from the CLEU handler, R:1920), the kill-time "loot" record for listed NPCs (R:1935-1951), the 1-kill-per-second guard for boss currency (R:1956-1967), gas-cloud locations (R:1913-1919). [code] The Classic build still registers it (C:3887). [code]
- A replacement for the lost in-game combat log: a three-way setting "combat log looter mode" (Disabled / Instance / Always, saved in `wlCombatLogLooterMode`) that calls `LoggingCombat(true/false)` on zone changes (R:712-717, 5345-5352, 5707-5728). That makes the client write `WoWCombatLog.txt`. [code] That the Wowhead Client then uploads that file is [inferred]; nothing in the addon reads it.
- **Loot source when the target's identity is secret** (dungeons/raids): `wlIsUnitIdentitySecret("target")` uses `C_Secrets.ShouldUnitIdentityBeSecret(unit)` if present, else `issecretvalue(UnitGUID(unit))` (R:1083-1088). In that branch the NPC is taken from the loot window's sources instead of the target: `wlGetLootSourceNpcGUIDs()` collects distinct non-secret creature GUIDs from `GetLootSourceInfo(slot)` over all slots (R:1093-1114). One source → that NPC; several → one event per source and the "target" event is dropped (`lootFromSourcesOnly`, R:3639, 3836-3838); none readable and `UnitIsBossMob("target")` → the single boss creature id remembered from `ENCOUNTER_END`'s `encounterUnitStatus[].creatureID` within 120 s (R:1988-2010, 3640-3642). [code]
- Position reads are unaffected; `wlUnitIsClose` returns false in combat because `CheckInteractDistance` is restricted there (R:1220-1225), so NPC coordinates are only taken out of combat. [code]

### Events and what each does (retail; R: line of handler)

Unit / NPC:
- `PLAYER_TARGET_CHANGED` (R:1118-1195): skip if no target, player-controlled, or the player is drunk (R:1120; `UnitLevel` lies when drunk, R:1030, tracked by parsing `CHAT_MSG_SYSTEM` against `DRUNK_MESSAGE_*`, R:1033-1044). For a creature GUID record under `wlUnit[season][npcId]`: `class` (`UnitClass` token), `isPvp`, `sex[UnitSex] += 1`, `faction` (first tooltip line that matches a known reputation name, else the last non-PvP/non-level tooltip line, R:2056-2073), `reaction["playerLevel^playerFaction^reaction"] = firstSeenTimeMs` (`UnitReaction` both ways, taking the lower when 5, R:1151-1157), `spec[difficulty][npcLevel] = {health = UnitHealthMax, powertype, powermax}` (R:1159-1165; `"init"` so the first value wins), `name[unitName] = locale` (R:1192, with exclusion patterns for "Memory of %s" style player echoes, R:1171-1190). [code]
- `OnUpdate`, every 0.2 s (R:6143-6154): if the target exists, is not player-controlled, is not tap-denied, and is within **all four** `CheckInteractDistance` ranges (R:1224), call `wlRegisterUnitLocation(id, UnitLevel("target"))`. That stores the **player's** map position as the NPC's: 30 s cooldown per NPC id (R:1232-1246), position `floor(x*1000+0.5)` (R:4939), merged into an existing cluster if within 5 units (0.5 % of the map) on both axes and same uiMapID, as a running mean with a hit count `n` (R:1260-1267), else a new cluster (R:1269-1277). Key path: `wlUnit[season][id].spec[dd][level].loc[zoneName][uiMapID][i] = {x, y, dl, n, uiMapArtID}`. [code]
- `UPDATE_MOUSEOVER_UNIT` (R:1199-1216): only refreshes the name→id cache (`wlNpcInfo[name] = {time, id, isTrivial}`, R:1071-1075) and a hard-coded "daily NPC seen" list. [code]
- `CHAT_MSG_MONSTER_SAY/WHISPER/YELL` (R:1281-1295, 1339-1366): quote stored as `wlUnit[season][id].quote[how][locale][text] = language`, only if the speaker's name was previously seen as a unit (name→id cache), and the language is one the character knows. Player name and class in the text are replaced by `<name>` / `<class>` (R:1329-1336, 1345-1349). `CHAT_MSG_MONSTER_EMOTE` records only "runs away" (`runsaway = 1`, R:1773-1784). [code]
- Service flags, each as `wlUnit[season][id].gossip[kind] += 1` (R:1451-1469): `GOSSIP_SHOW` → each option whose `type == "gossip"` by name (R:1370-1382; iterates `C_GossipInfo.GetOptions()` as if it returned the old typed list), `AUCTION_HOUSE_SHOW` "auctioneer", `BANKFRAME_OPENED` "banker", `BATTLEFIELDS_SHOW`, `CONFIRM_BINDER` "binder", `CONFIRM_TALENT_WIPE`, `GOSSIP_ENTER_CODE`, `OPEN_TABARD_FRAME`, `PET_STABLE_SHOW`, `TAXIMAP_OPENED` "taxi", `MERCHANT_SHOW` "vendor", `TRAINER_UPDATE` "trainer" (R:1386-1447, 1521-1525, 1705). The NPC is `UnitGUID("npc")`. [code]
- `MERCHANT_SHOW` / `MERCHANT_UPDATE` (R:1529-1699): temporarily `SetMerchantFilter(LE_LOOT_FILTER_ALL)` + `MerchantFrame_Update()` and restores after (R:1546-1552, 1695-1698); per slot `GetMerchantItemInfo` (name, price, stack, numAvailable, isPurchasable, extendedCost), `GetMerchantItemLink` → item id, suffix, bonus ids; for extended cost a hidden tooltip (`wlGameTooltip:SetMerchantItem`) is scanned for arena-rating requirement lines and red "requirement" lines (enUS only, R:1578, 1624-1635), and `GetMerchantItemCostInfo/CostItem` gives each currency (R:1642-1664). Stored: `wlUnit[..][npc].merchant["itemId^subId^stack^price^bonuses"] = max(numAvailable)` (R:1675, 1688) — i.e. limited stock is the **largest count ever seen**, no restock time; `merchantReq[itemId] = {texts}`; `canRepair = 1`. Price is **de-discounted**: `floor(cost / (1 - repDiscount - guildPerk))` from the standing found by tooltip (R:1541, 1572, 6714-6733). [code]
- `TRAINER_UPDATE` (R:1703-1769): sets all three service filters on, walks `GetNumTrainerServices()`, gets the spell id by `tooltip:SetTrainerService(i)` + `GetSpell()`, stores `training[playerClass]["spellId^skill^skillRank^reqLevel^cost"] = 1`, restores filters, then **writes `ClassTrainerFrame.selectedService`** and calls `ClassTrainerFrame_Update()` (R:1760-1766). [code]
- `BOSS_KILL` → a `what="killed"` event for five hard-coded world-boss encounters (R:1977-1986, 2013-2030). `ENCOUNTER_END` keeps boss creature ids (above). [code]
- `PLAYER_SOFT_INTERACT_CHANGED` (R:5465-5472): when the soft-interact target moves **off** a GameObject GUID never seen before, record the object's location (player position). [code] This is the only location source that needs no click.

Loot (the centre of the addon):
- `UNIT_SPELLCAST_SENT` (R:3144-3254): if the spell's name starts with one of the names in `wlSpells` (R:3101-3124: Disenchanting, Engineering (salvage), Fishing, Herb Gathering, Milling, Mining, Opening, Pick Pocket, Prospecting, Skinning, Mind Control, Archaeology, Logging, Scrapping, Collecting, Digging and four one-offs; each with a source-kind bitmask NPC=1/OBJECT=2/ITEM=4/ZONE=64 and an "is loot spell" value 1 or 2), set `wlTracker.spell = {kind, id|name, zone, x, y, dl, time, event="SENT", action}`. Kind is decided from `GameTooltip:GetUnit()` / `GameTooltip:GetItem()` (what is under the mouse) and the event's `target` name: NPC (needs name == target and a GUID), item (id from the tooltip link or `GetItemInfo(target)`), object (name only + player position), zone (fishing: position only). [code]
- `UNIT_SPELLCAST_SUCCEEDED` (R:3274-3340) promotes the tracker to `event="SUCCEEDED"`; `…_FAILED/_INTERRUPTED/_FAILED_QUIET` clear it (R:3344-3354). Also: forge/anvil spell → record forge/anvil object location (R:3317-3322). [code]
- Hooks `C_Container.UseContainerItem` and `C_Item.UseItemByName` with `hooksecurefunc` (R:7048-7063) → `wlBagItemOnUse` (R:3444-3484): if the bag slot's `hasLoot`, tracker becomes `{action="Opening", kind="item", id}`. [code]
- `LOOT_OPENED` (R:3549-3898), in order:
  1. Reject if latency > 300 ms home or world (`WL_PING_MAX`, R:51, 3559-3563). [code]
  2. Decide the source: (a) a tracked spell less than 1 s (+ latency) old and SUCCEEDED (fishing exempt from the time limit, must be kind "zone") (R:3581-3618); for item sources the id is cross-checked against the bag item that is currently **locked** (`wlGetLockedID`, R:3502-3523, 3595-3606); (b) secret-identity target: loot sources (above); (c) else the **target**, if it has a valid name, is dead, not friendly, not tap-denied, in interact range, not a player or pet → `action="Killing", kind="npc", id` (R:3645-3672), refused if any tracker was cleared in the last 2 s (R:3659); (d) else unknown — but if a slot's source GUID is a GameObject, it becomes `action="Opening", kind="object"` with the player position (R:3774-3788). [code]
  3. **Dedupe**: key `action^GUID` (NPC) or `action^zone^objectName` (object), or the item id for containers, in `wlLootCooldown` for 5 minutes (R:3575-3579, 3611-3614, 3688-3701). The key is also broadcast to the group as addon message `WL_LOOT_COOLDOWN` (RAID / INSTANCE_CHAT / BATTLEGROUND, R:3703-3713) and peers store it (R:3999-4003) so two Looter users in a party do not both report the same corpse. Applied to "Killing" and to spells with loot value 1; **not** to value-2 spells (Opening, Pick Pocket, Collecting). [code] No `RegisterAddonMessagePrefix` call exists anywhere in the retail, Classic or history copies (grep), so on any client that requires prefix registration the peers never receive it and group dedupe is inert. [inferred]
  4. Walk slots: `GetLootSlotType` (Item / Money / Currency), `GetLootSlotLink` → `wlParseItemLink` (R:6424-6462), `GetLootSlotInfo` (quantity, currency id), and `GetLootSourceInfo(slot)` → pairs of (GUID, quantity) (R:3733-3812). [code]
  5. **AoE split**: quantities whose source GUID equals the target GUID (or everything, if the action is not "Killing") go to the main event; every other source GUID gets **its own event** with the same action/difficulty/flags and `id` parsed from that GUID, each subject to the same 5-minute cooldown and group broadcast (R:3791-3812, 3840-3885). Both carry `isAoeLoot = 1` (R:3822-3823, 3868). [code]
  6. Write `wlEvent[char][session][eventId] = {what="loot", action, kind, id, name?, zone?, x?, y?, dl?, uiMapID?, uiMapArtID?, dd, flags, seasonId, isAoeLoot, drop = {"itemId^qty^0^link?", "coin^copper", "currency^qty^currencyId"}}` (R:3716-3731, 3825-3834). `flags` is 1024 Alliance / 2048 Horde (R:7188-7197); `dd` is `-difficulty` for dungeons, `+difficulty` for raids, 0 outside (R:2756-2765). The full item link is kept only when the item has bonus ids. [code]
- `SHOW_LOOT_TOAST` (R:3358-3440): loot that never opens a window (personal boss loot, caches) is attributed to a recently killed listed boss (within 2 s, no other kill in the last second) or a container whose "open" spell id is in a hard-coded map; flagged `fromLootToast = 1`. `SPELL_CONFIRMATION_PROMPT` identifies bonus-roll bosses (R:3260-3270). [code]
- `CHAT_MSG_LOOT` (R:3938-3995): only for listed salvage/special containers and scrapping; parses `LOOT_ITEM_PUSHED_SELF(_MULTIPLE)` within 500 ms of the cast and appends drops to one event. Suppressed while a merchant, bank, mail, trade, guild bank, gossip or mission window is open (`wlEvent_BlockChatLoot`, R:3920-3930 and the event table R:5536-5547). [code]
- `CURRENCY_DISPLAY_UPDATE` (R:4128-4224): a `what="reward"` event crediting a currency delta to the last elite killed within 1 s, with many exclusions (cap reached, LFG reward, buffs). Depends on the CLEU kill tracking, so dead on 12.x. [code/inferred]
- `LOOT_CLOSED`, `LOOT_SLOT_CLEARED`, `ITEM_LOCK_CHANGED`, `BAG_UPDATE_DELAYED`: tracker housekeeping only (R:3527-3545, 3902-3916). [code]

Quests:
- `QUEST_DETAIL` (R:2453-2476): remembers giver `{name, kind (npc/object), id}` from `UnitGUID("questnpc")`, quest id from `GetQuestID()`; an object giver's location is recorded. The accept is only written when the quest then appears in the log within 5 s (`QUEST_LOG_UPDATE`, R:2278-2283) as `{what="quest", action="accept", questid, targetname, targetkind, targetid, timer, sharable}` (R:2579-2601). [code]
- `QUEST_PROGRESS` / `QUEST_COMPLETE` capture `GetProgressText()` / `GetRewardText()` with the player's name, class and race replaced by `$N`, `$C`, `$R` (R:2517-2563, 6590-6641), reward and choice item links and currencies. The turn-in is written from a **replacement of the global `GetQuestReward`** (R:2567-2575, 7039-7040) as `{what="quest", action="turn-in", questid, progress, complete, targetname/kind/id, rewardItemLinks, choiceItemLinks, rewardCurrencies, playerLevel, warmode flags, loremaster?}` (R:2605-2661). [code]
- `UNIT_QUEST_LOG_CHANGED` → next `QUEST_LOG_UPDATE` (R:2207-2276): diff of the quest log's objectives between two snapshots; when an objective of type **"event"** flips to done, write `{what="questStatus", ["questId^objIndex^<true>"] = "zone^x^y^uiMapID…"}` — the coordinate where an exploration/event objective completed. Kill and item objectives are not located. [code]
- `QUEST_LOOT_RECEIVED` (R:2289-2327): when the item actually received differs from the listed reward, an "Opening" loot event from the listed (virtual) reward item to the real one. [code]
- `CHAT_MSG_COMBAT_FACTION_CHANGE` (R:2708-2752): parses the faction-gain message; if within 1 s of a tracked kill (and not within 1 s of a turn-in), stores `wlUnit[..][npc].spec[dd].rep["faction^standing^amount^trivialFlag^factionId"] += 1`, the amount divided by known multipliers (racial, guild perk, buff table R:319-334). The kill tracker comes from CLEU, so this too is dead on 12.x. [code/inferred]

Objects: `ITEM_TEXT_BEGIN` (readable objects), `MAIL_SHOW` (mailboxes, key `"mail^id^dummy"`), quest giver/turn-in objects, loot-source objects, forge/anvil, soft-interact (R:2086-2102, 2106-2146). Stored `wlObject[id]["dd^zone"][uiMapID][i] = {x, y, dl, n, uiMapArtID}` with the same 5-unit clustering and running mean. [code]

Other collectors, not server-only game data or retail-system specific (named for completeness, not analysed): auction buyouts by hooking `PlaceAuctionBid` (R:4034-4054, legacy API), black market (R:1008-1022), garrison missions and shipments, world quests, vignettes and area POIs, M+ affixes, trading post, item suffix/bonus-id tallies from every parsed link (R:6431-6457), item max durability (R:7099-7117), and the per-character collection scans (`wlScans`: toys, mounts, titles, achievements, appearances…, R:4405-4870) that feed the Wowhead profile. Classic adds `ProfileData.lua` (a full character export "in lieu of a Blizzard Web API", C ProfileData.lua:1-2) and `wlTradeSkillDifficulty` (min/max skill level at which each recipe showed each colour, C:3200-3215). [code]

### SavedVariables: layout and a real excerpt

Account-wide (toc): `wlTime, wlVersion, wlUploaded, wlStats, wlExportData, wlRealmList, wlAuction, wlEvent, wlItemSuffix, wlObject, wlProfile, wlUnit, wlItemDurability, wlItemBonuses, …`; per character: `wlScans, wlSetting, wlPetBlacklist, wlUIReloaded`. Plain Lua tables written by the client, no compression; compound facts are `^`-joined strings (`wlConcat`, R:6792-6808; booleans as `<true>`/`<false>`, nil as `<nil>`, R:6810-6820). All writes go through one helper, `wlUpdateVariable(root, key…, op, value)` with ops init/set/add/min/max/concat (R:6665-6695). [code]

Real excerpt (`SV:`, names anonymised; note this is a 2.5.4-era file, so no `seasonId` level under `wlUnit`):

```lua
wlVersion = 20504
wlUploaded = 0
wlStats = "2762^176^1364^3625^305^2^enUS^46368"   -- units^objects^quests^drops^auctions^characters^locale^build (R:7138)
wlExportData = "who=US,<Realm>,<Char>,0&realmId=4647&timePlayedTotal=84485&titles=;who=…"
wlEvent = {
  ["<Char>^<Realm>"] = {
    {  -- session 1
      { ["date"] = "9^26^2022", ["what"] = "login" },
    },
    {  -- session 2
      { ["targetid"] = "15351", ["action"] = "accept", ["what"] = "quest", ["timer"] = 0,
        ["questid"] = 14178, ["targetkind"] = "npc", ["targetname"] = "Alliance Brigadier General" },
      { ["14178^1^<true>"] = "Arathi Basin^1461", ["what"] = "questStatus" },
      { ["action"] = "turn-in", ["what"] = "quest", ["questid"] = 14178, ["playerLevel"] = 70,
        ["progress"] = "Tell me, $N.  What news do you bring from the front?",
        ["complete"] = "Excellent news, $c!  If our tactical deployments …",
        ["rewardCurrencies"] = { [1900] = 25 }, ["targetid"] = "15351", ["targetkind"] = "npc", … },
      { ["flags"] = 1024, ["drop"] = { "coin^862", "17502^1" }, ["action"] = "Killing",
        ["what"] = "loot", ["id"] = "12053", ["kind"] = "npc", … },
      { ["dl"] = 260, ["action"] = "Mining", ["zone"] = "Shadow Labyrinth", ["id"] = "181556", ["what"] = "loot",
        ["uiMapID"] = 260, ["flags"] = 1024, ["x"] = 0, ["name"] = "Adamantite Deposit", ["dd"] = -1,
        ["kind"] = "object", ["isAoeLoot"] = 0, ["drop"] = { … } },
      { ["flags"] = 1024, ["drop"] = { "empty^0" }, ["action"] = "Killing", ["what"] = "loot",
        ["id"] = "11740", ["kind"] = "npc", ["isAoeLoot"] = 0, ["dd"] = 0 },
      { ["dl"] = 1453, ["action"] = "Fishing", ["zone"] = "Stormwind City", ["what"] = "loot", ["flags"] = 1024,
        ["x"] = 759, ["uiMapID"] = 1453, ["drop"] = { "45194^1", … } },
wlUnit = {
  ["17796"] = {
    ["isPvp"] = false, ["class"] = "WARRIOR",
    ["reaction"] = { ["70^Alliance^2"] = 1662184484433 },
    ["sex"] = { [2] = 2 },
    ["quote"] = { ["yell"] = { ["Tune 'em up good, boys!"] = "" } },
    ["spec"] = {
      [-1] = {                                    -- difficulty
        ["spell"] = { [31486] = 2, [35107] = 3 }, -- spell id = times seen cast
        [72] = {                                  -- NPC level
          ["loc"] = { ["The Steamvault"] = { [263] = { { ["y"] = 0, ["x"] = 0, ["dl"] = 263, ["n"] = 1, … }, ["n"] = 1 } } },
          ["powertype"] = 1, ["health"] = 103320, ["powermax"] = 0,
        },
        ["rep"] = { ["Cenarion Expedition^7^120^0^942"] = 1 },
      } } },
  ["25292"] = { … ["spec"] = { [0] = { [72] = { ["loc"] = { ["Borean Tundra"] = { [114] = {
        { ["y"] = 361, ["x"] = 543, ["dl"] = 114, ["n"] = 4 }, ["n"] = 1 } } }, ["health"] = 9610, … } } },
    ["faction"] = "The Kalu'ak" },
wlObject = {
  ["189980"] = { ["0^Wintergrasp"] = { [123] = { { ["y"] = 693, ["x"] = 640, ["dl"] = 123, ["n"] = 1 }, … } } },
wlAuction = { ["<Realm>"] = { ["Stormwind City"] = { ["3860^0^24323"] = 2, … } } }
```

Counts in that one file: 2,689 Killing, 640 Fishing, 341 Opening, 46 Mining, 763 turn-in, 601 accept, 42 questStatus events; 1,231 `"empty^0"` drops; 48 `isAoeLoot = 1` (grep over `SV:`). So in that Classic-era build almost half of the kill records were empty-loot records.

### Denominators

- There is **no kill counter**. A kill that is never looted leaves no record. On pre-12 clients the CLEU handler only writes a kill-time record (with drop `"0^0^0^0"`, later reused by the loot event) for NPC ids in `WL_LOOT_COUNT_KILLED_NPCS`, which holds a single id (R:259-262, 1935-1951, 3668-3671). [code]
- The denominator is therefore "number of loot events for (action, source id, difficulty)", computed server-side from the journal. [inferred]
- **Empty loots.** The Classic build writes an explicit empty record when the window opens with zero slots: `if numLootItems == 0 then targetLoots["empty"] = { 0, 0, 0 } end` (C:2588-2590) → `"empty^0"` (seen 1,231 times in `SV:`). The retail build has no such branch (grep for `"empty"` in `R:` finds nothing): a retail record always has at least one drop, and a corpse with no loot (not lootable, no window) is never counted. [code] Retail rates are thus conditional on "the corpse had something". [inferred]
- **AoE loot**: split per source GUID as described; a corpse in the AoE set that contributed nothing appears in no slot's sources and gets no event. [code/inferred]
- **Group loot**: only what the looter's own window lists is seen. The cross-player cooldown message is the only group handling; items won by others on rolls are in the window at open (so counted once by whoever opens it and has the addon); personal loot is per player and only that player's share is seen. [inferred]
- Quantity: per-source quantity from `GetLootSourceInfo`, falling back to the slot quantity (`qtyInfo[1] or qtyInfo[2]`, R:3826). [code]

### Dedupe, validation, anti-poisoning (all client-side; nothing cryptographic)

- 5-minute `action^GUID` cooldown; 30 s per-NPC location cooldown; location clustering (above). [code]
- Latency gate 300 ms on every loot path (R:3385, 3560, 3958); every time window is widened by current world latency (`wlIsValidInterval`, R:6770-6772). [code]
- "Interference" guard: no target-based kill attribution within 2 s of any tracker reset (R:3623, 3659); chat-loot blocked while service windows are open. [code]
- Target-based attribution requires dead + not friendly + not tap-denied + in interact range + valid (non-"Unknown") name (R:3645, 6783-6788). [code]
- Container attribution requires the locked bag item to match the item that was used (R:3595-3606). [code]
- Drunk state suppresses unit recording (levels misreported). Hunter pets freshly tamed are blacklisted until relog (`wlPetBlacklist`, R:860-864). Hard-coded spell blacklist for NPC spell lists (R:52-74). [code]
- Nothing prevents a user editing the SavedVariables file before upload; any defence is server-side (volume, outliers) and unknown. [inferred]

### Versioning, locale, upload

- `wlVersion` vs `WL_VERSION`: on mismatch **or** `wlUploaded ~= 0` at login, `wlReset()` wipes every collected table (R:856-858, 7089-7096). So data never spans addon versions, and the uploader signals "taken" by setting `wlUploaded` in the file; the addon then clears on next login. [code for the reset; the client writing `wlUploaded` is inferred]
- `wlStats` (written at logout, R:972-976, 7121-7139) carries counts, `GetLocale()` and the build number; `wlTime = GetServerTime()` at load and on collect (R:22, 4086); each session opens with a `login` event with the calendar date (R:886-889); `wlRealmList[GetCVar("portal")] = 1` gives the region (R:870-872). Unit names are stored with locale (R:1192), quotes under locale (R:1365). Events carry no timestamp of their own. [code]
- A comment documents the server's merge rule for the collection scans: `""` = not scanned, leave alone; `"-1"` = scanned, none; otherwise replace wholesale (R:919-925). [code]
- Upload: the localisation string says "Don't forget to upload your collected data using the Wowhead Client!" (Localization.lua:38). The addon never transmits anything itself except the in-group cooldown message. [code]

### Privacy

- Character name and realm are the key of `wlEvent` and `wlProfile` (`wlId = "Name^Realm"`, R:875) and are in `wlExportData` (`who=region,realm,name,expansion`, R:4907) with the realm id parsed from the player GUID (R:6643-6651); `wlScans.guid` holds the full player GUID (R:930). `wlProfile[id]` holds faction, race, class, sex, session count (R:877-884). Profile export is skipped below level 11 (R:4912). [code]
- Player name/class are scrubbed from NPC quotes and quest text only. Black-market seller names are stored (R:1019). No guild name found. [code]

### What it misses or gets wrong

- No creature type, family or classification (elite/rare) — no `UnitClassification`/`UnitCreatureType` call in either build (grep). No XP per kill, no respawn timing, no vendor restock timing, no NPC patrol/spawn distinction (player position within interact range stands in for the NPC's; instance coordinates come out 0,0 as in the excerpt). [code]
- Skinning/herb/mining of a corpse depends on mouse-over tooltip + cast target name matching (R:3162-3183); name-based spell lookup (`name:match("^"..spellName)`, R:3134) is locale-safe but prefix-fragile. Objects cast upon are identified by **name** until a loot source GUID supplies the id (R:3816-3819). [code]
- Vendor price is stored after an estimated reverse of reputation discounts, not raw price + standing (R:6714-6733); wrong if the standing was not found in the tooltip. [code/inferred]
- `wlParseItemLink` reads an undefined variable: `bonusContext, numBonus = tonumber(bonusGroup) or 0, …` (R:6440) — `bonusGroup` is never defined, so `bonusContext` is always 0 and `wlItemBonuses[id][context]` is never written. [code]
- `elapsedTime = totalTime or 0` (R:2251) makes every quest timer 0. [code]
- Taint surface, relevant to a controller-first UI: replaces the globals `GetQuestReward`, `ReloadUI`, `ConsoleExec` (R:7039-7046); calls `SetMerchantFilter` + `MerchantFrame_Update()` from addon code; writes a field on `ClassTrainerFrame`; `hooksecurefunc` on `C_Container`/`C_Item`. [code]
- On 12.x: no NPC spells, no kill reputation, no elite-kill currency (CLEU gone), and the retail build's rates exclude empty corpses. [code/inferred]

---

## WoWDB Profiler

Ace3 addon, `Main.lua` 2,764 lines + `Constants.lua` (id maps, blacklists) + `Comments.lua` (user comments for wowdb.com). The opposite design to the Looter: **no event journal; everything is aggregated in place** per NPC / object / item / zone / quest, with an explicit loot-count denominator next to each loot list. The toc lists `## Interface: 120105, 16001` and the three newest commits are titled for "WoW Forever" (2026-11-27/28) — i.e. this addon is being maintained for the 1.60.1 client. [code: WoWDBProfiler.toc:1; git log]

### What survived the 12.0 restrictions (P: vs P11:)

- Removed since 11.0.2 (commit 745eb90, 2026-01-21, "Removed support for TWW and fixed two Midnight bugs", and the Forever commits): `COMBAT_LOG_EVENT_UNFILTERED`, `COMBAT_TEXT_UPDATE`, `UNIT_SPELLCAST_SENT/SUCCEEDED/FAILED*` handlers and, on 2026-11-28, the tables `SPELL_LABELS_BY_NAME`, `FACTION_DATA`, `REP_BUFFS` (278 lines of Constants.lua). [code: P:83-141 event map has none of them; `git diff 6e68b5f HEAD`]
- What those did in `P11:`: NPC spell tallies from CLEU cast/aura events filtered by NPC control flags (P11:1794-1811); `UNIT_DIED` set `killed_npc_id` for 0.1 s (P11:1826-1851) so that the next `COMBAT_TEXT_UPDATE` "FACTION" message was credited as that NPC's reputation reward, divided by known modifiers, discarded entirely under tabard buffs (P11:1907-1978); `UNIT_SPELLCAST_SENT` labelled the next loot as `skinning` / `mining` / `herb_gathering` / `pick_pocket` / `disenchant` / `milling` / `prospecting` / `fishing` / `opening` etc. from the spell name plus mouse-over tooltip (P11:2801-2866). [code]
- Consequence at HEAD: the only labels left are `fishing` (from `IsFishingLoot()`), and what `ExtrapolatedCurrentActionFromLootData` derives from loot-source GUID type: Creature/Vehicle → `drops`, GameObject → `opening`, Item → `contains` (P:1959-2072, labels at P:2029). **Skinning, mining or herbing a corpse now lands in the NPC's `drops`** list and increments its drops count, since the source GUID is a creature. [inferred from P:2029-2046; no remaining code sets any other label]
- Secret guards: `ParseGUID` returns nothing for a secret GUID (P:507-509); `UnitFactionStanding` bails on a secret name and skips secret tooltip lines (P:615-630); max health / max power stored only if not secret (P:1217-1227); chat handlers bail on secret messages (P:1594, 1670, 1712, 1760); tooltip text check (P:1802-1804). [code]

### Events and what each does (HEAD; P: lines)

- `PLAYER_TARGET_CHANGED` → `TargetedNPC()` (P:1186-1236): creature/vehicle GUIDs only, not player-controlled, not while drunk. Stores on `npcs[id]`: `class`, `faction` (tooltip line matching a known reputation), `genders[MALE|FEMALE|…] = true`, `is_pvp`, `reaction = "playerLevel:playerFaction:REACTION"`, and under `encounter_data["TYPE:difficultyId:isDynamic"].stats["level_N"]`: `max_health`, `power = "TYPE:max"` (first value wins). Also fills a name→id map for quotes (P:1234). [code]
- 0.5 s ticker `UpdateTargetLocation` (P:44, 958, 1242-1284): out of combat, target not tap-denied (unless dead), all four `CheckInteractDistance` true → store the player's position under `…stats["level_N"].locations["ZoneName:uiMapId"]["mapLevel:x:y"] = true`, skipped when an existing point is within 5 units on both axes (`COORD_MAX`, P:1240, 1274-1281). The author's own comment at P:1266: "TODO: Fix this. It is broken." [code]
- Coordinates (`CurrentLocationData`, P:317-357) via HereBeDragons `GetPlayerZonePosition`; micro-dungeon positions are translated back to the parent map; `floor(x*1000)` rounded **up to an even number** ("Limit precision to 0.2"), nil if outside 0..1000. Every location is keyed by an instance-difficulty token `"NONE:0:false"` / `"PARTY:2:false"` (P:304-314). [code]
- `LOOT_OPENED` (P:2075-2183): if no action is pending, derive it from the loot sources (above). A per-kind verify function runs (items: find the locked + lootable bag item, P:1834-1857; NPC/object: not fishing loot; zone: must be fishing loot). Then for every slot: `GetLootSlotInfo`, `GetLootSlotType`, `GetLootSourceInfo`, `GetLootSlotLink`; for each (sourceGUID, quantity) pair not already in the session's GUID registry, add to `current_loot.sources[guid][itemId | "money" | "currency:id"]`, using `max(slotQuantity, sourceQuantity)` to work around a stack-count bug (P:2121-2128); slots with nil quantity or nil link are skipped. All GUIDs used are then registered (P:2179-2181). [code]
- NPC update (P:1875-1909): for each source GUID → `npcs[id].encounter_data[difficulty].loot_counts[label] += 1` **once per GUID**, and each `"itemId:qty"` / `"money:copper"` / `"currency:qty:id"` string is appended to `encounter_data[difficulty][label]` (a growing list with repeats). [code]
- Object update (`GenericLootUpdate("objects", difficulty)`, P:662-751): key `"OPENING:<objectId>"`, `[difficulty].opening_count += 1`, list `[difficulty].opening`, plus the object's location. Item update: `items[id].contains_count`, `.contains`. Zone (fishing) update (P:1915-1944): `zones["FISHING:<tooltip text or NONE>"][difficulty].locations["Zone:mapId"]["level:x:y"] = { drops = {…}, fishing_count = n }`; the fishing position is projected 15 yards ahead of the player along `GetPlayerFacing()` (P:404-414, 438-449). [code]
- `SHOW_LOOT_TOAST`, `SPELL_CONFIRMATION_PROMPT`, `BONUS_ROLL_RESULT` (P:1314-1319, 1415-1568, 2618-2668): boss loot delivered by toast is credited to a boss identified by a bonus-roll spell id map (5 s window, counted once per boss); **a bonus roll result stops recording for that boss** because "bonus roll data only pollutes the true drop percentages" (P:1313). Garrison cache and toast-only containers handled by id maps. [code]
- `CHAT_MSG_LOOT` / `CHAT_MSG_CURRENCY` (P:1593-1708) via LibDeformat on `LOOT_ITEM_PUSHED_SELF(_MULTIPLE)` / `CURRENCY_GAINED(_MULTIPLE)`: used for fishing pushes, listed push-loot containers (1.5 s timer after the item use, P:586-592, 811-841), timber, and island expeditions (admittedly flawed: every NPC killed in the island is credited with the end reward, P:842-868, comment "This code is flawed (by design)"). Recording pauses while AH/bank/mail/merchant/trade/guild bank/gossip/mission windows are open (P:1295-1310 and the event map). [code]
- Item use hooks: `hooksecurefunc(C_Container, "UseContainerItem")` and `(C_Item, "UseItemByName")` → `HandleItemUse` (P:544-597, 960-974). [code]
- `MERCHANT_SHOW` / `MERCHANT_UPDATE` → `UpdateMerchantItems` (P:2221-2360): sets the merchant filter to ALL and calls `MerchantFrame_Update()` (restored after); per item `C_MerchantFrame.GetItemInfo`, hidden tooltip `SetMerchantItem` scanned with **English-only** patterns for reputation and quest requirements (`"Requires (.-) %- (.*)"`, P:2207-2209 → `items[id].req_reputation`, `.req_quest`), extended costs from `GetMerchantItemCostInfo/CostItem`. Stored: `npcs[id].sells[itemId] = "numAvailable:stackCount:[price:rating:seasonAmount:(amount:currencyOrItemId)…]"` (P:2350), price de-discounted by standing and guild perk (P:278-301); `can_repair`. Last observation overwrites. [code]
- Service flags set as booleans on the NPC or object under `UnitGUID("npc")` (P:2673-2755): `auctioneer`, `banker`, `battlemaster`, `innkeeper` (gossip option "binder"), `flight_master`, `guild_bank` (object), `transmogrifier`, `void_storage`, `item_upgrade_master` (by `PLAYER_INTERACTION_MANAGER_FRAME_SHOW` frame ids 24/26/53); object locations on `GOSSIP_SHOW`, `MAIL_SHOW`, `ITEM_TEXT_BEGIN` (P:1821-1829, 2187-2196). [code]
- Quests (P:2430-2504): `QUEST_DETAIL` → `quests[id].begin["NPC:123" | "OBJECT:456"] = true`, plus `classes[class] = true`, `races[race] = true` (who was offered it); `QUEST_COMPLETE` → `.end[...]`, `reward_text`; `QUEST_PROGRESS` → `progress_text`; `QUEST_LOG_UPDATE` → `timer`, `can_share` (it selects each quest in the log to read the timer and restores the selection). Text only for English locales, with name/class/race replaced by `<name>`, `<class>`, `<race>` (P:760-778). No objective coordinates. [code]
- `CHAT_MSG_MONSTER_SAY/WHISPER/YELL` → `npcs[id].quotes[EVENT][text] = true`, English locales, known languages, speaker previously targeted (P:1711-1721). [code]
- `PET_BAR_UPDATE` → `mind_control = true` (unreachable now that no spell label is set, P:2363-2375). `BLACK_MARKET_ITEM_UPDATE` → `items[id].black_market = sellerName` (P:1350-1362). Tickers: every 30 s scan bags and equipment for item suffix/bonus ids and max durability (P:1084-1182); every 90 s world quests with location, rewards, end time (P:984-1081). `CHAT_MSG_SYSTEM`: drunk tracking and recipe "discovery" (P:1759-1794). [code]
- Trainers: the whole `TRAINER_SHOW` block is commented out ("This functionality is broken", P:2511-2614). [code]

### SavedVariables

One variable, `WoWDBProfilerData`, an AceDB database (profile "Default"); no compression; compound values are `:`-joined strings. No real saved file was found in the repo or on GitHub, so this is **reconstructed from the code**, not an excerpt of a real file:

```lua
WoWDBProfilerData = {
  version = 19, build_num = <client build>, region = "US",          -- P:916-918
  global = {
    npcs = { [npcId] = {
        class = "WARRIOR", faction = "…", genders = { MALE = true }, is_pvp = true,
        reaction = "60:Alliance:HOSTILE",
        sells = { [itemId] = "-1:1:[2500]" }, can_repair = true, flight_master = true, …,
        quotes = { CHAT_MSG_MONSTER_YELL = { ["…<name>…"] = true } },
        encounter_data = { ["NONE:0:false"] = {
            stats = { level_12 = { max_health = 247, power = "MANA:300",
                                   locations = { ["Elwynn Forest:37"] = { ["0:420:650"] = true } } } },
            drops = { "2589:2", "money:35", "2589:1", … },           -- one string per item per loot, appended
            loot_counts = { drops = 17 },                            -- the denominator
        } } } },
    objects = { ["OPENING:1731"] = { ["NONE:0:false"] = { opening = { "2770:3", … }, opening_count = 9,
                                     locations = { ["Zone:mapId"] = { ["0:x:y"] = true } } } } },
    items   = { [itemId] = { contains = {…}, contains_count = n, durability = 60, suffix_id = …,
                             seen_bonuses = { ["…"] = true }, req_reputation = "Faction:HONORED", comments = {…} } },
    zones   = { ["FISHING:NONE"] = { ["NONE:0:false"] = { locations = { ["Zone:mapId"] = {
                             ["0:x:y"] = { drops = { "6291:1", … }, fishing_count = n } } } } } },
    quests  = { [questId] = { begin = { ["NPC:240"] = true }, ["end"] = {…}, classes = {…}, races = {…},
                              reward_text = "…", progress_text = "…", timer = 0, can_share = true } },
    spells = {}, world_quests = {…}, config = {…},
  },
}
```

### Denominators

- `loot_counts[label]` (NPC) / `<label>_count` (object, item, fishing spot) is incremented once per source GUID per loot window (P:1887-1891, 684-690, 1926-1927). Rate = occurrences of an item in the list ÷ that count, computed off-client. [code/inferred]
- No kill counter and no empty-loot record: a loot window with no usable GUIDs is abandoned ("No GUIDs found in loot. Blank loot window?", P:2018-2021). Never-looted and empty corpses are invisible, so rates are conditional on loot existing. [code/inferred]
- AoE: each source GUID is its own count and gets its own share of each slot; mixed source kinds in one window (NPC + object + item) are rejected outright (P:2064-2068). [code]
- Because results are aggregated on the client, co-occurrence within one loot (which items dropped together) is lost, and one bad observation cannot be removed later. [inferred]

### Dedupe, validation, versioning, privacy, upload

- Dedupe: `loot_guid_registry[label][guid]`, in memory, never expires, lost at reload (P:1949, 2121, 2179-2181) — a corpse re-opened after a `/reload` counts twice. [code/inferred] No cross-player dedupe.
- Wipe on change: if the stored DB version or **build number** is lower than the current one, every data table is emptied (P:906-910); world quests are wiped on region change (P:912-914). Data in a file is therefore always from one client build, stamped with it. [code]
- English locales only for text (`ALLOWED_LOCALES`, P:76-81); ids are collected in all locales. [code]
- Hard-coded blacklists: items never recorded as loot (`BLACKLISTED_ITEMS`, Constants.lua:20), island reward exclusions, container id lists (Constants.lua:633). [code]
- Privacy: no character, realm or guild name is written by Main.lua's collectors (the AceDB `char` section is fetched at P:897 and never used). Player name/class/race are scrubbed from quotes and quest text. Black-market seller names and free-text user comments (Comments.lua:621-622) are stored. [code]
- Upload: nothing in the addon transmits. The toc says "WoW datamining tool" and the Curse project id is 43270 (WoWDBProfiler.toc); the saved file was historically picked up by the Curse client for wowdb.com. [inferred / not verified]

### What it misses or gets wrong (HEAD)

- Skinning/herb/mining/pick-pocket loot merged into `drops` (above). No NPC spells, no reputation per kill, no trainers. [code/inferred]
- `(not current_action.spell_label == "DISENCHANT") and …` (P:1852): `not` binds first, so the expression is always false and the item verification never fails; it then sets `current_action.identifier = locked_item_id` unconditionally (P:1855). [code]
- `C_Container.GetContainerItemInfo` is read as multiple return values (`local _, _, _, _, _, is_lootable = …`, P:566; `is_locked … is_lootable`, P:1843). On the 10.x+ API it returns one table, so `is_lootable`/`is_locked` are always nil: ordinary lootable containers are no longer detected by item use, and the locked-item search finds nothing, leaving the item identifier nil, for which `DBEntry` returns nothing. Window-opened item containers therefore appear not to be recorded at all unless listed in `CONTAINER_ITEM_ID_LIST`. [inferred from the code; not run]
- `GROUP_ROSTER_UPDATE` indexes a table by `UnitGUID("raidN")` with no secret check (P:1399) while the pet code beside it has one (P:1366-1385). [code]
- `GOSSIP_SHOW` looks for the string "binder" in `C_GossipInfo.GetOptions()` treated as a flat list (P:2708-2716); that API returns a list of tables, so `innkeeper` is likely never set. [inferred]
- NPC position = player position within interact range; rounding to even thousandths; the location writer is flagged broken by its author (P:1266). Vendor stock: last value seen, no restock timing. No creature type/classification, no XP. [code]
- Same taint surface as the Looter for merchants (`SetMerchantFilter`, `MerchantFrame_Update()` from addon code, P:2239-2241, 2357-2358) and `C_QuestLog.SetSelectedQuest` on every quest-log change (P:2479-2496). [code]

---

> The three sections below were read by a sub-agent under the same read-only rules; I spot-checked its central claims against the files (MobInfo2 `loots`/`emptyLoots`/`skinCount` counters and the corpse ring, LootCollector's message id, sender check and deletion votes, the pfQuest-turtle commit message) and they hold. Line numbers in these sections were not all re-verified by me.

## MobInfo2-Classic

Source: https://github.com/delflein/MobInfo2-Classic, commit ae96ba8 (2019-10-01), TOC version 11302.04. Local: `MobInfo2-Classic\repo\`. `MobInfo2.lua` is abbreviated M, `MI2_Events.lua` E, `MI2_Health.lua` H, `MI2_Slash.lua` S. A personal recorder (kills, loot, XP, health per mob), shared only by handing over the save file.

**Events and APIs**
- All events go through one frame and a handler table; each entry is flagged `always`, `basic`, `char` or `items`, and is registered only if the matching save option is on [code E:695-710, E:752-778].
- `LOOT_OPENED`: reads `GetNumLootItems()`. It rejects the window if there is no target and items are present, if the target is not dead (`UnitIsDead("target")`), or if `MI2_IsNonMobLoot` is set [code E:121-134]. Then it runs the corpse-reopen check and `MI2_RecordAllLootItems` [code E:146-162].
- Per slot it calls `GetLootSlotType`, `GetLootSlotInfo` and `GetLootSlotLink` [code M:1692-1696, M:1653]. `GetLootSourceInfo` is never called [code: grep, no hit].
- Money is parsed from the slot's localized text ("1 Gold 3 Silver") by `MI2_LootName2Copper` [code M:1508-1532, M:1707-1709].
- `LOOT_CLOSED` only clears a flag; its empty-loot recording is commented out as "randomly causing double loot count" [code E:185-193].
- `PLAYER_TARGET_CHANGED`: flushes the previous target's health, DPS and resists, then builds the key `name..":"..level` from `UnitName`/`UnitLevel` and records location and type [code E:259-293].
- `UPDATE_MOUSEOVER_UNIT` (tooltip frame): also records location and type for hovered mobs [code Frames/MI2_Tooltip.xml:234-236; MI2_Tooltip.lua:494-503].
- `CHAT_MSG_COMBAT_XP_GAIN`: matched against a pattern built from `COMBATLOG_XPGAIN_FIRSTPERSON`, giving mob name and XP, then `MI2_RecordKill` [code E:610-616, E:783, E:800-808].
- `COMBAT_LOG_EVENT_UNFILTERED`: dispatches on the sub-event taken from the event's varargs to `UNIT_DIED`, which records a kill by `dstName` [code E:592-599, E:730-739]. `CombatLogGetCurrentEventInfo` is never called [code: grep]. On any client where CLEU carries no payload, the sub-event is nil and no-XP kills are never counted [inferred].
- `UNIT_COMBAT`: damage on "target" feeds the health estimator; non-crit damage on "player" updates the mob's min/max damage [code E:203-213, M:1293-1303].
- `UNIT_HEALTH`: `UnitHealth("target")` and `UnitHealthMax("target")` feed the estimator [code E:229-233, H:431-460].
- `UNIT_SPELLCAST_SUCCEEDED`: if the player's spell ID is in a hardcoded skinning/herbalism/mining table, sets `MI2_TradeskillUsed` [code E:429-448, E:457-466].
- `CHAT_MSG_MONSTER_EMOTE`: a "runs away" match sets `lowHpAction` [code E:624-629]. `ZONE_CHANGED_NEW_AREA`/`ZONE_CHANGED_INDOORS`: `GetZoneText()` [code E:639-641].
- `UnitClassification` gives mob type [code M:303-314]. `UnitGUID` is used only as the corpse identity [code M:1870]; the GUID is never parsed for an NPC ID.
- The chat-damage handlers (`CHAT_MSG_COMBAT_SELF_HITS` etc.) are commented out of the table [code E:772-776]. They are the only callers of `MI2_RecordHit`, so `FightStartTime` is never set and DPS and resist data are never written in this version [inferred from E:270-272, M:1331-1339].

**What is recorded** (SavedVariables: `MobInfoDB`, `MobHealthDB`, `MobHealthPlayerDB`, `MI2_ItemNameTable`, `MI2_CharTable`, `MI2_ZoneTable`, `MobInfoConfig`) [code MobInfo2-Classic.toc:9]

Each mob is one table of slash-delimited strings, keyed `"Name:Level"`, as built in code (reconstructed, not a real file):
```lua
MobInfoDB["Forest Lurker:10"] = {
  bi = "loots/emptyLoots/copper/itemValue/clothCount/0/mobType/skinCount",  -- M:590-597
  qi = "r1/r2/r3/r4/r5",             -- item counts per quality, M:602-606
  il = "2589:14/4306/769:3",         -- itemID[:amount] joined by "/", M:674-687
  ml = "x1/y1/x2/y2//zoneId",        -- bounding box, integer map percent, M:626-630
  re = "ar,arHits/fi,fiHits/...",    -- resists, M:709-715
  c1 = "kills/minDmg/maxDmg/dps/xp", -- per character, key from MI2_CharTable, M:649-655
}
MobInfoDB["DatabaseVersion:0"] = { ver = 9, loc = <GetLocale()>, sv = 2 }  -- M:836, M:1041
MobHealthDB["Forest Lurker:10"] = "pts/pct"       -- H:148-162
MI2_ItemNameTable[itemID] = "Item Name/quality+1" -- M:1726
MI2_CharTable["Realm:Char"] = "c1"                -- M:809-815
MI2_ZoneTable[201] = "Zone Name"                  -- M:1122-1125
```
- `mobType` is 1 normal, 2 rare, 3 boss, 4 elite, 6 rare-elite, plus `lowHpAction*10` [code M:303-314, M:580-583].
- Health `pct` encodes confidence: 50 is estimated, 100 was observed from full health, 200 is a real `UnitHealthMax` value (Beast Lore) [code H:129-136, H:148-160, H:437-440].
- The health estimate is cumulative `UNIT_COMBAT` damage divided by percent lost, with a vote among samples [code H:359-405]. It is averaged with the stored value unless the new one is higher quality [code H:323-333].
- Location is the player's position, not the mob's: `C_Map.GetBestMapForUnit("player")` and `GetPlayerMapPosition`, floored to whole percent and merged into a min/max box per zone [code M:1214-1221, M:1193-1196]. Zones are private IDs (200+n) mapped to localized zone names [code M:1109-1128].
- No timestamps anywhere; no NPC ID; no game build. `GetBuildInfo()` is read into an unused local [code M:65].

**Denominators**
- `loots` increments once per accepted `LOOT_OPENED`; `emptyLoots` increments when `GetNumLootItems() < 1` [code M:1796-1799]. An unlootable corpse (no window) is invisible, so "killed and dropped nothing" is only in `kills` minus `loots`, and `kills` is per character while `loots` is global [inferred].
- Corpse dedupe: a ring of the last 10 `UnitGUID("target")` values [code M:1841-1856, M:1867-1887]. A reopen is ignored unless a gathering spell just succeeded; then the items are recorded and `skinCount` increments instead of `loots` [code E:146-158, M:1792-1793].
- Without a target the code falls back to `MI2_LastTargetIdx`, the GUID is nil and there is no dedupe [code E:122, M:1870-1884].
- AoE loot: the whole window is attributed to the one targeted mob key; there is no per-source split [inferred from M:1778-1789].
- Group loot: only what your own loot window shows is counted; nothing handles rolls or master loot [no code present].
- Kills by others: the XP message counts once per target (`mobData.killed`, reset on target change) [code M:1278-1281, E:292]. The `UNIT_DIED` path would count any nearby death whose name matches the target or cache [code M:1258-1269].
- Displayed rate is `ceil(amount / loots * 100)`, or `/skinCount` for skinning items [code M:1947-1953]. `amount` is summed stack quantity, so stacks exceed 100% [code M:1725].

**Storage and export**
- No compression; delimited strings decoded with `string.find` patterns and a 30-entry decode cache [code M:59, M:330-345].
- Data leaves only by file. The user renames their SavedVariables file to `MI2_Import.lua` and hands it over [reported by ReadMe.txt:113-151].
- That file defines the globals before `VARIABLES_LOADED`; `MI2_PrepareForImport` snapshots them [code E:815-818, M:1050-1100].
- Import merges by summing counters (`MI2_AddTwoMobs`) or adds only unknown mobs (`ImportOnlyNew`, default 1) [code S:391-405, M:1386-1461, M:219].
- No network code: no `SendAddonMessage`, no `SendChatMessage` [code: grep].

**Dedupe, validation, versioning, privacy**
- Import gates: DB version must be 7 to 9 and locale must equal the client's [code M:1056-1066].
- A signature of counts (`mobs_health_items_levelSum_nameLenSum`) is stored so the same file is not imported twice [code M:1078, S:425, MI2_Config.lua:309].
- Load-time cleanup drops keys without a name or level [code M:1023-1027]. Health import prefers the higher-confidence value [code S:370-375].
- No plausibility checks on counts; summing imports double-counts overlapping sources [inferred].
- Privacy: `MI2_CharTable` holds "Realm:Character" in clear [code M:810]. Import strips the per-character fields [code S:392], but the handed-over file still contains the names [inferred]. No guild data.

### Ideas worth copying
- Separate counters for looted, looted-empty and skinned, with the rate denominator chosen per source type [M:1792-1799, M:1947-1950].
- A confidence tier stored with each health value, and a merge rule that never lets a lower tier overwrite a higher one [H:323-333, S:370-375].
- A locale and schema stamp in the data, with imports refused on mismatch [M:1056-1066].
- Events registered only for the categories the user records [E:695-710].
- A small ring of recently looted corpse GUIDs as the double-count guard [M:1841-1887].

### Gaps
- Identity is the localized name plus level: no NPC ID, collisions between same-named mobs, and data unusable across locales.
- The item ID parse works by accident: `string.find` returns start and end first, so the variable named `gemID1` holds the item ID [code M:1655-1666].
- `miClamContents` has string keys but is looked up with a number, so the clam guard never fires [code M:67-76, M:1716].
- At the default `ItemsQuality=2`, grey items are skipped, and the quality counters sit inside the same `if`, so `r1` never increments [code M:218, M:1723, M:1747-1757].
- Name matching in `MI2_RecordKill` uses the creature name as a Lua pattern substring [code M:1260-1265]; "Wolf" matches "Dire Wolf:20", and names with `-` or `.` misbehave.
- XP stored is the last value seen [code M:1276]; no rested or group normalization exists in the code.
- Skinning a corpse you never opened is counted as a normal loot [inferred from E:146-162].
- `LOOT_OPENED` trusts the current target; a loot window from a chest or fishing while a dead mob is targeted is attributed to that mob, since the non-mob detector `CHAT_MSG_SPELL_SELF_BUFF` is commented out [code E:769].
- On a retail 11.x/12.0 API [inferred, not tested]: arithmetic on `UNIT_COMBAT` damage and `UnitHealth` breaks if those are secret values; the CLEU path is already dead; `GameTooltip:SetScript("OnTooltipSetItem")` [E:111-112] no longer exists; the item-link regex expects the old field count.

## LootCollector

Source: https://github.com/Ashi-Ryu/LootCollector, commit 73869d1 (2026-07-13), "beta 0.8.8r", Interface 30300 (Ascension private server, 3.3.5 API). Local: `LootCollector\repo\`. Paths are relative to `LootCollector/`; `Modules/` is omitted for module files (Core, Comm, Detect, Constants and so on). The one addon in this group that shares **player to player in game**, with no server of its own.

It records where two item families are found (Worldforged items and Mystic Scrolls) plus two vendor types. It records presence and position only: no kills, no rates, no denominators [code, across Detect.lua and Core.lua].

**Events and APIs (Detect.lua)**
- `LOOT_OPENED`: snapshots time, `GetPlayerMapPosition("player")`, `SetMapToCurrentZone()` and `GetCurrentMapAreaID()` into a loot context [code Detect:322-345]. It never reads loot slots (`GetNumLootItems` and `GetLootSlotInfo` are not used) [code: grep].
- `CHAT_MSG_LOOT` is the trigger: the item link is regex-matched from the message; "X receives loot:" from anyone else is ignored [code Detect:451-465].
- Source is classified from recent UI context, in priority order: mail, trade, bank, guild bank, quest, achievement, crafting, mystic altar, buyback, vendor, world loot, gossip, emote, else "direct" [code Detect:406-430].
- That context comes from these events: `MAIL_SHOW`/`MAIL_CLOSED`, `TRADE_*`, `TRADE_SKILL_*`, `CRAFT_*`, `BANK_FRAME_*`, `GUILDBANKFRAME_*`, `QUEST_COMPLETE`/`QUEST_FINISHED`/`QUEST_TURNED_IN`, `CHAT_MSG_SYSTEM` (" completed."), `ACHIEVEMENT_EARNED`, `MERCHANT_*`, `GOSSIP_*` [code Detect:361-393]. It also post-hooks `TakeInboxItem`, `DoEmote` and `BuybackItem` with `hooksecurefunc` [code Detect:399-403].
- Denied sources are dropped; world loot must fall within 20 s of `LOOT_OPENED` and uses the snapshot position [code Detect:45, 479-495].
- Qualification is by tooltip scan: a hidden `GameTooltip:SetHyperlink(link)`, lines 2 to 5 searched for "worldforged" [code Detect:67-97]. Mystic Scrolls are matched by item name [code Detect:177-188]. Uncached items are retried after 1 s [code Detect:524-538]. The same link within 1 s is throttled [code Detect:545-551].
- `GOSSIP_SHOW`, `MERCHANT_SHOW`, `MERCHANT_UPDATE`: `UnitGUID("npc")` with a 10 s debounce; the NPC subtitle is read from tooltip line 2; `GetMerchantItemInfo`, `GetMerchantItemLink` and `GetMerchantItemCostItem` give the full vendor inventory [code Detect:99-158, 245-320].
- `UI_INFO_MESSAGE`, `RECOVERY_RESULT`, `PURCHASE_CUSTOM_STORE_ITEM_RESULT`: retroactively delete a discovery made in the previous 2.5 s (item recovery or store purchase) [code Detect:205-238].
- `BAG_UPDATE`: a bag-diff fallback that never runs. It compares `time()` against a deadline set from `GetTime()+9` [code Detect:349, 672-677]; epoch time always exceeds it [inferred].
- Comm: `CHAT_MSG_CHANNEL`, `CHAT_MSG_CHANNEL_NOTICE`, AceComm prefix `BBLC25AM` [code Comm:2722, 2743-2744]. DBSync: AceComm prefix `LCDB1` [code DBSync:6, 897].
- Auto-pause on `ZONE_CHANGED_NEW_AREA`, `RAID_ROSTER_UPDATE`, `PARTY_MEMBERS_CHANGED` (raid group, raid instance, battleground) [code LootCollector.lua:1482-1503, 1633-1635].

**Schema** (SavedVariable `LootCollectorDB_Asc`, AceDB; per-realm bucket `global.realms[realm].discoveries[guid]`) [code LootCollector.toc:9; LootCollector.lua:449-460]

A record as built for a local find [code Core:2772-2781]:
```lua
rec = { g = guid, c = c, z = z, iz = iz, i = itemID, il = coloredLink,
        xy = { x = x, y = y },          -- map fraction 0..1, rounded to 4 dp
        fp = finderName, o = finderName, -- finder / originator (character names)
        t0 = t0, ls = t0, s = "UNCONFIRMED", st = t0, cl = cl,
        q = quality, dt = dt, it = it, ist = ist, src = src_numeric,
        fp_votes = { [finderName] = { score = 1, t0 = t0 } }, s_flag = s_flag }
rec.mid = L:ComputeCanonicalDiscoveryMid(rec)
```
- `guid` is `"c-z-iz-itemID-x.xxxx-y.yyyy"` [code LootCollector.lua:347-351].
- `dt` is 1 Worldforged, 2 Mystic Scroll, 3 vendor; `src` is 0 world loot, 1 gossip, 2 emote, 3 direct [code Constants:49-70].
- `it`/`ist` are numeric item type and subtype mapped from localized names in seven languages [code Constants:99-207].
- Network records add `mc` (merge count), `adc` (deletion votes), `ack_votes`, and the re-announce fields `ac`/`at`/`nd` [code Core:3409-3433, 4100-4116; Reinforce:24-47].
- Vendors live in `blackmarketVendors[guid]` with `vendorName`, `vendorType` and the full `vendorItems` list, under synthetic negative item IDs (`-(400000+mapID)`) [code Core:2656-2691].
- `db.char.looted[guid] = time()` marks what this character has looted [code Core:2828-2830]. `global.deletedCache[mid]` holds tombstones [code Core:3817-3827]; `global.aoeTombstones` holds admin area bans [code Core:4211]. `profile.invalidSenders[name]` holds strike records that include other players' names [code Comm:197-269].

**Dedupe and merge**
- Exact guid first; else, for Worldforged, any record of the same item (or the same item name) in the same zone; for others, the same item within a cluster radius of 100 yd (Worldforged), 200 yd (scrolls) or 20 yd (vendors) [code Constants:29-31; Core:483-586, 2760-2768].
- On merge: `ls` becomes the max; position moves 20% toward the new sample if they are more than 0.5 yd apart [code Core:2796-2807, 3470-3484]; the finder's vote score increments, and the highest score (ties to the earliest `t0`) becomes `fp` [code Core:2910-2933].
- The database is capped at 10,000 records; the oldest non-confirmed one is evicted [code Core:3438-3441, 741-779].

**Wire protocol** (the public path is a hidden custom chat channel, `BBLC25C` [code Constants:47])
- Local finds are buffered 6 s per `c-z-item`, then sent as `DISC` [code Core:15, 2852-2885, 2890-2903].
- The payload table is `{v=5, op, c, z, iz, i, x, y, t, q, s, av, dt, it, ist, cl, src, fp, mid, seq}` [code Comm:798-820].
- Encoding is AceSerializer, then LibDeflate level 9, then `EncodeForPrint`, framed as `LC1:<OP>:<mid>:<blob>` [code Comm:1055-1088, 1113]. Longer messages split at 250 bytes into `LC1:M1|M2|M3:<OP>:<mid>:<chunk>` [code Comm:1106-1132]. A legacy colon-separated plain form is still parsed [code Comm:1669-1752]. A chat filter hides lines matching `^LC[1-5]:` [code Comm:18-36].
- `mid` is FNV-1a 32-bit, in hex, of `"5|DISC|c|z|iz|item|x|y|0"` [code Core:285-317, 462-470]. It is a content ID (the timestamp is not in it), not a signature. Nothing is signed.
- Ops: `DISC` (new find), `CONF` (re-announce), `ACK` (act `DET` means "gone"; `VER`/`SPM`/`DUP` are legal but ignored [code Moderation:94-97]), `CORR`, `SHOW` (whispered "show on your map", needs a popup accept [code Comm:2592-2620; LootCollector.lua:95-115]), `GFIX` and `ADCM` (admin).
- `DISC` and `CONF` are queued only for the public channel, and only when `publicChannelEnabled` is on; it defaults to false [code Comm:630-634, 1239; LootCollector.lua:228]. `ACK` and `CORR` also go over AceComm to RAID, PARTY or GUILD [code Comm:571-575, 1047-1050, 1375].
- Bulk sync (`LCDB1`): `S:sid:total`, `D:sid:seq:<name table>:<records of at least 15 numeric fields>`, `E:sid:packets` [code DBSync:172-252]. The receiver must accept a popup [code DBSync:782]. Maximum 50,000 records [code DBSync:19, 796]. `D` packets are not checked against the sender that opened the session [code DBSync:786-816].
- Import/export string: `!LC1!` plus Deflate(AceSerializer) of `{meta={v, addon, ts, realm, counts}, discoveries, blackmarketVendors, overlays, tombstones, ...}` [code ImportExport:218-383]. A starter database ships in the same format as a companion addon [code ../LootCollector_StarterDB/db.lua:3-7].
- Versioning: `v=5`; `av` is the sender's self-reported addon version, and messages below `MIN_COMPATIBLE_VERSION` "0.8.4" are dropped [code Constants:4-6; Comm:2053-2062, 2176]. No game build or locale is on the wire.

**Rate limits**
- Outgoing: one `DISC` or `CONF` per sharing interval, which scales from 120 s to 3600 s with observed channel messages per minute; the queue holds 10 and `DISC` displaces `CONF` [code Comm:604-616, 645-664, 1567-1578]. A token bucket of 9 per 60 s [code Comm:150-151, 1412-1435]; at least 3.5 s between chat sends [code Comm:146, 1142]. Nothing is sent while AFK, except admin ops [code Comm:1104, 1581-1586]. No sending below level 10 [code Constants:385-388].
- Incoming: raw buffer of 120 [code Comm:9, 1982]; 3 ms per tick, 1 ms in combat [code Comm:182, 2031]; six discoveries applied per 0.2 s, two in combat [code Comm:178-180]. Per sender: 20 routed messages per minute [code Comm:2633-2648]; the same mid more than 3 times (`DISC`/`CONF`) or 6 times (`ACK`) within 5 minutes is a strike [code Comm:2473-2497, 496-499]. Duplicate suppression: 8 s per sender, op and mid [code Comm:465-488]; 900 s per mid and op [code Constants:36; Comm:535-560]. Multipart spools: 3 per sender, 50 total, 25 chunks, 36 s lifetime [code Comm:2064-2066, 524]. The client leaves the channel for 5 minutes above 5,000 messages per minute [code Comm:1545-1551].

**Accept and reject**
- Structure: required fields; continent 0 to 4; zone 0 to 9999 and consistent with its continent; x and y in [0,1] [code Comm:1770-1836].
- Identity: for a non-anonymous `DISC`, `fp` must equal the chat sender; an anonymous one must carry an empty `fp` [code Comm:1867-1880]. The sender name comes from the chat event, so the game server vouches for it [inferred].
- Strikes: 3 invalid messages give a session ignore, 7 a permanent block-list entry [code Comm:272-289]. There are also a user block list and white list, and a global admin ban list (`aBL`) [code Comm:399-422].
- Content: zone must exist in the bundled zone list [code Core:3681-3685]; forbidden zones (cities) are rejected [code Constants:79-97; Core:3660]; the item must become cached on the client, with retries at 5 to 25 s and again 5 s later, else it is dropped [code Core:3699-3716]; `t0` older than 120 days is dropped [code Core:3734]; name ignore lists [code Comm:2678-2691]; admin area tombstones and vendor dead zones [code Core:3666-3674].
- Peers do not re-check that the item is really Worldforged: `AddDiscovery` contains no tooltip check; type is guessed from the name [code Core:3629-3642].

**Confirmation, reinforcement, decay, deletion**
- A record starts `UNCONFIRMED`. Any single `CONF` whose timestamp is newer than the record's `st` sets `CONFIRMED`, and a record first learned from a `CONF` is born `CONFIRMED` [code Core:3385-3391, 3423, 3504-3508].
- The 7-confirmation threshold in `Reinforce:HandleConfirmation` is unreachable: `LOOTCOLLECTOR_CONFIRMATION_RECEIVED` is registered but never sent [code Reinforce:6, 50-82, 325; grep].
- `mc` increases by 1 to 3 per message, capped at 1000 [code Core:3522-3530]; it gates nothing in the code read.
- Reinforcement: the originator re-broadcasts its own records as `CONF` at 15 min, 30 min, 1 h, 3 h, 5 h, 8 h, 12 h, 1 d, 2 d, 5 d and 7 d [code Reinforce:4, 24-34]. Other clients take over after a 3 h grace [code Constants:35; Reinforce:115-129]. The scan runs every 60 s and enqueues at most 10 [code Reinforce:15-19].
- Decay: the only effect is deletion when `now - ls` reaches 120 days. `FADING` and `STALE` are declared, but the scan never sets them [code Decay:4, 92-100]. It runs 5 s after login and every 6 h [code Decay:5, 191-198].
- Deletion: "Report as gone" sends `ACK`/`DET` with the mid and writes a local tombstone, lasting 90 days or an explicit expiry [code Core:3831-3865, 3112-3133]. A tombstone blocks `CONF` and `SHOW`, and blocks `DISC` unless its `t0` is newer [code Core:3148-3168]; it answers repeats with an `ACK` at most every 300 s [code Core:3095-3107] and re-announces at 1 h, 8 h, 16 h and 30 h [code Constants:43; Reinforce:166-183]. Receivers count one vote per sender name per record and delete at 7 [code Constants:42; Core:4100-4127]. Duplicate `ACK`s above 4 per minute or 21 per month give a permanent block [code Moderation:7-8, 44-85].

**Moderation and anti-spoofing: actual strength**
- Admin identity ("AU") is XXH32 of sender name, the realm's first word and a salt, compared with four hashes stored byte-shifted in source, plus a check that the last three characters' ASCII codes sum to 321 [code Comm:38-54, 94-103, 2429-2455].
- Admins can send `GFIX` (remote move, delete, tombstone and area-ban operations, types 1 to 10) [code Core:4141-4235]; send `ADCM` (network-wide ban or whitelist of a name, and a version kill switch that disables sharing) [code Comm:2316-2419]; cast finder votes worth 1000 and deletion votes worth 10 [code Core:3432, 3488, 4109]; bypass rate limits and blacklists [code Comm:2473, 2548, 2643].
- That check is a 32-bit hash with everything needed to brute-force it in the client source; any character whose name collides gets full remote control of every client's database [inferred].
- Name blacklists are salted XXH32 hashes in source (`rHASH`, `cHASH`, `iHASH`) [code Constants:492-516]. A client whose own name is on `rHASH` silently neither sends nor receives [code Core:978-1027; Comm:1190, 2559]. Evasion is a new character [inferred].
- Poisoning: positions are unverifiable; one account can create a pin, and one `CONF` confirms it. Seven character names delete any record. `av` is self-declared. The bulk-sync and import paths pass an `fp` the sender supplies [code DBSync:296; ImportExport:429] [inferred as a bypass of the sender check].
- Real protection is: server-vouched sender names, structural checks, the item-must-exist check, per-sender throttles, user block lists, and admin clean-up after the fact [inferred].

**Privacy**
- The character name is stored and broadcast as finder unless `sharing.anonymous` is set; it defaults to false, and sharing is enabled by default [code LootCollector.lua:217-219; Comm:447-458, 790-796].
- The realm name is in export metadata and is the storage bucket key [code ImportExport:330; LootCollector.lua:453-457]. No guild names. Other players' names persist in `fp_votes`, `ack_votes`, `invalidSenders` and the block lists.

### Ideas worth copying
- Source classification from UI context, with a deny list; this is what keeps mail, trade, quest and vendor items out of "found in the world" [Detect:406-430, 479-484].
- Position snapshot at `LOOT_OPENED`, not at the chat message [Detect:322-345, 493-495].
- Retroactive retraction when a later event shows the item came from elsewhere [Detect:205-238].
- A content-derived message ID used for dedupe, tombstones and deletion votes [Core:462-470].
- Tombstones that answer re-announcements, so deletions outlive stale peers [Core:3095-3168].
- Traffic-adaptive send interval, token bucket, per-sender ingress limits and time-budgeted processing [Comm:604-616, 1412-1435, 2026-2051].
- Realm-scoped storage buckets [LootCollector.lua:449-460]. Numeric type codes on the wire so locales interoperate [Constants:99-207].

### Gaps
- No denominators at all: it cannot say how often something drops, only that someone got it there once.
- No message authentication; admin authority is an obfuscated 32-bit name hash; one `CONF` confirms.
- Dead code: the bag fallback, the confirmation threshold, the fading and stale states.
- Tooltip matching is on English literals ("worldforged", "Mystic Scroll:", " completed.") [code Detect:90, 165, 187, 353].
- The local-vendor branch sets `recordToBroadcast` and returns without any Comm call [code Core:2677-2721].
- On a retail 11.x/12.0 API [inferred, not tested]: `GetPlayerMapPosition("player")` returning x and y, `SetMapToCurrentZone`, `GetCurrentMapAreaID`, `GetContainerItemLink`, `GetMerchantItemCostItem` and tooltip font-string scraping are 3.3.5 forms; the whole public path is `SendChatMessage` on a custom channel.

## pfQuest-turtle (ryanmr82 fork)

Source: https://github.com/ryanmr82/pfQuest-turtle, commit 347abbf (2026-11-12), a single-commit clone. Local: `pfQuest-turtle-captures\repo\`. Picked because its description says "auto-built from crowdsourced captures".

**There is no in-game collector and no merge pipeline in this repository.** It contains generated database files, the stock loader, and one upstream developer script. Kept short for that reason.

- `README.md` is the upstream pfQuest-turtle text. It says nothing about captures; it says the data "is not manually added, but depends on the Turtle-WoW team to release their database to a trusted person" [reported by README.md:4].
- `toolbox/load.lua` is the upstream offline diff script: it loads two pfQuest checkouts with `dofile`, subtracts tables, writes `"_"` for removed keys, and serializes `db/*-turtle.lua` [code toolbox/load.lua:112-134, 201-207, 230-236, 246-286]. It reads no SavedVariables and no captures.
- In-game code is `patchtable.lua` and `overwrites.lua` only: it applies the diff tables to pfQuest's database at load [code patchtable.lua:7-37], asks the server for quest status over a `TWQUEST` addon message [code patchtable.lua:125-138], and registers no loot, unit, object or position events [code: grep].
- What the repo shows about the external pipeline: the commit message reads "data(moonwhisper): auto-build from zonedata export 2026-11-12T17:01:07Z (+0 mobs, +3 objects, +9 coords, +11 item links, +0 quest givers, +0 quest turn-ins, +3 objectives)" [code: git log], so a tool outside the repo turns a "zonedata export" into database edits and reports counts per category. Merged data sits in appended, comment-tagged blocks [code db/items-turtle.lua:367479, 367657, 367691; db/objects-turtle.lua:121322, 121493] in pfQuest's shape: unit coordinates `{x, y, zone, respawn}` and item sources `["U"] = {[unitID] = percent}`, `["O"] = {[objectID] = percent}` [code db/units-turtle.lua:3-5; db/items-turtle.lua:367480-367489]. The percentages in those blocks are round figures (30, 100, 8, 85); whether they are measured rates could not be determined. Inline comments name an external script (`patch_units_turtle_v3.py`), a syntax break it caused, backups, per-change rollback notes, and a coordinate transform checked against three known NPCs [code db/units-turtle.lua:113331, 113382-113392].
- How captures are made in game, validated, deduplicated or attributed is not in this repo; the collector addon and the Python tooling are elsewhere and were not found.

### Ideas worth copying
- Ship crowd data as a diff over a base database, with a tombstone marker for removals [toolbox/load.lua:112-134; patchtable.lua:7-15], and a hand-maintained overwrites file kept apart from generated data [overwrites.lua:1-4].
- Commit messages that state the delta per category; every merged block tagged with origin and date.

### Gaps
- No provenance per row (who, when, how many observations), no confidence, no build or locale stamp in the data files.
- The pipeline edits generated Lua as text and has corrupted it once, by its own comment [code db/units-turtle.lua:113331].
- Nothing here can be reused as a collector design; only the output format and the diff-and-overwrite layout carry over.

---

## Group summary

### The two designs, side by side

| | Wowhead Looter | WoWDB Profiler | MobInfo2 | LootCollector |
|---|---|---|---|---|
| Unit of record | one journal entry per loot / quest event; aggregates for NPCs, objects, vendors | aggregates only (list of drops + a count) | aggregates only (delimited strings) | one record per (item, place) |
| Identity of source | NPC / object / item id from GUID | same | localized name + level | item id + coordinates |
| Loot source found by | spell-cast tracker, else target, else `GetLootSourceInfo` | `GetLootSourceInfo` GUID type (HEAD) | current target | UI context at `CHAT_MSG_LOOT` |
| Denominator | count of loot events (server side) | `loot_counts` / `*_count` beside each list | `loots`, `emptyLoots`, `skinCount`, per-character `kills` | none |
| Empty loot | Classic build only (`"empty^0"`) | no | yes (`emptyLoots`) | n/a |
| Unlooted kills | no | no | yes, via XP message / `UNIT_DIED` | n/a |
| AoE split per corpse | yes | yes | no | n/a |
| Leaves the client by | desktop uploader reading the save file | save file (uploader not verified) | hand-carried file | in-game channel, peer to peer |
| Works with 12.0 secrets | yes, explicitly maintained | yes, maintained, incl. Interface 16001 | no | no (3.3.5) |

### Ideas worth copying

1. **Take the loot source from `GetLootSourceInfo(slot)`, not from the target.** It returns (GUID, quantity) pairs per slot, gives the NPC/object/item id by GUID parsing, splits AoE loot per corpse for free, and is what the Looter falls back to exactly where target identity is secret (R:1093-1114, 3620-3646; P:1959-2072, 2113-2177). Both maintained collectors guard each GUID with `issecretvalue` before parsing (R:1102, 3769; P:507).
2. **Label the action from the player's own cast, then confirm at `LOOT_OPENED`.** SENT → SUCCEEDED → loot window within 1 s + latency is what separates skinning / mining / herbing / pick-pocketing / disenchanting / opening from kill loot (R:3101-3124, 3144-3340, 3581-3618). The Profiler at HEAD shows the cost of losing it: gathering loot from a corpse falls into `drops`.
3. **Record empty loots explicitly** and keep separate counts per source type (Classic Looter C:2588-2590; MobInfo2 M:1792-1799). The retail Looter and the Profiler both dropped or never had this, and their rates are conditional on "something dropped".
4. **Keep a journal, not only aggregates, if a server will aggregate.** The Looter's per-event records keep which items dropped together, let the server reject a bad session or contributor after the fact, and let rates be recomputed under a new rule; the Profiler's in-place lists cannot be un-mixed. Cost, measured on a real file: 4.45 MB for 3,625 loot events + 2,762 NPCs + 1,364 quest events (`SV:` `wlStats`).
5. **Dedupe by `action^GUID` with an expiry** (5 min, R:3575-3579, 3688-3701), not by GUID alone: the same corpse is legitimately looted and then skinned. The Profiler keys its registry by loot label for the same reason (P:2109, 2121) but never expires it and loses it at reload.
6. **Latency gates.** Refuse to attribute when latency is high (300 ms) and widen every timing window by the current latency (R:51, 3560, 6770-6772).
7. **Suspend attribution while a service window is open** (merchant, bank, mail, trade, guild bank, gossip) and after any tracker reset (2 s) (R:3920-3930, 5536-5547, 3659; P:1295-1310). LootCollector's ordered context classification with a deny list and its 2.5 s retroactive retraction are the fullest version (Detect:205-238, 406-430).
8. **Cross-check container loot against the locked bag item** (R:3502-3523, 3595-3606).
9. **Locations as integer per-mille, clustered, with a hit count**: merge within 5 units into a running mean with `n` (R:1260-1277, 2121-2137) rather than the Profiler's point set. Key by uiMapID *and* difficulty. Soft-interact target changes give object positions without a click (R:5465-5472). For fishing, project the bobber ahead of the player (P:404-414).
10. **NPC stats keyed by (difficulty, level), first value wins** (R:1159-1165; P:1206-1227), with max health/power stored only when not secret (P:1217-1227). MobInfo2's confidence tier per value, where a lower tier never overwrites a higher, is the better merge rule (H:129-160, 323-333).
11. **Stamps and resets.** Addon/schema version and client build stored with the data; wipe on change so one file never mixes builds (R:856-858; P:906-918); locale stored beside every localized string (R:1192, 1365); an "uploaded" flag the uploader sets and the addon honours by clearing (R:856). MobInfo2 refuses imports on locale or schema mismatch (M:1056-1066).
12. **Scrub the player out of text** before storing: name/class/race → tokens in quotes and quest text (R:1329-1349, 6590-6641; P:760-778).
13. **Out-of-band fallbacks for what the API now hides**: boss creature ids from `ENCOUNTER_END`'s unit status (R:1988-2010), and switching on the client's own combat log file for an external reader (R:5716-5728).
14. **Exclude bonus-roll / toast loot from kill loot** rather than mixing it (P:1313-1319; R:3358-3440 keeps it but flags `fromLootToast`).
15. If peers ever exchange data in game: content-hash ids, tombstones that answer re-announcements, adaptive send intervals and per-sender ingress limits (LootCollector Core:462-470, 3095-3168; Comm:604-616, 2633-2648) — and none of its trust model.

### Gaps across the whole group

- **No true denominator.** Nobody counts kills that were not looted on a 12.x client: the Looter's and the Profiler's kill tracking lived in `COMBAT_LOG_EVENT_UNFILTERED`, which neither registers on 12.0+ (R:5607-5609; P:83-141). MobInfo2 counts kills from the XP chat message and `UNIT_DIED`, but by localized name, and its CLEU path assumes event varargs. Whether the XP message, or any other kill signal, is readable on the target client was not tested here.
- **Empty and unlootable corpses are invisible** to both maintained collectors, so published rates are "given that the corpse had loot". A corpse in an AoE set that contributed nothing is likewise uncounted.
- **Group play is barely handled.** Only the looter's own window is seen; the Looter's cross-player cooldown message has no prefix registration in any copy read, so it is probably inert; nobody models personal loot shares, rolls, or who tapped.
- **NPC position is the player's position** within interact range, taken out of combat only; instance coordinates come out 0,0. No spawn-vs-patrol distinction, no respawn timing anywhere (pfQuest's `respawn` field comes from a server database, not from capture).
- **Vendors**: limited stock is "max seen" (Looter) or "last seen" (Profiler); no restock timing; price is stored after an estimated reversal of reputation discounts instead of raw price + standing.
- **Missing facts**: creature type/family/classification and XP per kill are recorded only by MobInfo2 (classification, last XP); trainers only by the Looter (the Profiler's is commented out); quest objective locations only for "event" objectives (Looter); no per-event timestamps in either main collector (the Looter has a date per session).
- **No integrity on the client side.** Save files are plain Lua that the user can edit; every sanity check is a local heuristic; whatever outlier rejection exists is server-side and unseen. LootCollector's in-game authority is a 32-bit name hash shipped in the source.
- **Privacy**: the Looter keys its journal by character name and realm and stores the player GUID; MobInfo2 stores "Realm:Character"; LootCollector broadcasts the finder's name by default. Only the Profiler's collectors store no character identity.
- **Taint surface** (matters for a controller UI on this client): the Looter replaces `GetQuestReward`, `ReloadUI` and `ConsoleExec` and writes a field on `ClassTrainerFrame`; both it and the Profiler call `SetMerchantFilter` + `MerchantFrame_Update()` from addon code on every merchant event; the Profiler calls `C_QuestLog.SetSelectedQuest` on quest-log changes. None of the collected facts require those: merchant items and quest timers can be read without changing Blizzard's filter or selection only if hidden-by-filter items are accepted as a loss — that trade-off was not measured here.
- **Latent bugs in shipping collectors** show how little the data paths are tested: undefined `bonusGroup` (R:6440), quest timers always 0 (R:2251), the always-false DISENCHANT check and table-vs-multiple-returns container read (P:1852, 566, 1843), MobInfo2's quality counters and clam guard.

### Not downloaded / not verified

- The Wowhead Client (uploader) and all server-side aggregation: not available as source; upload behaviour is inferred from the addon (`wlUploaded`, the reminder string).
- A real `WoWDBProfilerData` save file: none found; its schema above is reconstructed from the code.
- The capture addon and merge tooling behind ryanmr82/pfQuest-turtle: not in that repository.
- Datamine, LootAppraiser, AllTheThings' harvester: not examined at all; no claim is made about them.
- Nothing was executed; every "would break / is inert" statement marked [inferred] is from reading, not from a run.

---

# Part B. Group B: quest and world databases — how they get and correct their data

Read-only source analysis, 2026-12-01. Nothing downloaded was run, built or installed.
Claim marks: **[code]** = read in the checkout at the file:line given; **[doc]** = stated in the
repo's own documentation (file:line), not verified against code by me; **[inferred]**; **[memory]** =
my recollection, not in any checkout.

All clones are shallow, under `%TEMP%\data-harvest\`:

| Dir | URL | Commit (date) |
|---|---|---|
| `Questie_Questie` | github.com/Questie/Questie | `7d9da650` (2026-12-01) |
| `Questie_QuestieTrace` | github.com/Questie/QuestieTrace | `bc643980` (2026-11-28) |
| `Questie_QuestieDB` | github.com/Questie/QuestieDB | `3d6ad7a6` (2026-11-29) |
| `trav346_Questie-Epoch` | github.com/trav346/Questie-Epoch | `164d769e` (2025-09-14 push) |
| `shagu_pfQuest` | github.com/shagu/pfQuest | `104f3567` (2025-08-25) |
| `shagu_pfQuest-turtle` | github.com/shagu/pfQuest-turtle | `0bc7bf4e` (2025-08-27) |
| `Bennylavaa_pfQuest-epoch` | github.com/Bennylavaa/pfQuest-epoch | `42b0b811` (2026-11-04) |
| `SwimmingTiger_ClassicCodex` | github.com/SwimmingTiger/ClassicCodex | `1846cea7` (2024-07-26) |
| `DrB85_AutoQuestLearner` (+ `AutoQuestLearner_unzipped`, the repo's own zip extracted) | github.com/DrB85/AutoQuestLearner | `73f1a41a` (2026-11-14) |

**The headline, before the sections: Questie upstream already runs a consented, privacy-scrubbed
in-game data collector on WoW Forever itself.** The repo I was told to look for
(`QuestieDebugOffer`, "DataCollector") no longer exists upstream; its replacement is a separate
addon, **QuestieTrace** (TOC `Interface: 16001`, tested on Forever 1.60.1 builds 69913–71091), with
a server intake and an offline extractor whose output for Forever claims 569,959 submissions and
3,028,568 sessions. It is the closest analogue to what we are designing, on the same client, and
most of this report's value is in section 2.

---

## 1. Questie (main addon) — github.com/Questie/Questie @ 7d9da650

### What changed since the brief was written
- **No entity database ships in this repo any more.** "Questie uses the QuestieDB addon as its only
  entity database... There is no local entity compiler, compiler fallback, or dual backend."
  [doc] `docs/questiedb-integration.md:3-19`. TOCs declare `X-QuestieDB-Contract: 5` and
  `OptionalDeps: QuestieDB, QuestieTrace` [code] `Questie_Forever.toc` (Interface 16001, v12.16.0).
- **`QuestieDebugOffer` is gone**: `grep -r DebugOffer` over the checkout returns nothing [code].
  From memory, it was the Season of Discovery module that noticed a looted item / accepted quest /
  NPC missing from the DB and printed a clickable chat link opening a copy-paste report for
  Discord [memory; not verifiable in this checkout — shallow clone, no history]. Its role is now
  QuestieTrace's (section 2).
- **A Forever port is in progress**: `Questie_Forever.toc`, `FOREVER_WORK_LEFT_TO_DO.md`,
  `docs/forever-*.md` [code]. Those docs are a free source of measured Forever API facts (tooltip
  secrets, SavedVariables cold-start failure on build 69913: `docs/forever-development.md:5`,
  `docs/saved-variables-investigation.md`).

### Where the base data came from (still documented in the repo)
- **Wowhead scraping**: `ExternalScripts(DONOTINCLUDEINRELEASE)/scraper/` — Scrapy spiders per
  entity (`quest/quest_spider.py`, `npc/npc_spider.py`, `object/object_spider.py`,
  `item/item_spider.py`, `*_zone_id_spider.py`), "a scraper that runs on wowhead.com/classic"
  [doc] `scraper/README.md:5`.
- **cmangos SQL for drops**: `scraper/item_drop/cmangos_itemdrops.py`; "we rely on cmangos' own
  data for what items are quest-only drops" [doc] `scraper/item_drop/README.md:9-15`.
- **Client DBC**: `ExternalScripts.../DBC - WoW.tools`, `DBCDumper`, `MapIdExporter`,
  `getAreaRelations.py`, `zone_tables` (zone/area/uiMap tables), `questXp`, `factionTemplate`
  [code, directory listing].
- Schema field comments still point at cmangos wiki pages for `rank`, `factionID`, item `flags`
  [code] `Questie_QuestieDB/src/meta/npcMeta.lua`, `itemMeta.lua` — the lineage is a cmangos world
  DB reshaped, then patched [inferred from those references plus the item_drop tooling].

### In-game collection inside Questie itself: essentially none
- `Modules/QuestieMenu/QuestieTraceMenu.lua:9-78` [code]: a menu entry that toggles QuestieTrace
  through `QuestieTraceAPI.v1` (`IsCaptureRunning`, `GetConsentState`, `ShowConsentPrompt`,
  `StartCapture`, `StopCapture`); "Never starts without explicit consent" (line 62).
- `Modules/Journey/QuestieJourney.lua:232-301` [code]: `Questie.db.char.journey` is a per-character
  diary (`{Event, SubType, Quest, Level, NewLevel, Timestamp}`), shown to the player; never
  exported. Not a data source.
- `Modules/QuestieValidateGameCache.lua:67-160` [code]: waits on `QUEST_LOG_UPDATE` until the
  client's quest-log cache is consistent before Questie starts. A client-cache gate, not DB
  validation.
- Townsfolk (vendors/trainers/mailboxes) are built at login from the DB's `npcFlags`, not scanned
  in game [doc] `docs/questiedb-integration.md:36` ("build Townsfolk" in Login Stage 1).

### Corrections and reports
- Corrections are layered Lua tables `[entityId] = {[fieldKey] = value}` applied over the raw DB;
  per-expansion files (`classicQuestFixes.lua`…), blacklists
  (`Database/Corrections/QuestieQuestBlacklist.lua`, `QuestieNPCBlacklist.lua`, `HardcoreBlacklist.lua`),
  content phases, holidays [code, `Database/Corrections/` listing]. Questie-owned runtime
  corrections are named slots that *replace*, never append
  (`docs/questiedb-integration.md:76-100`).
- Player reports arrive as GitHub issues through `.github/ISSUE_TEMPLATE/quest_issue.yml`
  (fields: Description, Questie version, Game flavor) [code] and Discord [doc] README badge.
  Resolution is a maintainer hand-writing a correction and a PR review; nothing automatic in this
  repo [inferred: no report-ingest tooling present].

### Misses
Nothing here harvests; all of it moved to QuestieTrace + QuestieDB.

---

## 2. QuestieTrace — github.com/Questie/QuestieTrace @ bc643980 (v1.15.0)

The single most relevant project: Questie's team (authors Logon / TheCrux) hit exactly our
problem — Forever adds content no public server DB covers — and built a collector for it.

### Design in one line
**Record, don't interpret.** The addon stores raw game events plus *what named API calls returned
at that moment* as change-only time streams; every interpretation (who gives a quest, where an NPC
stands, what drops what) is done offline and can be redone over all old data when the logic
improves. [doc] `README.md:5`, `specs/ARCHITECTURE_SPEC.md`, `docs/data-flow.md:5-27`.

### Data recorded (SavedVariables schema)
[doc] `specs/SCHEMA_SPEC.md:1-150`, `specs/ARCHITECTURE_SPEC.md:104-150`; code constants
[code] `QuestieTrace.lua:9` (`SCHEMA_VERSION = 22` — the spec titles still say "v9"; stale header),
`QuestieTrace.lua:15` (`MAX_SESSIONS = 10`).

```lua
QuestieTrace = { schemaVersion, settings = { dataCollectionConsent = nil|true|false } }  -- account
QuestieTraceDumps = { schemaVersion = 1, dumps = { map_hierarchy = ... } }               -- account, static C_Map dump
QuestieTraceCharacter = {                                                                -- per character
  lastSavedSession, currentSession = SessionRecord?, sessions = { EncodedSessionRecord... },
  reminder = { sessionStart, lastReminderAt } }
SessionRecord = {
  schemaVersion, recordingContractVersion = 1,
  buildInfo = { "1.60.1", "70425", "Oct 14 2026", 16001, ... },   -- raw GetBuildInfo()
  name, startedAt, startedAtPrecise, stoppedAt, stoppedAtPrecise, duration, durationPrecise,
  events = EventEntry[],                       -- raw events with sanitized args, session-relative t/tp
  functions = { [apiName] = stream | {[arg] = stream} },   -- change-only {t, tp, v}
  functionsDelta = { ... },                    -- set deltas (completed quests, known spells)
  frameUpdates = {...} }                       -- OnUpdate gaps > 1 s (loading screens)
```
- Saved sessions are stored **encoded** (CBOR → Deflate → printable, LibDeflate) because plain
  tables were "several times larger in SavedVariables" [doc] `SCHEMA_SPEC.md:47-52`.
- Two clocks per entry: `GetTime()` (frame) and `GetTimePreciseSec()`; all session-relative
  [doc] `SCHEMA_SPEC.md:152-175`. Absolute wall time comes only from a `GetServerTime` stream.
- **No player block**: race/class/sex/faction are function streams; no name, realm or GUID.

### Trackers (events registered, APIs sampled)
[doc] `specs/TRACKER_SPEC.md:226-252`; spot-checked [code] `Modules/Trackers/Position.lua:53,133`,
`Loot.lua:23-45`, `ObjectCast.lua:8,66`, `QuestieTrace.lua:37-95`.

| Tracker | What it reads | Trigger |
|---|---|---|
| Position | `GetZoneText`/`GetSubZoneText`/`GetRealZoneText`, `C_Map.GetBestMapForUnit`, `C_Map.GetPlayerMapPosition`, `IsInInstance`, `GetInstanceInfo`, `IsIndoors`, explored map textures | 0.2 s timer + zone events |
| UnitInteraction | `UnitGUID`/`UnitName` for `target`, `npc`, `questnpc`, `mouseover`; `UnitGUID` of each added nameplate; `UnitGUIDIsSecret` (synthetic); `C_Item.GetItemIDByGUID` for item quest starters; `C_GossipInfo.GetAvailableQuests/GetActiveQuests` | target/dialog/loot/mouseover events, `NAME_PLATE_UNIT_ADDED` |
| UnitState | `UnitLevel`, `UnitClassification`, `UnitReaction`, `UnitAffectingCombat`, `CheckInteractDistance(target, 4)`; `UnitSubName` from the unit tooltip | `PLAYER_TARGET_CHANGED`, `UPDATE_MOUSEOVER_UNIT` |
| QuestLog | log membership, `C_QuestLog.GetInfo/GetQuestObjectives/GetQuestTagInfo/IsOnQuest/IsQuestFlaggedCompleted`, text, timers, rewards | quest events |
| CompletedQuests | `C_QuestLog.GetAllCompletedQuestIDs` as a delta stream | events + coalesced re-samples |
| QuestDialog | gossip, greeting and quest-detail/progress/complete APIs incl. reward items, money, `GetRewardXP` | `QUEST_DETAIL/PROGRESS/COMPLETE/GREETING`, `GOSSIP_SHOW` |
| QuestPOI | quest POIs (`C_QuestLog.GetQuestsOnMap`; used for turn-in points) | [code] file exists, `Modules/Trackers/QuestPOI.lua` |
| Loot | `GetNumLootItems`, `GetLootSlotInfo/Link/Type`, `GetLootSourceInfo`, `UnitNameFromGUID(objectGUID)` | `LOOT_READY`, `LOOT_CLOSED` |
| Merchant | `GetMerchantNumItems`, `GetMerchantItemInfo/Link/ID`, `C_MerchantFrame.GetItemInfo`, `GetMerchantFilter` | `MERCHANT_SHOW/CLOSED`, private `MERCHANT_UPDATE` re-sample until every slot has a link |
| TrainerServices | per-service `{name, rank, type, level, cost, skill, skillRank, spellID|itemID}` keyed `"Fireball:6"` under the trainer's NPC ID | `TRAINER_SHOW/CLOSED/UPDATE` |
| Tooltip / GameObject / ObjectCast | structured tooltip lines for NPCs, world objects, quests (`TooltipDataProcessor.AddTooltipPostCall`, per type); object name for clicks without loot from `UNIT_SPELLCAST_SENT` target | callbacks; Forever only |
| Reputation, SkillLines, SpellBook, ItemCount, PlayerProgress (XP/money), ResetTime, GroupState, GhostState, Display | player-state context needed to interpret the above (e.g. rep gained at turn-in, level at quest offer) | events |

Also registered as raw events: quest-state, quest-dialog, NPC-interaction windows
(`MERCHANT_SHOW`, `TRAINER_SHOW`, `MAIL_SHOW`, `TAXIMAP_OPENED`, `BANKFRAME_OPENED`,
`AUCTION_HOUSE_SHOW`, `PET_STABLE_SHOW`, …) [code] `QuestieTrace.lua:37-95`. **No combat-log
tracker**: kills are not recorded; drops come from the loot source GUID.

### Forever-specific findings they measured (worth more than the code)
[doc] `docs/forever-client-findings.md` (build 71091, 2026-11-25), `specs/TRACKER_SPEC.md:427-443`:
- **Object IDs only come from GUIDs**, and only three calls yield one: `GetLootSourceInfo` (252
  IDs in 420 sessions), `UnitGUID("npc")` (164), `UnitGUID("questnpc")` (91). `target`/`mouseover`
  never do. Object tooltips have **no GUID and no ID**; `unit:GameObject-…` hyperlinks return
  nothing.
- `UnitNameFromGUID(GetLootSourceInfo(slot))` names looted objects correctly; naming by "last
  tooltip before the loot" was wrong in 4.5% of 6,886 loots. Names are not unique (8 "Solid
  Chest", 5 "Tin Vein").
- `UNIT_SPELLCAST_SENT`'s target is the object's name for mining, herbing, chests and click
  objectives; no GUID exists at that moment.
- `CHAT_MSG_OPENING` carries *other players'* names in its text with an empty `playerName` —
  "Do not record it."
- In instances `UnitGUID` of non-group units is a **secret value**; they record
  `UnitGUIDIsSecret[token]` so "hidden" differs from "none".
- `C_TooltipInfo.GetHyperlink("unit:Creature-0-0-0-0-<id>-0000000000")` answers name, title,
  creature type and Elite/Boss for NPCs never met (level always `??`, no rarity);
  `quest:<id>:<level>` gives title/text/requirements. "Every lookup of something unknown seems to
  ask the server, so a dump of many should be throttled, and not run on every player's client."
- Minimap tooltip text is secret even out of combat. The minimap tooltip is rebuilt every frame,
  so tooltip handlers register per type, never `AllTypes`.
- Merchant: ~4 in 10 slots had no name/link at `MERCHANT_SHOW` (data not loaded yet) before they
  added the delayed re-sample (`TRACKER_SPEC.md:487`).
- Trainer: Forever answers level 0 for services the player already knows, and 23 of 47 such rows
  carried another service's name (`TRACKER_SPEC.md:501`).
- On Forever `QUEST_DETAIL` reports `questStartItemID` 0; the item comes from
  `C_Item.GetItemIDByGUID(UnitGUID("questnpc"))` (`TRACKER_SPEC.md:433`).

### Consent, privacy, submission
- **Consent is tri-state and gates everything** [doc] `ARCHITECTURE_SPEC.md:186-193`: `nil` →
  StaticPopup at first login; `true` → chat reminder each login, capture auto-starts; `false` →
  `StartCapture()` refuses, and declining later discards the running capture. Popup text:
  "…collect anonymized gameplay data, such as quest progress, positions, and loot. Your data stays
  on your machine unless you choose to export and share it." [code]
  `Modules/Localization/Translations/Consent.lua:8`.
- **Privacy is a written, tested policy** [doc] `AGENTS.md:5-32`; [code] `Modules/Privacy.lua`:
  - every GUID passes `Core.ParseGUIDKind` (prefix allowlist: Creature/Pet/Vehicle → npc,
    GameObject, Item; player or unrecognized or secret → dropped) `Privacy.lua:20-39`;
  - `Core.IsNpcUnit` rejects players, pets, player-controlled units, and anything whose
    `UnitPlayerControlled` is secret `Privacy.lua:53-66`;
  - `Core.SanitizeText` redacts, as whole words, the player's name, guild and every party/raid
    member's name from any free text (quest/gossip text embeds `$N`) `Privacy.lua:157-213`;
  - `CHAT_MSG_*` args: name args, sender GUID (arg 12) and `discordInfo` (arg 18) dropped
    `Privacy.lua:215-238`; system messages pass only if they match an allowlist built from
    GlobalStrings `Privacy.lua:353-375`;
  - "Do not rely on `issecretvalue()`… as the sole privacy guard" `AGENTS.md:25`;
  - a second scrub at export removes any `UnitGUID` sample equal to the player's own GUID and the
    matching `UnitName` sample [code] `Modules/Export/Export.lua:47-135`.
- **Submission**: `/qlt export` opens a window with one string, framed
  `!QuestieTrace:1!…!End:QuestieTrace:1!` so truncation is visible [code]
  `Modules/Export/Export.lua:15-31`; the player pastes it at `https://questie.dev/trace` [code]
  `Modules/Export/ExportUI.lua:169`. Encoding is spread over frames in a coroutine to stay under
  the script time limit (`ExportUI.lua:357`).
- **Nudging**: a chat hyperlink reminder when the player has ≥ 1 h of play since the last one and
  is **resting in an inn** [code] `Modules/Export/ExportReminder.lua:19-31,179-240`.
- **Retention**: a session is deleted only when the player clicks "I reported this"; otherwise at
  most 10 sessions are kept and the ones with the *fewest events* are pruned first (so reload
  stubs do not evict a long session) [doc] `ARCHITECTURE_SPEC.md:160-170`.
- **Version stamps**: `schemaVersion`, `recordingContractVersion`, full `GetBuildInfo()` per
  session; the extractor filters to interface `16xxx` [doc] `tools/corrections-extractor/README.md:5`.

### Pipeline, dedupe, conflict resolution (all offline)
[doc] `docs/data-flow.md`, `tools/corrections-extractor/README.md`, ADRs `docs/adr/0001-0006`.
- Intake site stores accepted submissions in an object bucket, **raw and immutable**; rejected
  ones are deleted. Raw data reached 141 GB (`adr/0002`). The intake's own code/acceptance rules
  are not in this repo — **not found**.
- **Exports are cumulative** (a session appears in many submissions); sessions are deduped by
  session key, newest copy wins (`README.md` "Exports are cumulative…").
- **One observer per DB field** (`src/extract/observers/{quest,npc,object,item}/<field>.ts`) emits
  `Observation{field, entity, value, confidence, t, token, provenance{sessionKey, contributorId,
  build, locale}}` into Parquet; a hash of observer sources invalidates the store (`adr/0003`).
  Queryable with DuckDB (`data-flow.md:54-72`).
- **Scalar merge** [code] `src/extract/aggregate.ts:1-8`: highest confidence → most sessions →
  newest session. Variants: *newest-wins when ≥ 2 sessions* for renames (`:161-176`); *agreed*
  = ≥ 2 sessions and ≥ 2× the runner-up, else omitted (`:238-250`); near-identical name variants
  collapse to the shortest (`:187-211`).
- **Spawns** [code] `src/extract/merge/npc/spawns.ts:17-36,274-290`, observer
  `observers/npc/spawns.ts:1-56`: the recorded point is *the player's* position, so:
  token priority `questpoi > questnpc > npc > target`; a target sample counts only when
  `CheckInteractDistance(target,4)` (~28 yd) was true; points are clustered by greedy density
  cover with a 20-yard radius converted per zone (`zone-sizes.ts`); a cluster must appear in
  ≥ 0.25% of the sessions that saw the NPC, and once 20 sessions saw it single-session clusters
  are dropped; an NPC with an interaction window gets one spawn per zone.
- **Quest givers** need **≥ 5 sessions** — "a wrong giver does more harm than a missing one"
  [code] `merge/quest/relations.ts:9`; [doc] extractor `README.md` "Quest-giver correlation".
  Ambiguous same-frame clock ties are skipped, not guessed.
- **requiredRaces** only with proof: starter seen hostile by ≥ 3 sessions of one faction and never
  friendly, the other faction the reverse, and no session of the excluded faction ever saw the
  quest (README "Required races").
- **Quest XP**: only samples within 5 levels of the quest, then snapped to the client's QuestXP
  DBC row; non-matching samples dropped (README output table).
- **Drops**: union of observed `{npcID}`/`{objectID}` per item, no rates
  [code] `merge/item/drops.ts:1-4`.
- Output is **corrections only for IDs above the Classic maximum** (new content), as
  `forever{Npc,Quest,Item,Object}Traces.lua` + per-locale name lookups + quest relations
  (`exclusiveTo`, `preQuestSingle/Group`, `nextQuestInChain`, breadcrumbs — from a separate
  `crates/relations` extractor, **not present in this checkout**).
- Human layer on top: authored `forever*Fixes.lua` outrank trace output
  ([doc] `Questie_QuestieDB/docs/forever.md:50-113`, priorities generated 1302 < traces 1402 <
  relations 1403 < authored 1411). The relations file keeps rejected candidates as commented-out
  lines saying why.
- A local web **trace-analyzer** replays one session (timeline, position plot, "what did API X
  return at t") — `tools/trace-analyzer/`.

### What it misses
- **No waypoints/patrol paths, no respawn timers, no drop rates** (drops are a set; no kill
  counter exists to form a denominator), no vendor stock limits beyond what the merchant API
  shows, no NPC `factionID` (only friendly-to-faction from `UnitReaction`).
- Spawn points are player positions within ~28 yd; mobs never targeted/moused/nameplated are
  unseen. Object spawns need a loot or dialog (the only ways to an ID).
- Instances on Forever: GUIDs secret → near-blind.
- Manual submission (copy-paste to a website); no way for the addon to know a string was sent.
- Very large raw volume (141 GB) because exports are cumulative and unfiltered.
- Combat/instance behaviour of object tooltips, loot names and object casts is listed "Not tried".

---

## 3. QuestieDB — github.com/Questie/QuestieDB @ 3d6ad7a6 (the data model)

### Schema keys [code] `src/meta/{quest,npc,object,item}Meta.lua`
- **Quest (36)**: name, startedBy, finishedBy, requiredLevel, questLevel, requiredRaces,
  requiredClasses, objectivesText, triggerEnd, objectives, sourceItemId, preQuestGroup,
  preQuestSingle, childQuests, inGroupWith, exclusiveTo, zoneOrSort, requiredSkill,
  requiredMinRep, requiredMaxRep, requiredSourceItems, nextQuestInChain, questFlags,
  specialFlags, parentQuest, reputationReward, breadcrumbForQuestId, breadcrumbs,
  extraObjectives, requiredSpell, requiredSpecialization, requiredMaxLevel,
  availableUntilCompleted, availableStartingWith, requiredRanks, disabledByQuest.
- **NPC (15)**: name, minLevelHealth, maxLevelHealth (deprecated), minLevel, maxLevel, rank,
  spawns `{[zoneId] = {{x,y,phase?}…}}`, waypoints, zoneID, questStarts, questEnds, factionID,
  friendlyToFaction, subName, npcFlags.
- **Object (7)**: name, questStarts, questEnds, spawns, zoneID, factionID, waypoints.
- **Item (16)**: name, npcDrops, objectDrops, itemDrops, startQuest, questRewards, flags, foodType,
  itemLevel, requiredLevel, ammoType, class, subClass, vendors, relatedQuests, teachesSpell.

### Server-only vs client-visible
- **Server-only (no client table)**: spawns, waypoints, questStarts/questEnds (starter/finisher
  relations), npcDrops/objectDrops/itemDrops, vendors, exclusive groups, prequest chains,
  breadcrumbs, triggerEnd coordinates, npcFlags, factionID of spawned creatures, NPC level range,
  rank. [inferred from the fact that these are exactly the fields QuestieTrace observes or the
  cmangos/Wowhead tools fill]
- **Client-readable (DBC/DB2 or API)**: names and text (via cache/hyperlink), questLevel,
  objectives (as text and counts once on the quest), item class/subclass/level/flags, zone/area
  tables, quest XP table, faction templates, map geometry.

### How Forever's data was built [doc] `docs/forever-data.md:14-45`, `docs/forever.md:50-113`
1. Era DB (cmangos/Wowhead lineage) with **coordinates converted** by per-map scale/offset derived
   from Era vs Forever DBC map bounds — "assumes world positions did not move; it does not
   discover new or relocated content"; strict run failed on exactly six unresolved coordinates.
2. Inherited Classic corrections.
3. **Generated delta-base** (`src/corrections/Forever/generated/foreverBase*.lua`), imported from
   an offline project outside the repo; rows carry "Forever Wowhead URL and assumption comment"
   [doc] `docs/forever-delta-base.md:1-6,43,71` → source is Wowhead's Forever pages [inferred].
4. **Trace layer** (`traces/forever*Traces.lua`, ~63k lines; header: "Source trace files: 569959,
   Sessions aggregated: 3028568, Generated at 2026-11-29" [code]
   `src/corrections/Forever/traces/foreverNpcTraces.lua:7-10`). Uses `_add` keys
   (`questStarts_add`) so traces extend rather than replace inherited lists.
5. Hand-authored `forever*Fixes.lua`, highest priority.
- `validators/` (`checks.lua`, `zones.lua`, `report-incomplete.lua`, `baseline/`) run offline over
  the composed DB; findings are compared with a reviewed baseline [code, listing; contents not
  read in depth].

---

## 4. Questie-Epoch `QuestieDataCollector` — github.com/trav346/Questie-Epoch @ 164d769e

Project Epoch: 3.3.5a client, thousands of custom quests, no public DB. The author says "Processed
well over a thousand community submissions from GitHub" [doc] `README.md:17`. Interpret-in-game
design — the opposite of QuestieTrace — and its changelog documents the cost.

### Collection [code] `Modules/QuestieDataCollector.lua` (5,808 lines)
- **Opt-in**: one-time `StaticPopup` when a quest with incomplete data is accepted (`:5774-5808`,
  called from `Modules/Quest/QuestEventHandler.lua:531-538`); `/qdc enable|disable` (`:5581-5591`).
  A `QuestCompletenessScorer` grades each quest Missing/Minimal/Partial/Complete and tells the
  player the percentage and missing fields (`QuestEventHandler.lua:495-520`; README `:50-55`).
- **Events** (`:552-603`): `QUEST_ACCEPTED`, `QUEST_COMPLETE`, `QUEST_TURNED_IN`,
  `QUEST_LOG_UPDATE`, `GOSSIP_SHOW`, `QUEST_DETAIL`, `QUEST_GREETING`, `QUEST_PROGRESS`,
  `QUEST_FINISHED`, zone changes, `COMBAT_LOG_EVENT_UNFILTERED`, `LOOT_OPENED`, `CHAT_MSG_LOOT`,
  `ITEM_PUSH`, `PLAYER_TARGET_CHANGED`, `UPDATE_MOUSEOVER_UNIT`, `MERCHANT_SHOW`, `TRAINER_SHOW`,
  `MAIL_SHOW`, `BANKFRAME_OPENED`, `GUILDBANKFRAME_OPENED`, `TAXIMAP_OPENED`,
  `AUCTION_HOUSE_SHOW`, `PET_STABLE_SHOW`, `BATTLEFIELDS_SHOW`, `CHAT_MSG_COMBAT_XP_GAIN`,
  `CHAT_MSG_SYSTEM`.
- **NPC ID**: `tonumber(guid:sub(6,12),16)` on 3.3.5 hex GUIDs (`:117-123`).
- **Position**: `GetPlayerMapPosition("player")` → percent with one decimal, plus zone, subzone,
  areaId, mapId; cached 0.5 s / zone 5 s (`:461-551`).
- **Quest accept** (`:810-1132`): name, level, tag, description, objectives text, leaderboard
  objectives, accept zone/area IDs, player class/race/faction/level, professions for skill
  quests; giver = last NPC interacted with within 10 s, else last object *tooltip* within 15 s
  (`:994-1049`). Chain guesses by ID within ±5 or similar names (`:845-899`).
- **Progress**: on `QUEST_LOG_UPDATE`, when an objective's text changes, record player coords and
  the most recent kill (`:1343-1408`).
- **Kills**: combat log `UNIT_DIED`/`PARTY_KILL` → npcId, name, coords into every active quest's
  `kills`/`mobs` (`:2089-2246`). Targets stored only if the mob name matches an objective
  (`:1945-2026`).
- **Loot / objects**: source = dead target's GUID, else `GameTooltipTextLeft1`, else the loot
  frame title, else "Ground Object" (`:2279-2340`); a global `GameTooltip` OnShow hook treats
  *every* tooltip as the "last interacted object" (`:295-320`). Gathering nodes and chests are
  classified by **substring** ("ore", "gold", "root", "chest"…) (`:2384-2432`).
- **Service NPCs** always captured: vendor, repair, trainer, banker, innkeeper (gossip type
  `binder`), flight master, auctioneer, stable, battlemaster, mailboxes (`:698-760, 2519-2739`).
- **XP reward**: parsed from the English chat string `"Experience gained: (%d+)"` (`:772-788`).

### SavedVariables [code] `Questie.toc:9` (`SavedVariablesPerCharacter: QuestieDataCollection`), `:238-275`
```lua
QuestieDataCollection = {
  quests = { [questId] = { id, name, level, tag, questDescription, objectivesText, questText,
      acceptedTimestamp, acceptedDate, acceptZone, acceptSubZone, acceptAreaId, acceptParentZoneId,
      acceptQuestieZoneId, playerClass, playerRace, playerFaction, playerLevel, playerProfessions,
      questGiver = {id,name,coords}, questStarter = {type,name,id,guid,coords}, turnInNpc,
      objectives = { {index,text,type,finished, progress = {{text,finished,timestamp,coords,killedMob}}} },
      mobs = { [npcId] = {id,name,level,locations} }, kills = {{mobId,mobName,timestamp,coords}},
      items, objects = { [name] = {name,id,locations = {["x,y"] = {...}}} },
      potentialChain, wasAlreadyAccepted, mismatches } },
  serviceNPCs, flightMasters, mailboxes, gatheringNodes, treasureChests, mismatches,
  sessionStart, characterName = "Name-Realm", characterLevel, characterClass, characterRace }
```
- **Privacy**: stores `characterName = UnitName("player").."-"..GetRealmName()` (`:271`) while the
  consent popup says "No personal information is shared" (`:5790`). I did not find the name in the
  export formatters I read (`:3847-3960`, `:4140-4210`), so it appears to stay local [inferred —
  not every export path read].

### Submission, dedupe, validation
- `/qdc export` opens a copy window whose text begins with step-by-step instructions and a
  suggested issue title "Missing Quest: <name> (ID: n)" for
  `github.com/trav346/Questie-Epoch/issues` (`:4155-4163`, `:3150-3236`). Exports are sliced to fit
  GitHub's ~65k-character issue body (`:3280`, `:3410-3453`, `ExportBatchPart :5200`).
- Export includes a **paste-ready DB row** (`GenerateDatabaseEntries :4518`) and
  `Version: <TOC version>` (`:4207`); no client build stamp. `MINIMUM_VERSION = "1.1.0"` is
  declared (`:21`) [use not traced].
- Dedupe is local only: locations within 1–2 map-percent (labelled "yards" in the comment),
  objects keyed by rounded `"x,y"` (`:1995-2005`, `:2226-2238`, `:2354`).
- `Modules/QuestieDataValidator.lua`: ID ranges, coords in 0–100 and not (0,0), required names;
  returns ACCEPT / REVIEW / PARTIAL / REJECT (`:195-354`). Live mismatch log against the existing
  DB with 1% coordinate tolerance (`QuestieDataCollector.lua:179-218`).
- Conflicts between submissions: resolved by the maintainer by hand (issues → DB edits); no
  aggregation tooling in the repo [inferred — none found].

### What went wrong (their own changelog) [doc] `CHANGELOG.md:7-36`
- "Fixed 145+ quests with data collection artifacts" — collector display text
  ("1. ObjectiveName: 0/10 (type)") was pasted into the DB.
- "Removed 18 irrelevant treasure container entries… hundreds of coordinate locations for
  non-quest objects" — the name-substring heuristics polluted the DB.
- Fix was *more* in-game filtering ("only captures mobs that match quest kill objectives"), which
  throws data away at the source. `IsQuestInDatabase` now always returns false (`:172-176`):
  they gave up on "only collect what is missing".

### Misses
Object IDs (3.3.5 gives none: "Object ID: Not available from server", `:3891`), drop rates,
respawns, waypoints, locale independence (English string parsing), cross-player consensus,
build stamp.

---

## 5. pfQuest + toolbox — github.com/shagu/pfQuest @ 104f3567

### Data model [code] `db/*.lua`, extractor writes at `toolbox/extractor.lua:640-1230`
- `units`: `coords = {{x, y, zone, respawn}…}`, `fac` ("A"/"H"/"AH"), `lvl`, `rnk`.
- `objects`: `coords`, `fac`. `areatrigger`: `coords`.
- `items`: `U` {npc → drop chance}, `O` {object → chance}, `R` {reference loot → chance},
  `V` {vendor → maxcount}. `refloot`: reference-loot → units/objects.
- `quests`: `start`/`end` {U,O,I}, `obj` {U,O,I,IR,A}, `min`, `lvl`, `class`, `race`, `skill`,
  `event`, `pre`, `next`, `close`. Locale tables separate (`db/enUS/...`).
- Notable: pfQuest ships **drop chances and respawn seconds** — fields Questie lacks — because it
  reads the server tables directly.

### Source: 100% server DB + client DBC, extracted offline
[doc] `toolbox/README.md:10-11,48-120`; [code] `toolbox/extractor.lua`:
- VMaNGOS (vanilla) and CMaNGOS (TBC) MySQL dumps, plus `client-data.sql` (WorldMapArea,
  AreaTrigger, FactionTemplate from DBC) loaded into a `pfquest` schema.
- SQL joins `creature`/`gameobject` world positions against `WorldMapArea` bounds to get zone
  percent coords (`:523-603`); `toolbox/maps/*.png` alpha masks disambiguate overlapping map
  rectangles (`:2-4`).
- Loot from `creature_loot_template`, `gameobject_loot_template`, `item_loot_template`,
  `reference_loot_template` (`:958-1016`); vendors from `npc_vendor(_template)` (`:1022-1035`);
  quests from `quest_template`, `*_questrelation`, `game_event_*` (`:1099-1223`).
- Also resolves *summoned* creatures to coords via event scripts and AI summons (`:728-856`).
- A hand list of fixes lives in the extractor itself (`:870-882`).

### In-game "collection"
- `/db scan` [code] `database.lua:1797-1850`: walks item IDs, `ItemRefTooltip:SetHyperlink("item:"..i)`,
  retries "Retrieving item information" up to 3 times, and stores **names of items the shipped DB
  does not know** in `pfQuest_server["items"]` so the browser can find custom items. Names only;
  never exported. It is a client-cache/server-query sweep, the pattern QuestieTrace's findings
  warn to throttle.
- `/db query` [code] `database.lua:1856-1891`: `QueryQuestsCompleted()` → `pfQuest_history`. Player
  state, not DB data.
- **No capture/learn/tracker of NPCs, coords or quests exists** (`grep -i "capture\|learn"` in
  `slashcmd.lua`: nothing) [code].

### Corrections
PRs against the generated Lua, or upstream fixes to the emulator DB; then regenerate.
[inferred from the Makefile-driven flow]

### pfQuest-turtle — github.com/shagu/pfQuest-turtle @ 0bc7bf4e
Custom-content server, but still **no harvesting**: "the data is not manually added, but depends on
the Turtle-WoW team to release their database to a trusted person that can produce pfQuest-turtle
builds"; content requests "will be silently ignored" [doc] `README.md:4`. The toolbox has a
`turtle` DB target and diffs it against vanilla to emit only the delta
(`toolbox/extractor.lua:161-165`, `:349`; `toolbox/Makefile:13-14`).

### Misses
Everything depends on a server DB existing and being accurate for the live server.

---

## 6. pfQuest-epoch — github.com/Bennylavaa/pfQuest-epoch @ 42b0b811

The no-DB case done **by hand**: "To my knowledge there is no way to automate the data gathering"
[doc] `README.md` Contribute section; "All game data shipped with this addon comes from hand
gathered community data" (Disclaimer).
- Size reached by hand: 2,738 quest rows, 2,778 units, 965 objects, 2,756 items
  [code] `grep -c` over `db/*-epoch.lua`.
- **Method** [doc] `Contribute.md:23-65`: copy-paste `/run` macros that print one ready-to-paste
  DB line each — player coords with zone ID; target coords
  (`tonumber(strsub(UnitGUID("target"),8,12),16): { x, y, zone, 0 }`); target ID/name/level/rank;
  selected quest-log entry (ID, level, title, objectives, description); hovered item ID. Submitted
  as a GitHub issue or PR against the schema in `Db.md`.
- **Object IDs**: "If you know of a way to extract this from the client make an issue"
  (`Contribute.md:56-57`) — unsolved on 3.3.5.
- A spreadsheet of pending work is checked in (`Pending PfQuest-Epoch.xlsx`, not opened).
- SavedVariables `pfQuest_epochcount`, `pfQuest_CompletedQuestData` (`pfQuest-epoch.toc:8`,
  `patchtable.lua:475-568`) are local state, not collection.
- Conflicts: PR review. Coordinates are single player-position samples; respawn field written `0`.

---

## 7. ClassicCodex — github.com/SwimmingTiger/ClassicCodex @ 1846cea7 (brief)

- "A partial rewrite of pfQuest/ShaguDB" [doc] `README.md:4`; DB files are pfQuest's format
  (`ClassicCodex-db/{units,objects,items,quests,refloot,meta}.lua`).
- Patches are **derived from Questie, inside the game client used as a Lua runtime**: a helper
  addon writes the Questie-vs-Codex diff to SavedVariables (`MergeQuestieToCodexDB.lua`), and
  `tools/update-db-patches-classic.sh:1-25` turns that file into
  `ClassicCodex-patch/quests-questie.lua`, `units-questie.lua`.
- Units still lacking coords are fetched from Wowhead, one `curl` per NPC page
  (`tools/lua/download-missing-coords-from-wowhead.lua:29-34`) → `units-wowhead.lua`.
- `manual-patch.lua` for hand fixes. **No player harvesting**; SavedVariables are config only
  (`ClassicCodex-Classic.toc:11`).

---

## 8. AutoQuestLearner — github.com/DrB85/AutoQuestLearner @ 73f1a41a (Ascension / Conquest of AzerothCore, 3.3.5a)

The addon is shipped as a zip in the repo; analysed from the extracted copy. A third design:
**learn locally, use immediately, gossip to peers.**

- **Base data**: bundled pfQuest/pfQuest-ascension tables plus imports named for their origin
  (`bundled-db/wowhead/imported-quest-coords.lua`, `rxp-coords.lua`, `tourguide-coords.lua`,
  `ascension/coasite*.lua` from the server's own site, `ascension/community-seed.lua`) [code,
  file listing and TOC].
- **Learning** [code] `AutoQuestLearner.lua`: events `QUEST_DETAIL/ACCEPTED/PROGRESS/COMPLETE/
  FINISHED/GREETING`, `GOSSIP_SHOW`, `MERCHANT_SHOW`, `TAXIMAP_OPENED`,
  `COMBAT_LOG_EVENT_UNFILTERED`, `PLAYER_TARGET_CHANGED`, zone events (RegisterEvent list).
  `RecordLocation` (`:1717-1790`) refuses to learn unless a non-player target exists **and
  `CheckInteractDistance("target", 4)`**, forces `SetMapToCurrentZone()` first (a map left open on
  another zone gave wrong mapIDs and (0,0)), and stores giver / turn-in per quest. Objective
  spawns are learned on objective progress (`:2488`).
- **Conflict rule**: *first write wins, forever* — "First successful learn for a role… is kept
  forever on EVERY character"; only an explicit `/aql learn` force overwrites (`:1755-1776`).
- **Sharing**:
  - live peer sync over addon messages, prefix `AQLSync1`, to PARTY/RAID and GUILD if enabled;
    fixed-field messages `L:<quest>:<role>:<x>:<y>:<map>` and an objective form; receivers parse
    with `string.match` only (explicit note: never `loadstring`), and **synced data only fills
    gaps, never overwrites** (`:1840-2006`). The sender's character name is put in the local label
    ("synced from <sender>", `:1996`).
  - manual export/import string `AQL2:Q:…;O:…` (`:2086-2141`).
  - a maintainer-curated **"community seed"** shipped in releases and merged once per
    `seedVersion` (`:649-662`); how player data reaches the maintainer is **not found** in the
    repo.
- **Misses**: no NPC/object IDs for most learned points (quest-keyed coordinates, not an entity
  DB); first-write-wins freezes a bad first sample; peer sync has no sender trust or plausibility
  check beyond message shape; no build/version stamp in the sync or export formats.

---

## Group summary

### The four models seen

| Model | Who | Result |
|---|---|---|
| Extract a server DB offline | pfQuest, pfQuest-turtle, Questie's original base | Complete and exact (spawns, drop %, respawn, vendors) — only when a DB exists |
| Hand entry via macros + issues/PRs | pfQuest-epoch | ~2.7k quests by volunteers; no object IDs; one sample per point |
| Interpret in game, export text to GitHub issues | Questie-Epoch | 1,000+ submissions processed by one maintainer; DB polluted by in-game heuristics and by display text |
| Record raw API streams, interpret offline with multi-session consensus | QuestieTrace → QuestieDB | 3.0M sessions on Forever; corrections regenerated whenever logic improves |
| Learn locally + peer gossip | AutoQuestLearner | Immediate personal benefit; no convergence, no trust |

### Best ideas worth copying
1. **Record observations, derive facts offline** (QuestieTrace). Every in-game heuristic in
   Questie-Epoch became a DB cleanup later; QuestieTrace re-derives from raw data instead
   (observer-version hash invalidates the store).
2. **Unit token as provenance for position quality**: `questnpc`/interaction window ⇒ player is
   adjacent; `target` only with `CheckInteractDistance(…, 4)`; cluster with a radius equal to that
   uncertainty, in yards per zone (`merge/npc/spawns.ts:17-36`). AutoQuestLearner independently
   arrived at the same `CheckInteractDistance` gate.
3. **Thresholds chosen per field by the cost of being wrong**: ≥ 5 sessions for a quest giver,
   proof-by-both-factions for race restrictions, "agreed" (≥ 2 sessions and 2× runner-up) for
   attributes prone to mis-attribution, newest-wins for renames.
4. **Privacy as an allowlist with tests**: GUID-prefix classification before storage, whole-word
   redaction of player/guild/group names in all free text, system messages only via a
   GlobalStrings allowlist, a second scrub at export, and never trusting `issecretvalue` alone.
5. **Consent tri-state + "stays on your machine unless you export"**, with a login reminder while
   on, and declining discards the running capture.
6. **Full `GetBuildInfo()` + schema version + recording-contract version on every session**;
   extractor filters by interface version.
7. **Self-identifying, truncation-evident export framing** (`!QuestieTrace:1!…!End…!`), CBOR +
   Deflate; sessions stored encoded in SavedVariables.
8. **Ask at a natural pause**: reminder only after ≥ 1 h played and while resting in an inn.
9. **Layering with machine output below human fixes**, `_add` keys so harvested relations extend
   inherited lists, and rejected candidates kept as commented lines with the reason.
10. **Completeness shown to the player** (Questie-Epoch's Missing/Minimal/Partial/Complete with a
    percentage) — a motivator none of the others have.
11. **Forever facts already measured** (`QuestieTrace/docs/forever-client-findings.md`): the only
    three sources of object IDs, `UnitNameFromGUID` for loot sources, `UNIT_SPELLCAST_SENT` for
    click objects, merchant data arriving late, trainer rows mis-reported for known services,
    hyperlink lookups hitting the server, secret GUIDs in instances.
12. pfQuest's schema as the *target*: it shows which server-side fields are worth having that
    Questie does not model — drop chance, vendor stock, respawn seconds.

### Gaps nobody fills
- **Drop rates**: no project collects a denominator (kills/loots per source). QuestieTrace records
  no kills; Questie-Epoch records kills but only per active quest and never computes a rate.
- **Respawn timers and patrol paths** from play: absent everywhere (pfQuest has them only from SQL).
- **Vendor stock limits / restock**, trainer completeness across classes (each player sees only
  their own class's list, filtered).
- **Objects without loot or dialog** have no ID on Forever; names are ambiguous.
- **Instances on Forever** are largely opaque (secret GUIDs).
- **Automatic transport**: every project relies on copy-paste (website, GitHub issue) or peer
  addon messages; none knows whether a string was actually submitted.
- **Trust**: QuestieTrace carries a `contributorId` and counts distinct sessions, but I found no
  per-contributor weighting or anomaly rejection in the extractor code I read; the intake's
  acceptance rules are outside the repo.
- **Negative evidence** ("this NPC is no longer here", "quest removed") is handled only by
  newest-wins on scalars; spawn clusters never expire [inferred from `merge/npc/spawns.ts`
  commentary — no time decay mentioned].

### Could not be found / not verified
- `QuestieDebugOffer` source (removed upstream; described from memory only).
- QuestieTrace's intake server (`questie.dev/trace`) code and its accept/reject rules; the
  `crates/relations` extractor; the `trace-data` repo contents.
- The generated delta-base's generator (`forever-base-db`, outside the repos).
- How AutoQuestLearner's community seed is gathered from players.
- Whether Questie-Epoch's `characterName` reaches any export path I did not read.
- QuestieTrace spec headers say "v9" while the code is at schema 22; I cited specs for behaviour
  and code for constants, and did not reconcile every spec statement with code.

---

# Part C. Group C: nodes, rares, loot lists, prices: how existing addons record them

Read-only source analysis, 2026-12-01. Nothing downloaded was run, built or installed.
Claim marks: **[read]** = read in code (file:line, relative to the repo root named in the section),
**[inferred]** = my conclusion from code read, **[reported by ...]** = stated by the project's own docs, not verified in code.

Sources (all under `%TEMP%\data-harvest\`):

| Addon | Directory | Origin | Commit / version |
|---|---|---|---|
| GatherMate2 | `GatherMate2` | github.com/Nevcairiel/GatherMate2 | 0d5bc6b (2026-11-14), toc Interface 16001,120105,120107 |
| GatherMate2_Data | `GatherMate2_Data` | github.com/Nevcairiel/GatherMate2_Data | 29fe725 (2026-11-13) |
| Gatherer | `Gatherer` | github.com/buildthehomelab/wow-addon-Gatherer (a fork: Gatherer 3.1.x for 3.3.5a plus extra zone maps; the official Norganna repo was not found on GitHub) | ca99697 (2026-11-05), toc Version 3.1.19 (README says 3.1.16 base) |
| GatherLite | `GatherLite` | github.com/Wuild/GatherLite | b22e5a7 (2026-11-29), toc Interface 16001 (Forever only) |
| Routes | `Routes` | github.com/Nevcairiel/Routes | 5c96a32 (2026-11-18) |
| Rarity | `Rarity` | github.com/WowRarity/Rarity | af5be85 (2026-03-28) |
| AtlasLootClassic | `AtlasLootClassic` | github.com/Hoizame/AtlasLootClassic | 8e99341 (2024-05-12) |
| SilverDragon | `SilverDragon` | github.com/kemayo/wow-silverdragon | e99f681 (2026-11-22), toc lists 16001 |
| RareScanner | `RareScanner-src` (zip), `RareScanner` (mirror shell, no addon code) | github.com/curseforge-mirror/rarescanner release v2026.12.01.15.19, `RareScanner_12.1.7.zip` | 12.1.7, Interface 120107 |
| Auctionator | `Auctionator-src` (zip), `Auctionator` (mirror shell) | github.com/curseforge-mirror/auctionator release v2026.12.01.12.27, `Auctionator-357-1-g96e525a.zip` | 357-1-g96e525a, toc lists 16001 |
| TSM (old, fork) | `TSM` | github.com/BanditTech/TradeSkillMaster (TSM 2.x for 3.3.5, an Ascension private-server fork) | e9a5b87 (2024-05-03) |
| TSM AppHelper | `TSM_AppHelper` | github.com/hippuli/TradeSkillMaster_AppHelper (third-party copy) | 23c1c35 (2022-10-04), v4.0.23, Interface 30400 |
| HereBeDragons | `HereBeDragons` | github.com/Nevcairiel/HereBeDragons | 90a7b2d (2026-10-02), HereBeDragons-2.0 minor 35 |
| HandyNotes | `HandyNotes` | github.com/Nevcairiel/HandyNotes | 438a547 (2026-10-02) |

Could not be downloaded:
- **Auctionator's own repository**: `github.com/Auctionator/Auctionator` returned "repository not found". The CurseForge mirror's release zip was used instead.
- **Official TradeSkillMaster (4.x) and the TSM desktop app**: no public repository found. What was read is an old TSM 2.x fork and a third-party copy of AppHelper 4.0.23 whose `AppData.lua` is an empty file (0 bytes). The 4.x app's file format and upload protocol were **not** read.
- **Official Gatherer** (Norganna): no GitHub repository found; a fork of 3.1.x was read.
- **NPCScan**: `github.com/Torhal/NPCScan` exists but was not cloned (time); SilverDragon and RareScanner cover the question.
- **GatherMate2_Data's generator script**: not in the repository (only data files, an import module and a packager workflow).

Two notes on the downloaded material:
- The Auctionator zip contains `AGENTS.md`, which tells AI tools not to use the repository as a basis of reference, and its `LICENSE` is "All Rights Reserved" (plusmouse, borjamacare). That file is the repository's text, not an instruction from you; I continued the read-only analysis and report behaviour only, with no code reproduced beyond a schema outline. It matters for your design: nothing in Auctionator is licensed for copying.
- The RareScanner zip is the release published on the day of this analysis. Its telemetry code speaks of "obfuscated GUIDs" from 12.1.7; see that section. Whether Forever (1.60.1) does the same is not established by anything read here.

---

## GatherMate2 (+ GatherMate2_Data)

### Detection
Events registered, `Collector.lua:80-87` **[read]**: `UNIT_SPELLCAST_SENT` (all units, filtered to player), `UNIT_SPELLCAST_STOP`, `UNIT_SPELLCAST_FAILED`, `UNIT_SPELLCAST_INTERRUPTED` (unit events, player), `CURSOR_CHANGED`, `UI_ERROR_MESSAGE`. `LOOT_CLOSED`, `COMBAT_LOG_EVENT_UNFILTERED` and `CHAT_MSG_LOOT` are commented out (`Collector.lua:88-90`), so the gas-cloud and camel-figurine paths (`Collector.lua:112-152`) are dead code **[read]**.

Three ways a gather is recognised:
1. **Spell sent with a target name** (`Collector.lua:213-236`) **[read]**: `UNIT_SPELLCAST_SENT(unit, target, castGUID, spellID)`. The spell ID is turned into a localized spell name (`C_Spell.GetSpellName`) and looked up in a table of gathering spell names built at load from fixed spell IDs (Mining 2575, Herb Gathering 2366, Fishing 7620, Opening 3365, Pick Lock 1804...; `Collector.lua:14-53`; names that fail to resolve are skipped, with a comment naming WoW Forever, line 32). If the event's `target` string is a known node name (`GatherMate:GetIDForNode`), the node is recorded immediately, **at cast start, not at success or loot**.
2. **Tooltip text** (`Collector.lua:293-303`) **[read]**: when the target name is not a known node, it reads `GameTooltipTextLeft1:GetText()` (on the sent event, on `UNIT_SPELLCAST_STOP`, and on `CURSOR_CHANGED`) and records if that text is a known node name. Skipped while the mouse is over the minimap (line 295).
3. **Skill-too-low error** (`Collector.lua:196-208`) **[read]**: on `UI_ERROR_MESSAGE`, if the message contains the mining/herb/lockpick/opening spell name, the tooltip's first line is taken as the node. This records nodes the player could not gather.

Secret values: every path returns early when `issecretvalue()` is true for the cast's spell, target, the tooltip text or the error message (`Collector.lua:198, 214, 297`) **[read]**. So in a fight with secrets, a gather is simply not recorded.

### What is recorded
`GatherMate2.toc:16` **[read]**: SavedVariables `GatherMate2DB` (settings, AceDB) and one flat table per profession: `GatherMate2HerbDB`, `GatherMate2MineDB`, `GatherMate2FishDB`, `GatherMate2GasDB`, `GatherMate2TreasureDB`, `GatherMate2ArchaeologyDB`, `GatherMate2LoggingDB`.

Schema, `GatherMate2.lua:393-405` **[read]**:
```lua
GatherMate2MineDB = {
  [uiMapID] = {
    [encodedCoord] = nodeID,   -- one number per node, nothing else
  },
}
```
That is the whole record: **no timestamp, no count, no source, no character, no loot, no confidence**.

### Coordinates
- Position is the **player's** position: `HBD:GetPlayerZonePosition()` (`Collector.lua:245`) **[read]**, zone-relative 0-1 on the current uiMapID.
- Encoding (`GatherMate2.lua:673-688`) **[read]**: `floor(x*10000+0.5)*1000000 + floor(y*10000+0.5)*100`, x and y clamped to 0.9999. Four decimal digits of the map fraction each, i.e. 0.01% of the map's width; the last two decimal digits of the number are unused padding. On a 5,000-yard-wide zone that is 0.5 yard **[inferred]**. GatherMate2_Data's README documents the same thing as `XXXXYYYY00` **[reported by GatherMate2_Data/README.md]**.
- Fishing and gas: intended to shift the point 15 yards along the player's facing (`Collector.lua:280-288`; the comment says 20, the code 15). The guard at `Collector.lua:259` compares `node_type` (a database name, "Fishing"/"Extract Gas") against the **localized spell name**, which matches only where the two strings are equal (enUS) **[inferred]**.
- Phased maps are folded to a base map (`GatherMate.phasing`, `Collector.lua:251`, `Constants.lua:1624`); blacklisted maps (garrisons) are skipped (`Collector.lua:250`) **[read]**.

### Identity
- **By localized name**, mapped to GatherMate's **own** node IDs (`Constants.lua:13-745`: e.g. Fishing 101..., Mining 201...) **[read]**. Not game object IDs. `CreateNodeLookupTables` (`GatherMate2.lua:309-353`) builds name→id from the AceLocale node tables, with `variants` (several names → one id) and `old_ids` (renumbering map).
- A separate vanilla locale table (`GatherMate2NodesVanilla`, line 308) covers names that differ in the old world.
- No GUID is read anywhere in the collector **[read: no `GUID` use in Collector.lua besides the unused combat-log code]**.

### Dedupe / merge
- `AddNodeChecked` (`GatherMate2.lua:410-435`) **[read]**: before adding, every existing node of the same type within `cleanupRange` yards is **removed** if it has the same node id (or is the common node a rare one replaces); then the new point is written. So a re-gather **moves** the node to the latest player position; there is no averaging. Radii default 15 yards (herb, mine, fish, treasure), 50 (gas), 10 (archaeology), 20 (logging) (`GatherMate2.lua:51-59`).
- Rare-spawn rule (`Constants.lua:753-802`, `GatherMate2.lua:422-427`) **[read]**: a table of rare id → the common ids it shares spawn points with (silver over tin/copper, etc.). Adding a common node deletes a nearby rare one; adding a rare node where a common one exists is skipped. One spawn point therefore holds one id; the fact that a point can spawn several things is discarded.
- Consecutive duplicate guard: same encoded coord and same name as the last add returns early (`Collector.lua:265-266`).
- Manual "cleanup" sweeps the whole database with the same radius rule in a coroutine (`GatherMate2.lua:611-652`) and drops nodes whose id no longer has a name (`RemoveDepracatedNodes`, 139-150).
- Distance is computed in yards via zone size from HBD (`FindNearbyNode`, `GatherMate2.lua:471-501`).

### Versioning, staleness, privacy
- `db.global.data_version` gates one-off migrations (`GatherMate2.lua:105-129`) **[read]**. No per-node version, game build or date. No staleness: a node lives until a cleanup or a manual delete.
- Nothing personal is stored (no character names). Nothing leaves the client.

### Import (GatherMate2_Data)
- The data addon is load-on-demand tables `GatherMateData2<Type>DB = { [uiMapID] = { [coord] = nodeID } }`, the same shape as the saved tables (`GatherMate2_Data/README.md`; `forever/MiningData.lua:1-5`) **[read]**. It already ships a **Forever** set: `forever\HerbalismData.lua` (250 KB) and `forever\MiningData.lua` (131 KB), loaded only for game type `camelot` (`GatherMate2_Data.toc`) **[read]**. Those coordinates end in `...000`, i.e. three significant digits (0.1% of the map) **[read: file head]**.
- Merge (`GatherMateData.lua:186-308`) **[read]**: style "Merge" calls `InjectNode2` for every point; "Overwrite" first clears the whole profession database. `InjectNode2` (`GatherMate2.lua:443-453`) writes `nodedb[zone][coords] = id` **with no proximity check**: imported points sit beside the player's own, and a later manual cleanup merges them. A per-expansion zone filter is optional.
- Auto-import (`Config.lua:1309-1325`) **[read]**: compares the data addon's `X-Generated-Version` toc field with `importers[addon].lastImport` and re-imports when the data is newer.
- How the set is built: the toc says "Wowhead Data dump for GatherMate2", the newest commit is "Update retail data from WoWHead", and the README's only described method is manual (Wowhead object page → "Copy All → TomTom Command" → convert by hand) **[reported by GatherMate2_Data.toc, git log, README.md]**. **No generator script is in the repository**, so the scraping method itself could not be read.

### Sharing
None in the current code. The comment at `GatherMate2.lua:438` mentions "importer/sharing" but no comm code exists in the repository **[read: no SendAddonMessage/AceComm use]**.

### Misses / gets wrong
- Position is the player's, up to interaction range from the node; re-gathers overwrite rather than converge.
- Recorded at cast start: an interrupted cast still leaves a node. (Harmless for location; it means "seen", not "gathered".)
- Identity is a localized name through a hand-kept table; an unknown name is silently dropped, so new nodes are never discovered.
- No object ID, no timestamps, no visit counts, no loot, no respawn, no confidence, no provenance (own vs imported is lost at merge).
- One spawn point = one node id; shared spawn points (rare/common) are flattened.

---

## Gatherer (classic, 3.1.x fork)

Paths below are relative to `Gatherer/Gatherer/`.

### Detection
- Its own library **LibSwag** (`Swag/LibSwag.lua`) **[read]**: registers `LOOT_OPENED`, `UNIT_SPELLCAST_SENT/SUCCEEDED/INTERRUPTED/FAILED` (lines 430-434). On SENT with a known loot spell it stores the spell, start time and the target name (or the last tooltip text; it replaces `GameTooltipTextLeft1.SetText` to remember tooltips, lines 395-401, which would taint in a modern client) (lines 164-174). On `LOOT_OPENED` within 1 s of the spell's success it reads every loot slot (`GetLootSlotInfo`, `GetLootSlotLink`, coin parsed from text) and calls the hooks with a loot type and the list (lines 202-283). `IsFishingLoot()` marks fishing. It even learns unknown spells: a spell whose first loot item is a known item category three times is remembered as that loot type (`LibSwagData.ai`, lines 245-270).
- `UI_ERROR_MESSAGE` (`GatherEvent.lua:139-160`) **[read]**: parses the "requires skill" error formats and records the moused-over node with source `"REQUIRE"`.
- So unlike GatherMate2, a normal gather is recorded **at loot**, with its loot.

### What is recorded
`Gatherer.toc:21` **[read]**: `GatherItems` (nodes), `Gatherer_DropRates`, `GatherDrops` (old drops), `LibSwagData`, `Gatherer_SharingBlacklist`, settings.

Nodes, `GatherStorage.lua:36-41, 100-208` **[read]**:
```lua
GatherItems = { dbVersion = 3,
  [continent] = { [zoneToken] = { [objectId] = { gtype = "MINE",
      { x, y, count, harvested, inspected, source },   -- POS_X, POS_Y, COUNT, HARVESTED, INSPECTED, SOURCE
  } } } }
```
- `count`: times the player actually opened it (incremented only when loot and coin were both present, `GatherEvent.lua:180`).
- `harvested`: `time()` of the last add/update; `inspected`: `time()` of the last own confirmation (set only when `source` is nil).
- `source`: nil = seen myself; `"REQUIRE"`; `"IMPORTED"`; `"DB:..."`; or a comma list of player names who sent it.

Drop rates, `GatherDropRates.lua:80-107` **[read]**:
```lua
Gatherer_DropRates = { dbVersion = 2,
  [continent] = { [zoneToken] = { [objectId] = { total = N, [itemId] = summedCount } } } }
```
`total` is the number of gathers that yielded at least one item: **a real denominator per node type per zone**, with item quantities summed. Only the player's own gathers feed it (`GatherApi.lua:60-62`).

### Coordinates, identity
- Zone-fraction floats from Astrolabe, unrounded (`GatherUtil.lua:609-623`), stored per continent index and a **zone token** (a locale-independent string, the map file name per the fork's README) **[read / reported by README.md]**.
- Identity: localized node name → **real game object entry ID** via per-locale tables (`GatherNodes.lua`: "Kupfervorkommen" = 1731, Copper Vein) **[read]**. The stored key is the object ID, so data is locale-independent even though detection is by name.

### Merge
`GatherStorage.lua:124-193` **[read]**: a new observation matches an existing node of the same object ID within **10 yards** (15 for REQUIRE, 25 for database imports). On a match the position becomes the **count-weighted running average** of old and new (lines 158-159); imports never modify a node the player has seen (line 153). Source lists are merged; an own sighting clears the source (verified).

### Sharing
- **Live broadcast** (`GatherComm.lua:42-110`) **[read]**: each own gather (and REQUIRE) is sent as an addon message, prefix `GathX`, to GUILD and/or RAID: `objectId;continent;zoneToken;x;y;coins:itemIdxcount:...`. A same-node repeat is suppressed (`lastHarvest`).
- **Receive** (`GatherComm.lua:114-154`) **[read]**: per-channel enable/receive settings, a per-player blacklist, drop of a message identical to the last one; validates that the object ID is known and the zone token resolves; then `AddGather` with the sender's name as source and `wasGathered=false` (count not incremented, drop rates not fed).
- **Bulk send** (`GatherReport.lua:365, 726-751`; handshake in `GatherComm.lua:156-249`) **[read]**: OFFER n → PROMPT (popup "X wants to send you N nodes", 15 s timeout) → ACCEPT/REJECT/BUSY → nodes whispered as `GathX` messages with PAUSE/CONTINUE flow control → DONE/COMPLETE. Whispered nodes are accepted only from a player just accepted.
- Version probe: `VER` reply (`GatherComm.lua:201-202`).

### Versioning / validation
`dbVersion` on each saved table with converters and a "database too new, set aside" path (`GatherStorage.lua:850-925`, `GatherDropRates.lua:32-69`) **[read]**. Coordinates ≤ 0 are rejected (line 108), so nodes at negative map positions are lost (the code's own comment, lines 106-107).

### Misses / gets wrong
- Other players' names are stored in the node's source field (privacy).
- Shared nodes are trusted as sent (only id/zone validity is checked); no rate limit.
- The drop-rate denominator counts only gathers with loot; a gather that yields nothing is invisible. Per zone, not per node position.
- `harvested` is overwritten: one timestamp, so no respawn interval can be derived.
- 3.3.5 API throughout (`SendAddonMessage` without prefix registration, `GetMapZones`); the tooltip hook replaces a Blizzard method.

---

## GatherLite (Forever)

The only node addon here written for Forever alone, and the only one with its generator in the repository.

### Detection
`scripts/main.lua:366-372` registers `UNIT_SPELLCAST_SENT/SUCCEEDED/FAILED/INTERRUPTED`, `LOOT_OPENED` **[read]**. `scripts/methods.lua:791-858` **[read]**:
- SENT: (unit must be player; `target`, `castGUID`, `spell` must not be secret) the spell ID is mapped to a kind; the **target name** is mapped to a node (`findNodeType`, 374-382); the player's zone position is captured **now** into a tracker together with `castGUID`.
- SUCCEEDED with the same `castGUID` and spell: `RegisterNode` (a location record). FAILED/INTERRUPTED with that castGUID: tracker reset. Matching on castGUID is stricter than GatherMate2 (no stray record from an unrelated cast).
- `LOOT_OPENED` within 1 s of success: `UpdateNode` reads the loot slots and adds them to the node.
- Never in instances (`IsInInstance()`), and every event argument is checked with an `IsSecret` wrapper first.

### What is recorded
SavedVariables `GatherLiteSettings` (AceDB; `GatherLite.toc`, `main.lua:346`), `db.global.nodes[kind]` as a list (`config.lua:48-53`). Record, `methods.lua:665-680, 758-787` **[read]**:
```lua
{ type = "mining", object = 1731, mapID = 1429, posX = 0.41, posY = 0.63,
  loot = { { name = "...", count = n, link = "|c...|r" }, ... },  -- summed per item name
  coins = n, date = date('*t'),                                    -- table of the last visit
  worldX = ..., worldY = ..., instance = ... }                     -- derived via HBD at save
```
Loot is aggregated per item **name** (not ID) with a running count; **no visit counter**, so the sums have no denominator. `date` is overwritten.

### Coordinates, identity, dedupe
- `HBD:GetPlayerZonePosition()` floats, unrounded, plus the uiMapID (`methods.lua:825`). World coordinates and instance are derived and kept alongside (678-680).
- Identity: target name → catalog entry → an **object ID** (`scripts/nodes.lua`: each entry lists several real object IDs, e.g. copper `{1731, 2055, 3763, 103713, 103714, 562111}`, with name aliases; the first, or a per-map one, is used) **[read]**. So the stored id is a real object ID, but chosen by name, not read from the object.
- Dedupe (`methods.lua:30, 192-217, 384-387, 659`) **[read]**: a new gather is dropped if a saved node with the same object and map lies within `NODE_RANGE = 0.0065` **map fraction** (Euclidean in 0-1 space, so the radius in yards varies with zone size and is not round on non-square maps). No position update on a re-gather.
- A gather near a predefined (shipped) point "promotes" it to a personal record (`methods.lua:663, 682-685`).

### Shared data set: the Wowhead importer
`tools/update_forever_wowhead.py`, documented in `tools/wowhead/README.md` **[reported by that README unless marked]**:
- Reads `https://www.wowhead.com/forever/object=<id>` pages, parses the page's `g_mapperData` JSON without executing scripts (`update_forever_wowhead.py:83-125` **[read]**), takes map ids from each layer's `uiMapId`, normalizes coordinates.
- State file `tools/wowhead/forever.json` (schema 2): nodes grouped object → map → integer coordinates, plus per-object source URL, **SHA-256 of the HTML**, counts and warnings (`update_forever_wowhead.py:356` **[read]**). Generated Lua `plugins/database/data/forever.lua`: `[objectID][uiMapID] = { x, y, x, y, ... }` flat pairs, 3 decimals in the file read **[read: file head]**.
- Updates are **additive**: a missing spawn or an empty response never erases a known location. Duplicates by exact object/map/coordinate are removed; nearby points stay separate.
- Fetching is through a real graphical Chromium via Playwright, sequential, at least 10 s apart; it stops on refusals and validates canonical URLs. The README records one refresh being refused (HTTP 405) after 29 pages.
- Stated size: 30,544 unique locations across 152 object pages (README, refresh of 2026-11-04).
- The README itself cautions: "A Forever URL identifies Wowhead's selected database, but does not establish that every spawn was newly verified in the client."

### Sharing
Only a version check over AceComm (GUILD/RAID/PARTY/BATTLEGROUND/YELL; `methods.lua:1241-1256`) **[read]**. No node sharing.

### Misses / gets wrong
Player position, not node position; dedupe radius in map fraction; loot keyed by name with no attempt count; one overwritten date; new object types are never discovered (unknown names are dropped; the README says unknown IDs are reported by the importer but must be added by hand).

---

## Routes

Display and route-planning only. It reads node positions from other addons through `Plugins/GatherMate2.lua`, `Gatherer.lua`, `GatherLite.lua`, `HandyNotes.lua` and solves a travelling-salesman tour (`TSP.lua`); the events it registers are `ADDON_LOADED`, `MINIMAP_UPDATE_ZOOM`, `CVAR_UPDATE` (`Routes.lua:1050, 1234-1235`) **[read]**. It collects and shares nothing. Its only relevance: a node store that wants to feed Routes needs to expose "all nodes of type X on map Y" as coordinates.

---

## Rarity (denominators)

Rarity never discovers what drops where; it has a hand-written item database (`DB/Mounts/*.lua` etc.) where each item names its detection method, sources and **expected chance** (e.g. `method = NPC, npcs = {142692}, chance = 33, questId = {...}, coords = {...}`; `DB/Mounts/BattleForAzeroth.lua:12-23`) **[read]**. What it measures is the player's **attempt count** per item. Methods: `NPC, BOSS, ZONE, USE, FISHING, ARCH, SPECIAL, MINING, COLLECTION` (`DB/SharedConstants.lua:173-184`).

Events, `Core/EventHandlers.lua:62-97` **[read]**: `LOOT_READY`, `BAG_UPDATE` (bucketed 0.5 s), `COMBAT_LOG_EVENT_UNFILTERED`, `UNIT_SPELLCAST_SENT/STOP/FAILED/INTERRUPTED/SUCCEEDED`, `CURSOR_CHANGED`, `LOOT_CLOSED`, `UPDATE_MOUSEOVER_UNIT`, `ENCOUNTER_END`, `CRITERIA_COMPLETE`, `QUEST_TURNED_IN`, `CURRENCY_DISPLAY_UPDATE`, `ISLAND_COMPLETED`, `SHOW_LOOT_TOAST`, and interaction-frame show/hide.

How an attempt is counted:
- **Kill, by looting the corpse** (`EventHandlers.lua:2046-2077`, `Core.lua:798-877`) **[read]**: on `LOOT_READY`, for every loot slot `GetLootSourceInfo(slot)` returns the GUIDs of the corpses contributing (AoE loot gives several). Each GUID is processed **once** (`Rarity.guids[guid]`, session memory): it must be `Creature` or `Vehicle`, the NPC ID is field 6 of the GUID (`Core.lua:690-700`, returns nil for a secret GUID), and every enabled item listing that NPC gets +1. Guards: loot produced by a gathering/opening spell is excluded (`Core.lua:835`), bank/mail/AH/trade open excluded (`EventHandlers.lua:1258-1281`), a session lock against the double `LOOT_READY` (1250-1256), pickpocket loot counted separately and the GUID released afterwards (2097-2100), unique items already in bags not counted (`Core.lua:859`).
- **Zone-wide drops**: the same corpse event also gives +1 to every item whose `zones` list contains the current uiMapID or zone name (`Core.lua:879-888`, `EventHandlers.lua:1909-1931`), minus `excludedMaps`.
- **Boss kills you may never loot**: combat log `UNIT_DIED` for an NPC in the boss list, killed by you/party/raid, once per GUID, only while the player is in combat or dead (`EventHandlers.lua:414-460`) **[read]**. Where Blizzard keeps a kill statistic, the item instead uses `GetStatistic(id)` summed per character GUID (`Core/Detection.lua:145-176`) and the corpse path is skipped to avoid double counting (`Core.lua:856-857`).
- **Fishing** (`EventHandlers.lua:849-892, 1859-1931`) **[read]**: a fishing/opening spell on SENT sets `isFishing` with a 22 s timeout; on `LOOT_READY` while fishing, every fishing item whose zone matches gets +1, with `requiresPool` items counted only if the tooltip showed a pool (`isPool`). So the denominator is **casts that produced loot in the zone**.
- **Container opens** (`EventHandlers.lua:1003-1050`) **[read]**: bag counts are snapshotted; when the count of a listed container item **goes down**, each item obtainable from it gets +1.
- Others: mouseover of two specific NPC IDs (camel figurine, 695-724), quest turn-ins, criteria, encounter end, currency changes.

Stored per item (in `RarityDB` profile groups) **[read]**: `attempts`, `lastAttempts`, `realAttempts`, `time` (seconds spent, from session tracking, `Core/Session.lua:74-86`), `dates[day]`, `finds = { {num, totalAttempts, totalTime, attempts, time}, ... }`, `totalFinds` (`EventHandlers.lua:797-832`).

What it misses for a data collector:
- Attempts are counted **per wanted item, not per source**: there is no table of "kills of NPC X" and no record of what was actually looted, so no drop table can be derived from its data.
- GUID dedupe is session memory; with secret GUIDs in a fight the kill is not counted (returns nil).
- Kills by loot require the player to loot; the combat-log path covers only listed bosses.
- Nothing is uploaded; the `chance` values are hand-entered.

Worth copying: `GetLootSourceInfo` per slot to attribute loot to each corpse and to count each corpse exactly once; the exclusion list (gathering spell active, bank/mail/AH/trade open, double `LOOT_READY`); bag-count decrease as the "container opened" signal; using the game's own statistics where they exist.

---

## AtlasLootClassic

Static data only; it observes nothing in play.
- Loot tables are hand-written Lua: instance → boss (`npcID`) → difficulty → ordered item IDs (`AtlasLootClassic_DungeonsAndRaids/data.lua`, e.g. `npcID = 11520` at line 281) **[read]**.
- Drop rates: `AtlasLootClassic_DungeonsAndRaids/droprate.lua` is `[npcID] = { [itemID] = percent }` between a `--##START-DATA##` marker, i.e. a generated file whose generator is not in the repository; `droprate_override.lua` holds hand corrections "that get included after a droprate update" (`[itemID] = percent | false`) **[read]**. The origin of the percentages is not stated in the files read; Wowhead appears in the code only as a link target (`AtlasLootClassic/Button/Item_type.lua:52-135`) **[read]**. That the numbers come from Wowhead is likely but **not established here**.
- `AtlasLootClassic_Data/source.lua` is a reverse index item → source.

Gap for us: percentages with no sample size, no date, no build; an override file exists precisely because the generated numbers were wrong for guaranteed and shared-table drops.

---

## SilverDragon and RareScanner (rare sightings)

### SilverDragon
- **Detection** **[read]**: `scan/targets.lua:51-53` registers `PLAYER_TARGET_CHANGED`, `UPDATE_MOUSEOVER_UNIT`, `NAME_PLATE_UNIT_ADDED`; plus group members' targets on a periodic scan (68-77). A unit qualifies if `UnitClassification` is `rare`/`rareelite`, or its NPC ID is in the shipped mob database or the user's custom list (92-135). NPC ID comes from the unit GUID under `pcall(UnitGUID)` (`util.lua:64-73`). `scan/vignettes.lua:139-140` registers `VIGNETTE_MINIMAP_UPDATED`, `VIGNETTES_UPDATED`; it reads `C_VignetteInfo.GetVignettes()`, `GetVignetteInfo`, `GetVignettePosition(vignetteGUID, uiMapID)` with a fallback to the parent map (264-302) and maps `vignetteID` to mobs through shipped tables. Also monster yells (`scan/chat.lua`) and a targeting macro.
- **Position**: for unit sightings it is the **player's** zone position (`scan/targets.lua:122`); for vignettes the vignette's own position **[read]**.
- **What is saved** (`core.lua:538-545, 790-792`) **[read]**: only `SilverDragon3DB.global.mob_seen[npcID] = time()` and `mob_count[npcID] += 1`. No coordinates of sightings are persisted. Rare locations come from shipped per-expansion data (`Data/<Expansion>/`, including a `Data/Forever` folder), encoded like HandyNotes: `floor(x*10000+0.5)*10000 + floor(y*10000+0.5)` (`util.lua:207-213`).
- **History** (`History/module.lua:84, 140-218`) **[read]**: a session-only list (`self.data = {}`), each entry `{id, zone, x, y, source, when = time(), guid, vignetteGUID, shard}`; shown so players can work out respawns by eye. Not saved, no interval computed.
- **Shard** (`util.lua:104-111`, `shards.lua:22-51`) **[read]**: the fifth field of a Creature/Vehicle/Vignette GUID (zoneUID) is tracked as the current shard from every target, mouseover, nameplate and vignette; a change fires `ShardChanged`. Secret GUIDs are skipped.
- **Sharing** (`outputs/sync.lua:49-125`) **[read]**: each own sighting is sent via ChatThrottleLib addon message, prefix `SilverDragon`, tab-separated `protocol_version, "seen", id, name, zone, level, x, y, GUID`, to GUILD (outside instances), RAID/PARTY (home groups) or INSTANCE_CHAT. Receivers check the protocol version and per-channel opt-ins, and never re-broadcast synced sightings.
- **Dedupe**: per `id:zone` notification delay (`core.lua:769-798`); per vignette GUID (`scan/vignettes.lua:266-286`).
- **Misses**: no persistent sighting log, no positions learned from play, no respawn estimate, no kill detection.

### RareScanner
- **Detection** (`Core/Service/RSEventHandler.lua:1062-1094`) **[read]**: `VIGNETTE_MINIMAP_UPDATED`, `VIGNETTES_UPDATED`, `NAME_PLATE_UNIT_ADDED`, `UPDATE_MOUSEOVER_UNIT`, `PLAYER_TARGET_CHANGED`, `PLAYER_SOFT_INTERACT_CHANGED`, `LOOT_OPENED`, monster yell/emote/say, and (telemetry on) `UNIT_DIED`, `SHARD_TRANSFER`, `GROUP_ROSTER_UPDATE`. Unit GUIDs are split on "-"; `Creature`/`Vehicle` → NPC ID, `Object`/`GameObject` → container ID (39-80). Every value is tested with `issecretvalue` before use.
- **Containers from loot** (`RSEventHandler.lua:287-312`) **[read]**: on `LOOT_OPENED`, `GetLootSourceInfo(slot)` gives the source GUID; if it is a `GameObject`, field 6 is the **object ID**, and the container's "found" record is created or its position updated to the player's. This is the one place in this whole group where an object ID is taken from the GUID rather than from a name.
- **What is saved** (`Core/Data/RSGeneralDB.lua:216-295`) **[read]**: per entity ID one record `{ mapID, artID = {..}, coordX, coordY, atlasName, foundTime = time() }`, overwritten at each sighting (last position, last time). `artID` (`C_Map.GetMapArtID`) distinguishes phases of the same map. In debug mode it also accumulates distinct coordinates of multi-spawn containers as 4+4 digit strings (247-266): the author's own harvesting tool.
- **Respawn timers: yes, as a telemetry plugin** (`Core/Plugins/TelemetryPlugin/`), opt-in (`RSConfigDB.IsTelemetryEnabled`):
  - Schema (`RSTelemetryDB.lua:13-24`) **[read]**: `RareScannerDB.global.telemetry = { version, npcs[npcID] = { samples = { {spawnTime, deathTime?, mapID, sender?, gap?, live?, shard?, offline?}, ... } }, recentKills[shardID][npcID] = { timestamp, mapID } }`. All times are `GetServerTime()`.
  - Death: `UNIT_DIED` → `C_CreatureInfo.GetCreatureID(guid)` → `SetKill(shard, npcID, now, mapID, session)` (`RSEventHandler.lua:209-218`, `RSTelemetryEngine.lua:77-92`).
  - Respawn: a creature GUID **not seen before in this session** appearing after a recorded kill of that NPC in the same shard yields a sample `deathTime = kill, spawnTime = now, live = true`: an **upper bound** of the respawn (`RSTelemetryEngine.lua:98-140`).
  - The code states why: earlier versions took the spawn time out of the creature GUID's last field; from 12.1.7 the comments say GUIDs are obfuscated and valid only within one game session, so kills from another session are discarded and samples that claim an exact spawn time after a cut-off date are rejected as coming from old versions (`RSTelemetryDB.lua:49-50, 105, 323-333`; `RSConstants.lua:1444`) **[read; the claim about the client is the addon author's, not verified]**.
  - Reliability marks: `gap` when the player was offline ≥ 1800 s, or ≥ half of the measured interval, or changed zone, between death and sighting; `offline` seconds recorded; a 300 s heartbeat stores "last online" so a crash is still detected (`RSConstants.lua:1447-1450`, `RSTelemetryDB.lua:89-200`, `RSTelemetryEngine.lua:120-129`). Joining/leaving a group is treated as a possible layer change (`RSTelemetry.lua:57-70`).
  - Validation (`RSTelemetryDB.lua:336-431`) **[read]**: finite numbers only (NaN/inf rejected explicitly), respawn within 30 s to 7 days, within ×2 of the shipped respawn range if one exists, not in the future beyond 60 s, duplicate by `spawnTime`, at most 5 (15 for live) samples per sender per NPC, 50 samples per NPC with a removal order (no death time first, then gap, then live, then oldest; 440-463). Rejections are counted by reason.
  - Estimation (`RSTelemetryEngine.lua:344-530`, outline read): min/max of observed respawns with outliers beyond 1.5× / ⅓ of the median ignored once 6 samples exist; detection of clock schedules (spawns clustered on minutes of the hour, or every N minutes); "exact respawn" when all samples agree.
  - Sharing (`RSTelemetryComm.lua:19-34, 78-87, 122-125` + constants 1461-1481) **[read]**: AceComm prefix `RSTelemetry2`; items `S,npcID,spawnTime,respawnSeconds,shardID[,gap][,offline][,L]` batched after 3 s plus up to 6 s jitter, ≤ 230 chars, nothing sent in combat or while chat is restricted; receive limits 40 items/min per sender and 60 items/s overall; a guild/group **sync** request (`Q`) on login (30 min cooldown) answered by a few members after a random delay, those with more samples first, with a `C` claim message so others stay quiet. **Sender names are never stored**: an 8-hex-digit hash of the full name is kept instead.
  - Export (`RSTelemetryExport.lua:17-60`) **[read]**: a text block `RSTELEMETRY,<format>,<addon version>,<game build>` then `S,...` lines, deflate-compressed and Base64-encoded for the player to **copy and paste into a web portal**. No desktop app.
  - Data version: `TELEMETRY_VERSION = 4`; an older version's data is discarded rather than migrated (`RSConstants.lua:1436`).
- **Misses**: one position per entity (last seen), so multiple spawn points and patrol paths are lost outside debug mode; unit sightings store the shipped coordinates or the player's, not the unit's; respawn samples are upper bounds since the spawn moment is not observed.

---

## Auctionator (prices)

Read for behaviour only (All Rights Reserved; see the note at the top). It lists Interface 16001 and has a `Source_Forever` folder (constants only) **[read: Auctionator.toc, Source_Forever/Constants.lua]**.

- **Scan** (`Source_ModernAH/FullScan/Mixins/Frame.lua:4-203`) **[read]**: the full scan calls `C_AuctionHouse.ReplicateItems()`, waits for `REPLICATE_ITEM_LIST_UPDATE`, reads `GetNumReplicateItems()` and `GetReplicateItemInfo(i)` for each row, waiting on `ITEM_DATA_LOAD_RESULT` for rows whose item data is not loaded; it enforces the 15-minute replicate cooldown from a stored `TimeOfLastReplicateScan`. There is also an incremental scan from browse results (`Source_ModernAH/IncrementalScan`).
- **Reduction** (`Source/Database/Mixin.lua:104-144`) **[read]**: all rows are grouped per key; only the **minimum buyout** and the **summed quantity** survive, processed 350 keys per frame on a zero-delay ticker.
- **Schema** (`Source/Database/Mixin.lua:15-80`) **[read]**: `AUCTIONATOR_PRICE_DATABASE[realmKey][dbKey] = { m = lastMinPrice, h = { [day] = highestMinSeenThatDay }, l = { [day] = lowestMinSeenThatDay (only when different from h) }, a = { [day] = maxQuantitySeenThatDay } }`, `day` = whole days since a fixed epoch constant. Days older than the configured history length are pruned at each write.
- **Keys** (`Source/Utilities/DBKeyFromLink.lua:1-45`, `Source_ModernAH/Utilities/DBKeyFromBrowseResult.lua:57-68`) **[read]**: item ID as a string; `p:<speciesID>` for pets; `g:<itemID>:<itemLevel>` for gear above a level threshold (with the plain ID as fallback); `gr:<id>:<suffix>` for random-suffix gear on the legacy AH.
- **Realm keying and storage** (`Source/Variables/Main.lua:53-155`) **[read]**: one sub-table per connected-realm root; `__dbversion` with stepwise migrations and a wipe when the version is unknown; realm tables other than the current one are kept **serialized (LibCBOR) as strings** so they cost little at load.
- **Sharing**: none read. Prices stay on the machine.
- **Misses**: only the floor price and total quantity per day; no listing distribution, no seller, no sale detection, no per-scan timestamp finer than a day.

## TradeSkillMaster (desktop-app pattern)

Only old/third-party code could be read (see "Could not be downloaded"). What it shows of the pattern:

- **App → game is a Lua file inside an addon folder.** In TSM 2.x the file is `TradeSkillMaster_AuctionDB/AppData.lua`, listed in that addon's toc (line 25), with the header "This file is populated automatically by the TradeSkillMaster Application and should not be manually modified" and the body `TSM.AppData = { }` **[read]**. At enable (`TradeSkillMaster_AuctionDB.lua:165-222`) **[read]** the addon iterates `TSM.AppData`, whose keys are `"<realm>-<faction>-<scanTime>"` and whose values are JSON-like strings converted to Lua by text substitution and `loadstring`; an entry is imported only if realm and faction match, its scan time is newer than `db.realm.appDataUpdate`, and it is within the averaging window; each item carries `m` (market value) and `b` (min buyout); then `appDataUpdate` is advanced and `TSM.AppData` freed. Per-item processing is deferred (`ProcessAppData`, 133-162).
- **In TSM 4.x the file moved to its own tiny addon**, `TradeSkillMaster_AppHelper` (v4.0.23 read): `AppData.lua` is expected to contain calls to `TSM.LoadData(tag, ...)`, which just queues the arguments under a tag; the main addon later takes them with `TSMAPI.AppHelper:FetchData(tag)` (which also frees them) and checks `IsCurrentRealm(realm)` (realm name plus `-Faction` on classic clients) (`TradeSkillMaster_AppHelper.lua:13-31`) **[read]**. The copy's `AppData.lua` is empty, so the 4.x payload format was **not read**. Separating the helper means the app rewrites a file in an addon that holds no code worth protecting, and the big addon's files are never touched **[inferred]**.
- **Game → app is SavedVariables.** TSM 2.x declares `TradeSkillMasterAppDB` (toc) and fills it for the app: group/operation prices per profile with `lastUpdate = time()` (`TradeSkillMaster/TradeSkillMaster.lua:334-357`), and Accounting's sales as `{copper, quantity, time, saveTime}` rows per item (`TradeSkillMaster_Accounting.lua:224-268`) **[read]**. An `accountKey` (realm name + random number) identifies the account for multi-account sync (`TradeSkillMaster.lua:164`). The upload itself happens in the desktop app, which is closed source and was not read; that it uploads to TSM's servers and downloads region/realm price data on a timer is **[reported by tradeskillmaster.com, from memory, not fetched]**.
- Both directions therefore move only at login/reload: SavedVariables are written at logout/reload, and `AppData.lua` is read at addon load **[inferred; consistent with the project's own measurement that nothing else reaches disk]**.
- **Misses**: no integrity check on `AppData.lua` (the 2.x path `loadstring`s its content); freshness is one timestamp per realm blob.

---

## HereBeDragons (coordinates) and HandyNotes

- HBD builds, at load, a table per uiMapID: `{ width, height, left, top, instance, name, mapType, parent }` in **world yards**, from `C_Map.GetWorldPosFromMapPos(id, (0.5,0.5))` and `C_Map.GetMapWorldSize(id)` (or a second probe at (0,0) where that API is missing; it deliberately avoids (1,1), which "is translated inaccurately" on some maps) (`HereBeDragons-2.0.lua:160-196`) **[read]**. It has a Forever branch (`WOW_PROJECT_CAMELOT`, lines 19, 102, 253) with hand-entered world-map rectangles for continents 0 and 1 (254-255) **[read]**.
- Conversions are linear: world = `left - width*x`, `top - height*y` (`GetWorldCoordinatesFromZone`, 430-439), and the inverse (`GetZoneCoordinatesFromWorldInstance`, 486+). Note the axis swap: `UnitPosition` returns `y, x, z, instanceID` (651, 663).
- `GetPlayerWorldPosition()` is `UnitPosition("player")` plus per-instance transforms (661-668); `GetPlayerZonePosition()` converts that to the current uiMapID's 0-1 (681-691). Both return nil where `UnitPosition` does (instances that restrict it).
- Consequences for storage **[inferred]**: a zone fraction is only meaningful with its uiMapID, and uiMapIDs/art change between builds and phases (GatherMate2 needed a migration library and a phasing table; RareScanner stores `artID`). **World coordinates in yards plus the instance (continent) ID** are stable across map art, give true distances for merge radii, and convert to any zone map on demand. GatherLite already stores both. Zone fractions rounded to 4 digits (GatherMate2, HandyNotes `floor(x*10000)*10000 + floor(y*10000)`, `HandyNotes.lua:266-268`) are a display key, not a measurement.
- HandyNotes itself is a pin host; its data plugins are static tables keyed by that coordinate number. Nothing is collected.

---

## Group summary

### Best ideas worth copying
1. **Object/NPC ID from the loot source GUID** (RareScanner `RSEventHandler.lua:287-312`; Rarity `EventHandlers.lua:2046-2072`): at `LOOT_OPENED`/`LOOT_READY`, `GetLootSourceInfo(slot)` names the source of each slot; `GameObject-...-<objectID>-...` and `Creature-...-<npcID>-...` give locale-independent identity with no name table, and discover nodes nobody catalogued. Every node addon here instead maps a localized name through a hand-kept table and drops unknown names.
2. **Count each source once, per GUID** (Rarity `Core.lua:805, 849`), with its exclusions: loot caused by a gathering/opening spell, bank/mail/AH/trade open, the doubled `LOOT_READY`, pickpocketing. That is the denominator rule for kills.
3. **A denominator beside every numerator** (Gatherer `GatherDropRates.lua:87-106`: `total` gathers and summed item counts per object per zone). The only drop-rate record in the group built from play.
4. **castGUID-matched cast tracking** (GatherLite `methods.lua:815-856`): SENT captures target name and position, SUCCEEDED with the same castGUID commits, LOOT_OPENED within 1 s attaches loot. Cleaner than GatherMate2's record-at-cast-start.
5. **Skill-too-low sightings** (GatherMate2 `Collector.lua:196-208`, Gatherer `GatherEvent.lua:139-160`): a node the player cannot gather is still a location, kept with a distinct source ("REQUIRE") and a wider match radius.
6. **Provenance on every record and "own observation beats import"** (Gatherer `GatherStorage.lua:126-180`): source field (self / require / imported / shared), imports never move a self-seen node, wider match radius for fuzzier sources, running-average position.
7. **Merge radius in yards, not map fraction** (GatherMate2 `FindNearbyNode`, Gatherer `ComputeDistance`); and **world coordinates + instance stored with the zone fraction** (GatherLite `methods.lua:678-680`, HBD).
8. **Rare/common shared spawn points** as explicit knowledge (GatherMate2 `Constants.lua:753-802`), but kept as "this point spawns A or B" rather than flattened to one id.
9. **RareScanner's telemetry hygiene**, almost all of it: server time everywhere; samples marked rather than dropped when unreliable (`gap`, `offline`, `live` = upper bound); a 5-minute last-online heartbeat; shard taken from GUIDs and stored per sample; zone/group change as a layer-change mark; explicit NaN/inf rejection of received numbers; plausibility window against known ranges; per-sender caps; rejection counters by reason; sender names hashed, never stored; jittered, batched, combat-silent sends with a claim message so few peers answer; a data `version` that discards rather than half-migrates; an export header carrying format version, addon version and **game build**.
10. **Additive, hash-stamped imports** (GatherLite `tools/wowhead/README.md`, `update_forever_wowhead.py`): the import state keeps source URL and SHA-256 per object, never deletes on an empty response, and separates the authoritative state file (integer coordinates) from the generated Lua.
11. **Auctionator's day-bucketed price record** (`m`, `h[day]`, `l[day]` only when different, `a[day]`), pruning at write, and **other realms kept serialized** so they cost nothing at load; chunked processing of a replicate scan across frames.
12. **TSM's two-file bridge**: game → app through SavedVariables, app → game through a Lua file in a separate tiny helper addon, tagged payloads fetched once and freed, realm/faction and "newer than last import" checks before use.

### Gaps (what none of them does)
- **No one records the node's own position.** All use the player's position at cast or loot (up to interaction range off). Vignette positions (rares, some containers) are the only true object positions used.
- **No raw observation log.** Every store keeps a merged state (one point, one timestamp, one count). Without per-visit rows (time, shard, result) there is no way to recompute merges, derive respawn intervals for nodes, or audit a bad merge. RareScanner's samples list is the single exception, for rares only.
- **No negative observations.** Nobody records "was at this spawn point and it was empty" or "tracked this area for N minutes and saw nothing", so spawn probability and respawn time for nodes cannot be estimated, and stale points never expire (GatherMate2 and GatherLite keep a point forever).
- **Denominators are partial.** Gatherer counts only gathers that yielded loot; GatherLite sums loot with no visit count; Rarity counts attempts per wanted item, not per source, and stores no loot; AtlasLoot ships percentages with no sample size. None records kills of unlooted or empty corpses per NPC, skinning/pickpocket as separate tables, or group size/loot method, which changes what a player sees.
- **No confidence or sample size exposed** anywhere except RareScanner's "exact/reliable after N samples".
- **Secret values are handled only by giving up**: each addon returns early when a GUID, name or spell is secret, so anything that happens in a restricted fight is lost; none defers (e.g. reads the corpse's loot source after the fight, which is where the IDs are available anyway).
- **GUID assumptions may not hold.** RareScanner's newest code says GUID fields are obfuscated per session on 12.1.7. If Forever does likewise, shard ids and spawn ids from GUIDs are session-local labels; the NPC/object ID field is still what all of these addons rely on. This needs measuring in the Forever client before a design depends on it.
- **Build/version stamps on data are rare.** Only RareScanner's export carries the game build; GatherMate2 has one global `data_version`; shipped data sets (GatherMate2_Data, AtlasLoot drop rates) carry no build, date or sample size per record. Phase/art variants are tracked only by RareScanner (`artID`) and a hand table in GatherMate2.
- **Sharing is trust-based and in-game only.** Gatherer and SilverDragon accept whatever a guild/raid member sends (Gatherer stores sender names); only RareScanner validates and rate-limits. No project here has an automatic upload: RareScanner's is copy-paste to a web portal; TSM's app does it but its code is closed and was not read.
- **Shared node sets come from Wowhead, not from play** (GatherMate2_Data, GatherLite), at 0.1% map precision, with no per-point evidence; GatherLite's own README says a Forever URL does not prove a spawn exists in the client. A play-recorded set for Forever would be new.
- **Prices keep only the floor.** Auctionator reduces a full replicate scan to min price and total quantity per day; listing depth, sellers and what sold between scans are discarded.

---

# Part D. Forever data addons and sniff-style collection: what exists (group D)

Read 2026-12-01. Tags: **[code]** = read in code or shipped file (file:line; paths relative to the folder named in each section's header), **[inferred]** = my reasoning, **[reported <url or file>]** = stated by that page or document, not verified in code. Nothing downloaded was run, built or installed. Sections marked "(read by a sub-agent)" were read by a delegated reader from the same local copy; their line numbers were not re-checked by me.

Download directories are listed at the end.

---

## Polestar (installed, 0.4.3.1) and its Codex

Folder: `S:\World of Warcraft\_forever_\Interface\AddOns\Polestar*` (read only). Repo `https://github.com/fitzforge/polestar` (default branch `next`, 1.6 GB, pushed 2026-12-01; newest release v0.4.4.2 of 2026-12-01) [reported gh api]. Licence GPL-3.0-only for code (`Polestar/Polestar.toc` `X-License`, `Polestar/LICENSE`); data folders carry `LICENSE-DATA.txt` [code].

### What the Codex is

- A load-on-demand data addon, `Polestar_Codex` (8.6 MB), "generated by `forge data codex`", decoded lazily by `Polestar/Lookup/Codex.lua` [code: `Polestar_Codex/Npcs1.lua:1-3`, `Codex.lua:1-10`].
- Build stamp in `Polestar_Codex/Meta.lua`: `build = "1.60.1.70888"`, `builtAt = "2026-11-24"`, `schema = 1` [code].
- Counts in `Meta.lua`, which my own count of the pack's records matches exactly [code + counted with `scratchpad/scripts/codex.py`]:

| kind | records | | kind | records |
|---|---|---|---|---|
| item | 22,328 | | npc | 10,692 |
| recipe | 2,766 | | rare | 398 |
| mount | 139 | | object | 1,430 |
| pet | 97 | | treasure | 199 |
| tabard | 41 | | quest | 6,193 |
| instance | 35 | | zone | 60 |
| faction | 75 | | spell | 337 |
| profession | 9 | | role lists | 15 roles |

- Meta's own coverage line: 25,371 item-kind records, 19,409 with a source (share 0.765) [code: `Meta.lua` `coverage`].

### Fields per kind (from the decoder, `Polestar/Lookup/Codex.lua`)

- **item / mount / pet / recipe / tabard** (`:312-328`): quality, reqLevel, spell, repFaction, repStanding, reqSkill, reqSkillRank, status (`retired` / `nosource`), and `sources[]`. Source types (`:189-200`): vendor {npc, cost, limited}, drop {npc, chance, instance}, object {object, chance}, quest {quest, choice}, gift {npc, spell}, craft {spell, skillLine, skill}, rep {faction, standing, npc}, pvp {rank, npc}, container {item, chance}, world {minLevel, maxLevel}. Each source ends with provenance letters (`:183-186`): a atlasloot, c client, d dungeons, g guides, j journal, **l recordings**, p pfquest, q questie, r rarescanner, u curated, w web, e forever. A drop or object source can also carry `requiresQuests` (`:263-268`).
- **npc / rare** (`:330-362`): level, levelMax, faction (`A`, `H`, `AH` or empty), flags (r rare, e elite, b boss, g ghost-only), instance, roles, loot (item id list), spawns {map, x, y, f, z}, subName, vendorAfter (the quest after which it sells).
- **object / treasure** (`:364-382`): treasure flag, loot list, spawns, mailbox + faction, instance.
- **quest** (`:384-470`): level, minLevel, faction, races, classes, zone, start {npc, object, item}, end {npc, object}, pre, preAny, rewards, choices, objectives {type kill/item/object/event/talk, id, count, text}, plus optional xp, repFaction/repStanding, closedBy, parent, how, skill, direct, rotation, per-objective tame / useItem / summonItem / place / hostile elites.
- **instance** (`:480-519`): kind, forever flag, areaId, map, entrance, levels, bosses {name, npc or object, role, items}.
- **profession** (`:538-548`): four ranks with minSkill, max, Alliance and Horde trainer NPC lists, and a per-trainer skill gate.

Real records (pack text, `\t` and `\n` are the pack's own escapes) [code: printed by `codex.py`]:

```
npc 3100 "Elder Mottled Boar":  8;9;;;;;;1411,e,350,433,355,557,356,394,357,470,362,243;1413,e,637,215,...;z26.2,29,24.1,34.8,18.6,,19.3,,,
npc 3164 "Jark":               14;;H;;;sells:arrows,sells:bullets,sells:food,sells:general,vendor;;1411,,543,422;z10.6;tGeneral Goods
item 2589 "Linen Cloth":       1;;;;;;;d12658,66.67,,qp;d2361,53.85,,qp;d1380,53,,lqp;...;d11519,37.26,ragefire-chasm,lqpw;...;o2039,58.64,qp;...;n19425,,qp;w1,45,lqpw
item 159 "Refreshing Spring Water": 1;1;;;;;;v151,25,,lqp;v152,25,,lqp;...
quest 788 "Cutting Teeth":     2;1;H;8589934770;;1411;3143;;;3143;;;;4914,4915;;k3098,10,Mottled Boar;p1411,440,708,;x170
object 1731 "Copper Vein":     ;;1411,e,356,354,360,454,...;z30.5,45.5,...;ideadmines
```

### Where the data came from

`Polestar_Codex/LICENSE-DATA.txt` and `Meta.lua` `sources` list every source with its version [code]. The ones that matter here:

- **Classic-derived**: pfQuest (MIT, rev 104f356), CMaNGOS classic-db (GPL-3.0, rev 22b5146: spawn heights, walk extents, objective counts only), Classic Era client tables 1.15.9.
- **Forever-specific, third party**: QuestieDB "Questie-Forever" 1.1.5 (licence unclear; "come out if the maintainers ask"); Forever client tables via wago.tools (`wow_classic_beta 1.60.1.70888`); "the web quest database's Forever pages" (1,118 entities, 15,205 listed NPCs: "levels, classification, positions, drop counts, requirements"; the site is not named in the notice); **"Forever TrinityCore world database (sniffed spawns, quest objectives, timers, loot, class and profession trainers)"**, `forever-tdb-2026-10-14 + 367ac384fa20`, GPL-2.0, URL `https://github.com/advocaite/TrinityCore/tree/forever` (given in `Polestar_QuestDB/LICENSE-DATA.txt`); **EG Link output** (`https://github.com/JIVESCORP/eg-link-output-wowf`, CC BY 4.0: quest levels, XP, objectives, givers and enders, "quest-tied drop rates").
- **Forever-measured, Polestar's own**: "Polestar Recorder sessions (data/codex/recorded.json): loot, merchant and quest reward windows, and dungeon entry levels. Version: **12469 sessions of 388 counted players; 3610 NPCs, 801 objects, 1030 vendors, 1211 quests, 27 dungeons**. Licence: CC BY 4.0; facts only, no player data"; plus "Polestar Recorder sessions (data/recorded/quests.json): Forever-new quests' prerequisites and objective spots, 2199 quests" [code: `Polestar_Codex/LICENSE-DATA.txt`].
- `Meta.lua` also carries a `parity` table comparing the pack with an internal reference per fact class, e.g. `["drop chances"] = { match = 16934, total = 20707, share = 0.818, internalOnly = { unverified = 1546, notInForever = 1929, ... } }` [code]. What the internal reference is, the file does not say.

How much of the pack is recording-backed, counted from provenance letters [counted with `codex.py`]:

- Source rows: drop 88,844; vendor 18,558; object 14,345; world 4,480; container 4,298; quest 3,435; craft 2,024; rep 1,057; pvp 959; gift 2.
- Drop rows with a chance: 59,318 of 88,844 (29,526 have none). Object rows with a chance: 6,083 of 14,345. **Container rows with a chance: 0 of 4,298.**
- Drop rows with a chance whose provenance includes `l` (recordings): 8,564; includes `w` (web): 43,893; `q`: 37,407; `p`: 35,523.
- Vendor rows: 12,215 are `lqp`, 1,176 `lq`, 666 `l` only: about 14,100 of 18,558 vendor rows are confirmed by a recording.
- Forever-new NPCs (id >= 250,000) [counted with `codex_new.py`]: 1,878 of 11,090 npc+rare records; 1,638 have a level, 1,686 a spawn, 721 a faction side. 464 of them appear as droppers in 1,986 drop rows, of which **798 carry a chance**; provenance there is mostly `q` (739), `lq` (650), `w` (210), `l` (105).

### Drop chances and sample sizes

- The pack stores one number per (item, source): `chance` in percent. **No sample size, no kill count, no confidence, no date** is in the shipped record [code: `Codex.lua:191-198`, record excerpts above].
- The provenance letters say which sources hold the row, not which one the number came from [inferred from `Codex.lua:239-246`].
- The rule that decides when a recording may set a chance is in the repo's `docs/RECORDING.md` ("Trust"): "a drop chance ... changes only on the evidence of 3 distinct counted voters (for a drop chance, each with 10 loot windows of their own ...)"; and "the data build takes only those **quest drops'** chances, any other drop keeps its sources', and an item's sources no player measured are scaled by the median ratio of its measured chances to the sources' figures" [reported `polestar-docs/RECORDING.md:433-451`]. So for ordinary (non-quest) drops the Codex chance is the third-party figure (Classic databases or the web database), not a Forever measurement, even where players recorded the loot.

### Is there an in-game recorder in Polestar?

Not in the installed addon. Grep of `Polestar` and `Polestar_Options` for LOOT_OPENED, MERCHANT_SHOW, TRAINER_SHOW, GetLootSourceInfo finds only gameplay features (auto-vendor, party loot, restock, talents) and references to a separate addon: `Polestar/README.txt`: "Polestar_Recorder (a separate zip) is optional: it records your sessions to improve the routes and stays off until you turn it on" [code]. `Polestar_Recorder` is not installed here.

## Polestar Recorder 0.4.4.2 (separate zip; the contributor pipeline)

Source read: `%TEMP%\data-harvest\Polestar_Recorder\Polestar_Recorder\` (release asset `Polestar_Recorder-0.4.4.2.zip`, 106 KB, GPL-3.0-only per its .toc) and the repo's `docs/RECORDING.md` (saved as `%TEMP%\data-harvest\polestar-docs\RECORDING.md`, 489 lines: the public contract, schema 2).

**Pipeline** [reported `RECORDING.md:7-13, 338-399`]: Recorder addon writes compact text chunks into `PolestarRecorderDB` -> a desktop app ("Polestar Client", Tauri; Windows, macOS, Linux) finds the game, reads SavedVariables, uploads new chunks to `https://data.polestar.guide/v1` -> ingest server validates and stores -> the maintainer's `forge record pull / learn` turns them into data for the build. The client writes `Ack.lua` back into the addon folder so the addon can delete acknowledged chunks (the game only reads addon files at load, so this is safe).

**Opt-in**: the addon alone is off until `/psrec on`; with the desktop client, sharing is on by default once it has found the game, unless the account typed `/psrec off` [reported `RECORDING.md:97-112`].

**Events and APIs** [code]:

- Kills: `PARTY_KILL`, `UNIT_DIED` and the XP chat line; "Forever's combat log is closed to addons (COMBAT_LOG_EVENT_* are callback events; C_CombatLog has no GetCurrentEventInfo)" (`Finds.lua:10-17, 449-455`). A death waits 3 s for its XP line and objective tick (`Finds.lua:40-42`), then `kill` is written, followed by `spawn` when the GUID has a spawn part (`Finds.lua:398-400`).
- Unit census: `NAME_PLATE_UNIT_ADDED`, target, mouseover -> `UnitGUID`, `UnitClassification`, `UnitLevel`, `UnitReaction` (h/n/f: `Finds.lua:121-127`), `UnitIsTapDenied`, `C_QuestLog.UnitIsRelatedToActiveQuest` (`Finds.lua:236-262`).
- Rares and treasures: vignettes (`Finds.lua:293-296`).
- Loot: `LOOT_READY` first, `LOOT_OPENED` as fallback, one read per window (`Finds.lua:627-692`); `GetLootSourceInfo` per slot, falling back to the dead target (`Finds.lua:603-612`); `IsFishingLoot`; gather kind from the cast that preceded the window (herb, mine, skin spell ids `Finds.lua:53-59`).
- Trainers: `TRAINER_SHOW`, all three filters forced on while reading and then restored, spell id from `C_TooltipInfo.GetTrainerService` (`World.lua:361-413`). Vendors: `MERCHANT_SHOW` / `MERCHANT_UPDATE`, `C_MerchantFrame.GetItemInfo` (`World.lua:416-459`).
- Quests: `GOSSIP_SHOW`, `QUEST_GREETING`, `QUEST_DETAIL`, `QUEST_ACCEPTED`, `QUEST_PROGRESS`, `QUEST_COMPLETE`, `QUEST_TURNED_IN`, `QUEST_REMOVED`, log scans; post-hooks on `GetQuestReward` and `C_GossipInfo.SelectOption` (`Quests.lua:362-569`).
- Secret values: every read goes through `ns.Usable` / `ns.Str` / `ns.Num`, which turn a secret into nil (`Recorder.lua:94-116`). "Unit identity is secret in combat and in instances on this client" (`Finds.lua:27-29`).
- GUIDs: "Forever obfuscates the spawn parts of creature GUIDs; the id (6th part) is kept" (`Recorder.lua:118-119`); the 7th part is still stored as `spawnUid` (`Finds.lua:158-163`).

**What is recorded** (record kinds, tab-separated text; full table at `RECORDING.md:194-282`) [reported, with the code above matching for the kinds I checked]:

- Context: `chunk`, `session` (race, class, faction, level, locale, **build**, interface, region, ruleset, recorder and Polestar versions), `map`, `level`, `xp`, `group` (size only).
- Movement: `pos` (player position in 0.01 % of the map, flags, speed), `zone`, `ride`, `taxi`, `land`, `death`, `revive`, `combat`, `rest`.
- Quests: `offer`, `detail`, `text` (title, objective text, detail text, once per character), `accept` (rewards, XP, money), `objectives`, `progress` (each tick with position), `complete`, `turnin` (XP and money actually paid), `abandon`, `fail`, `gossip` (option id and text chosen), `refuse` (the game's error constant name, e.g. `ERR_QUEST_NEED_PREREQS`: how prerequisites are learned), `cast`, `escort`.
- Fights and loot: `kill` (npcId, level, cls, P, xp, rested, tapped, quest objective ticked), `spawn` (npcId, spawnUid, P), `loot` (srcKind, srcId, P, gather, `itemId:count` list, `wanted` = open item objectives), `gather` (objectId, how, skillLine, player's rank), `unit` (npcId, level, cls, **react h/n/f**, P, source), `rare`, `treasure`, `enter`, `encounter`.
- Services: `trainer` (`spellId:cost:reqLevel:state`), `vendor` (`itemId:price:stack:qty`), `flightmaster`, `bind`, `rep`, `skill`, `explore`, `learn`, `craft`.
- Explorer mode, only in Forever's new zones and dungeons (`RECORDING.md:284-336`): denser `pos` and `unit`, `unitx` (every spawn seen, with spawnUid), `poi`, `imap`, `engage`, `where`, `open`.

SavedVariables [reported `RECORDING.md:30-46`]:

```lua
PolestarRecorderDB = { schema = 2, enabled = true, install = "k3j9x0q2m7ab", seq = 41, acked = 37,
	chunks = { [38] = "...", ... }, maps = { [1429] = "1429\t3\t1415\t0\t-7939.6\t1535.4\t-10135.2\t-2141.6" } }
PolestarRecorderCharDB = { id = "<10 random base-36 characters>", textSeen = { [questID] = true } }
```

**Denominators**:

- A loot window with zero slots is never recorded: `if (GetNumLootItems() or 0) == 0 then return end` (`Finds.lua:637`) [code].
- A corpse looted is forced to count as a kill, "so loots never outnumber kills" (`Finds.lua:672-679`) [code].
- The build's rule for a creature's drop chance uses "the kills the player could loot then, solo, not the windows, since a corpse with nothing on it can't be opened and many are left"; a quest drop counts only while its objective was open (`wanted`), and quest-drop chances pool all voters, "3 voters with 30 kills between them" [reported `RECORDING.md:437-448`].
- `tapped` was unreliable: "the data build reads nothing from the flag in older recordings" [reported `RECORDING.md:247`].
- Dedupe: rings of 128 GUIDs for dead and looted (`Finds.lua:38-39`), per (GUID, gather kind) (`Finds.lua:655`) [code]. Not persisted across reloads [inferred: locals only].

**Validation and trust** [reported `RECORDING.md:388-483`]: strict decode (one malformed record rejects the chunk); plausibility (clock within 30 days, chunk spans <= 2 h, levels 1-60, kill XP within the level's bound, <= 40 own kills and <= 60 loot windows a minute, ids < 1,000,000, no movement > 100 yd/s twice in a row); a "voter" is a network cohort, counted only once established (>= 3 upload days, >= 20 chunks, real play); a value another source already has changes only on 3 voters; numbers are the median of each voter's own value, never a pooled total; new entities come only from the maintainer's own or vouched files.

**Privacy** [reported `RECORDING.md:15-26`]: no character, realm, account, guild or other players' names; no chat; group size only; the server/instance/zone parts of GUIDs are dropped; quest text has the player's name replaced by `$N`. Identity is a random 12-character install id and a random per-character id. `DELETE /v1/me` removes a contributor's data.

**Stamps**: build number, interface, locale, region, ruleset and addon versions on every chunk's `session` record; server-epoch time on every chunk; `dt` in tenths of a second on every record [reported `RECORDING.md:54-56, 201`].

**What it does not record** [code: grep of the Recorder folder, and the record table]: creature type or family (`UnitCreatureType` absent), health or power values, auras, spells cast by creatures (the combat log is closed), pickpocket loot as its own kind (gather kinds are h, m, s, f only: `RECORDING.md:249`), coin amounts in loot windows (`items` is `itemId:count` only; `slotItem` reads item links, `Finds.lua:614-617`), vendor extended costs (only price, stack, qty: `World.lua:416-436`), gossip text shown (only the option chosen), the mob's own position (P is the player's, except a vignette's).

## Polestar's open database, forever-db (in the Polestar repo)

`forever-db/` in `fitzforge/polestar` [reported `polestar-docs/fdb-README.md`, `fdb-NOTICE.md`, `fdb-datapackage.json`]: version 2026.11.2, client build 1.60.1.70888, JSONL tables `quest`, `quest_start`, `quest_end`, `quest_objective`, `quest_prereq`, `quest_reward`, `npc` (name, subname, level_min, level_max, **faction_template**, rank), `object`, `item`, `item_source` ("chance only where a designed loot table gives one"), `spawn` (world yards on the client Map id, 0.5 yd; 6.9 MB), `ui_map`, `mechanic`, `step`, `note`. GPL-3.0 for the tables, CC BY 4.0 for Polestar's own layer. "Every value in `data/` is held by at least one independent source ... a value only one closed or web source knows is left out rather than copied." It also ships as an addon library, `LibForeverData`. Sizes [reported gh api]: npc.jsonl 1.4 MB, item_source.jsonl 1.8 MB, spawn.jsonl 6.9 MB. Not downloaded.

---

## MobLootGuide 0.13.1-forever

Source: `%TEMP%\data-harvest\MobLootGuide-forever\MobLootGuide\` (CurseForge project 1808941, file 9828155 of 2026-11-26, https://www.curseforge.com/wow/addons/moblootguide-forever). Licence: the zip's `LICENSE.txt` is MIT (c) 2026 Erik.A [code]; the CurseForge page lists "All Rights Reserved" [reported curseforge page]. The two disagree. German-language addon; comments are German.

- **Events** [code `Data/Recorder.lua:311-326`]: `LOOT_READY`, `LOOT_OPENED` (skipped when READY already read the window within 2 s), `LOOT_CLOSED`, own `UNIT_SPELLCAST_START / CHANNEL_START / SUCCEEDED`, `PLAYER_TARGET_CHANGED`, `UPDATE_MOUSEOVER_UNIT`, `PLAYER_FOCUS_CHANGED`, `NAME_PLATE_UNIT_ADDED`. No kill event at all (grep `PARTY_KILL` in `Data/`: none).
- **APIs**: `GetLootSourceInfo(slot)` as (guid, qty) pairs, `GetLootSlotType`, `GetLootSlotInfo`, `GetLootSlotLink` (`Recorder.lua:181-265`); `UnitGUID`, `UnitClassification`, `UnitName`, `UnitLevel` cached per GUID, 400 units (`:103-130`); `C_Map.GetPlayerMapPosition` (`:162-178`). Every read passes `ns.Plain` / `ns.IsSecret`.
- **Recorded** [code `Data/Store.lua:26-101`]: `MobLootGuideDB.mobs[npcID] = { loots, copper, items = { [itemID] = { n, qty } }, pos = { [uiMapID] = { {x, y}, ... } }, names = { [locale] = name }, lvlMin, lvlMax, skull, rank }`. `n` = corpses that held the item, `qty` = total pieces. Positions are the player's at loot, rounded to 4 decimals, deduped by distance, capped (`:62-79`).
- **Denominator**: loot windows only. `Store.Percent = entry.n / loots * 100` (`Store.lua:234-239`). A window with no slots returns before anything is counted (`Recorder.lua:224-225`), and there is no kill count, so empty corpses are invisible and every chance is "per corpse that had loot" [code].
- **Kept apart**: a list of "special" spells (pick pocket, skinning, herbalism, mining, disenchant, prospecting, lock picking) blocks recording of the next window for 8 s (`Recorder.lua:12-24, 69, 222`); fishing windows are skipped (`:223`). Those windows are dropped, not recorded elsewhere. A loot source that is still alive is skipped (pickpocket guard, `:149-159, 271`).
- **AoE loot**: split per source GUID; coin split evenly across the slot's sources (`:247-262`). Coin is parsed from the slot's text with `GOLD_AMOUNT` patterns (`:192-212`).
- **Dedupe**: each corpse GUID once, an in-memory ring of 800 (`:77-94`); lost at reload [inferred].
- **Sharing**: none to a server. `Core/API.lua` exposes read functions for other addons; `Core/EAA.lua` reads another addon's archive ("EAA - Datenbank") read-only and never stores the answers (`EAA.lua:1-9`); `Data/ImportMobInfo2.lua` imports the player's own MobInfo2 data idempotently (`:1-3`).
- **Stamps**: `MobLootGuideDB.schema` only (`Core/Init.lua:130-142`). No build, no time per record. Names are stored per locale.
- **Privacy**: no player names in the store [code: `Store.lua` writes].
- **Misses**: kills and empty corpses, skinning and gathering yields, vendors, trainers, reaction, creature type, quests, objects and chests (`NpcIDFromGUID` accepts Creature and Vehicle only, `Store.lua:18-25`).

## FarmLog-Forever v1.26-forever

Source: `%TEMP%\data-harvest\FarmLog-Forever\` (https://github.com/bpeizer/FarmLog-Forever, commit b4246c4 of 2026-11-14; "FarmLog (by Kof/E1ila) updated to work on WoW Forever"). MIT (`README.md:231`).

- A **session tracker**, not a database: per character `FLogVars` sessions with `kills[mobName]` and `drops[mobName][itemLink]` (`FarmLog.lua:352-353, 2046-2056, 2613-2641`). Keyed by **mob name and item link**, not ids [code].
- **Kills on Forever** [code]: `COMBAT_LOG_RESTRICTED = issecretvalue ~= nil` (`:51-52`); then `PARTY_KILL` (GUIDs only, name from a GUID->name cache of 2,000) plus the XP chat line, matched within 3 s so one kill is not counted twice (`:2079-2215`). A kill whose name is unknown is counted as "Unknown" and renamed when the name arrives (`:2086-2103`).
- **Loot**: `LOOT_READY` first ("before fast auto loot empties the window", `:3240-3241`), per-slot source from `GetLootSourceInfo` (first GUID only: `:2219-2229`), then the actual gain is taken from `CHAT_MSG_LOOT` and `CHAT_MSG_MONEY` (`:3259-3280`) and attributed to the source remembered for that link.
- **Denominator**: session kills per mob name, so a corpse with nothing still counts ("make sure this mob has a drops entry, even if it won't drop anything", `:2051-2056`). Gathering windows increment a per-skill pseudo-kill (`:2248-2266`).
- **Sharing**: none (a chat report of session totals only) [reported `README.md`].
- **Stamps**: none per record.
- **Worth noting**: the kill/XP-line reconciliation, and READY-before-OPENED. Weak as a data source: names instead of ids, no positions, no levels, per-session.

## Command Center 3.0.8 Collector, with the foreverfraddons "ForeverDB" build

Sources: `%TEMP%\data-harvest\foreverfraddons-CommandCenter\` (https://github.com/foreverfraddons/CommandCenter, commit 04a9de8 of 2026-11-26) and `%TEMP%\data-harvest\foreverfraddons-forever-db\` (https://github.com/foreverfraddons/forever-db, commit bb47b6a of 2026-12-01). No licence file found in the CommandCenter repo [code: listing]; forever-db has `LICENSE-DATA.txt`.

**Collector** (`CommandCenter/Collector.lua`, 313 lines) [code]:

- Events (`:285-301`): `LOOT_OPENED` (once per window), `MERCHANT_SHOW` (+0.3 s) and `MERCHANT_UPDATE`, `QUEST_DETAIL`, `QUEST_COMPLETE`, `QUEST_PROGRESS`, `GOSSIP_SHOW`, `PLAYER_TARGET_CHANGED`, `UPDATE_MOUSEOVER_UNIT` (4 per second at most), `PLAYER_LOGIN`; a post-hook on `C_Container.UseContainerItem` to learn which bag item was opened (`:132-143`).
- Schema, `CommandCenterCollect` (`:12-21`): `v`, `build` ("<version>-<build>" from `GetBuildInfo`, `:295-297`), and
  - `npc[id] = { name, minLevel, maxLevel, classification 0-4, reaction }` where reaction is the raw `UnitReaction(unit, "player")` number (`:104-123`). Real excerpt: `[250023] = { "Blackmaw Thrall", 55, 55, 1, 2 }` (`collected/rec-16d32a1151c7.lua`).
  - `loot["c:<id>" | "o:<id>" | "i:<itemId>"] = { n = windows, i = { [itemId] = count } }` (`:171-176`).
  - `vend[npcId] = { [itemId] = { price, stack, limitedQty or nil, "i<itemId>x<n>,..." extended cost }, t = time }` (`:197-226`).
  - `qst[questId] = { n = title, g = givers, e = enders, lv = level, r = rewards, c = choices }` (`:231-273`).
  - `sp["c:<id>" | "o:<id>"][uiMap] = { x, y, x, y, ... }` in 0-1000 map units, deduped within 1.5 % of the map, 40 spots per zone (`:80-98`): the player's position.
  - `obj[id] = { name }` read from the tooltip's first line at loot time (`:179-182`), which is how the sample shows `[179922] = { "Vilebranch Shadow Hunter" }` as an object name [code + inferred: a tooltip of something else was showing].
  - `item[id] = { name, quality }`, `recent[guid] = time`.
- Denominator: loot windows (`e.n + 1` per source key per window, `:171-173`). No kill count; empty windows return early (`:148`). In a loot source's item count, `+ 1` is added per slot, not the quantity (`:163`) [code].
- Dedupe: a corpse or chest GUID once per 15 minutes, **persisted in SavedVariables so it survives a reload** (`:125-131`); the sync script strips this list before upload (`sync/sync-recordings.ps1:44`).
- Submission: a scheduled PowerShell task on the player's PC copies only the `CommandCenterCollect` block out of each account's SavedVariables into `collected/rec-<sha256(account folder name)[:12]>.lua` and pushes it to the GitHub repo with the player's own git credentials (`sync/sync-recordings.ps1:1-60`) [code]. So contributing needs push rights: in practice the author's own machines (two recording files exist: `collected/` listing).
- Privacy: no character names in the block; the file name is a hash of the account folder name [code].

**forever-db build** [reported `foreverfraddons-forever-db/README.md`, `sources.json`, `REPORT.md`]:

- Sources merged: Forever client tables (via AllTheThings' wago CSV exports), AllTheThings' Forever database (MIT), QuestieDB Forever flavour (GPL-3.0), VMaNGOS and cMaNGOS dumps (1.12 drop rates, vendors, quests, spawns), pfQuest, LegacyForever, Shortest Path Forever, **Drop Tables** ("real WoW Forever loot counts"), and the Command Center + Questicus recordings.
- Rule: Forever data and recordings win; "Drop Tables (other players' counts) replaces a base rate after 20 kills"; recordings replace a rate "once something was looted 20+ times"; recorded counts "only go up".
- "Wowhead is **not** scraped (their terms forbid it)"; but "QuestieDB's generated delta-base was built by the Questie team from Wowhead's Forever pages".
- Merge report: npc 15,837, obj 12,120, item 32,280, quest 6,358; "Forever-only entries: npc 5192, obj 761, item 5590, quest 254"; "Drop rates compared across 2+ sources: 231978, differing more than 3x: 6776".
- Published as the addon **ForeverDB** (CurseForge project 1807282), three load-on-demand folders, twice-daily automated rebuilds.

## Questicus 0.9.035 (same author as Command Center) (read by a sub-agent)

Source: `%TEMP%\data-harvest\foreverfraddons-Questicus\` (https://github.com/foreverfraddons/Questicus, commit 41fa0ee of 2026-11-30). `X-License: Questicus: all rights Fatedfr`; only `WorldMap\` is MIT [code `Questicus/Questicus.toc:10`]. Ideas only.

- **The widest fact coverage of any Forever addon read here**, into `QuesticusCollect` [code]:
  - `npc[id] = {name, minlv, maxlv, class, reaction}`, `ctype` (creature type), `rare[npc] = {{t, map, x, y}}` (`Record.lua:139-169`).
  - Loot: `loot["c:id"] = {n, i}`, `gold[npc] = {n, c, lo, hi}`, `skinl`, `fishl[uiMap]`; a corpse GUID once per 900 s (`Record.lua:190-293`).
  - `oskill[obj] = {profession, level}`, parsed from the tooltip line "Requires X (n)" (`Record.lua:757-763`).
  - Vendors `vendx[npc] = {t, i = {[item] = {p, s, n, c, r, u}}}` plus `vdiff` (difference from the database) (`Record.lua:776-857`); trainers `trn[npc]` with filters toggled to read everything (`:329-372`); `taxi`, flight times `ftime["a>b"]`.
  - Quests: givers and enders (`Collect.lua:148-166`), where an objective ticked (`qsp`), what was looted in the 8 s before a tick (`qsrc`), `qinfo` (level, XP by player level, money, rewards), full quest text with `$N/$C/$R` substituted (`Record.lua:486-520`), `qoff[npc][q]` (lowest level a quest was offered at), `qmiss` / `qna` ("database says offered, wasn't": the only prerequisite signal), `qrep` (`Record.lua:416-696`).
  - **Respawn times**: `resp["c<id>"] = {n, s, min, lo, hi}` per npc **id**, not per spawn (`Spots.lua:468-471`). The clock starts when a quest objective ticks near a known spot (within 60 yd); a sample is taken when a live unit of that id is seen again near the spot; "not back yet" raises `lo`, "found back later" lowers `hi` (`Spots.lua:517-609`). Guards 20 s to 3600 s (`:463-466`). The code admits another mob of the same id wandering by counts as the respawn (`:463, :107`).
  - Spawn points: `nspawn[key] = {{i, x, y, t, m, mx, my}}`, the **player's** world position rounded to 1 yd, written only within `CheckInteractDistance` of a live quest mob and > 30 yd from every known spawn (`Data.lua:415-450`, `Spots.lua:382-397`).
  - `zcross` (zone border crossings from two 2 s position samples, `Nav.lua:113-135`), `osummon` (objects that appear on a kill, `Spots.lua:427-436`), dungeon boss and clear data.
- **Kills**: `UNIT_DIED` / `PARTY_KILL` feed only the dungeon boss tracker (`Runs.lua:274-281`). No kill count outside loot; no combat log.
- **Stamps**: `c.build = version-build` at login (`Record.lua:860-863`); unix `t` on vendor, trainer, taxi, quest text, rare, nspawn records. No addon version, no locale (non-English clients skip names and text, `Record.lua:154-158`).
- **Submission**: (1) the same PC sync script as Command Center; (2) an in-game relay (`Relay.lua`): addon messages, prefix `QuesticusR`; the collector is any client with the author's dev addon, announces itself on GUILD and PARTY/RAID every 600 s, and senders whisper it `r|` (respawn), `s|` (spawn), `z|` (crossing), `o|` (summoned object) records, with acks and resend-on-change (`Relay.lua:18-265`). It only reaches the collector's own guild or group.
- **Privacy**: collection is **on by default** (`Core.lua:74`), one checkbox turns off recording and relay. Relay senders are stored under an unsalted 6-character hash of the sender name (`Relay.lua:31-37`). `route["Name-Realm"]` stores the character and realm in clear with a timed position log of up to 4,000 entries (`Collection.lua:28-53`).
- **Not to copy**: it post-hooks `C_Container.UseContainerItem` and flips trainer filters; relayed data has no plausibility check.

## LootInsight Forever 2.19.1 (read by a sub-agent)

Source: `%TEMP%\data-harvest\LootInsight-Forever\LootInsight\` (CurseForge project 1741197, file 9483997 of 2026-11-07, https://www.curseforge.com/wow/addons/lootinsight-forever). GPL-3.0 (`LICENSE_GPL-3.0.txt`).

- **Shipped reference data is Classic-derived and has no rates** [code]: `core/ReferenceData.lua:1-2` "cMaNGOS Classic DB imported reference. Classic-only, NOT verified for Forever": 4,240 NPCs' possible item ids, no chances, no levels. `core/ClassicWorldSpawns.lua:1-3` "Generated from pfQuest Vanilla NPC coord data ... not confirmed Forever live spawns", 2,936 NPCs.
- **Events**: only `LOOT_READY`, `LOOT_OPENED`, `ITEM_DATA_LOAD_RESULT` (`LootInsight.lua:1224`); the combat log is "absent/blocked in beta" (`:1207`); no `PARTY_KILL`. Tickers poll `mouseover` and `target` every 0.20 s and the loot window every 0.15 s (`:1061-1192`); post-hooks on `LootFrame_Show/Update/Hide` (`:1127-1137`). In any instance it reads no unit GUIDs at all (`:195-219`).
- **Schema** (15 account-wide SavedVariables, `LootInsight.toc:10`): `NpcKills[npc]`, `NpcLoots[npc]` (windows), `ObservedLoot[npc][item]` (quantity), `NpcItemKills[npc][item]` (corpses containing the item), `NpcMoneyTotal[npc]`, `NpcMeta[npc] = {name, level, class, lastSeen}`, `Spawns[npc][map] = {x, y, source = "player_near_npc"}`, `MergeLedger`, zone tables.
- **Denominator**: chance = `NpcItemKills / NpcKills`, clamped to 100 % (`core/Items.lua:39-50`). Kills come from a target or mouseover seen alive and later seen dead, once per GUID for 90 s, with **no tap check**, so anyone's kills count (`LootInsight.lua:1031-1056`); floored at loot close to `kills >= loots` (`:790-808`). Empty corpses count only if their death was watched. No persistent corpse dedupe ("no persistent GUIDs", `:615`): a reopened corpse is recounted. Instance loot is pooled under a synthetic NPC `900000000 + instanceId` (`:895-901`).
- **Sharing**: addon messages only, off by default: guild prefix `LIG21400` on GUILD and WHISPER, group prefix `LIFGS1` on PARTY/RAID/INSTANCE_CHAT (`modules/GuildSync.lua:6`, `modules/GroupSync.lua:4`). Per-NPC digests first, then only differing bundles. **Merge is a grow-only counter per contributor**: ledger `sources[owner][key] = total`, receiver takes `max(previous, received)` and adds only the delta (`modules/GuildSync.lua:488-510`, `modules/OfflineMergeIdentity.lua:28-50`), so re-sharing is idempotent. Bounds checks only; no plausibility check, no signatures.
- **Privacy**: random owner id `li2-<32 hex>`, "not a realm/character name" (`OfflineMergeIdentity.lua:29`).
- **Stamps**: none (no build, no locale, no addon version on data); one local date string per NPC.
- **Misses**: vendors, trainers, creature type, reaction (used as a filter, never stored), quests, objects, fishing, skinning and pickpocket as separate kinds (they would be counted as ordinary loot [inferred]).

## vanThosDB 1.0.54 (read by a sub-agent)

Source: `%TEMP%\data-harvest\vanThosDB\` (CurseForge project 1783256, file 9921466 of 2026-11-29, https://www.curseforge.com/wow/addons/vanthosdb). `X-License: All Rights Reserved` (`vanThosDB/vanThosDB.toc`); `LICENSE.txt` allows personal use only. Ideas only, no code or data.

- **Shipped reference data, Forever-specific** [code]: `ForeverCreatureReferenceData.lua:6-9` "In-game reviewed ... No Classic or third-party NPC data": 678 creatures, e.g. `[258818] = { verified = true, evidence = "in_game", name = "Chasm Crawler", levelMin = 36, levelMax = 37, creatureType = "Beast", classification = "elite" }`, plus 485 `canHaveEmptyLoot` rows. `ForeverCreatureCacheData.lua:6-11`: "WoW Forever beta client cache (**creaturecache.wdb**, build 70532, enUS)", 1,111 rows `{ n = name, t = type, c = classification, d = {display ids} }`. Objects likewise from `gameobjectcache.wdb`.
- **Events** (`Core.lua:116-164`): `LOOT_OPENED`, `LOOT_READY`, `LOOT_CLOSED`, `LOOT_SLOT_CLEARED`, `LOOT_SLOT_CHANGED`, target, mouseover, soft-interact, nameplates, `UNIT_LEVEL`, `ENCOUNTER_START`, own spellcasts. The combat log is deliberately not registered: "taint.log attributed a blocked secure action to the combat-log event registration" (`Core.lua:131-134`). No `PARTY_KILL`.
- **Secret values**: `canaccessvalue`, else `issecretvalue`, under pcall (`Utils.lua:14-32`); an unreadable slot count is "unknown", never 0 (`CollectorLoot.lua:536-546`).
- **Schema** (`vanThosDB_Data`, schemaVersion 4): zone (uiMapID) -> mob (npcID) `{ name, levelMin, levelMax, creatureType, creatureTypeID, classification, subzones, lootSamples, emptyLootSamples, money = {samples, total, min, max}, items, skinning = {samples, items}, pickpocket = {samples, items, money}, quest = {items}, displayIDs, firstSeen, lastSeen }` (`DatabaseRecordHelpers.lua:186-205`). Per item per mob: a histogram `quantities[stackSize] = windows` (`DatabaseLootRecords.lua:61-72`). `contributors[collectorID] = { revision, zones, ... }`.
- **Denominator**: chance = windows containing the item / `lootSamples`: per loot window, **no kill counter** (`UILootDetails.lua:252,273`). An empty window has no source GUID, so it is only counted through a local heuristic (`heuristicEmptyLoot`: a right-click within 3 s on a unique dead unit, plus corroboration; shown but never exported), a manual assignment, or archived as unidentified (`CollectorLoot.lua:888-1110`). Quest items have their own denominator: windows while the objective was open (`DatabaseLootRecords.lua:226-271`).
- **AoE**: "WoW Forever has no AoE loot"; a window with more than one source GUID is discarded (`CollectorLoot.lua:94-96, 2279`). (Other addons here split multi-source windows per GUID; the two readings of the client disagree.)
- **Dedupe**: `recentSources[guid][kind] = serverTime`, 1,800 s, **saved, survives a reload**, written only after a successful record (`DatabaseRecords.lua:266-337`).
- **Instances**: restricted identities pool under fake NPC 990000001 (dungeon) / 990000002 (raid) (`Collector.lua:16-18`).
- **Sharing**: no network at all (`SendAddonMessage` not found). At logout a companion addon writes the export into its own SavedVariables file (`vanThosDB_Transfer.lua`), which the user copies by hand to another account (`Transfer/Bridge.lua:5-10`, `FileTransfer.lua:514-548`). Merge is per contributor snapshot by `revision` (higher replaces the whole snapshot, equal-but-different is a conflict); the displayed aggregate is the sum of all contributors (`DatabaseImport.lua:92-118`, `DatabaseMerge.lua:24-75`); preview and one-step undo.
- **Privacy**: random `collectorID`; an optional display name is exported; no character or realm names found.
- **Stamps**: `firstSeen` / `lastSeen` server time; addon version on the package only; no game build, no locale.
- **Misses**: kills, vendors, trainers, reaction, gossip, quests (beyond quest-item links), fishing, containers, herbs, mining, spawn positions (coordinates are per-subzone averages of the player's position).

## Blackthornes Farmer 1.40.1 (read by a sub-agent)

Source: `%TEMP%\data-harvest\Blackthornes_Farmer\` (https://github.com/Blackthornes/Blackthornes_Farmer, commit d140050 of 2026-12-01). **All Rights Reserved** now (`Blackthornes_Farmer.toc:6`, `LICENSE:1-8`: code and data may not be used in another project). Drop Tables' `LICENSE-DATA:15-41` says the harvested data was MIT at commit 43bc5ee [reported]. Ideas only.

- **Shipped data** [code]: `Data/Data_Harvested.lua` is Forever-measured: header "3070 mobs, 108141 corpses looted", 4,901 items, 30,566 source rows, 17,219 with a `chance`; **sample sizes are stripped from the shipped file** (kept in an unpackaged `tools/Data_Harvested_corpses.txt`). Excerpt: `{ name = "Samuel Fipps", zone = "Tirisfal Glades", location = "Deathknell", coords = { 36.6, 61.5 }, minLevel = 5, maxLevel = 5, chance = 32, provenance = "forever" }`. `Data_ClassicDrops.lua` is Classic leads with no rates (846 items); `ForeverNpcNames.lua` is 4,689 npc names from the owner's save and `creaturecache.wdb`.
- **Events**: `LOOT_READY`, `LOOT_OPENED`, `LOOT_CLOSED` registered at file load to get ahead of fast-loot addons (`Core/Init.lua:290-347`); target, mouseover, soft targets, nameplates (`Logic/Harvest.lua:2096-2117`); own casts for pick pocket, gathering, containers, disenchant, fishing. No combat log, no `PARTY_KILL`, no `UNIT_DIED`.
- **Schema**: `db.harvest["mob|zone|subzone"] = { mob, zone, location, npc, coords, minLevel, maxLevel, corpses, items[name] = { name, count, corpses, id } }` (`Harvest.lua:1128-1137, 1391-1416`): keyed by **English names**. Separate tables: `db.gathering.nodes` (herbs, ore, with learned node respawn gaps, `Logic/Respawn.lua`), `db.fishing.spots` (casts, min/max skill), `containers.opened`, `db.creatureTypes`, an opt-in kill heat grid.
- **Denominator**: corpses that held the item / corpses opened (`Harvest.lua:1800-1801`). Empty corpses open no window and are uncounted, except a corpse first opened by skinning, which counts only if `UnitIsTapDenied == false`, it was seen alive this session, and it was not area-looted (`Harvest.lua:1323-1345`, `Tracker.lua:1675-1684`). A GUID seen alive again is a new life (`:779-785`). Rates are published only from 20 corpses (`:27, 1800`).
- **Policy**: an unreadable (secret) value costs the sample; a wrong attribution is worse than a lost one (`Harvest.lua:92-95`). A window whose corpse cannot be matched by GUID is dropped (`:323-378`).
- **Submission**: opt-in (`shareDrops`, default false, `Core/Init.lua:576`), North American region and English client only (`Logic/Contribute.lua:59-60`); every 5 minutes the addon whispers a probe to **seven hard-coded owner characters** (`Contribute.lua:48-62, 184-198`) and, when one is online, sends its own records by addon message (prefix `BFRshare`, `Core/Comm.lua:25-43`). The author's `tools/harvest_import.py` folds received records into the shipped file at each release. Also guild sync and a copy-paste string (`BFR1`).
- **Merge rule**: per source, keep the highest value seen and add only the rise (`Share.lua:212-225`). Validation: field whitelist, size limits, item count <= 1000 x corpses.
- **Stamps**: none (no build, version, time or locale on records).
- **Privacy**: records carry no player names; source is a random 12-hex id; the receiving account logs the sender's character name.
- **Misses**: kills without loot, coin per corpse in the harvest, vendors, trainers, reaction, quests, object ids, mob spawn points.

## Forever Drop Tables 0.7.2 (read by a sub-agent)

Source: `%TEMP%\data-harvest\DropTables\` (https://github.com/valcheffnet/DropTables, commit f59baa4 of 2026-12-01). Code all rights reserved (`LICENSE:1-3`); **data CC BY-SA 4.0** (`LICENSE-DATA:3-10`). Not on our original list; found through foreverfraddons' `sources.json`. The most rigorous drop-rate design read here.

- **Events**: `PARTY_KILL` (`DropTables/Collector.lua:139`), `LOOT_OPENED` (`:335`), own spellcasts (`:314-333`), target / mouseover / nameplate for name and level only (`Places.lua:144-154`). `CanLootUnit(guid)` is asked 1.5 s and 4 s after a kill (`Collector.lua:6-7, 64-73, 146-151`).
- **Schema** (`DropTablesDB`): `mobs[npc][bucket] = { kills, lootable, opened, items = { [itemId] = {drops, qty, min, max} }, money = { drops, copper } }`, bucket = group size 1-5, 6 for a raid (`Collector.lua:38-58`); `skins[npc] = {skinned, items}`; `info[npc] = {minLevel, maxLevel, maps[mapId] = {kills, cells[cell] = n}}` on a 50x50 grid of the player's position (`Places.lua:5-43`).
- **Denominator**: `chance = lootable/kills * drops/opened` (`Stats.lua:184-197`). Three counters, `kills >= lootable >= opened`: an unopened corpse is neutral, an empty corpse lowers every rate. Empty = `CanLootUnit == false` at 4 s while solo (`Collector.lua:91-95`). In a group a `false` is "unclaimed" and nothing is counted (`:88-90`).
- **Instances**: no kill identity, so a kill is created from the loot-source GUID (`:220-239`): kills = lootable = opened, rates biased high, and exports do not flag it.
- **Dedupe**: a per-GUID state machine, 900 s, persisted across a reload with wall-clock age (`:113-171`).
- **Quest items** are excluded (`:250-252`); `data/quest-items.json` (4,068 ids) strips them from imports. `data/loot-resets.json`: 4 mobs whose loot a Blizzard hotfix changed, with a `since` date; earlier counts are subtracted (`tools/build_data.py:215-236`). `tools/watch_hotfixes.py` opens an issue per hotfix day from Blizzard's news feed.
- **Sharing**:
  - Peers: addon-message prefix `DropTables`, hidden channel `DropTablesShare<gameModeRecordID>`; targeting a mob with < 100 opened corpses asks the channel; holders whisper counts per origin install; in a group own counts go out every 60 s (`Share.lua:17-51, 187-322, 570-587`). Counts are stored **per origin install and replaced, never added** (`:378-422`).
  - Peer validation: grammar and invariants `opened <= lootable <= kills`, `drops <= opened` (`Wire.lua:217-229`); outliers by a Wilson interval at z = 3 against the median of >= 3 installs with >= 30 corpses (`Stats.lua:88-182`).
  - Export: `/dt export` gives `DT1:<base64(zlib)>.<32-hex key>`; the player pastes it into a share page (a Cloudflare Worker) which checks shape, Turnstile, rate limit and addon version, replaces the key by its SHA-256 and opens a GitHub issue (`relay/src/index.js:161-216`). The first key hash pins an install's identity (`tools/build_data.py:73-89`).
  - Build: sum across installs, each capped at 300 kills per mob, after outlier removal; a build that shrinks any measure below 98 % is refused (`build_data.py:306-396, 852-855`).
- **Size of the shared set** [counted by the sub-agent's script]: 2,574 mobs, 52,558 capped kills, 44,370 opened corpses; median 8 kills per mob, 1,457 mobs under 10. Player submissions: 23 files, 15 exporters. About 85 % of the volume is imports: EG Link 18,105 kills over 1,489 mobs; **Everloot** (https://everloot.app/database, CC BY-SA 4.0, another Forever loot recorder; not read) 22,562 windows over 2,090 mobs; Blackthornes 4,052 corpses over 305 mobs. Imports that have only opened corpses get kills and empties imputed.
- **Stamps**: addon version and time in the export header; no game build, no per-record time.
- **Privacy**: no character or realm names stored; random 16-hex install id. Peer messages reveal the sender's character name to channel members together with the install id and the npc just targeted [inferred by the sub-agent].
- **Misses**: vendors, trainers, reaction, creature type, classification, spawn positions, respawn, quests, objects, herbs, mining, fishing, pickpocket, containers.

## EG Link (Efficient Games): addon + desktop uploader, published data

Source: `https://github.com/JIVESCORP/eg-link-output-wowf` (CC BY 4.0, created 2026-09-26, pushed 2026-12-01, about 172 MB); README, DATASETS.md and index.json saved in `%TEMP%\data-harvest\eg-link-readme\`. **The addon's own source was not found**; everything below is [reported DATASETS.md / index.json, read by a sub-agent].

- Three channels: the addon's SavedVariables; the game's **combat log file** where the player turned logging on; and the **client's cache files** (the server's answers to quest, creature and object queries, plus `DBCache.bin` hotfixes), uploaded by the desktop app.
- Loot: `kills[key]` holds `deaths`, `empty`, `unknown`; `chance = (deaths - empty - unknown)/(deaths - unknown) x drops/windows`. Keys carry modifiers `|quest`, `|group`, `|spell:<id>` (skinning, pick pocket, nodes), `fishing:<uiMap>`, `item:<id>`. `empty` overcounts in groups, so group keys borrow the solo ratio. Coin as `copper` and `copperWindows`.
- Creatures: levels, classifications, reactions per faction, XP per kill keyed `charLevel:creatureLevel`, reputation per kill; from the combat log file: casts, max health per level, melee low and high, and the **creature's own position** in world yards.
- Vendors: `limited`, `stockMax`, `costItems`, `costs[standing]`. Trainers: level, skill, skillRank, costs per standing.
- Stated limits: inside instances "the game hides every NPC's identity from add-ons".
- Layout `data/<product>/<clientBuild>/<dataset>.json`: every dataset is **per client build** (22 `wowf` builds, 70205 to 71139). Newest build 1.60.1.71139: creatures 3,126, loot 2,086, npcs 1,270, vendors 174, trainers 62, quests 5,224, creature_details 7,193, object_details 6,130, hotfixes 22,981. 7 to 11 sources per dataset.
- Privacy: "stripped of account, character and machine details before they leave the player's computer"; nothing finer than a day.

## Wowhead and other Forever databases

- **Wowhead has a Forever section**: `https://www.wowhead.com/forever` returns 200, title "WoW Forever News and Guides" [fetched once]. The tooltip endpoint works: `https://nether.wowhead.com/forever/tooltip/item/2589` returns JSON with exactly the fields `name`, `quality`, `icon`, `tooltip` (HTML: item level, max stack, sell price), `spells` [fetched once]. No drop or source data in the tooltip JSON.
- **Wowhead Client / Looter and Forever**: client pages exist under `/forever/<locale>/client`, and a search snippet of the localized changelog reads "2026-09-17 Initial WoW Forever support. Updated quest tracking" and "2026-09-30 Updated loot tracking" [reported by web search of wowhead.com/forever/fr/client]. My own fetch of `https://www.wowhead.com/forever/client` returned only the page shell, so this is not confirmed first hand.
- foreverfraddons' README: "Wowhead is not scraped (their terms forbid it)" [reported].
- **Questie-Forever / QuestieDB** (https://github.com/Questie/QuestieDB): named by both Polestar and foreverfraddons as the main open source of Forever-only quests, NPCs, objects and new zones; foreverfraddons says its generated base "was built by the Questie team from Wowhead's Forever pages" [reported]. Not read.
- **AllTheThings** has a WoW Forever database (MIT) [reported foreverfraddons README]. Not read.
- **GearQuest Forever** is installed locally; it is a gear-upgrade addon, not a recorder (not analysed).
- Names from our own recorder's credits, as found: MobLootGuide (CurseForge only), FarmLog-Forever (GitHub bpeizer), LootInsight Forever (CurseForge only), Blackthornes Farmer (GitHub), vanThosDB (CurseForge only), CommandCenter (GitHub foreverfraddons). `docs/history.md` and `docs/third-party/ImprovedForever-notes.md` do not mention them; an earlier local copy from 2026-11-19 is in `%TEMP%\recorders\` (not used: fresh copies were downloaded).

---

## Private-server collection: sniffs, and the addon collectors they accept (read by a sub-agent)

### Packet sniffs and WowPacketParser

Clone: `%TEMP%\data-harvest\WowPacketParser` (https://github.com/TrinityCore/WowPacketParser, commit 62422dd of 2026-11-18).

- **Forever is partly known to WPP**: builds 1.60.1.69876 to 70124, all marked beta (`WowPacketParser/Enums/ClientVersionBuild.cs:1159-1166`), with a small module (`WowPacketParserModule.V1_60_1_69876/Parsers/`). No later build is listed [code].
- **What a parsed sniff emits** (`WowPacketParser/SQL/Builders/*.cs`) [code]:
  - Creature spawns (`Spawns.cs:114`): guid, id, map, zone, area, phase, model, equipment, **position x/y/z, orientation**, wander distance, movement type, current health and mana, npcflag, unit flags, dynamic flags, VerifiedBuild.
  - Gameobject spawns (`Spawns.cs:431`): position, orientation, rotation quaternion, state.
  - Creature templates (`WDBTemplates.cs:98`, `UnitMisc.cs:878`): name, subname, type, family, rank, models, health and mana modifiers; from observed units: gossip menu id, level range, **faction template**, npcflag, speeds, attack times, unit class, flags.
  - Addon and auras (`UnitMisc.cs:19`), waypoints (`Movement.cs:140-149`), creature spells with probability and timers for the cmangos target (`UnitMisc.cs:405`).
  - Gossip menus, options, `npc_text`, points of interest (`UnitMisc.cs:758`, `WDBTemplates.cs:328`); `npc_vendor` with ExtendedCost and maxcount (`UnitMisc.cs:562`); trainers with ReqSkillLine/Rank/Ability/Level (`UnitMisc.cs:505-550`); full `quest_template`, objectives, offer-reward and request-items texts, POIs, starters and enders (`WDBTemplates.cs:14`, `QuestMisc.cs`); creature text, broadcast text, page text, gameobject and item templates, hotfixes.
- **Respawn time is not sniffed**: `spawntimesecs` is a default by map type (`Store/Objects/WoWObject.cs:59-73`) [code].
- **Loot**: WPP has **no loot SQL builder**; loot packets are parsed to text only (`Parsing/Parsers/LootHandler.cs`). Loot tables from sniffs need the same counting as an addon, with someone's own denominators [code].
- **Capture**: Ymir (TrinityCore) "captures traffic sent between wow servers and clients", needs Npcap, binary only; its README warns "use at your own risk" and that sniffs contain private data such as the real name [reported https://github.com/TrinityCore/ymir]. Its description lists 12.x, 1.15.x, 3.4.x, 5.5.x, 3.80.x, not 1.60. Traffic is encrypted, so a sniffer must obtain the session key from the running client [inferred]: a third-party program working against the client, which an addon is not.

### The Forever emulator database

- `advocaite/TrinityCore` branch `forever` now redirects to **`Karrz1/ForeverCore`** (GPL-2.0, last pushed 2026-11-28). Release `forever-tdb-2026-10-14` exists (`TDB_full_forever_2026_10_14.7z`, 147 MB) [reported gh api].
- Provenance per its README and release notes: the world is "the vanilla world converted from VMaNGOS, Zephras Isle and the other Forever content, sniff imports, scripts"; other sources named are cmangos classic-db, Questie, and "AnoCore" for Forever quest data and "up to 1,752 creatures and 79 objects" of spawns. It asks for "packet captures or WDB caches from the official Forever realms" [reported].
- **Unresolved**: Polestar's notice describes this database as holding "sniffed drop rates"; the README and release notes read by the sub-agent do not say loot is sniffed, and WPP cannot emit loot tables. The database itself was not downloaded, so which is right is not established here.

### Addon collectors the emulator and database communities use

- **Wowhead Looter** (unofficial mirror erorus/wowhead-looter, v100100 of 2023; `%TEMP%\data-harvest\wowhead-looter`, a pre-existing copy) [code `Wowhead_Looter.lua`]: NPC id, class, faction via tooltip, reaction keyed by player level and faction, max health and power per level (`:1198-1250`); player position near the NPC, bucketed, no z (`:1280, :4679`); creature spell cast counts from the combat log (`:1839-1890`); loot per window with action (kill or a spell such as skinning, mining, fishing), split per source GUID, dedupe by action+GUID for 5 minutes shared with the party (`:3370-3600`); vendors with price normalised by standing and extended costs (`:1539-1700`); trainers per class (`:1713`); quest accept and turn-in. **Denominator: loot windows**; kills without loot are counted only for a one-NPC whitelist (`:470`). Events are keyed by `CharacterName^Realm` (`:1019-1028`).
- **WoWDB Profiler** (MMOSimca/WoWDBProfiler, commit 2d193ac of 2026-11-28, "Actual fixes for WoW Forever, probably."; TOC `## Interface: 120105, 16001`; pre-existing copy) [code `Main.lua`]: the same fact kinds without the combat log; `issecretvalue` guards on GUID, name, health, power, chat (`:507, 617, 1223, 1229, 1590`); a `loot_guid_registry` against double counting; `loot_counts[label]` per looted source (`:1890`): again looted sources, not kills; `DB_VERSION` and `build_num`, and the database is wiped when either increases (`:900-918`).
- pfQuest and Questie go the other way (they extract from emulator databases); not collectors.

### What an addon can and cannot obtain, against a sniff

"Cache" = the client's cache files read by a companion program, as EG Link and vanThosDB's author do. API tiers from `S:\github\wow-companion\docs\api-surface.tsv`.

| Fact kind | Addon | Sniff | Notes |
|---|---|---|---|
| Creature id, name | Yes: `UnitGUID` field 6, `UnitName` | Yes | Secret in combat and in instances on this client (Polestar `Finds.lua:27-29`) |
| Spawn uid | Partial: GUID field 7; Polestar says Forever obfuscates the spawn parts (`Recorder.lua:118`) | Yes | Stability across sessions unverified |
| Level, classification | Yes: `UnitLevel`, `UnitClassification` | Yes | Level range only by observation, either way |
| Creature type, family | Yes: `UnitCreatureType`; or cache (type, family, rank, display ids) | Yes | |
| Faction, hostility | Partial: `UnitReaction` relative to this player (so per player faction); faction name via tooltip | Yes: faction template id | An addon never sees the template id |
| Health, power | `UnitHealthMax` is secret-capable (LootInsight avoids it); combat log file gives max health per level (EG Link) | Yes, exact | |
| NPC's own x/y/z, orientation | No: only the player's position near it; a vignette's own position for rares; combat log file gives creature x/y (EG Link) | Yes | |
| Spawn points | Approximate: clusters of player positions | Exact, per spawn GUID | |
| Respawn timers | Only by timing death and reappearance (Polestar `spawn`, Questicus `resp`) | Not directly: WPP writes defaults | Server-only in both |
| Waypoints, patrols | No | Yes | |
| Display id per spawn, unit flags, npc flags, phase | No (template display ids via cache) | Yes | |
| Auras | Partial, on a visible unit, secret-capable | Yes | |
| Creature spells | In-addon combat log is closed on Forever (Polestar `Finds.lua:10-11`); the combat log **file** works (EG Link) | Yes | Timers are statistical either way |
| Loot as seen | Yes: `LOOT_READY`/`LOOT_OPENED`, `GetLootSlotInfo/Link`, `GetLootSourceInfo` | Yes, as text only | |
| Drop chances | Only by counting, with one's own denominators | The same | The denominator design is the whole problem |
| Loot groups, modes, conditions | No | No | Server-side |
| Skinning, pickpocket, gathering, fishing | Yes, keyed by the cast and the source | Yes | |
| Coin range | Observed min and max | The same | |
| Vendor items, price, stock | Yes: `C_MerchantFrame.GetItemInfo`; price is standing-adjusted; stock as seen | Yes: maxcount, ExtendedCost id | Restock time: neither |
| Trainer spells, costs | Yes, own class only; cost standing-adjusted | Yes, plus ReqAbility | |
| Gossip text, options | Text and options shown; the tree only by clicking through | Yes, with menu and text ids | Conditions invisible to both |
| Quest text, objectives, rewards, XP, money | Yes: quest events, or the quest cache | Yes | |
| Prerequisites, chains | Inferred: refusals (`ERR_QUEST_*`), offers not made, accepters' completed sets | Partial: RewardNextQuest | True conditions are server-side |
| Givers, enders | Yes: the unit at accept and turn-in | Yes | Hidden in instances |
| Gameobject id, name | Yes when it is a loot source or dialog target | Yes, all in view | |
| Gameobject position, type | Player's position only; type via cache | Exact | |
| Reputation and XP per kill | Yes: chat line / XP delta | Yes | |
| Scripts, AI, pools, events | No | No | |

---

## Group summary

### What exists for Forever, in one view

| Project | Records | Denominator | Gets data out by | Stamps | Data licence |
|---|---|---|---|---|---|
| Polestar Recorder | nearly everything an addon can see: kills, spawns, loot, gather, units with reaction, vendors, trainers, quests with text, refusals, positions | kills the player could loot, solo; quest drops while the objective is open | desktop app -> server, validated, voter rules | build, locale, region, versions, time on every chunk | CC BY 4.0 (recordings); Codex mixed |
| EG Link | loot with deaths/empty/unknown, creatures, vendors, trainers, quests; plus cache files and combat log file | deaths minus unknown, with empties | desktop app | per client build | CC BY 4.0 |
| Drop Tables | kills, lootable, opened, items, coin, skinning | kills x lootable share | peer messages, pasted export -> GitHub issue | addon version, time | CC BY-SA 4.0 |
| Questicus + Command Center | loot windows, npc with reaction and type, vendors, trainers, quests with text, respawn bounds, spawn points | loot windows | PC git push; guild/group relay | build | none stated |
| Blackthornes Farmer | corpses opened per mob+zone+subzone, nodes, fishing, containers | corpses opened | whispers to the author's characters | none | all rights reserved |
| vanThosDB | loot windows with stack histograms, skinning, pickpocket, quest items; creature metadata | loot windows | hand-copied SavedVariables file | first/last seen | all rights reserved |
| LootInsight | kills (watched deaths), corpses with item, coin, player-position spawns | watched deaths | guild/group addon messages | none | GPL-3.0 |
| MobLootGuide | loot windows, coin, positions | loot windows | none | none | MIT in zip |
| FarmLog-Forever | session kills and drops by name | session kills | none | none | MIT |

### What Polestar's Codex already covers for Forever

- **Identity and placement**: 11,090 NPCs (1,878 with Forever-new ids), 1,629 objects, 6,193 quests, 25,371 items; level ranges for 10,747 NPCs; map spawn points for 9,513 NPCs (with heights from Classic data where known); rare and elite and boss flags; service roles (vendor, repair, trainer by profession, class trainer, flight master, innkeeper, banker, auctioneer, stable master).
- **Vendors**: 18,558 item-vendor rows with cost and a `limited` flag, about three quarters confirmed by recordings; 154 Forever-new vendor NPCs.
- **Trainers**: class trainer lists and costs and profession trainer ranks (`Polestar/Core/ClassTrainers.lua`, `ProfessionTrainers.lua`, `Codex.Profession`), credited to the Forever TrinityCore database.
- **Quests**: givers, enders, prerequisites (`pre`, `preAny`, `closedBy`, `parent`), objectives with counts, rewards and choices, XP for 4,933 of 6,193, objective places for Forever-new quests from recordings.
- **Item sources**: 19,409 items with at least one source across ten source types.
- **Drop chances**: a number on 59,318 of 88,844 drop rows.
- **Build stamp** for the whole pack (1.60.1.70888, 2026-11-24).

### What the Codex does not have

- **No sample sizes or uncertainty on any drop chance**, and for ordinary (non-quest) drops the number is the Classic or web figure even where players recorded the loot; only quest-drop chances are Forever-measured by the stated rule. 29,526 drop rows and all 4,298 container rows have no chance at all.
- **No hostility or reaction per faction**: `faction` is a side letter (A, H, AH) present on 4,886 of 11,090 NPCs, empty on 6,204. The Recorder does collect `react`, but the pack does not ship it. (Polestar's separate forever-db `npc` table has `faction_template`.)
- **No creature type or family, no health, no display ids.**
- **No coin drops, no skinning / herb / mining / fishing yields as rates, no pickpocket loot.**
- **No respawn times** in the pack (the Recorder's `spawn` records could support them; nothing ships).
- **No vendor stock quantities or restock, no extended (item) costs** in the decoder's vendor fields; no price per reputation standing.
- **No gossip text or trees, no quest text** (quest text is collected by the Recorder but the Codex ships objective lines only).
- **No per-fact date or build**: one stamp for the pack, so a hotfixed loot table cannot be told from a stale one.
- **Forever-new coverage is thinner**: of 1,986 drop rows from Forever-new NPCs only 798 carry a chance.
- **Licence**: the Codex is a merge of GPL, MIT, CC BY and unclear-licence (QuestieDB, an unnamed web database) facts. Our integration rule (call it, never copy its code) stands; its own recordings layer is the CC BY 4.0 part.

### Ideas worth copying

1. **Three counters per mob: kills, lootable, opened** (Drop Tables), or equivalently deaths / empty / unknown (EG Link). It is the only design here where an unopened corpse is neutral and an empty one counts. `CanLootUnit(guid)` shortly after a solo kill is the read that tells empty from unopened (Drop Tables `Collector.lua:64-95`; Polestar uses the same call for `tapped`).
2. **Bucket by group state** (Drop Tables group size 1-6; EG Link `|group`): empties cannot be told apart in a group, so group samples must not share a denominator with solo ones.
3. **Quest items get their own denominator: windows while the objective was open** (Polestar `wanted`, vanThosDB, EG Link `|quest`).
4. **Read the window at `LOOT_READY`, fall back to `LOOT_OPENED`** (Polestar, FarmLog, MobLootGuide, Blackthornes): fast auto-loot empties slots before `LOOT_OPENED`.
5. **Attribute only from `GetLootSourceInfo` GUIDs; when the corpse cannot be identified, drop the sample** (Blackthornes, vanThosDB). An unreadable slot count is unknown, never zero (vanThosDB).
6. **Persist the corpse dedupe across a reload** with a lifetime and the kind of window (vanThosDB 30 min, Command Center 15 min, Drop Tables 15 min). Our recorder already does this.
7. **Stamp everything with the client build and time, and keep datasets per build** (Polestar `session`, EG Link's per-build folders). Drop Tables had to add hand-kept `loot-resets.json` because its counters carry no time; Blackthornes, LootInsight, MobLootGuide cannot age anything out.
8. **Append-only event log rather than counters** (Polestar chunks): the denominators can be recomputed when a rule changes (Polestar did exactly that with `tapped`, RECORDING.md:247). Every counter-only addon here is stuck with its first rule.
9. **Monotonic per-install counters, merged by replace or max, never by add** (LootInsight ledger, Drop Tables per-origin, Blackthornes high-water mark): sharing becomes idempotent under any topology.
10. **Trust rules at the aggregate**: median of per-contributor values rather than a pooled total, a minimum of independent contributors, per-contributor caps (Drop Tables 300 kills per mob), outlier tests, plausibility limits on rates of kills and movement (Polestar server). Identity = random install id with a pinned key hash (Drop Tables), never a character name.
11. **Refusals and non-offers as evidence for prerequisites** (Polestar `refuse` with the error constant's name; Questicus `qoff` / `qmiss`), instead of inferring from the order players happened to do things.
12. **Interval bounds for respawn** (Questicus `lo` "not back yet" / `hi` "back by") next to timed samples; and Polestar's `spawn` record (same spawn uid killed again) as the per-spawn version, if the uid proves stable.
13. **Record disagreement with a known database** (Questicus `vdiff`, `qdiff`) to keep recordings small where a base exists.
14. **Substitute the player's name, race and class in quest text before it is stored** (Polestar, Questicus).
15. **A companion program can read what no addon can**: the client's creature / object / quest cache files and the combat log file (EG Link; vanThosDB's and Blackthornes' authors used `creaturecache.wdb` by hand). That closes creature type, family, display ids, creature positions and casts without a sniffer.

### Gaps nobody fills (as read)

- **A Forever-measured drop rate with its sample size, published per client build**: Drop Tables publishes counts but with no build or time and a median of 8 kills per mob; Polestar keeps Classic figures for ordinary drops; Blackthornes strips n; EG Link has per-build counts from about 10 sources.
- **Empties in groups and in instances**: every design either drops them or biases high; identity is hidden in instances for all of them.
- **Coin per kill with a clean denominator**: Polestar's recorder does not store coin; Drop Tables and vanThosDB do, per window.
- **Hostility per player faction as shipped data**: collected by Polestar, Command Center, Questicus, EG Link; shipped per faction only by EG Link.
- **Vendor stock limits and restock, extended costs, price by standing**: Command Center and Questicus record stock and extended cost as seen; only EG Link keys cost by standing; nobody measures restock.
- **Respawn per spawn**: Questicus measures per npc id (conflates spawns); Polestar records the raw material and ships nothing.
- **Exact creature positions, patrols, flags, phases, gossip trees with ids, loot group structure**: out of an addon's reach; a sniff gives all but loot structure, and WPP knows only Forever beta builds up to 70124.
- **Pickpocket loot, disenchant, containers with rates**: scattered (vanThosDB pickpocket, Blackthornes containers); the Codex has container rows with no chance.

### Cautions

- Licences: Blackthornes Farmer, vanThosDB, Drop Tables' code, Questicus are all rights reserved: ideas only. Drop Tables' data (CC BY-SA 4.0), EG Link's data and Polestar's recordings (CC BY 4.0) are reusable with credit and, for CC BY-SA, share-alike.
- Three of these addons send automatic whispers or channel messages (Blackthornes to hard-coded characters, Questicus to a collector, Drop Tables on a hidden channel); two expose character names to the receiving side. Polestar and EG Link move data outside the game instead.
- Two readings of the client disagree and should be measured, not assumed: whether a Forever loot window can have several source corpses (vanThosDB says no; Polestar, MobLootGuide, Blackthornes, Drop Tables, Command Center handle it), and whether the GUID's spawn part is stable enough to identify a spawn (Polestar stores it; it also says Forever obfuscates it).

---

## Download directories (all under `%TEMP%\data-harvest\`)

Created in this task:

- `Polestar_Recorder\` (release zip 0.4.4.2, unpacked)
- `polestar-docs\` (RECORDING.md, THIRD_PARTY.md, README.md, forever-db README / NOTICE / datapackage.json, fetched through the GitHub API)
- `MobLootGuide-forever\` (0.13.1-forever zip, unpacked)
- `FarmLog-Forever\` (git clone, depth 1)
- `Blackthornes_Farmer\` (git clone, depth 1)
- `vanThosDB\` (1.0.54 zip, unpacked)
- `LootInsight-Forever\` (2.19.1 zip, unpacked)
- `foreverfraddons-CommandCenter\`, `foreverfraddons-forever-db\`, `foreverfraddons-Questicus\` (git clones, depth 1)
- `DropTables\` (git clone, depth 1), `droptables-readme\` (README.md)
- `WowPacketParser\` (git clone, depth 1), `eg-link-readme\`, `forevercore-readme\`, `ymir-readme\` (READMEs and indexes only)

Pre-existing and read in place (not created here): `wowhead-looter\`, `WoWDBProfiler\`. An older copy of six recorders in `%TEMP%\recorders\` (2026-11-19) was found and not used.

Helper scripts (my own, read-only counters): `%TEMP%\claude\ac918fe6b70008e9\e135c317-f31a-4253-af9d-5d21850010a4\scratchpad\scripts\codex.py`, `codex_new.py` (sub-agents may have added their own counting scripts in the same folder).

---

# The field as a whole

## The finding that changes the brief

**Forever is already being harvested, by at least nine projects, three of them with an upload
pipeline and published data.** The brief assumed an open field; it is not.

| Project | What it has on Forever | Leaves the PC by | Published |
|---|---|---|---|
| QuestieTrace (Part B) | raw API streams: positions, units, quests, loot sources, merchants, trainers. Its Forever output header says 569,959 submissions, 3,028,568 sessions | pasted export string to a website | corrections for Questie (GPL), IDs above Classic's only; **no rates** |
| Polestar Recorder (Part D) | an event log of nearly everything an addon can see; 12,469 sessions of 388 counted players | desktop app to a validating server | Polestar's Codex and forever-db; recordings CC BY 4.0. **One chance per row, no sample size; ordinary drops keep Classic or web figures** |
| EG Link (Part D) | loot with deaths / empty / unknown, creatures, vendors by standing, trainers, quests; plus the client's cache files and the combat log file | desktop app | per-client-build JSON, CC BY 4.0, about 10 sources per dataset |
| Forever Drop Tables (Part D) | kills, lootable, opened, items, coin, skinning | peer messages; pasted export | counts, CC BY-SA 4.0; median 8 kills per mob, 85% imported |
| Wowhead Looter / WoWDB Profiler (Part A) | both maintained for this API; the Profiler's newest commits are for Forever | their own clients | Wowhead's Forever pages (count and outof per row) |
| Command Center + Questicus, LootInsight, vanThosDB, Blackthornes Farmer, MobLootGuide, FarmLog-Forever, GatherLite (Parts C, D) | personal or small-circle recorders | file copies, whispers, git push, or nothing | little or nothing |

So the question for our plan is not "how to collect what nobody collects" but **what is still
missing after all of them**, and it is specific (below).

## What the field does well (copy these)

1. **The loot source is the GUID from `GetLootSourceInfo(slot)`, never the target.** Every
   maintained collector on this API does it; it splits area loot per corpse, gives object IDs
   that exist nowhere else, and survives where the target's identity is hidden (Looter, Part A).
   `addon/WowCompanion_Loot/Loot.lua` already does.
2. **Read the window at `LOOT_READY`, fall back to `LOOT_OPENED`** (Polestar, FarmLog,
   MobLootGuide, Blackthornes): auto-loot empties slots first. Ours already does.
3. **The kind of window comes from the player's own cast** (skin, herb, mine, pick pocket,
   disenchant, open), matched by cast GUID (GatherLite). The Profiler dropped this and its
   skinning loot now falls into "drops". Ours already keys by the cast.
4. **Three counters make a true denominator**: kills, corpses known lootable or known empty,
   corpses opened (Drop Tables' `kills >= lootable >= opened`; EG Link's deaths / empty /
   unknown). `CanLootUnit(guid)` after a solo kill is the read that tells empty from unopened.
   Ours has kills, opened, empty and tagged, by the same read.
5. **Quest items get their own denominator: corpses while the objective was open** (Polestar's
   `wanted`, vanThosDB, EG Link's `|quest`). Ours has it (`w`, `q`).
6. **Group and solo samples never share a denominator** (Drop Tables' buckets, EG Link's
   `|group`): in a group an unlootable corpse may be someone else's, not empty. **Ours does
   not separate them yet.**
7. **Record events, derive facts offline** (QuestieTrace; Polestar's chunks; the Looter's
   journal). Polestar recomputed its denominators when its `tapped` flag proved unreliable; the
   counter-only addons are stuck with their first rule, and Questie-Epoch's in-game heuristics
   put display text and junk containers into its database (145+ quests to clean).
8. **Stamp everything with the client build, locale and time; keep data per build** (Polestar,
   EG Link, QuestieTrace; the Profiler wipes on a build change). Drop Tables has no time on its
   counters and needs a hand-kept list of hotfixed mobs.
9. **Privacy by allowlist**: only Creature / GameObject / Item GUIDs are parsed, players'
   never; names replaced in any text; identity is a random install ID (QuestieTrace, Polestar,
   Drop Tables). The Looter is the counter-example: its journal is keyed by character and realm.
10. **Trust at the aggregate, not the client**: distinct contributors before a value changes,
    per-contributor caps, medians of per-contributor values, plausibility limits, outlier tests
    by interval (Polestar's server, Drop Tables' build, QuestieTrace's per-field thresholds
    "chosen by the cost of being wrong": 5 sessions for a quest giver).
11. **A desktop program is the only automatic way out** (Polestar Client, EG Link, TSM, the
    Wowhead Client), with an acknowledgement file written back into an addon folder so the
    addon can delete what was sent. Everything else is copy-paste, or in-game messages that
    expose character names.
12. **The client's own cache files hold exact server answers** (EG Link; vanThosDB's and
    Blackthornes' authors by hand): creature name, title, type, family, rank; object type; the
    whole quest template. No addon call gives these as completely. This machine has them:
    `Cache\WDB\enUS\creaturecache.wdb` (432 KB), `gameobjectcache.wdb` (51 KB),
    `questcache.wdb` (1.3 MB), listed 2026-12-01; their record layout for this build was not
    parsed here.
13. **Measured Forever facts, free** (QuestieTrace's findings, Part B): the three sources of
    object IDs, `UnitNameFromGUID` for loot sources, late merchant rows, wrong trainer rows for
    known services, lookups by ID that the server answers, secret GUIDs in instances.

## What the field misses (what we can fill)

1. **No one publishes a fact with its confidence.** Wowhead shows count and outof; Drop Tables
   publishes counts with no build or time; Polestar publishes one number with provenance
   letters and no sample; EG Link has per-build counts. Nowhere does a fact carry sample size,
   freshness (build and date), and agreement between independent players together, and nowhere
   is "we do not know this yet" a published state.
2. **No one tells players what is worth doing.** Not one project generates tasks from its
   weakest facts. The nearest are Questie-Epoch's per-quest completeness grade and Drop Tables
   asking peers when a targeted mob has under 100 corpses. Every project waits for play to
   wander over the gaps, which is why Drop Tables' median is 8 kills per mob and 1,457 of its
   2,574 mobs have under 10.
3. **Rates other than kill loot are thin or absent**: containers (Polestar's 4,298 container
   rows have no chance at all), pick pocket (vanThosDB only), disenchant (no one), fishing by
   zone and school (Blackthornes, the Profiler), nodes and chests with a visit count (Gatherer
   only; GatherLite sums loot with no count), coin per kill with a clean denominator.
4. **Forever's own modifiers are in no one's data model**: gathering yields by Bountiful
   Harvest rank (ours has it), XP by experience preset, containers that pay with no loot window
   (ours measured the Coin Pouches).
5. **Vendors beyond the list**: stock as a time series (so restock can be bounded), raw price
   with the standing it was seen at rather than a guessed base price (only EG Link keys by
   standing), extended costs (missing in Polestar's pack), and proof of absence (a complete
   list seen without the item).
6. **Negative and bounded evidence in general**: "was here, it was not" for spawns and nodes,
   "not back yet / back by" for respawn (Questicus and RareScanner only), "offered / refused"
   for quest prerequisites (Polestar and Questicus only).
7. **Groups and instances**: every design drops or biases them; unit identity is hidden in
   instances for all. Not ours to fix either: the API does not give it (see `fields.md`).
8. **The node's or creature's own position**: nobody has it from an addon; only a vignette's.
   EG Link gets creature positions from the combat log file.
9. **Tested data paths**: both big collectors ship latent bugs in their recording code (an
   undefined variable, timers always 0, an always-false check: Part A). A pure, tested model
   under the recorder, as this repository does for its ledger and bars, is not the norm.

## Licences and conduct, in one place

- Reusable data with credit: Polestar's recordings and EG Link (CC BY 4.0). With share-alike:
  Drop Tables and Everloot (CC BY-SA 4.0). GPL: QuestieDB, Polestar's forever-db tables,
  LootInsight. Ideas only (all rights reserved or no licence): Blackthornes Farmer, vanThosDB,
  Questicus, Command Center, Drop Tables' code, the Auctionator mirror.
- Wowhead's terms forbid scraping (as foreverfraddons reads them); GatherLite and Questie's
  base did it anyway. Our Phase 2 read 14 archived pages for their *shape*, no data.
- Three Forever recorders send automatic whispers or hidden-channel messages, two exposing
  character names. We send nothing in game.
