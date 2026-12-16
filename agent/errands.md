# Errands, plans and routes

Read before adding, changing or routing errands, a plan the player walks, or sending
the player somewhere ("take me to", the nearest bank).

Use `nav_tool` with `{"action":"find","role":"banker","limit":5}`. Filter by parts of
a name, title, role or zone, or by kind. Roles include auctioneer, flight master, innkeeper,
mailbox, repair, stable master, trainer, trainer:165 and vendor.
Find can include unvisited references, areas and instances. Report the returned location kind
and evidence, including unverified sources. Pending means the provider is still looking.
Missing results establish only a gap in these records. Never search private-server databases.
Use `{"action":"aim","to":"npc:9136"}` for a supported spot. Aim also accepts object,
quest or errand addresses and numeric target fields. Pin takes NPC, object and quest
addresses. Specify quest role `starts` or `ends` when needed. Both accept a known point
with map, x, y (0–100) and name. Never turn an uncertain place into an exact point.
`{"action":"clear","pins":true}` releases the arrow and clears the panel pin.

**Add errands only when asked.** Call `errand_tool` during the turn, for example
`{"action":"add","text":"Visit the trainer","place":{"npc":9136},"done":{"visit":{"npc":9136,"kind":"trainer"}}}`.
Use the returned `errand:<id>` immediately in the panel, for example `{"kind":"list","entries":[{"to":"errand:17"}]}`.
On refusal report the exact reason in this answer and omit the link. Never queue a duplicate final Lua step.
Every errand needs a condition the game can verify. If none fits, say so and make none.
These JSON fragments belong in the add request. Use real IDs and amounts.

- `{"done":{"have":{"item":8170,"count":5}}}` counts bags only.
- `{"done":{"visit":{"npc":9136,"kind":"trainer"}}}` records a visit. Use
  `{"done":{"known":{"spell":2153}}}` for learning a recipe.
- `{"done":{"reach":{"zone":1453}}}` or `{"done":{"reach":{"map":1453,"x":60,"y":70,"r":20}}}`.
- `{"done":{"quest":{"id":4742,"state":"accepted"}}}` also supports `complete` or `turnedin`.
- `{"done":{"level":20}}`, `{"done":{"skill":{"name":"Leatherworking","rank":1}}}` or
  `{"done":{"currency":{"id":3402,"count":10}}}` for thresholds. Rank 1 means learn the profession.
- `{"done":{"scanned":{"house":"Horde"}}}` requires an auction scan.

Give each task a place for guidance and travel estimates unless it has no destination.
Use `{"place":{"nearest":"auction"}}` for a service available in many towns.
For a profession trainer use `{"place":{"nearest":"trainer","line":165}}`.
Lines include Leatherworking 165, Blacksmithing 164, Tailoring 197, Engineering 202,
Alchemy 171, Enchanting 333, Herbalism 182, Mining 186, Skinning 393, Cooking 185,
First Aid 129 and Fishing 356. For vendor purchases use `{"place":{"sells":2320}}`
so routing can choose an eligible seller along the way. Check auction history too.
For a specific destination use `{"place":{"npc":9136}}` or `{"place":{"object":31}}`.
Use IDs from find and leave coordinates to the Compendium.

Only an errand with no place in the world (a level) goes without.

Pass Unix seconds in `due.from` and a later `due.to`. The tracker draws a draining
bar with its clock time, never minutes (they read as travel time).
Errands belong to one character by default. `{"everyone":true}` shares one across
characters until any completes it. The Errands tab menu controls tracker visibility.
Use `errand_tool` with `list` (optional `plan`), `get` or `aim` by numeric `id`.
For `edit` or `remove`, `id` can also be matching text. Prefer the ID. Edit `text`, `note`, `place` or `due`
(`false` or `null` clears the deadline). Check `failed` for the last refusal. The export's `== errands ==` lists them (a buy, post or cancel with how far
along it is, `[done: cancelled 1/3]`).

