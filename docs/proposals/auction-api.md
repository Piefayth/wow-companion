# Blizzard's auction data for Forever, hourly, with auction IDs

Found 2026-12-01, through Goonberg Terminal's data tool (github.com/gusnino123/goonberg,
`tools/prices.py`); measured the same day with the player's own API client.

## What it is

Blizzard's Game Data API serves every Forever auction house, outside the game:

    POST https://oauth.battle.net/token          grant_type=client_credentials, Basic client_id:secret
    GET  https://us.api.blizzard.com/data/wow/ruleset/{ruleset}/auctions/{house}
    GET  .../auctions/{house}/commodities
         ?namespace=dynamic-forever-us&locale=en_US

Houses (Goonberg's table; the same ids in every region): Normal 111 Alliance, 114 Horde,
117 Neutral (Blackwater); PvP 110/113/116; Roleplay 119/120/121; Roleplay PvP 123/124/125.
Ruleset ids: PvP 1, Normal 2, Roleplay 3, Roleplay PvP 15. The player's house (scans named
"US ... PvE Horde") is ruleset 2, house 114.

The client's id and secret are in `%LOCALAPPDATA%\wow-companion\blizzard.toml` on the
player's PC (`client_id = "..."`, `client_secret = "..."`), never in the repo.

## What one snapshot held (Horde 114, 2026-12-01 ~17:00)

- 180,157 auctions of items (gear, recipes...) and 114,308 of commodities: 7,101 items,
  2,832,714 units.
- **The same house as our scans:** the 16:49 replicate scan had 7,086 items and 2,771,384
  units; 7,029 items in both, 5,381 of them within 30% of each other's units.
- Every auction: `id` (the auction's own number), `item.id`, `quantity`, `time_left`
  (SHORT, MEDIUM, LONG, VERY_LONG: the same four bands as the game's), and `buyout` (items;
  `bid` on 940) or `unit_price` (commodities).
- Gear carries `item.bonus_lists` (50,644 auctions), the version our scans now record from
  the link (Market.lua's `versions`), plus `context` and `modifiers`.
- No seller, no buyer, no time posted. No `Last-Modified` header was sent.

## Why it matters

Our scans have no auction IDs and are hours apart, so a listing gone between two scans
counts as sold only if its band says it could not have lapsed: a pair over 12 h apart
proves nothing (the replay agents learned that blind spot as if it were the market).

With IDs an hour apart: an auction LONG (2-12 h left), VERY_LONG or MEDIUM (30 min-2 h,
for a gap under 30 min) in one snapshot and gone in the next did not expire: it was bought
or cancelled. Every hour, every house, both factions and the neutral one, with or without
the player at the game.

What it still cannot tell:
- **A buy from a cancel.** No seller field. A cancel that is reposted shows as a new ID of
  the same item and size at once; one not reposted looks like a sale.
- **Who bought, or at what moment** within the hour.
- **Expiries in the SHORT band** (under 30 min) across an hour: those stay unknown, as now.

## Blizzard's terms (Developer API Terms of Use, last updated 2019-10-01)

- **30 days:** "You must implement a maximum 30-day TTL (time-to-live) policy for all Data
  obtained through our APIs ... You will retain data pulled from Blizzard Developer APIs
  for no longer than 30 days." (§2.18)
- **Derived data is not settled by the terms.** §2.8 forbids selling or transferring
  "any Data (including anonymous, aggregate or derived data)" to ad networks or data
  brokers; §9 grants no rights in "the Data nor any derivatives of them". Nothing says
  a sales count or price history computed from it is ours to keep past 30 days. Read
  strictly, it is Blizzard's Data and under the 30-day limit too.
- **Using it:** through a registered application; distributed to end users "for their
  personal use"; never sold, never charged for (no premium version, no paid services
  around it); Blizzard named as the source; 36,000 calls an hour; "not distribute Data
  outside of your authorized Applications". Blizzard may change or revoke it at any time.
- **What stays ours forever:** our own replicate scans, read in the game by our addon:
  the terms cover the web API, not what the client shows the player. The two archives
  are kept apart so this line stays clear.

## The design

1. **Fetch.** The companion asks for the three houses of the player's ruleset each hour
   while it runs (6 calls an hour of 36,000), with the token renewed as it expires. The
   PC off means no snapshot; an always-on fetcher (Goonberg runs a GitHub cron) is a
   separate decision, since it would hold the secret somewhere other than this PC.
2. **Keep raw for 30 days.** Each snapshot under `%LOCALAPPDATA%\wow-companion\api\<house>\`,
   deleted at 30 days by the same code that writes them.
3. **Derive per pair of snapshots, kept 30 days as well:** each auction gone early (its
   band could not have run out), by item and version, units and price; each auction new;
   reposts (gone and a new ID of the same item, size and price within the pair) marked.
4. **Read it where it is truer.** `market.py`'s buyers and the paper fund's settle use the
   ID-proven departures for any pair the snapshots cover, and the band rule on our scans
   only where they do not; both counts are kept, as now, and say which source they used.
5. **Never past 30 days, never shared** until the player decides otherwise: a site or
   other players reaching this data is distribution under the terms above.

## Built (2026-12-01)

Steps 1-3 and an item tooltip: `tools/auctions.py` (fetch, derive, `sold`, `status`,
`tick`), run by the companion every 5 minutes (`src/auctions.rs`), each house fetched
when 15 minutes old; `tools/test_auctions.py`; Market's `Tips.lua` reads the generated
`Sales.lua` (units gone early and not relisted over a day, per house, their median
price). Snapshots kept 48 h, departures and fetch logs 30 days. Step 4 (market.py's
buyers and the paper fund reading these) is not built.

**Cadence, first measure:** Horde fetched every 5 minutes from 18:28: its content
changed once, between 19:04 and 19:09 (the next change expected an hour on). A snapshot
compressed is about 1.5 MB.

## Open

- Whether Blizzard refreshes each house hourly, and at what minute: one change seen so
  far (above); `auctions.py status` lists the minutes between new content as they come.
- Whether `bonus_lists` matches the bonus IDs our scans read from links, item for item.
- Whether the commodity endpoint's `unit_price` is the same price our scans' buyouts show.
