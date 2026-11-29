# Reddit price history around market events in vanilla-era re-releases (2019-2025)

Scope note for the report writer. Every figure below is one player's report of their own
server's AH, in a Reddit comment, a Blizzard forum post or similar, never a TSM or NexusHub
series. Most comments do not name the server. Where a "before" and an "after" price come from
different people or servers, the ratio is marked as a cross-poster ratio, which is weaker. WoW
Forever's prices run 10-25x below Classic Era's, so ratios carry over and gold amounts do not.
"Uncorroborated" means only one comment or post gives that figure.

**Access, for whoever runs this next:**
- **Arctic Shift worked, and was the only Reddit source that did.**
  - Base URL: `https://arctic-shift.photon-reddit.com/api/`.
  - What succeeded: `comments/search?subreddit=&body=&after=&before=`, `comments/tree?link_id=` (a whole thread with its comments), `posts/ids`, and listing a subreddit by date with no text query.
  - Limits: comment search on r/classicwow returns `"Timeout. Maybe slow down a bit"` for any window much over about 7 days, and for most windows in busy months (May 2021, Nov 2024). Two clients in parallel got `"Too many requests"` and a cooldown of several minutes. Title search (`title=`) worked on r/woweconomy and failed (422) on r/classicwow.
  - What worked best: one query at a time, about 10 s apart, 3-7 day windows. At that pace about a third of queries returned anything.
- **PullPush** refused: `"Rate limit exceeded. This website does not provide free scraping resources for agents."`
- **archive.org**
  - No snapshot was found of the old.reddit.com threads tried.
  - NexusHub item pages (`nexushub.co/wow-classic/items/<id>`) are archived only as 2022 redirects (HTTP 301), with no price data.
  - TSM pages were not tried, for lack of time.
- **r/SoDClassic** returned an empty listing for July 2024. It may not exist or may not be archived. Season of Discovery talk is in r/classicwow.
- **Thread links** below have the form `reddit.com/r/<sub>/comments/<id>/`. The id is what Arctic Shift returned. The comment date is given with each figure.

## War Effort turn-in items before and during the AQ War Effort (June-August 2020)

### Takeaway
Many independent threads agree that low-level War Effort goods rose very sharply. Linen went from
"20s a stack (or less)" to about 2g (about 10x), and wool to 2g and later 8g a stack. Runecloth
bandages were bought at about double the usual price near the end. One player's summary was
"3-5x the normal price" by the end. Spikes were short-lived: once a server finished its War
Effort, prices fell back to near normal, apart from a small lasting premium on runecloth.

