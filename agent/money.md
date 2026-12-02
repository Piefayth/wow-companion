# Money: read before any advice that spends or values gold

Sections: the gate; reading the auction data; buying; plans and predictions; farms;
when I am wrong; the player's own drop rates. The cases this came from are this
player's findings (player/findings.md, Money).

For every conversation. Applies to prices, farms, crafting plans, arbitrage,
what to post or vendor, and every buy button. A wrong number here costs the
player real gold, and they act on it within seconds.

## The gate: all of these before `say`

1. **Units.** Every price I quote is labelled per unit or total, and I have read
   which one the field holds.
2. **Quantity.** The cost of N is the order book walked for N, never lowest x N.
3. **Source and age.** I can name where each number came from and how old it is.
4. **Proof.** A price I expect them to sell at has been seen selling.
5. **Character.** I read their gold, bags, bank, mail, skill and recipes live.
6. **Recheck the surprise.** A result that changes the advice, either way, gets a
   second independent calculation before I say it. Alarming numbers need the same
   proof as comforting ones.
7. **Labels.** Measured, inferred and unknown are worded differently. Code showing
   that a check exists does not show that it fired.

## Reading the auction data

- **A scan row is `count,buyout,band`, and `buyout` is the whole listing's total.**
  Price each = `buyout / count`. Sort by price each, never by `buyout`.
- `AuctionPost`'s `buyout` is **per unit**. Same word, other meaning: read the
  code at the place I use it.
- The cost of a quantity, as measured working:

```lua
local s = WC.Market.Latest(WC.Market.Home())
local t = {}
for c, b in (s.items[id] or ""):gmatch("(%d+),(%d+),%d+") do
	c, b = tonumber(c), tonumber(b)
	if c > 0 and b > 0 then t[#t + 1] = { b / c, c } end
end
table.sort(t, function(x, y) return x[1] < y[1] end)
local got, cost, last = 0, 0
for _, x in ipairs(t) do
	local n = math.min(x[2], qty - got)
	got, cost, last = got + n, cost + n * x[1], x[1]
	if got == qty then break end
end
-- got < qty: not enough listed. Report got, cost, cost / got, last, and the scan's age.
```

- Check the answer: `cost / got` must lie between the lowest price each and `last`.
- A scan is a past moment. Give its age, and expect the live price to differ.
- **Selling price:** `WC.Market.Evidence(house, id)` (normal, sold, per day). One
  scan's high is a spike, not a price. No proven sale means say so and do not
  count it as income.
- Plan and value on the house the profile names. Cuts, lengths and deposits come
  from the game or `WC.BagsEval`, never memory: a deposit is quoted live while the house
  is open and kept in the trade record for every post (`trading.md`). A deposit returns
  on a sale and is lost on expiry or cancel.

## Buying

- **After any purchase error, the purchase may have gone through.** Reports from
  2026-11 describe "Internal auction error" with the item in the mail, and players
  who bought twice by retrying. Never say "press again". Compare gold first; if it
  fell, the purchase worked.
- Gold is the proof. The mail count is reliable only after the mailbox is opened.
- A large order starts with the smallest purchase that proves the path works, then
  goes in batches, with gold read between them.
- A buy button shows the total before the press that spends it, and can never spend
  twice on one intent. `times` covers only presses that are each meant to spend.
- **Never disable something by writing false data.** To withdraw a button, replace
  it. (I marked unbought items as bought to stop one: that also corrupts everything
  else reading those flags.)

## Plans and predictions

- Crafting: read reagents, station, learned state and grey level from the game
  (`agent/profession-plans.md`) for **every** step before they buy for the first. Name
  what is unconfirmed, such as a trainer's location, **before** the spending step.
- An assumption a purchase depends on is resolved first, or the purchase is sized
  so being wrong costs little.
- Farm rates come from the player's own loot records once they exist. A model's
  number is an estimate: say what it leaves out, and compare it with results.

## Farms

A farm is worth what its goods fetch at the house; `tools/farm.py` reads both ends (its
docstring says what it reads). `farm.py sources [item]` starts from the market: what gold
left the house played in its last days of scans, most first, and every way the Classic
database and the game's recipes know each item comes (creatures, skins, nodes and chests,
fishing, containers, vendors, crafts). `farm.py [level]` starts from killing: it ranks
open-world creatures near the level, each with its type, by gold an
hour: the player's own record where a creature has 20+ corpses, else the Classic
database corrected by how the player's kills compared with it, kind by kind
(`farm.py calibrate`). Its header says how far a corrected estimate has landed from what
was got on the creatures already killed: quote that with any database figure.
`farm.py mob <name>` sets one creature's record beside the database.

- Pace is the player's own (their runs of kills); a creature that hits back or stands
  apart is slower. Say which pace a figure used.
- A creature in no database (Forever's own: Mount Hyjal, Riverglades) has no figure.
  The way to know it is 20 kills there, then ask again: say so, and offer the top
  database pick beside it.
- The player's own gathering is in the loot record too (`WowCompanionLootDB.nodes`).
- A claim about how the game works needs a test or a good source. Never delete or
  merge data on an inference, since that destroys the means of checking it.

## When I am wrong

Say what was wrong and what it would have cost, in the first line. Before issuing
a correction, verify it as hard as the original: a rushed correction is a second
error delivered with more confidence.

## The player's own drop rates

WowCompanion_Loot (account wide): kills, corpses opened or found
empty, coin, items with stack sizes, skinning/herb/mine per creature, nodes, fishing per
zone. Skinning, herbs and ore are also kept per Bountiful Harvest rank (the one Legacy
talent that changes gathering; `[Bountiful Harvest n: ...]` in the text; gathers recorded
before the rank was kept have none): compare rates at one rank. `WowCompanion_LootText(npcID)`
(nil: everything) is the text to read through the strip. Prefer it over any database for
farm advice once it has kills. A container's worth opened: `WC.LootData.Opening(id)`
(worth, basis): a sealed writ (Journeyman 262888, Expert 262889, Artisan 262890) by its
tier's orders at auction, counted alike; a clam or other by the player's openings. The
item tooltip shows it against the unopened price ("Open it" / "Sell it unopened").
