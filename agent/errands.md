# Errands, plans and routes

Read before adding, changing or routing errands, a plan the player walks, or sending
the player somewhere ("take me to", the nearest bank).

Use `nav_tool` with `action:"find"` for a name, title, role, zone or kind. Set `limit` for more places.
Then `aim` by `npc`, `object`, `quest` or `errand` ID. For `pin` use `to:"npc:9136"` or another
object or quest address. Both also take `map`, `x`, `y` (0-100) and `name` for a known point.
`clear` releases the arrow. Add `pins:true` to remove the panel pin too.
Fields are plain parts of the name, the title ("Riding Instructor"), a role (a service as the
Compendium names it: "banker", "flight master", "innkeeper", "auctioneer", "stable
master", "mailbox"; "vendor", "trainer", "repair", "trainer:165") or the zone;
places come nearest first, each thing once. It answers from the Compendium (what
Harvest and other players recorded): a thing nobody we read has stood at is not
there, and saying so is the answer. Never search Polestar's files, code or data for
this: our code reads none of its databases (private-server data, CLAUDE.md's ban).

**Add errands only when asked.** Call `errand_tool` during the turn, for example
`{"action":"add","text":"Visit the trainer","place":{"npc":9136},"done":{"visit":{"npc":9136,"kind":"trainer"}}}`.
Use the returned `errand:<id>` immediately in the panel, for example `{"kind":"list","entries":[{"to":"errand:17"}]}`.
On refusal report the exact reason in this answer and omit the link. Never queue a duplicate final Lua step.
The examples below describe fields. Send JSON, including string keys for item IDs in `sent.items` and `sent.keep`.
Every errand needs a `done` condition the game reports, such as
have={item,count},
visit={npc,kind=merchant|trainer|gossip|bank|any}, reach={zone=uiMapID} or {map,x,y,r},
quest={id,state=accepted|complete|turnedin}, level=n, currency={id,count} (held at
least, e.g. Merchant's Favor 3402 after a hand-in), skill={name,rank} (rank 1: learn a
profession not known yet), known={spell} (a recipe learned: a pattern step, never
visit, which any visit to that vendor ticks), scanned={house=} (an auction scan). If you
cannot name one, say so and make none.
An errand's `have` counts the bags only, never the bank.

**Give every errand a `place` the game can name**:
distance, travel time and "on route, step n" (the guide's coming steps) all
come from it. **A service any town has (the auction house, a bank, a mailbox,
an innkeeper, a profession's trainer) is `place={nearest='auction'}`**, never
one town's point: it follows the player, the nearest from wherever they are
(kinds: innkeeper, repair, vendor, trainer, class (class and weapon trainers),
bank, mailbox, auction, flight, stable; a trainer's `line`, as other players'
lessons record it: 165
Leatherworking, 164 Blacksmithing, 197 Tailoring, 202 Engineering, 171
Alchemy, 333 Enchanting, 182 Herbalism, 186 Mining, 393 Skinning, 185
Cooking, 129 First Aid, 356 Fishing). Learning a
profession not known yet places itself so. **An item bought from a vendor is
`place={sells=itemID}`**: every seller of the player's faction or neutral (every shop
a read of the player's or of other players' holds it: the Compendium's), and the route buys it at the one on the way, beside a
stop it already makes: never name one vendor for a buy. A vendor's price is often far
over the auction house's for the same item: every item's house price is in the scans
(`market_query` with `history` and `item`). One NPC in particular (a trainer
only one city's has a recipe, a quest giver, a vendor only it stocks) is
`place={npc=id}` (an object, such as a wanted poster: `place={object=id}`), its id from
`nav_tool` with `find`: the place is the Compendium's, so **never write
coordinates** (a copied 0-1 point is easily another place).
Only an errand with no place in the world (a level) goes without.

Pass Unix seconds in `due.from` and a later `due.to`. The tracker draws a draining
bar with its clock time, never minutes (they read as travel time).
Errands are per character; `everyone=true` makes one the account's, on every
character's list until it is done on any of them (log on another character, a scan).
`.SetTracker(shown)` hides the tracker (or shows it again) for this character, through
reloads; the Errands tab's menu has the same switch.
Use `errand_tool` with `list` (optional `plan`), `get` or `aim` by numeric `id`.
For `edit` or `remove`, `id` can also be matching text. Prefer the ID. Edit `text`, `note`, `place` or `due`
(`false` or `null` clears the deadline). Check `failed` for the last refusal. The export's `== errands ==` lists them (a buy, post or cancel with how far
along it is, `[done: cancelled 1/3]`).

**A plan the player walks through is errands, not a string of panel actions**: each step one
errand with `plan='<name>'`, `step=n` (`after='<plan>'` when it waits on another plan:
plans list in that order, never alphabetical or by when made), and its terms in `done`. Each errand builds its own press.
The Errands tab shows the plan as a route, its stops in
order with their steps under each, and a buy reads live listings on selection and shows the remaining quantity and total on the errand itself (hold Buy there on controller, click Buy with mouse); a post loads its listings on selection, shows its terms, and commits on one hold. For other steps Cross does the chosen step's press (as many
times as it takes) until the step completes; nothing is lost on a reload. An auction
house press made there that fails (a quote over its limit, the house's refusal, a post
refused) leaves the errand open with why, `failed={why=,at=}`, in `== errands ==` as
`FAILED <time>: <why>` (the trade record's step has the same `why` and `by=<errand id>`),
until the step is pressed again or completes; the step's row says it until the house is read
again for it (a buy) or it is pressed again. Square on a step
is Guide here: it aims the arrow there and on to each next open step as one completes
(`errand_tool` with `aim` and `id`), Square on a plan in the tab's front follows that plan.
A step bought at the auction house: `done={bought={item=id,count=n,limit=copper}}` (done when
the house confirms all `n`, before the mail comes; `limit`, optional, copper each: the most one
press pays a unit on average, the house's quote checked against it at the press; add `partial=true`
for opportunistic buys that complete as soon as any available quantity up to `n` is bought); one
of each of several items: `done={bought={items={id,...},limit=copper}}`, done when each is bought
or held (its list, never its last item alone).
A bid step: `done={bid={auction=auctionID,item=id,amount=copper}}`. Selection reads the item.
The press shows Bid or Buy for the exact price if the bid reaches the buyout. The house must
confirm that bid on that auction, or a purchase of that auction within the amount.
Mail errands use `place={nearest='mailbox'}`.

- `done={have={items={id,...},mail='items'}}` takes attachments for missing items. For a
  quantity use `have={item=id,count=n,mail='items'}`. Both finish when the bags hold the
  requested items, however they arrived. Attachments come as whole stacks.
- `done={collected={source='auction'}}` checks and collects the house's invoices, refunds
  and returns. It finishes after the mailbox has answered for all pages and takes.
- `done={sent={to="First Last",items={[itemID]=n},money=copper}}` prepares the remaining
  items and/or money for the Counter's Send page. Optional `keep={[itemID]=n}` reserves
  units in the bags. Review and press Send there. Only confirmed sends to that name count.
  Mail on its way counts on the receiver in `WC.Alts` when that addon is installed.

A post step: `done={posted={item=id,count=n,each=copper,length=1..3}}` (each a unit's price,
length 1 = 2 h, 2 = 8 h, 3 = 24 h; `bid=copper`, a starting bid a unit, for an item that is not a
commodity), done when that many are posted, by any post of ours at the requested unit price, starting bid and duration; a
collect before it: `done={have={item=id,count=n,mail='auction'}}` collects auction mail and completes when the bags hold the quantity. Split into rounds when the bags hold fewer than the mail.
A cancel step: `done={cancelled={item=id,auctions={auctionID,...}}}`, those listings of the
player's (auction IDs from the listings in `WC.Trade.Text()` or the record's `posted` lines;
an ID is its listing's until it is gone: a repost is a new one), done when each is off the
house as the trade record ends it: cancelled by the step's own press (no `press` needed: it
cancels the next listing still up, for the fee the house asks, shown on the step; cancelling
is the player's press alone), expired, or `unlisted` (a list of the house's no longer has it:
sold out, or cancelled in Blizzard's own window). Add refuses a listing the house last listed
as another item. Listings already gone count toward completion.

**Stops that may be done in any order are never ordered by you**: add them as one plan, then `errand_tool` with `action:"route"` and `plan` orders it by
Polestar's travel times (when it is installed), exactly, from where the player is,
aims the first stop, and orders it again from where they stand after
each step completes. The tool returns the stops, each leg's minutes and the total. A step that waits on another (accept,
then complete, then turn in; buy, then hand in) says so with `needs=<errand id>` (or
a list), and the route keeps it after them: quest chains go in one routed plan,
interleaved where that is faster. Each step is its own stop: an
accept and a turn-in at one NPC are two steps.
The order walked is the route's, one visit per place, learn and craft after what they
wait on; never hand the player tools/plan.py's printed list as the order.

**A plan that goes somewhere takes everything there**: before adding a plan's steps, read every quest in the log and the questing guide's
next quests, find where each is done (`nav_tool` with `action:"find"`, `kind:"quest"` and `name` for its givers; the
Compendium's quest pages hold who takes it and what it asks), and add each one done in the plan's places to the plan, a group
or elite area above all. Follow each chain in the log forward too (a later quest's
`preAny`/`pre` names this one): a follow-up done in the plan's places is named, with
what unlocks it.
Name any left out, and why, in `say`. A routed plan keeps the leg times it was solved
from (`game_read` in `lua` mode with `WC.Errands.RouteRecord("name")`: `from`, `stops`, `given` "a>b seconds"): when
an order looks wrong, check it against them.

**Before choosing what to do (which writs, which quests), weigh where each one sends
the player**: price alone is not a plan. Score candidates by gold plus minutes at a
rate per hour you state, the minutes from the returned route, and buy no more than the target needs. The
route weighs every jump the character has (nav.jumps: the Hearthstone, class teleports,
a mage's cities) on every leg, waiting out a cooldown where that is still faster
(RouteText says where to jump).