### Cited Findings
- **Linen Cloth**
  - "Linen jumped from like 20s a stack (or less) to 2g a stack on my realm at the beginning of war effort" (Aug 9, 2020). About a 10x rise, from one poster who saw both prices — [r/classicwow i6hxpm](https://www.reddit.com/r/classicwow/comments/i6hxpm/)
  - Other servers, the same direction:
    - "Cheapest linen on the AH right now is 3g a stack and cheapest wool is 8g", on a server still doing its War Effort (Aug 7, 2020) — [r/classicwow i4k067](https://www.reddit.com/r/classicwow/comments/i4k067/)
    - Linen and wool sold "for like 1g50s a stack ... The prices of cloth are outrageous atm (war effort?)" (Jul 5, 2020) — [r/classicwow hljdbx](https://www.reddit.com/r/classicwow/comments/hljdbx/)
    - Linen "goes for 1-2g/stack on my server" (Jul 11, 2020) — [r/classicwow hopcjg](https://www.reddit.com/r/classicwow/comments/hopcjg/)
  - Four independent comments agree on the 1.5-3g level during the effort.
  - On a server whose War Effort was still running in mid-August, a low-level alt was "selling linen cloth like there is no tomorrow" (Aug 12, 2020) — [r/classicwow i87phn](https://www.reddit.com/r/classicwow/comments/i87phn/)
- **Wool Cloth**
  - 2g a stack on Jun 23, 2020, before the effort opened — [r/classicwow he4jyh](https://www.reddit.com/r/classicwow/comments/he4jyh/)
  - 8g cheapest on Aug 7 — [i4k067](https://www.reddit.com/r/classicwow/comments/i4k067/)
  - About 4x across these two posters (a cross-poster ratio).
- **Copper, Tin, Iron, Bronze bars and leather (levels only, no baseline)**
  - "a stack of copper bars goes for about 2g, tin bars for 80s, iron for 2.5g. Light leather for 1.5g, medium at 1.2g, and heavy for 1.8g" (Jul 5, 2020) — [r/classicwow hjtz29](https://www.reddit.com/r/classicwow/comments/hjtz29/)
  - Bronze bars at 2g per 10, smelted from ore bought on the AH (Jun 23, 2020) — [he4jyh](https://www.reddit.com/r/classicwow/comments/he4jyh/)
  - "copper bars, peacebloom, wool cloth... super expensive"; a level-24 alt made 40g in 2 hours gathering them (Jul 2, 2020) — [r/classicwow hjoueh](https://www.reddit.com/r/classicwow/comments/hjoueh/)
  - On one server a guild said it would finish the whole War Effort on day one, but had half the materials needed, "so copper bars and light leather were going to stupid high prices" (Jul 31, 2020) — [r/classicwow i0wxqu](https://www.reddit.com/r/classicwow/comments/i0wxqu/)
  - "even low level skins sold for 10s each on the ah" (Jul 28, 2020) — [r/classicwow hzdu2h](https://www.reddit.com/r/classicwow/comments/hzdu2h/)
- **Runecloth and Runecloth Bandages**
  - Runecloth was about 1.6g a stack on Jun 17, 2020 — [r/classicwow hanzak](https://www.reddit.com/r/classicwow/comments/hanzak/)
  - Others reported 3g a stack on Jun 29 — [hhwu9o](https://www.reddit.com/r/classicwow/comments/hhwu9o/) — and 310 stacks bought at 2g each for reputation turn-ins by Jul 30 — [i0hbrk](https://www.reddit.com/r/classicwow/comments/i0hbrk/)
  - One poster says runecloth "spiked to like 15g", then fell to 3g, then settled "20s-40s above usual moving prices (like 1.2 on now closer to 1.4)" (Jul 30, 2020). Read as per stack, that is a spike of about 10x, falling back to a lasting premium of about 1.15-1.3x. Uncorroborated — [r/classicwow hzv5gw](https://www.reddit.com/r/classicwow/comments/hzv5gw/)
  - On Pagle, where the War Effort finished on Jul 30, 2020, a rich player "was paying 7g/stack of runecloth bandages" and spent over 22k gold. Another player said bandage buyers had been "paying double" earlier (Jul 31-Aug 1, 2020) — [r/classicwow i1iptu](https://www.reddit.com/r/classicwow/comments/i1iptu/)
  - Another player said a full turn-in in runecloth and thick leather cost about 800g at their server's prices (Aug 1, 2020) — [r/classicwow i22bk7](https://www.reddit.com/r/classicwow/comments/i22bk7/)
- **The whole basket**
  - "By the end of the war effort, prices were 3-5x the normal price", from a player who said they stored materials on alts ahead of time (Aug 10, 2020). Uncorroborated as a number — [r/classicwow i6l0su](https://www.reddit.com/r/classicwow/comments/i6l0su/)
  - Herbs and materials for the effort (firebloom, purple lotus, stranglekelp) were predicted to rise ahead of time, with firebloom expected to "maintain this value" afterwards. This is a June 10, 2020 forecast, not a measurement — [r/classicwow h0ke6l](https://www.reddit.com/r/classicwow/comments/h0ke6l/)
- **Silithid fragments (the AQ scepter quest)**
  - 5g each on Herod while guilds were still farming (Aug 2, 2020) — [r/classicwow i2m957](https://www.reddit.com/r/classicwow/comments/i2m957/)
  - The "standard price" was 1g on Old Blanchy — [i7u9tr](https://www.reddit.com/r/classicwow/comments/i7u9tr/)
  - Advice in the first thread: sell early, because prices fall as guilds finish.

### Inferences
- The War Effort quotas made goods that are normally almost worthless (linen, copper, light
  leather) worth roughly 4-10x for the weeks a server's War Effort was open. The rise started as
  soon as the quotas were known (late June 2020), before turn-ins opened, and ended on the day a
  server finished. Servers finished on different days (Pagle Jul 30; others still collecting
  in mid-August), so the end date was per server.
- These were short demand shocks for items with near-zero normal value. The lasting effect found
  was small (runecloth's premium of about 1.15-1.3x).

### Gaps
- Not found: dated figures for Peacebloom, Thorium Bar, Arthas' Tears, Mageweave or Silk
  Bandages, or the cooked foods (Lean Wolf Steak, Spotted Yellowtail, Baked Salmon). Arctic
  Shift returned no results for these terms, because every query over these weeks timed out.
- No figure for how fast prices fell after a server finished, beyond the runecloth account above.

## Zul'Gurub launch (April 15, 2020) and Ahn'Qiraj (phase 5, summer 2020): Bloodvine, Mooncloth, herbs, flasks

### Takeaway
Bloodvine shows the clearest launch-to-steady-state path in the archive. It sold at about
60-100g+ in ZG's first days, 30-50g by day 4-5, about 20g by May 1, and 20-25g in late May: a fall
of about 75-80% in two weeks, then flat. Mooncloth that had been held back for ZG fell rather
than rose at launch: about 27-30g down to 17-25g within a day or so, as hoarders sold. In August
2020, during the AQ phase, Black Lotus and flask prices varied about 4x between servers.

### Cited Findings
- **Bloodvine (ZG herb), with dates (ZG opened Apr 15, 2020)**
  - "They went from like 80g each down to 30 atm just in a few days" (Apr 20). Same thread: about 60g on a low-population server, a forecast of "10g in a couple of weeks", and a hunter making 1.2k gold in one day — [r/classicwow g4k2ne](https://www.reddit.com/r/classicwow/comments/g4k2ne/)
  - Faerlina, Apr 18: Bloodvine 30g, ZG coin 90s, bijou 4.5g. Apr 19, another poster: "Bloodvine is down to about 50g most servers? Bijous 10 or less, coins a gold". A third: bijous dropped to 6g — [r/classicwow g3msze](https://www.reddit.com/r/classicwow/comments/g3msze/)
  - Apr 18: "Bloodvine at 31g. Fairbanks horde"; "still over 100g on my server"; a 3-piece set "going for 2.1k on my server", which the poster expected to fall to the cost of its mooncloth, 300-400g, within weeks — [r/classicwow g3a2jh](https://www.reddit.com/r/classicwow/comments/g3a2jh/)
  - Apr 19, Pagle: picked 21 Bloodvine on Apr 15-16 and "made 2500G" (about 119g each), and "They're less than 40G each now" (about a 3x fall in 3-4 days) — [r/classicwow g40zkz](https://www.reddit.com/r/classicwow/comments/g40zkz/)
  - May 1: "Bloodvine around 20g"; the ZG farm fell from about 300 g/h to about 150 g/h. Another player: "now at 20g" after 7 days of farming at higher prices — [r/classicwow gbeehd](https://www.reddit.com/r/classicwow/comments/gbeehd/)
  - May 24: "Bloodvines go for 20-25g on my server" — [r/classicwow gprlu3](https://www.reddit.com/r/classicwow/comments/gprlu3/)
  - Agreement: six independent threads give the same shape.
- **Mooncloth at ZG launch (needed for Bloodvine Garb)**
  - "They dropped from 27g each to 17g in about 1 day"; the poster sold the week before. The thread's starter wrote that mooncloth fell "so hard, because weeks/months before ZG people were keeping them to sell them on ZG's release" (Apr 17-18, 2020) — [r/classicwow g341k9](https://www.reddit.com/r/classicwow/comments/g341k9/)
  - "Mooncloth dropped from 30g to 25g on my server. People have been hoarding mooncloth and are driving the price down by dumping on the AH. I sold my stockpile over the month before ZG release" (Apr 17, 2020) — [r/classicwow g2yr99](https://www.reddit.com/r/classicwow/comments/g2yr99/)
  - A later recollection: "mooncloth was like 30g then when the update actually dropped it went down to like 20g because of everyone trying to unload it", with the advice to sell just before a phase (Apr 30, 2020) — [r/classicwow gaj1ed](https://www.reddit.com/r/classicwow/comments/gaj1ed/)
  - Agreement: three independent comments, a fall of 17-37%.
  - Afterwards: the mooncloth cooldown was "~15g every 4 days" (Aug 14-15, 2020) — [r/classicwow i9ix7n](https://www.reddit.com/r/classicwow/comments/i9ix7n/)
- **Other ZG-week items**
  - Plaguebloom at "25-30+g a stack" (Apr 20, 2020) — [r/classicwow g50mga](https://www.reddit.com/r/classicwow/comments/g50mga/)
  - Large Brilliant Shards at "6-8g each" on May 1, 2020, called "very pricy"; the buyer meant to stock up for Wizard Oil in AQ — [r/classicwow gbf1cf](https://www.reddit.com/r/classicwow/comments/gbf1cf/)
  - One reply reads "It peaked before Zg bc of bloodvine. Day one I sold a huge stash for 6g each. Now they're about 30s each" (May 4, 2020). The item is not named in the text captured, so it is not cited for any item — [r/classicwow gcpp0s](https://www.reddit.com/r/classicwow/comments/gcpp0s/)
- **Arcane Crystal, early August 2020 (AQ, phase 5)**
  - "about 60g or so right now on my server" (Aug 4) — [r/classicwow i3kruj](https://www.reddit.com/r/classicwow/comments/i3kruj/)
  - "chance at arcane crystals at the end = 80g" (Aug 1) — [r/classicwow i1pj7e](https://www.reddit.com/r/classicwow/comments/i1pj7e/)
  - A TSM bid value of 80g 30s (Aug 3) — [r/classicwow i2u1jp](https://www.reddit.com/r/classicwow/comments/i2u1jp/)
  - These fit events.md's Bitt's Guides figure (about 80g before phase 5, 38-42g after).
- **Black Lotus and flasks, Aug 9-10, 2020 (AQ gates opening)**
  - Black Lotus: 190g, about 80g, 55g and "97" (presumably 97g) on four servers.
  - Flasks: "90-100g", 110g, 200g, "around 300g regularly on whitemane", and "470g on earthfury".
  - Herod Alliance: "down to 170g lotus and 225ish gold flasks since the lotus changes"; before them, flasks "were approaching 300g".
  - Spread: about 3.5x on Black Lotus and about 5x on flasks across servers, the same week.
  - Source for all of the above — [r/classicwow i6l0su](https://www.reddit.com/r/classicwow/comments/i6l0su/)
  - The "lotus changes" were the May 28, 2020 hotfix: more spawns and many new spawn locations — [Warcraft Tavern](https://www.warcrafttavern.com/wow-classic/news/wow-classic-qol-changes-black-lotus-and-wsg/); [Blizzard forums](https://us.forums.blizzard.com/en/wow/t/black-lotus-and-wsg-adjustments/539024)
  - Before the change: "When Blizzard announced few days ago some vague measures about Black Lotus, its price crashed from 350g to 150g", then recovered to about 200g. This comes from a search-engine summary of a Blizzard forum thread, not a fetched page, and is undated in that summary — [Blizzard forums, "350g Black Lotus is insanity"](https://us.forums.blizzard.com/en/wow/t/350g-black-lotus-is-insanity/526587?page=6)
- **Forecasts made ahead of AQ (opinions, kept for what traders expected)**
  - "I'm guessing that we'll see a spike during the week after the war effort starts followed by a steady decline for a few weeks", then consumables (Elemental Earth, Firebloom, Large Brilliant Shards) rising again a month or two into AQ. Elemental Water was still 25-40s (Jul 9-10, 2020) — [r/classicwow hnzxub](https://www.reddit.com/r/classicwow/comments/hnzxub/)
  - One reply noted that many people held Large Brilliant Shards disenchanted over months, which would blunt the expected spike (Jul 16, 2020) — [r/classicwow hs6m20](https://www.reddit.com/r/classicwow/comments/hs6m20/)

### Inferences
- **A new farmable phase item** (Bloodvine): its launch price is about 4-5x its steady price, and it
  gets about 75% of the way down within a week. Farming value is in the first 3-5 days.
- **Existing materials the new content needs** (Mooncloth for Bloodvine Garb): a widely expected
  demand spike draws hoarders, so the price falls at launch. Several independent sellers say the
  time to sell was the weeks before, not the launch.
- Black Lotus and flask prices depended heavily on the server (about 3.5-5x the same week). Any
  figure from Classic should be read as one server's, not a regional price.

### Gaps
- No Reddit figures for Dreamfoil, Golden Sansam, Mountain Silversage, Powerful Mojo or Ironweb
  Spider Silk around ZG. The searches timed out or found nothing.
- No series showing how long AQ-phase hoards (Large Brilliant Shards, Firebloom, Elemental
  Earth) took to clear.

## Blackwing Lair (Feb 12, 2020), Dire Maul / phase 2 (Oct 2019), Naxxramas (Dec 2020)

### Takeaway
BWL: in the weeks before launch, flasks rose about 1.45x (about 125g to 180g+), Dark Runes about
1.8x (5g to 9g) and mana potions about 1.8x (2.5g to 4.5g). On launch night Elemental Fire went
from about 5.5-6g to 15g (about 2.6x, one comment). Greater Shadow Protection Potions doubled in
the BWL hype and fell back to about 4g. Naxxramas week (Dec 2020): Flask of the Titans about 400g,
Greater Shadow Protection about 14-20g. Nothing was found for Dire Maul.

### Cited Findings
- "Flasks/lotus in particular have gone up about 50% since a month ago (flasks from ~125 a month or
  two ago and now ~180+). Dark runs almost double (5 to 9g). Mana pots from 2.5 to 4.5g". The poster
  added that Mooncloth, Core Leather, Blood of the Mountain and lava/fiery cores had not gone up
  (Feb 10, 2020). Uncorroborated — [r/classicwow f1o0b3](https://www.reddit.com/r/classicwow/comments/f1o0b3/)
- Elemental Fire, which BWL raised demand for:
  - "5.5-5.75g on my server" (Feb 11) — [r/classicwow f1jeqw](https://www.reddit.com/r/classicwow/comments/f1jeqw/)
  - "fires 6g on my server" (Feb 10) — [r/classicwow f1usam](https://www.reddit.com/r/classicwow/comments/f1usam/)
  - "Elemental fire was 15g a pop on my server last night" (Feb 12, launch night) — [r/classicwow f2qkq1](https://www.reddit.com/r/classicwow/comments/f2qkq1/)
  - This is a cross-poster ratio of about 2.6x. The 15g is a single report.
- "In BWL things like greater shadow protection potions doubled in price because of the hype yet
  only our tank uses them for shadow breath at this point and they dropped back to 4g on my
  server" (Apr 14, 2020, looking back) — [r/classicwow fzqkgl](https://www.reddit.com/r/classicwow/comments/fzqkgl/)
- A player who held materials since Nov/Dec 2019 warned that preparing late for a phase "is just
  gonna get you burned like plenty of people did right at the start of P2 and P3" (Jul 9, 2020): a
  claim that phase 2 and phase 3 launches punished late hoarders. No figures — [r/classicwow hnzxub](https://www.reddit.com/r/classicwow/comments/hnzxub/)
- Naxxramas launch week:
  - "Titans are like 400g on my server right now" (Dec 4, 2020) — [r/classicwow k6gy6i](https://www.reddit.com/r/classicwow/comments/k6gy6i/)
  - Greater Shadow Protection "~20g a pop" — [r/classicwow k6g0n4](https://www.reddit.com/r/classicwow/comments/k6g0n4/) — and "14g each on Pagle" (Dec 2) — [r/classicwow k52z9h](https://www.reddit.com/r/classicwow/comments/k52z9h/)
  - Against the ~4g after the BWL hype above, that is about 3.5-5x. This is a cross-poster, cross-server ratio.
  - A Flask of Petrification at 280g — [r/classicwow k691f8](https://www.reddit.com/r/classicwow/comments/k691f8/)
  - Flask use per Naxx raid estimated at 15,000-20,000g — [r/classicwow k4mx55](https://www.reddit.com/r/classicwow/comments/k4mx55/)

### Inferences
- **Raid consumables** rose 1.5-2x in the month before BWL, and a protection potion's launch spike
  undid itself once only a few raiders still needed it. **Materials whose demand the new raid did
  not change** (Mooncloth, Core Leather) stayed flat. What moved was what the new raid would
  consume.

### Gaps
- No Dire Maul (phase 2, Oct 2019) price found. Searches on "large brilliant shard" and
  "gromsblood" over Oct 12-22, 2019 returned nothing; it is unclear whether that was a timeout.
  No Arcanite figure around BWL either.
- No Naxxramas before/after pair for the same server. Frozen Rune prices were not found in the
  hits.

## TBC Classic prepatch (May 18, 2021) and the run-up: which vanilla materials crashed

### Takeaway
The fall began months before the prepatch: by March 2021 raid materials such as Plaguebloom had
halved within a week as raiders cut back and dumped stock. After the prepatch and TBC launch,
players reported cloth, leather and low herbs near vendor price. One Pagle Alliance account gives
Blue Sapphire falling from 15g to under 1g (more than 15x) and Rugged Leather rising (10-40s to
about 80s). Thorium Ore went up 5x for one player. No measured Black Lotus or Arcanite
before/after was found.

### Cited Findings
- **Early 2021, before the prepatch**
  - "up from blizzcon prices of certain items like plaguebloom have dropped like crazy. By half in a week or worse" (r/woweconomy, Mar 4, 2021). Replies blamed fewer raiders, fewer wipes, and stock dumping ahead of TBC — [r/woweconomy lxi13n](https://www.reddit.com/r/woweconomy/comments/lxi13n/)
- **A hoarder's account (Pagle Alliance)**
  - "buying mats for 1-300 Jc and Lw a couple months before prepatch, I am rewarded now with a 1500% total decrease in the value of all the materials" (Jun 7, 2021)
  - A reply: "blue sapphires down from 15g to under 1g"
  - On Rugged Leather, someone said it felt "stupid expensive yesterday at 80s/leather", against a usual 10-40s on another poster's server
  - A long-time leather holder said "thorium ore which went up 5x"
  - Source for all four — [r/woweconomy nu9w22](https://www.reddit.com/r/woweconomy/comments/nu9w22/)
- **Late May 2021, after the prepatch**
  - "Material prices are near vendor prices on my realm for cloth, leather and herbs. Ore is OK but still lower then it was weeks ago". The poster's explanation: new Blood Elf and Draenei characters took two gathering professions and dumped what they gathered (May 31, 2021)
  - In the same thread, Swiftthistle was "ridiculously cheap", and the expected profession power-leveling demand "didn't seem to be the case"
  - Source — [r/woweconomy np5aqn](https://www.reddit.com/r/woweconomy/comments/np5aqn/)
- **A hoarder's forecast**
  - May 7, 2021: holding "15k ghost mushroom/gromsblood" bought cheaply after Naxx clears wound down, while bots ran unchecked, and guessing at a 3-4x rise in TBC from gold inflation. Labelled "just speculation" by its author — [r/woweconomy n71b3d](https://www.reddit.com/r/woweconomy/comments/n71b3d/)

### Inferences
- **The prepatch is not where a vanilla raid market crashes:** it falls over the last months of the
  final phase, as raiders stop clearing. Leveling materials do not get the expected boost from new
  races. The new characters both gather and sell, so cloth, leather and low herbs fell toward
  vendor price.
- **Materials kept for a recipe of the next expansion** (Blue Sapphire for Jewelcrafting, as these
  posters held it) can fall 90%+ when the expansion's own materials arrive.

### Gaps
- No same-server before/after for Black Lotus, Arcanite Bar, Flask of the Titans, Elemental Fire
  or Mooncloth at the 2021 prepatch. Arctic Shift timed out on every r/classicwow query over
  May 17-25, 2021.

## Ban waves and price effects

### Takeaway
The June 2020 ban wave is the one with dated reactions. Blizzard announced it on about June 17-18,
2020: over 74,000 accounts closed or suspended in a month, mostly bots. Within two days one
r/classicwow thread had several servers' figures:
- Righteous Orbs from 15-18g to 30-50g (about 2-3x)
- Major Mana Potions +50% to +75%, and about 3x on one server
- Bijous about 5x
- Dark Iron 2x
- Golden Pearls about 1.6x

Several posters, including one with no change on their server at all, said most other goods
barely moved. The rise was partly undone within days ("already on the way down").

### Cited Findings
- **The ban wave itself:** Blizzard said that over the last month in the Americas, Oceania and
  Europe it had closed or suspended over 74,000 WoW accounts for EULA violations, mostly bots — [Blizzard forums, "Actions Taken to Address Exploitative Gameplay"](https://us.forums.blizzard.com/en/wow/t/actions-taken-to-address-exploitative-gameplay/558339); [PC Gamer](https://www.pcgamer.com/blizzard-has-banned-over-74000-world-of-warcraft-classic-accounts)
- **The thread "AH prices after banwave"** (r/classicwow, Jun 19-20, 2020): one thread, about a dozen posters on different servers, with these figures — [r/classicwow hc0cn7](https://www.reddit.com/r/classicwow/comments/hc0cn7/)
  - Top comment: "Everything is the same except righteous orbs."
  - Righteous Orbs:
    - "went from 16-18g to 41"
    - "orbs are 200% inflated ... (were ~15g/ea at low). They are around 30-40g now"
    - bought "under 20g right after they announced the anti-botting actions and now they sell with 45-50g"
    - another server: "still only 20-30g", and "already on the way down again now"
  - Major Mana Potions:
    - "gone up 50% ... herod alliance"
    - "Grobbulus Alliance ... more like 75%"
    - "went from 15g to 49g (per 5) in a matter of 2 days on Blaumeux-H" (about 3.3x)
    - "nearly doubled in the past week"
  - "Almost everything went up by 20-50%. Orbs, mana potions, and thorium went up by 100%-150%. Also black lotus went up by 100g." This poster predicted prices would inflate into the AQ event and fall about a month after the War Effort ended.
  - "Bijous went from 1g per to 5g per almost overnight ... Dark Iron went from 4g to 8g (Semi normal flux)."
  - Golden Pearls bought at 40g, resold at 65g, Blaumeux-H.
  - "Dreamfoil is creeping up, slow but steady"; "Herbs have jumped up even more"; "Almost all of the mining materials went up on my server."
  - Noggenfogger-Horde: "No signifact change ... Dreamfoil, Cloths, Righteous orbs, Golden Pearls, Bijous, Mana potions ... all at same price", except Dream Dust at 55s.
- **Other ban waves:** a search of the November 5-12, 2019 window returned nothing. A forum
  claim that bots set the gap between US and EU prices is in events.md.

### Inferences
- **Who loses supply:** the items that moved were what bots farmed in instances (Righteous Orbs
  from Stratholme bot teams, Dark Iron, Major Mana Potions through their herbs, ZG Bijous) and
  open-world herbs and ore. One poster named "2 bot teams" still running Stratholme. Items
  players gather by hand barely moved.
- **The size:** a 1.5-3x rise on a bot-farmed item in the first 2 days after a large ban wave, with
  part of it given back within days, and wide differences between servers (from no change up to
  3x). Buying bot-farmed items cheaply when a ban wave is announced was one poster's profitable
  trade (orbs: under 20g to 45-50g).

### Gaps
- No series covering the weeks after June 2020 to show how long the rise lasted, beyond "already
  on the way down" the next day.
- No price reaction found for any other ban wave (2019, 2021, SoD 2024, Anniversary 2025).

## Season of Discovery (2024) and Anniversary realms (Nov 2024 to 2025): Black Lotus and cooldowns

### Takeaway
The best-documented vanilla-era supply intervention after 2020 is Black Lotus on Anniversary
realms. Two changes came in 2025: a Feb 13 spawn-rate hotfix, and from Apr 8, Black Lotus as an
occasional extra when gathering raid herbs.
- Before Feb 13: prices of 120g to 300-320g.
- Within days of the hotfix: about 90-100g, a fall of about 25-70% depending on the poster.
- By Mar 20, 2025: one poster quotes 349g, server not stated.

On SoD, which had its own boost to Black Lotus spawns, players cite 2-7g Black Lotus: about 1/50 of
Anniversary's price. No SoD Arcanite figure was found.

### Cited Findings
- **The Feb 13, 2025 hotfix:** the rate at which Black Lotus spawns was increased in all areas, for
  Classic Era, Anniversary and Hardcore. On SoD, the forum post said the impact should be
  negligible, as those realms already had a separate boost to Black Lotus spawns — [Blizzard forums, "Black Lotus Spawn Rate Increased - February 13"](https://us.forums.blizzard.com/en/wow/t/black-lotus-spawn-rate-increased-february-13/2059768); [Icy Veins](https://www.icy-veins.com/wow-classic/news/classic-hardcore-era-and-anniversary-realm-black-lotus-respawn-rate-increase)
- **Reactions on r/classicwow, Feb 13-15, 2025**
  - "black lotus prices used to 300-320g on my server and they got to 100" (Feb 13) — [r/classicwow 1iovqmo](https://www.reddit.com/r/classicwow/comments/1iovqmo/)
  - A seller who heard the news sold at once, "for 4g less per black lotus in trade chat" (Feb 14) — [r/classicwow 1ip7eoq](https://www.reddit.com/r/classicwow/comments/1ip7eoq/)
  - A commenter's explanation of the drop: speculators sold when news broke, and prices "will just bounce back" (Feb 15) — [r/classicwow 1ippvr3](https://www.reddit.com/r/classicwow/comments/1ippvr3/)
  - "Flasks were like 400-500g I remember back before that patch in 2020", meaning the May 2020 spawn change (Feb 13) — [1iovqmo](https://www.reddit.com/r/classicwow/comments/1iovqmo/)
  - "Black Lotus hit 7g on Living Flame EU last week" (Feb 15, 2025). Living Flame is an SoD realm — [r/classicwow 1inwq1f](https://www.reddit.com/r/classicwow/comments/1inwq1f/)
- **Blizzard forum, Feb 16-17, 2025**
  - The thread's starter: "Lotus prices are still 120g+".
  - Nightslayer Alliance: a weekly high of 183g 99s, a weekly low of 76g 75s, and a current price of 92g 12s 22c.
  - "they were 120g last week and now dropped to 90g".
  - "Prices on Nightslayer already dropped like 30g in just a few days."
  - Source for all four — [Blizzard forums, "Black Lotus hotfix hasnt changed anything"](https://us.forums.blizzard.com/en/wow/t/black-lotus-hotfix-hasnt-changed-anything/2060742)
- **Blizzard forum, Mar 20, 2025:** "Black Lotus are 349g" (server not stated). Replies point at
  SoD's "2g lotus" — [Blizzard forums, "Black Lotus Hotfix"](https://us.forums.blizzard.com/en/wow/t/black-lotus-hotfix/2080012)
- **The Apr 8, 2025 Anniversary change:** Black Lotus can occasionally be found when gathering
  Gromsblood, Golden Sansam, Dreamfoil, Mountain Silversage, Plaguebloom and Icecap at 300
  Herbalism, and picking one sometimes gives an extra. These details come from a search summary
  of secondary sites; the patch note itself was not fetched. No price after it was found — [Icy Veins weekly hotfix summary, Apr 7-14](https://www.icy-veins.com/wow/news/world-of-warcraft-retail-and-classic-weekly-hotfix-summary-april-7th-14th); [Warcraft Tavern](https://warcrafttavern.com/wow-classic/news/black-lotus-is-back-on-the-menu-in-wow-classic-era-anniversary-edition)
- **SoD phase 4 (level 60), Jul 11, 2024:** a commenter refers to "the Black Lotus fix" and to
  bot-controlled flasks at "800g each" before it. This is rhetoric, not a dated price — [r/classicwow 1e0dur9](https://www.reddit.com/r/classicwow/comments/1e0dur9/)
- **SoD Arcanite:** the only thing found is that the Jul 10, 2024 SoD hotfix thread links topics titled "Arcanite Bar Cost is Too High" and "Flasks no longer 3 per craft". The topics were not read — [Blizzard forums, SoD hotfixes Jul 10](https://us.forums.blizzard.com/en/wow/t/season-of-discovery-hotfixes-july-10/1788040/443)
- **Anniversary Arcanite:** a forum thread asks Blizzard to remove or lower the Arcanite transmute
  cooldown on Anniversary, so the cooldown was still in place when it was posted — [Blizzard forums](https://us.forums.blizzard.com/en/wow/t/somechanges-arcanite/2030383)

### Inferences
- **A supply hotfix on a hoarded item works like a ban-wave announcement in reverse:** the price
  falls on the news, as speculators sell, by more than the extra supply alone explains, and then
  partly recovers (if the 349g of March is the same market).
- **Spawn rules set Black Lotus's price level:** SoD at 2-7g against Anniversary at 90-350g. Black
  Lotus's price depends on the spawn rules Blizzard sets, which an AH trader cannot forecast from
  supply and demand. On WoW Forever, Black Lotus's spawn rules are the thing to check before
  holding any.

### Gaps
- No dated SoD phase-launch prices (Feb 8, Apr 4, Jul 11, 2024) for any item. Every r/classicwow
  query in those windows timed out except one Black Lotus query.
- The 2024 SoD Arcanite change and its price effect were not established.
- Anniversary launch (Nov 21, 2024) and its first months: the Nov 22-25 query timed out. No figures
  for Devilsaur, Arcanite or early raid materials.
- No Black Lotus price after the Apr 8, 2025 change.

## Weekday and raid-reset price patterns

### Takeaway
No archived Reddit comment found gives a measured weekday or reset-day pattern on a vanilla-era
realm. The queries ("reset day", "classic tuesday") all timed out or returned nothing.

### Cited Findings
- No figures. The only rhythm in this material is the ZG lockout: 3-day resets set when Bloodvine
  reached the AH — [r/classicwow g40zkz](https://www.reddit.com/r/classicwow/comments/g40zkz/)
  (21 picked over two days) — and events.md's note on ZG's 3-day reset.

### Inferences
- None from data.

### Gaps
- Weekday and reset-day effects were not measured anywhere reached. An offline source could
  answer this: the project's own archived scans, read with `tools/market.py`. That would be a
  measurement on WoW Forever itself rather than an anecdote from Classic.
