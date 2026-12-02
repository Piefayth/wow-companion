# Errands, plans and routes

Read before adding, changing or routing errands, a plan the player walks, or sending
the player somewhere ("take me to", the nearest bank).

**A place by name, title or role is one call** ("take me to the riding trainer",
the bank, a weapon master, where a quest starts): `WC.Use('nav').find{ name=,
title=, role=, zone=, kind='npc'|'object'|'quest' }` in a `lua` step read back
through the strip, then `aim` the one meant, in the same answer. Fields are plain
parts of the name, the title ("Riding Instructor"), a role ("banker",
"trainer:165") or the zone; places come nearest first, each NPC once. Never
search Polestar's files or code for this.

Errands, the player's to-do list (addon/WowCompanion_Errands; shown as a tracker under
the board and the Errands tab): only when they ask. `WC.Errands.Add{ text=, note=,
place={npc=id}, item=, done={...} }` returns id or nil and why; it refuses an
errand without a `done` condition the game reports: have={item,count},
visit={npc,kind=merchant|trainer|gossip|bank|any}, reach={zone=uiMapID} or {map,x,y,r},
quest={id,state=accepted|complete|turnedin}, level=n, currency={id,count} (held at
least, e.g. Merchant's Favor 3402 after a hand-in), skill={name,rank} (rank 1: learn a
profession not known yet), known={spell} (a recipe learned: a pattern step, never
visit, which any visit to that vendor ticks), scanned={house=} (an auction scan). If you
cannot name one, say so and make none. Print the why when refused.
An errand's `have` counts the bags only, never the bank.

**Give every errand a `place` the game can name** (the player, 2026-11-13):
distance, travel time and "on route, step n" (the guide's coming steps) all
come from it. **A service any town has (the auction house, a bank, a mailbox,
an innkeeper, a profession's trainer) is `place={nearest='auction'}`**, never
one town's point: it follows the player, the nearest from wherever they are
(kinds: innkeeper, repair, vendor, food, reagents, trainer, class, weapon,
bank, mailbox, auction, flight, stable; a trainer's `line`: 165
Leatherworking, 164 Blacksmithing, 197 Tailoring, 202 Engineering, 171
Alchemy, 333 Enchanting, 182 Herbalism, 186 Mining, 393 Skinning, 185
Cooking, 129 First Aid, 356 Fishing) (the player, 2026-11-25). Learning a
profession not known yet places itself so. **An item bought from a vendor is
`place={sells=itemID}`**: every seller of the player's faction or neutral (the
Codex and every vendor the player opened, from Harvest's records), and the route buys it at the one on the way, beside a
stop it already makes (2026-11-29: Thunder Bluff for thread the basket beside
Pawani sold; never name one vendor for a buy). A vendor's price is often far over the
auction house's for the same item (Camp Tent: 50s at a vendor, 2s 30c to 3s 37c each on
Horde's house, 2026-12-01, where an errand sent the player to the vendor unchecked): every
item's house price is in the scans (`python -I tools/market.py history <id>`). One NPC in particular (a trainer
only one city's has a recipe, a quest giver, a vendor only it stocks) is
`place={npc=id}` (an object, such as a wanted poster: `place={object=id}`), its id from
`Polestar.Codex` or `nav.find`: the place is read from the game data, so **never write
coordinates** (a copied 0-1 point put the Crossroads 20 minutes away, 2026-11-26).
Only an errand with no place in the world (a level) goes without.

A deadline is `due={from=time(),to=time()}`: the tracker draws it as a draining
bar with its clock time, never minutes (they read as travel time).
Errands are per character; `everyone=true` makes one the account's, on every
character's list until it is done on any of them (log on another character, a scan).
`.SetTracker(shown)` hides the tracker (or shows it again) for this character, through
reloads; the Errands tab's menu has the same switch.
`.Remove(idOrText)`, `.Edit(idOrText, {text,note,place,due})` (due=false clears),
`.List()`; the export's `== errands ==` lists them.

**A plan the player walks through is errands, not a string of offers**: each step one
errand with `plan='<name>'`, `step=n` (`after='<plan>'` when it waits on another plan:
plans list in that order, never alphabetical or by when made), and, where the step is a
press, `press={label=, macro=}`. The Errands tab shows the plan in order, and Square there
does the chosen step's press (as many times as it takes) until the step completes;
nothing is lost on a reload. Square on a step with no press (the menu's Follow plan
otherwise) aims the arrow there and on to each next open step as one completes
(`WC.Errands.Aim(e)`).
A step bought at the auction house: `done={bought={item=id,count=n}}` (done when the
house confirms it, before the mail comes), `press={label='Buy 20 Heavy Leather',
macro='/run WCAHBuy(4234, 20)'}`; a `WCAHBuyEach` list step:
`done={bought={items={id,...}}}`, done when each is bought or held (its list, never its
last item alone); carrying a list out of the mail: `done={have={items={id,...}}}` (each in
the bags) with `press={label='Take mail', macro='/run WCMailTake(<errand id>)'}`
(MailTake.lua: at an open mailbox, one of each not carried, nothing else).
Pins go through `WC.Use('pins').set(layer, points)`.

**Stops that may be done in any order are never ordered by you** (the writ turn-ins,
2026-11-25: a guessed order sent the player through Booty Bay without its turn-in):
add them as one plan, then `WC.Errands.Route(plan)` (Route.lua) orders it by
Polestar's travel times, exactly, from where the player is to the questing guide's
next place, aims the first stop, and orders it again from where they stand after
each step completes; `WC.Errands.RouteText(plan)` (read through the strip) is each
leg's minutes and the total, to tell them. A step that waits on another (accept,
then complete, then turn in; buy, then hand in) says so with `needs=<errand id>` (or
a list), and the route keeps it after them: quest chains go in one routed plan,
interleaved where that is faster (2026-11-26). Each step is its own stop: an
accept and a turn-in at one NPC are two steps.
The order walked is the route's, one visit per place, learn and craft after what they
wait on; never hand the player tools/plan.py's printed list as the order (crates handed
in before the buying was done, back to the auction house twice, 2026-11-29).
`python tools/test_plan_route.py` runs that day's plan through plan.py and Route.lua:
each place once, each step only after what it truly needs; run it after changing either.

**A plan that goes somewhere takes everything there** (2026-11-26: a gear plan sent the
player through Jintha'Alor's elites in a group and left the area's other quests out):
before adding a plan's steps, read every quest in the log and the questing guide's
next quests, find where each is done (`Polestar.Codex.Quest(id)`, its NPCs' and
objects' spawns), and add each one done in the plan's places to the plan, a group
or elite area above all. Follow each chain in the log forward too (a later quest's
`preAny`/`pre` names this one): a follow-up done in the plan's places is named, with
what unlocks it (2026-11-27: The Ancient Egg's egg sits by the Shackle Key, behind
Screecher Spirits' hand-in and Zul'Farrak's tablets, and the party had it).
Name any left out, and why, in `say`. A routed plan keeps the leg times it was solved
from (`WC.Errands.Store().routes[plan]`: `from`, `stops`, `given` "a>b seconds"): when
an order looks wrong, check it against them.

**Before choosing what to do (which writs, which quests), weigh where each one sends
the player**: price alone is not a plan. Score candidates by gold plus minutes at a
rate per hour you state, the minutes from `WC.Errands.Route` over them and the guide's
next places, and buy no more than the target needs (the writ audit, 2026-11-25). The
route weighs every jump the character has (nav.jumps: the Hearthstone, class teleports,
a mage's cities) on every leg, waiting out a cooldown where that is still faster
(RouteText says where to jump).
