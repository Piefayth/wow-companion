# News sources and market signals for a daily WoW: Forever economy search

Researched 2026-11-28. Every feed URL below was requested with curl on that date. "Verified" means it returned HTTP 200 with a parseable feed or JSON body, and the items listed were current (late November 2026). Times are UTC unless stated.

## Official channels: which have machine-readable feeds today?

### Takeaway
Blizzard's own fastest, most reliable channel is the forums (Discourse). It has working RSS and JSON for the blue tracker, for each category, and for any single thread. WoW: Forever hotfixes go into one living thread that gains a post per hotfix day. news.blizzard.com has no RSS, but its page is backed by an undocumented JSON API that returned the Forever hotfix article. wago.tools gives a JSON build list that includes the Forever product (`wowf`), which is the earliest sign that a patch is coming.

### Cited findings
- **Blizzard forums blue tracker (US): verified.** `https://us.forums.blizzard.com/en/wow/groups/blizzard-tracker/posts.rss` returned `application/rss+xml`. Its latest items covered every game: "WoW: Forever Hotfixes - November 25, 2026" (Wed 25 Nov 2026 23:25:08), "Alterac Valley Adjustments - November 25", "Balance Druid Adjustments - November 25", and also Midnight (retail) hotfixes and shop and Twitch Drop posts. The same data comes as JSON from `https://us.forums.blizzard.com/en/wow/groups/blizzard-tracker/posts.json` (verified; each post has an `excerpt`, an `id` and `created_at`). It covers retail too, so it has to be filtered by title ("Forever"). — [tracker RSS](https://us.forums.blizzard.com/en/wow/groups/blizzard-tracker/posts.rss)
- **EU blue tracker: verified** (HTTP 200). `https://eu.forums.blizzard.com/en/wow/groups/blizzard-tracker/posts.rss`. EU reposts carry EU-style dates ("25 November"). — [EU tracker](https://eu.forums.blizzard.com/en/wow/groups/blizzard-tracker/posts.rss)
- **WoW: Forever forum category: verified.** `https://us.forums.blizzard.com/en/wow/c/wow-forever.rss` returned player threads ("My level 60 raid-ready paladin is now an alt crafter"). `categories.json` shows category 346 `wow-forever` with subcategories 347 General Discussion, 348 Community Connections and 352 Bug Report. This feed is player noise, but it is where exploits and drop-rate complaints surface before a hotfix. — [categories.json](https://us.forums.blizzard.com/en/wow/categories.json?include_subcategories=true)
- **The hotfix thread is one living topic.** Topic 2403040 was created 2026-11-06T02:34Z by Kaivax. By 2026-11-25 it had 16 posts, all by Kaivax, one per hotfix batch (Nov 6, 7, 10, 11, 12 twice, 12, 14, 17, 18, 20, 21, 24, 25), and its title is renamed to the latest date. Polling `https://us.forums.blizzard.com/en/wow/t/2403040.json` and diffing `posts_count` and `post_stream` catches each new hotfix the moment it is posted. — [thread JSON](https://us.forums.blizzard.com/en/wow/t/2403040.json); [thread](https://us.forums.blizzard.com/en/wow/t/wow-forever-hotfixes-november-25-2026/2403040/16)
- **Per-user RSS does not work.** `/u/kaivax/activity.rss` and `/u/Kaivax.rss` returned 404. Use the tracker group instead. — measured 2026-11-28
- **Developer notes for Forever are a forum thread:** "WoW Forever Beta Development Notes – Updated October 15". — [forums](https://us.forums.blizzard.com/en/wow/t/wow-classic-forever-beta-patch-notes/2360696)
- **news.blizzard.com has no RSS.** `https://news.blizzard.com/en-us/rss/world-of-warcraft` returned 404. `/en-us/feed/world-of-warcraft` returns the 2.3 MB HTML page. **Its JSON API works (verified):** `https://news.blizzard.com/en-us/api/news/world-of-warcraft?feedCxpProductIds%5B%5D=blt2caca37e42f19839&pageSize=10` returned `feed.contentItems[]`, the first of which was the blog "WoW: Forever Hotfixes - November 25, 2026". The API is undocumented and could change without notice. — [news API](https://news.blizzard.com/en-us/api/news/world-of-warcraft?feedCxpProductIds%5B%5D=blt2caca37e42f19839&pageSize=10)
- **Blizzard also publishes hotfixes as news articles**, as it did for retail (e.g. "Hotfixes: October 16, 2024"). — [Blizzard news](https://news.blizzard.com/en-us/article/24134803/hotfixes-october-16-2024)
- **Build tracking: wago.tools `/api/builds` (verified JSON).** It lists every product with its latest version and `created_at`. On 2026-11-28 it showed `wowf 1.60.1.71139 2026-11-25 19:13:07` (Forever live), `wow_cn_beta 1.60.1.70450`, `wow_anniversary 2.5.6.70577`, `wow_classic_era 1.15.9.70576`, `wow 12.1.5` and `wowt 12.1.7`. A new `wowf` build, or a Forever PTR or beta product appearing, comes before patch notes. — [wago.tools builds](https://wago.tools/api/builds)
- **Warcraft Wiki recent changes Atom: verified** (`https://warcraft.wiki.gg/wiki/Special:RecentChanges?feed=atom`, 536 KB, 7 days). It is too noisy to use whole, but useful filtered to patch pages. — [wiki atom](https://warcraft.wiki.gg/wiki/Special:RecentChanges?feed=atom)

### Inferences
- The priority order for official signals: the tracker RSS or JSON (filtered to "Forever"), the hotfix thread JSON, wago.tools builds for `wowf`, then the news API (slower and a duplicate, but it carries announcements such as phase dates and shop items that never reach the forums).
- Discourse JSON gives exact `created_at` times and the full `cooked` HTML, so a daily job can extract the new post's lines and grep them for item names. That is better than RSS excerpts, which are truncated.

### Gaps
- I did not test Blizzard's social accounts (X/Twitter, Discord). X has no free unauthenticated feed. Wowhead reported a Forever Discord ("Stay Connected with Discord", WoW Weekly 2026-11-06), but Discord needs a bot in the server.
- I could not confirm whether Forever has a public PTR or whether PTR notes are posted separately. No `wowf` PTR product appeared in wago.tools on 2026-11-28.

## Community and datamining: which break news first, which are noisy?

### Takeaway
Wowhead's Forever feed is the best single community feed. It is verified, posts several items a day, and turns each blue post into an article within minutes, often with a market angle ("Nerf to Gold Farming Strategy", "Profession Cooldowns for Goldmaking"). BlueTracker.gg and MMO-Champion are verified RSS mirrors of blue posts. Reddit's unauthenticated feeds failed today (429, 404 or a login wall), so Reddit needs OAuth. Icy Veins has no RSS that I could find.

### Cited findings
- **Wowhead Forever news: verified.** `https://www.wowhead.com/news/rss/forever` (RSS, about 120 KB, 34+ items over 8 days). Sample items with market relevance:
  - "Uldaman Boss No Longer Drops Loot - Nerf to Gold Farming Strategy" (2026-11-22 19:00 CST)
  - "Uldaman Boss Drops Loot Again But Item Vendor Price Nerfed" (2026-11-23): the vendor prices of four items were cut by 50%, alongside a new cap of 5 dungeons per hour
  - "Maximum Dungeons Per Hour Reduced in WoW: Forever Hotfix - Solo Gold Farming Nerf?" (2026-11-21)
  - "Revelation Enchant Nerfed" (2026-11-25)
  - "World Buffs ... Nerf to Dire Maul Tribute Buff" (2026-11-23): Fengus' Ferocity spell power halved
  - "Dire Maul Tribute Chest Rewards Reduced When Resetting Bosses" (2026-11-28)
  - "Players Can No Longer Peek Inside Lockboxes" (2026-11-22), then "Lockbox Change is Temporary" (2026-11-23)
  - "Itemization of Crafted Tier Sets Revealed in WoW: Forever's First Raid Tier" (2026-11-20)
  - "All Tier 3 Blueprint Sources for Crafting" (2026-11-24)
  - "Take Advantage of Profession Cooldowns for Goldmaking" (2026-11-25): transmutes 47 h, Salt Shaker 71 h, Mooncloth 95 h
  - "Layer Swap and Other Targeted Layering Addons Will Be Disabled Soon" (2026-11-20)
  - "The Weekly Reset ...: Gold in Forever" (2026-11-22), which lists the Auction House minimum deposit being reduced to 1 copper

  — [Wowhead Forever RSS](https://www.wowhead.com/news/rss/forever); [AH deposit article](https://www.wowhead.com/forever/news/minimum-deposit-on-ah-being-reduced-to-1-copper-soon-in-wow-forever-383786)
- **Other Wowhead feeds:** `https://www.wowhead.com/news/rss/all` (verified), `https://www.wowhead.com/news/rss/classic` (verified, but on 2026-11-28 it was mostly weekly recaps and shop posts, so it is weaker than `forever`), `https://www.wowhead.com/news/rss/retail` (verified). **Wowhead blue tracker: verified** at `https://www.wowhead.com/blue-tracker?rss` (application/xml). `/blue-tracker/rss`, `/classic/blue-tracker/rss`, `/news/rss/datamining`, `/news/rss/ptr` and `/classic/news/rss` all returned 404. — measured 2026-11-28
- **Wowhead runs a Forever newsletter**, "The Forever Files" (2026-11-04), and a weekly podcast that covered "Gold in Forever" (2026-11-22). — [Wowhead Forever RSS](https://www.wowhead.com/news/rss/forever)
- **BlueTracker.gg: verified** at `https://www.bluetracker.gg/rss/wow/` (`/wow/rss/` returned 403). It splits US and EU posts: "[US] WoW: Forever Hotfixes - November 25, 2026" (23:19:16) and "[EU] ..." (23:26:25). — [BlueTracker RSS](https://www.bluetracker.gg/rss/wow/)
- **MMO-Champion: verified** at `https://www.mmo-champion.com/external.php?do=rss&type=newcontent&sectionid=1&days=120&count=10`. It covered "WoW: Forever Hotfixes - November 25, 2026" (19:55), "Alterac Valley Adjustments in WoW: Forever" (18:39) and "Balance Druid Adjustments in WoW: Forever" (18:21). — [MMO-C RSS](https://www.mmo-champion.com/external.php?do=rss&type=newcontent&sectionid=1&days=120&count=10)
- **Speed on 2026-11-25, as measured from the feeds:**
  - Balance Druid: forum 18:32, MMO-C 18:21, Wowhead 18:33 (12:33 CST)
  - Alterac Valley: forum 19:42, MMO-C 18:39, Wowhead "zerg strat nerfed" 19:44 (13:44 CST)
  - Hotfixes: forum post #16 at 23:25, Wowhead 23:24 (17:24 CST), BlueTracker [US] 23:19, MMO-C 19:55

  Some aggregator timestamps come before the forum post's. The likely reasons are that the aggregators stamp the earliest version of an edited or renamed post (the AV thread had a 19:42 first post and a 23:04 update) or a Blizzard news-site copy. The working conclusion: all four report within minutes of each other, and none is reliably first. — [tracker RSS](https://us.forums.blizzard.com/en/wow/groups/blizzard-tracker/posts.rss); [MMO-C RSS](https://www.mmo-champion.com/external.php?do=rss&type=newcontent&sectionid=1&days=120&count=10); [Wowhead RSS](https://www.wowhead.com/news/rss/forever)
- **Reddit failed unauthenticated today:**
  - `www.reddit.com/r/<sub>/new/.rss` returned 404 with an Atom "Not Found" body on the first attempt, then 429 on every later attempt
  - `/new.json` returned 403
  - `old.reddit.com/.../.rss` returned 302 to `/login/?reason=lor2`

  A daily job would need Reddit's OAuth API (a registered app). — measured 2026-11-28
- **Icy Veins:** `/forums/rss/`, `/wow/news/rss` and `/rss/wow-classic` all returned 404. Icy Veins does publish SoD hotfix roundups (e.g. "War Within, Remix and Season of Discovery Hotfixes: August 15th"), so it is a slower secondary source to scrape. — [Icy Veins](https://icy-veins.com/wow/news/war-within-remix-and-season-of-discovery-hotfixes-august-15th)
- **Wowhead "Economy Weekly"** (the retail column) advised that "keeping a close eye on the PTR and what is going on here on Wowhead is perfect preparation" for the next patch. — [Wowhead Economy Weekly 229](https://es.wowhead.com/news/patch-9-2-5-gold-making-wowhead-economy-weekly-wrap-up-229-327195)
- **Leaked or datamined notes have surfaced on Wowhead before official posts** (a listing of leaked patch notes for retail and a Classic season). — [Wowhead news type 20](https://www.wowhead.com/news?type=20)

### Inferences
- For a daily digest, Wowhead Forever alone captures nearly every blue post and adds the exploit and bug stories (from players and Wowhead's own testing) that precede hotfixes, such as the lockbox exploit and the Uldaman farm. The blue tracker JSON is the authoritative check and carries the full text.
- MMO-C and BlueTracker are duplicates. Keep at most one as a fallback for when Wowhead is down.
- Forum player threads and Reddit are noisy but carry the earliest exploit signals ("farm X is nerfed tomorrow" is often visible a day earlier as a viral thread).

### Gaps
- I did not verify that well-known economy creators (YouTube, Twitch, Discord) publish feeds. YouTube channel RSS (`/feeds/videos.xml?channel_id=`) exists generally, but I did not identify specific Forever goldmaking channels.
- I could not test Reddit's OAuth or search endpoints, nor r/woweconomy's information-edge discussions, because of the rate limit and login wall.

## Which announcement types moved prices in Classic re-releases?

### Takeaway
The repeatable movers are:
- **Phase and launch-date announcements:** a spike on the announcement, sustained demand, then a crash when the content opens and hoarded supply is sold.
- **Profession and cooldown changes:** Arcanite halved in SoD when the cooldown economics changed.
- **Nerfs to farms:** these remove supply.
- **The WoW Token's arrival:** gold rose against the dollar and token prices swung.
- **Bot ban waves:** cited anecdotally, with no price data found.

The other researchers' market-event history should supply the quantified cases. What I found here is mostly qualitative.

### Cited findings
- **Phase 4 (2019 Classic, ZG):** Mooncloth rose quickly for about two weeks from around the end of February 2020, held at the higher level, then fell significantly when Zul'Gurub opened and hoarded stock was sold. The author expected a Phase 5 launch-date announcement to cause "a large spike like Phase 4 caused". His bought nature resistance gear gained value ahead of AQ, and he advised selling at Phase 5 launch or in the week before the gates opened. Black Lotus and Arcanite were expected to hold value into Phase 6 (Titanic Leggings, Naxx attunement). Written 2020-06-29, about a month before Phase 5; qualitative, with no gold figures. — [The Lazy Goldmaker](https://thelazygoldmaker.com/classic-goldmaking-is-it-too-late-to-invest-for-phase-5)
- **Arcanite demand follows tier content:** Tier 3 needs 20 bars for a warrior, 17 for a hunter, 5 for a rogue, 20 for a paladin and 17 for a shaman. Arcanite reached all-time highs in June (2020) and then trended down. — summarised from the same guide via search; [The Lazy Goldmaker](https://thelazygoldmaker.com/classic-goldmaking-is-it-too-late-to-invest-for-phase-5)
- **SoD Arcanite (2024):** a player on the SoD hotfix thread, 2024-07-11 03:25 (the Phase 4 launch week), wrote "Inc 1/2 price or less Arcanite Bars now & full price crystals. My 50 bars could have been 100…". Another player on 2024-07-11: "this change to alchemy ... massively screws over people who were diligently making arcanite on cooldown", adding that elixir supply was already high. I did not find the official patch text in the thread's current edited first post. — [SoD hotfix thread post 445](https://us.forums.blizzard.com/en/wow/t/season-of-discovery-hotfixes-july-10/1788040/443)
- **SoD Arcanite (another thread):** bars cost 2500g on one server, and after the Molten Core-era release prices fell steadily over three months to 6-10g. This is a player report. — [Blizzard forums](https://us.forums.blizzard.com/en/wow/t/current-arcanite-bar-price-is-way-too-high/2078005)
- **Hotfix stacking changes are routine in SoD hotfix notes** (e.g. "Firelands Embers and Emerald Chips now stack to 2500"; Elixir of the Ironside changed on 2024-12-10 so it no longer stacks with Elixir of Superior Defense; AQ flask recipes made tradeable to eligible looters for two hours). These directly change consumable demand and recipe supply. — [SoD hotfixes thread JSON](https://us.forums.blizzard.com/en/wow/t/1788040.json)
- **WoW Token in Wrath Classic:** the token was added on 23 May 2023 (not in Classic Era). Blizzard said it "cannot cause the demand for gold to be lower", and players reported token gold prices rising rapidly overnight. A ToGC ring sold for 3 million gold in a GDKP, about $13,000 in tokens (July 2023). From 21 Nov 2023, players had to buy and consume 30 days of game time before buying a token for gold. — [Blizzard forums](https://us.forums.blizzard.com/en/wow/t/1598255/1); [Wowhead](https://www.wowhead.com/wotlk/news/blizzards-thoughts-on-wow-token-in-wrath-classic-333161); [Blizzard news](https://worldofwarcraft.blizzard.com/en-us/news/23951685/get-the-wrath-classic-wow-token); [PC Gamer](https://pcgamer.com/world-of-warcraft-classic-feels-the-scourge-of-the-wow-token-as-a-ring-is-traded-for-dollar13000-worth-of-in-game-gold); [Blizzard forums, token prices](https://us.forums.blizzard.com/en/wow/t/wow-token-prices-skyrocketing-on-wotlkc/1597751)
- **China, February 2020:** NetEase released the WoW Token on all Chinese Classic realms, and the Chinese RMT gold price fell sharply. — [Wowhead (ru)](https://ru.classic.wowhead.com/news/the-increasing-impact-of-botting-and-rmt-in-classic-wow-316393)
- **Bot bans (Classic, 2020):** a ban wave around 13 May 2020 was reported, and 74,000 accounts were banned for botting in WoW Classic (June 2020). A forum player claimed costs go up after ban waves. That is anecdotal; I found no before-and-after price data. — [Blizzard Watch](https://blizzardwatch.com/2020/06/22/blizzard-bans-74000-accounts-botting-wow-classic); [Kotaku](https://kotaku.com/blizzard-bans-thousands-of-world-of-warcraft-classic-ac-1844078884); [mein-mmo](https://mein-mmo.de/en/wave-of-bans-in-wow-classic-yet-many-bots-remained-unpunished,504558)
- **Black Lotus cartel (Classic):** a group controlled the server's Black Lotus supply, listing it at around 300g each, with prices rising steadily over four weeks. Blizzard later acted against the group. The date is not given in the snippet. — [TheGamer](https://www.thegamer.com/blizzard-black-lotus-mafia-takedown-world-of-warcraft-classic-economics/)
- **Forever, November 2026: supply-side nerfs in a single week.** The Uldaman boss loot was removed (Nov 22) and returned with vendor prices halved (Nov 23), dungeons per hour were capped at 5 (Nov 21), and Dire Maul Tribute was nerfed (Nov 23 and 28). All are raw-gold farms, so they reduce gold inflow, which tends to lower prices across the board, and they shift farmers onto other activities. — [Wowhead Forever RSS](https://www.wowhead.com/news/rss/forever)
- **Forever's crafted tier and Tier 3 blueprints** (Nov 20 and 24) make the materials those recipes take a demand event, and Forever has its own crafted-tier design. — [Wowhead itemization article](https://www.wowhead.com/news=383946/itemization-of-crafted-tier-sets-revealed-in-wow-forevers-first-raid-tier); [Tier 3 blueprints](https://www.wowhead.com/news=383961/all-tier-3-blueprint-sources-for-crafting-in-wow-forever)

### Inferences (taxonomy for the digest; lead times are from the cited cases where given, otherwise my estimate, marked "est.")

| Announcement type | What it moves | Direction and timing |
|---|---|---|
| Phase or raid date announced | Raid consumables (flasks, elixirs, protection potions), resistance gear and its materials, attunement and tier materials (Arcanite, Mooncloth, Black Lotus) | Up from the announcement, for about 2 weeks rising, then plateau. The peak is at launch or the week before. A crash comes 1-4 weeks after launch as hoards are sold (Mooncloth, ZG). |
| Cooldown or transmute change | The cooldown product (Arcanite, Mooncloth, Salt Shaker goods) and its inputs (Thorium, Arcane Crystal) | Product immediate, the same day to days (SoD Arcanite halved). Inputs go the other way. |
| Recipe source change (new drop, vendor, tradeable) | Recipe, crafted item, materials | Recipe down; materials up over days to weeks (est.). |
| Drop rate or loot table change, or farm nerf | The farmed item, plus raw gold inflow | Farmed item up within hours of the hotfix (est.). A raw-gold nerf deflates prices broadly over weeks (est.). |
| Stack size or buff stacking change | The consumable made redundant (e.g. Ironside vs Superior Defense) | Down immediately (est.). |
| World buff or consumable rule change (persistence, nerfs) | World-buff-adjacent consumables, raid consumables | Within days (est.). |
| Class or talent change | That spec's best-in-slot crafted items and enchants (e.g. Revelation), and its reagents | Days (est.). |
| Exploit found or fixed (lockbox peeking, layering addons) | Lockbox contents, recipes from lockboxes, farm outputs | An exploit floods supply, then the fix reverses it (est.). |
| Bot bans or anti-RMT | Bot-farmed herbs and ore (Black Lotus, Thorium, Arcane Crystal), raw gold | Up for some time (anecdotal only). |
| WoW Token or monetisation (Forever's shop, game-time offers) | Gold's value; high-end items priced in gold | Token: gold demand and price swing within days (Wrath, May 2023). |
| Server transfers, merges, new realms | Per-realm supply and demand; arbitrage | Est.; see the other researchers. |
| Holidays (Hallow's End, Winter Veil) | Holiday ingredients and recipe items; a population surge | Known dates; days before (est.). |
| AH rule changes (deposit 1s to 1c, Nov 2026) | Cheap-item listing volume | Immediate (est.). |

### Gaps
- I found no source with quantified price series around a dated Classic announcement (TSM-style charts). The examples are qualitative or player-reported. The market-history researcher should supply the numbers.
- I did not find the official SoD Phase 4 alchemy change text, only player reactions dated 2024-07-11.
- No data on server merges or transfers moving prices was found in my searches.

## How do experienced traders filter noise: what keywords and item names do they watch?

### Takeaway
I found little direct testimony from traders. What exists says: watch the PTR and Wowhead for the next patch, track consumable lists and recipe sources for upcoming phases, and keep in mind that widely published tips crowd the trade.

### Cited findings
- Watch for changes to consumable lists (weapon oils, Elixir of Greater Firepower), flask use in harder content, which recipes come in upcoming phases, realm-by-realm price differences, and hoarding followed by dumping. Widely published analysis attracts many players and reduces profit. — [The Lazy Goldmaker](https://thelazygoldmaker.com/classic-goldmaking-is-it-too-late-to-invest-for-phase-5)
- Keep a close eye on the PTR and Wowhead for the coming patch. — [Wowhead Economy Weekly](https://es.wowhead.com/news/patch-9-2-5-gold-making-wowhead-economy-weekly-wrap-up-229-327195)
- Wowhead's own Forever headlines use searchable market words: "Gold Farming", "Goldmaking", "Vendor Price Nerfed", "Drops Loot", "Nerfed", "Reduced", "Increased", "Crafting", "Blueprint", "Cooldowns". — [Wowhead Forever RSS](https://www.wowhead.com/news/rss/forever)

### Inferences
- **Keyword filter for the daily job.** Drop items matching shop, Twitch Drop, Trading Post, comic, Celebration Pass, Midnight or retail, unless they mention gold or game time.
  - Change words: nerf, buff, hotfix, drop rate, drops, loot, vendor, price, stack, cooldown, transmute, recipe, pattern, plans, formula, schematic, blueprint, tradeable, BoP/BoE, reputation, rep, phase, raid, release date, launch, unlock, world buff, consumable, flask, elixir, potion, exploit, bots, ban, layering, transfer, merge, realm, token, game time, auction house, deposit, mail, holiday names.
  - Item names: every item held or watched in the player's scans (from the companion's AH archive, `tools/market.py`).
- **Exposure match.** The highest signal is an exact item name or spell name from the player's holdings appearing in a blue post's text, which the Discourse JSON gives in full. The second level is the item's materials or products (recipe graphs come from the game's DB2 tables via `tools/gamedata.py`).

### Gaps
- No r/woweconomy thread on information edges was retrievable (Reddit blocked unauthenticated access today).
- No creator's documented daily routine was found.

## What should a good daily digest contain, and how should an item's exposure to an event be rated?

### Takeaway
A digest should be built from a few authoritative, deduplicated sources:
1. The blue tracker JSON filtered to Forever.
2. Diffs of the hotfix thread.
3. Wowhead Forever RSS.
4. wago.tools `wowf` builds.
5. The Blizzard news API.
6. Optionally, the Forever forum category and Reddit via OAuth, for exploit chatter.

Each entry should be classified by the taxonomy above and matched against the player's holdings.

### Cited findings
- The feeds and endpoints above were verified on 2026-11-28 (see the first two sections).
- The hotfix thread posts once per hotfix day, so diffing `posts_count` is enough to detect a new batch. — [thread JSON](https://us.forums.blizzard.com/en/wow/t/2403040.json)

### Inferences (design)
- **Daily digest contents:**
  - Each new blue post or hotfix batch, with the lines that mention any item, material or recipe the player holds or watches. Quote the line and link the post.
  - The event type from the taxonomy, with the expected direction and timing.
  - A new `wowf` build or product on wago.tools (a patch is coming).
  - Wowhead stories tagged gold, farm, exploit or nerf.
  - Known calendar events within 14 days (holidays, announced phase dates).
- **Exposure rating per item and event:**
  1. **Direct:** the item is named, e.g. "Arcanite cooldown removed".
  2. **One step:** the item is an input or output of a named recipe or cooldown, e.g. Arcane Crystal after an Arcanite change.
  3. **Demand class:** the item belongs to a category the event moves, e.g. raid consumables on a raid-date announcement.
  4. **Macro:** a change to raw gold inflow or the token.

  Weight the rating by the player's quantity held times the price, and by the direction of the event.
- **Deduplicate across sources** by normalised title and by date. The same hotfix appears up to 6 times: US forum, EU forum, Blizzard news, Wowhead, BlueTracker US/EU and MMO-C.
- **Polling cadence:** blue posts arrive in US afternoons and evenings (18:00-23:30 UTC on 2026-11-25), so a daily run at about 00:00-02:00 UTC catches the day's hotfixes before the EU and US morning markets. More frequent polling of the tracker JSON is cheap and allowed.

### Gaps
- I have no measured price data from Forever showing the lag between a hotfix and its effect on the auction house. That could be measured from the companion's archived scans against the hotfix timestamps above.
- The undocumented Blizzard news API and wago.tools could change. Neither publishes terms for automated use that I checked.