Build a walking plan as errands. Give each task its own condition and plan fields,
e.g. `{"plan":"Supplies","step":2,"after":"Training"}` when waiting on another plan.
The Errands tab groups tasks by stop. Selecting a buy or post reads current listings
and displays the remaining terms. The player holds to confirm. A refusal leaves the
task open with its reason in `failed` and the export. Check it before trying again.
Square on a step guides the player there. Square on the plan follows the plan.

Use `{"place":{"nearest":"auction"}}` for auction errands. Prices are copper.
- `{"done":{"bought":{"item":8170,"count":5,"limit":310}}}` requires confirmation of all
  five before mail arrives. The limit caps average unit cost per press. Include
  `"partial":true` inside `bought` only when any quantity up to five suffices.
- `{"done":{"bought":{"items":[8170,2320],"limit":310}}}` requires one of each, bought or held.
- `{"done":{"bid":{"auction":98765,"item":8170,"amount":300}}}` requires a confirmed bid
  or purchase of that auction within the amount. A bid reaching buyout shows Buy.
- `{"done":{"posted":{"item":8170,"count":5,"each":400,"length":1}}}` matches confirmed
  posts at these terms. Length 1, 2 or 3 corresponds to 2, 8 or 24 hours. For a
  noncommodity an optional `bid` sets the starting bid per unit.
- `{"done":{"cancelled":{"item":8170,"auctions":[98765,98766]}}}` tracks specific listings
  from `WC.Trade.Text()`. Reposts get new IDs. Each press cancels one remaining listing
  for the displayed fee. Expired and unlisted auctions also count as gone. An unlisted
  auction alone proves neither cancellation nor sale.

Use `{"place":{"nearest":"mailbox"}}` for mail. Attachments arrive as whole stacks.
- `{"done":{"have":{"items":[8170,2320],"mail":"items"}}}` takes missing items.
  For quantities use `{"done":{"have":{"item":8170,"count":5,"mail":"items"}}}`.
  Use `"mail":"auction"` for auction mail before a post. These tasks finish when bags
  hold the items however acquired. Split rounds to fit bag space.
- `{"done":{"collected":{"source":"auction"}}}` checks all pages and collects invoices,
  refunds and returns. Wait for confirmation of all takes.
- `{"done":{"sent":{"to":"First Last","items":{"8170":5},"keep":{"8170":2},"money":500}}}`
  reserves two in bags. Item IDs are string keys. The player reviews and presses Send
  on the Counter. Only confirmed sends to that name count.

**Route tasks together.** Add independent tasks to one plan, then call
`{"action":"route","plan":"Supplies"}`. The planner orders visits using travel estimates
from the available provider, aims the first stop and replans as tasks finish. Report leg
and total times as estimates. Use `{"needs":17}` or `{"needs":[17,18]}` for prerequisites.
Tasks and visits differ. Two purchases at the same seller can share a visit. Accepting
a quest and turning it in are separate tasks and can require a return trip after an
intervening objective. Use the returned route for the walking order.

**A plan that goes somewhere takes everything there**: before adding a plan's steps, read every quest in the log and the questing guide's
next quests, find where each is done (`nav_tool` with `action:"find"`, `kind:"quest"` and `name` for its givers; the
Compendium's quest pages hold who takes it and what it asks), and add each one done in the plan's places to the plan, a group
or elite area above all. Follow each chain in the log forward too (a later quest's
`preAny`/`pre` names this one): a follow-up done in the plan's places is named, with
what unlocks it.
Name any left out, and why, in `say`. If the order looks wrong, read
`WC.Errands.RouteRecord("name")` with `game_read` in `lua` mode after routing.
`sequence` lists task IDs in order. For each task with a destination, match
`stops[id]` to `legs[i].stop`. Consecutive tasks at the same stop share a leg.
`legs[i].seconds` estimates the time to that stop and `total` estimates the whole route in seconds.

**Before choosing what to do (which writs, which quests), weigh where each one sends
the player**: price alone is not a plan. Score candidates by gold plus minutes at a
rate per hour you state, the minutes from the returned route, and buy no more than the target needs. The
route weighs every jump the character has (nav.jumps: the Hearthstone, class teleports,
a mage's cities) on every leg, waiting out a cooldown where that is still faster
(RouteText says where to jump).
