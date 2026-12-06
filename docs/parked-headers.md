# Parked: header facts for files other agents were editing

CLAUDE.md was cut to rules and an index on 2026-12-05 (player/research/code-review-structure-2026-12-05.md,
item 1): each part's facts moved into its entry file's header. These files were being edited by other
agents that day, so their facts could not be moved: below is CLAUDE.md's text about them, verbatim. The
next change to each file moves what its header lacks into it and deletes that part here; this file is
deleted when it is empty. Where the code says otherwise, the code is right.

- `addon/WowCompanion/Style.lua`
- `addon/WowCompanion_Market/*`, `addon/WowCompanion_Bags/*` (the Auction tab)
- `addon/Harvest_Checklist/BookTab.lua`, `addon/Harvest_Checklist/Places.lua`

## Style.lua

    `Style.lua` (Blizzard look, glyphs, the vine dividers `WC.Style.Vine`/`VineLine`; the tool pages' three sizes of words, `Style.FONT` (title, row, caption: nothing smaller); `List`, each run of rows in its container (`Container`: the lighter stone in a one-pixel bronze frame), the chosen one lit (`Lamp`: Blizzard's selection light in our bronze, never paint; its name gold), a field to type in sunk in a pixel line (`Field`), every icon through `Icon` (a picture cropped of its baked bevel, in a pixel line at a row's size and the bark rim from 32 up; a glyph whole; one set never both, `IconKind`), an entry's `label` over a run of them (small gold capitals on a thin vine, the rows under it set in); **a list of any length is whole**: `list:Lay` lays its entries as numbers (each height from its words on a probe, kept on the entry), what the view reaches at once and the rest a slice a frame after, and frames are made only for the rows within a view of the view (`list:View`, a pool; `list.painted`, `list:RowOf`), as the Compendium's `UI.slots` does; `list:Pick(keys, key)`, **one cursor**: a chosen row that leaves gives the choice to the row now at its position, which is lit, the only row lit; the page is one stop for Blizzard's pointer, so the lit row is the only cursor and cross only ever presses it (the Auction critique, 2026-12-04: a cancel then a cross cancelled another auction; `tools/test_auction_counter.py`); every page's parts, which a page builds from rather than copies: the palette, `Stone`, `Well`, `Spine`, `Heading`, `Chips`, `Button`. **Every stop in a list is one of the list's things, and a press never changes the list in place** (the player, 2026-12-04: "forcing it into the existing list box because it's a list"; player/research/grouped-lists-review-2026-12-04.md): a group is never a row, no heading the cursor lands on, nothing that opens or closes. Ask what the group is to the player: a set they pick one of is a level (cross in, circle back: the Compendium's stack of places, Nav.lua) or, few and fixed, a view (`Style.Chips`, a list's filter strip, left and right); a property of rows they read through is their order and a label between runs (an entry's `label`, never a stop); a part of one thing is a section of its page (a Compendium thing's sections). A tree only where the game's own screen for that data is one, built as Blizzard's is. A new shape is a new part in Style.lua first, agreed, never an improvisation inside a tab (the Loot tab's folds spread to the Compendium by citation); `tools/test_checklist_window.py` presses every row of the Compendium's lists and fails a press that changes the rows under the same head),

## Market and Bags (the Extras bullet)

  - Extras, standalone (need Core only): `WowCompanion_Bags` (needs Market:
    `BagsEvaluate.lua` a verdict per item, given as Simple Controller: Bags' sections when it is loaded,
    `BagSwap.lua`, `MakeRoom.lua`, `AuctionPost.lua` which of the bags to post (posted through
    `WC.Trade`), `AuctionLength.lua`; the Auction tab, rebuilt from its design without adapting the old page (player/research/window-information-design-2026-12-04.md section 3, ah-browse-buy-design-2026-12-04.md; the player, 2026-12-04: designers and builders who start from the old code polish its shapes; the old tab deleted): `AuctionCounter.lua` the Counter (its doors in a visit's order under AT THE HOUSE and AT THE MAILBOX: Scan, Selling, Yours, Buying, Collect, each with the count that says whether it needs opening; beside them what is behind the door under the cursor), Selling (cross posts the row, the one post path `WCAuctionPost`; left and right move its price along the other sellers, `AuctionBuy.AskPlaces`; square holds a row back, a held row's cross only puts it back, `WC.AuctionMark`; beside the rows the chart with the price through it, the ladder, how many are ahead and how long they take, the deposit and what the post pays; every unbound item the house takes is a row, one the reads have no price for under NO PRICE; a kind's Sell page, triangle on its row and cross on an unpriced one, is the post's own values each a row: the price stepped along the sellers, or, pressed, set coin by coin in its money field (`Style.MoneyField`: gold, silver and copper side by side in the row, the d-pad the row's own until circle, `tool:Edit` and a row's `edit`: left and right the coin, up and down one fewer or more, cross types its number; never a way of writing a price, never three rows for one value), how many (`WC.AuctionUnits`), how long (`WC.AuctionLasts`), then the post; a post's states are the row's own words, never chat, its press a quiet one (`WC.Trade.Posting`, `Posted`, `PostRefusal`): Reading while the house's listings of the cursor's row are asked, Posting, Waiting, House warns with cross posting anyway, House busy), Yours (cancel, held, never a tap: a press's `hold` on the tool page, the hold button `WCToolHold<tab>` acting on the release, the legend's glyph Blizzard's press-and-hold ring filling meanwhile, `Style.Legend`'s Hold; with the mouse the button held on the row; its cost said first), Collect (the mailbox's own while it is open, `WC.Trade.Waiting`); `AuctionBuying.lua` Buying (find from what was read: its first row a field, cross focusing a box over it, the words' matches under it on the same page, circle clearing them; matched among the catalogue's names, each asked of the game once as the read's catalogue is built and filled in as it arrives (a name asked per letter matched only what the client had cached: a different subset each time, 2026-12-05), a slice a frame, every match, under its kind of match along the most-sold order (never sorted), narrowing from the last matches as letters are added; the box living while its row is on screen; offered by the fund, wanted (errands that are purchases), recent, shelves (levels: Blizzard's item classes, a class's kinds, what is worn by slot; a level with one group passed over; a shelf's items with five views, `Style.Chips`: Usable (`C_PlayerInfo.CanUseItem`, its class's proficiency, and no more than this level), My level (exactly this level), Cheapest, Most sold, Name; gear opens on Usable), under usual, most sold, every list whole (no cut: `Style.List` makes frames only for what is in view); a catalogue of the read built a slice a frame, its orders (name, most sold, cheapest, under usual) sorted a slice a frame (`AuctionBuy.Sorting`) and again as names arrive, each list a walk down one made a slice a frame, one row an item shared by every list; buy from what is live, on a buy panel the pad and the mouse use alike (the ladder as rows, a unit a press, was a controller-only trick, the player, 2026-12-05): a commodity's stops are Quantity (a number in a field cell, `Style.NumberField`: left and right one fewer or more, cross or a click types it) and Buy with its sum; the ladder is information beside them, the rungs that many reach lit; one press buys (`WCAHPrice` with the sum shown, `PurchaseModel`'s expect: a quote within it is bought by that press, a dearer one held, the row's sum the house's with its seconds, the next press buying at it); an item that is not a commodity is its actual listings, each a row with what is its own (its version, time left; beside it how many alike, its seller when the house gives one, gear against what is worn), one press on the one chosen (`WCAHBuyListing`); few words: short of gold is the Buy row dim, a purchase's answer that row's own for a moment, every refusal of the house in words; a look asks the house for more rows a few batches deep (`look.full`) and is dropped when a purchase, post or cancel of ours changed it (`WC.Trade.Stale`), so the page asks again; away from the house read only); its rules `AuctionBuy.lua` (pure); every place on Core's tool page (`ToolPage.lua`, below) (`python -I tools/test_auction_counter.py` walks the design's jobs); `AuctionHouse.lua`: **at an auctioneer the tab is the auction house** (the player, 2026-12-05; player/research/auction-replacement-plan-2026-12-05.md, section 7 its live trials): Blizzard's window cannot be closed or kept from opening (its OnHide closes the house), so it stays shown for the visit, unseen, and ours stands in: a frame after `AUCTION_HOUSE_SHOW`, out of a fight, the Companion window opens on the Auction tab at its Counter and takes the controller; theirs unseen by an alpha animation of ours and out of the controller's cycle by the manager's own FrameHidden (`WC.OutOfCycle`: `WC.FrameHidden` acts only on a hidden frame), both asked at every opening; ours on their corner by two attributes of our own panel (`xoffset`, `width`: beside their double-wide frame the panel manager lays ours past it, and closes theirs, and so the house, when ours does not fit) and at least their size (the window's `AtLeast`), so it lies over their whole rectangle and takes the mouse's clicks; ours closing closes the house (`C_AuctionHouse.CloseAuctionHouse`), the house closing closes ours when it opened it; in a fight Blizzard's window shows and ours stands in when the fight ends (`python -I tools/test_auction_house.py`); a bag item used at the house (Blizzard's click code hands it to their Sell tab, whose slot locks it) is unlocked again by the game's own call and Selling opens on its row: their slot is read, never set,
    `WowCompanion_Pins` (minimap and map pins; the builtin pins and nav),
    `WowCompanion_Market` (`Market.lua` every replicate scan and the price
    history, `WC.Market`; a scan is the player's press, Scan on the Auction tab's Counter
    (`WCMarketScan`, `WC.Market.Scan`: one in 15 minutes across the account, the server's; Market
    reads only the scans it asks for, never a hook on the game's API); `Price.lua` the one price
    source of ours, the `price` capability from the house's newest read (the game's scans and
    Blizzard's hourly data), held by `python -I tools/test_market_price.py`; `Trade.lua` trading: the one buy, post, cancel
    and mail collect, each in the trade record, `WC.Trade`; docs/proposals/ah-trading.md;
    `PostModel.lua` the one post path (`WCAHPost`, a press, its one way in: Blizzard's sell-frame
    checks, sent once and outstanding until the house answers or closes, every step recorded),
    pure, tested by `python tools/test_post.py`;
    `PurchaseModel.lua` the one purchase path, its twin (one purchase open, forward only: asking or looking,
    priced, sent, ended; a press never sent twice nor past the gold; a held quote let go at circle, the page
    left or its time out, cancelled at the house; every step a `buy` record), pure, tested by
    `python -I tools/test_purchase.py`; `MailModel.lua` what the mail holds of the house's (the mailbox's own
    while it is open, else the record's as of its last opening; `WC.Trade.Waiting`), tested by
    `python -I tools/test_mail.py`;
    `Ledger.lua` the fund's positions from that record (a plan per position, its revisions,
    what happened; the fund's buys must fit an open plan, no exit is ever refused), pure,
    tested by `python tools/test_ledger.py`; `Stats.lua` (tests on sales, `python tools/test_stats.py`); its prices are read
    on the Compendium's item pages (Price: now, usual, leaving a day; History, the Chart level) and its Market list
    (Yours, Most sold, Under and Over usual, All), drawn by Core's `Chart.lua` (`WC.Chart`, `python -I tools/test_chart.py`);
    `AuctionSearch.lua` the player's last search, `WCAHResults`).

## Places.lua, the Compendium tab (BookTab.lua), and what they draw

    the Compendium reads a thing seen only while one was on, and looked for while none was (a trusted point walked
    within `Grid.REACH` of where it was seen, or its shop read whole: Places' `T.When`; a week's Call to Arms on
    through every record makes nothing its), as that holiday's: "during Children's Week", the guide
    never sent there while it is off), `Skills` (each profession's rank as it changes),

    journal's lines read back as the records `Harvest.On` hands over (one path for both, `C.OnRecord`); `Places.lua`
    (pure: where a creature stands from Harvest's records alone, each bounding its distance from where the player stood,
    `T.Add`: a nameplate within the plates' reach, the interaction distances and spell ranges as read (`T.NEAR`, `T.RANGE`,
    measured, player/research/plate-triangulation-results.md), a window within its reach (`T.WINDOW`); a life is one GUID;
    a plate missing where the player walked rules nothing out (measured on the plate probe's runs: a creature standing
    within 25.6 yd of the player had none 13% of the time in Orgrimmar, 53% in Booty Bay, and nothing in the records
    tells those apart; `tools/sim_places.py` showed the absence cut and the occupancy carve built on it cutting true
    places, 2026-12-04); a life its own edge read moving (Harvest's speed above 0, schema 21) is never one place; a nameplate's readings (unit lines, edges) place a creature only under trusted
    plate settings (every plate kind, offscreen ones on, schema 13 on: older readings were blown away, the player,
    2026-12-04), and only undisturbed (out of a fight, off the player's threat list, untagged by others: a pulled
    creature is seen where it was dragged, "the undisturbed state has much higher confidence", the player, 2026-12-04;
    a target alone is no disturbance, idle town creatures have one; schema 19 on, older readings place nothing; a
    stretch it was seen disturbed on counts no look of it), a plate's sighting being its life's "in" edge, never a
    place of its own, and a target, mouse or soft sighting going on the life its unit line names (schema 20); which places were written in
    whole thousandths (before schema 14, widened by their rounding) is their session's schema;
    `T.Places`: a spot (no wider than `T.SPOT`; the spots of one ID that overlap one) or an area; a life whose bounds share
    no point or whose edges read it moving moved, with how many were seen at once, and where it may be is `T.Tiers`' (the
    second consultant's model, approved by the player 2026-12-05, which replaced the union of its moments' rings: the
    orphan's 3,850 squares became 475), made only for the creature shown (BookTab's `UI.tiersFor`, in the heat map's
    slice; made in every solve they starved the places reader in a city; the real journal's orphan about 1 s of work,
    4.2 s at the slice, Kolark's 0.3 s): each record's sighting placed where the other records of its stretch allow, given
    how far it walks between them (the fastest speed its edges read, else `T.WALK` 2.5 yd/s, approved), and the corridors
    between sightings in a row; each square ranked by (there + 1) / (looks + `T.EMPTY` 10), its moving lives' occupancy,
    against the best of its sighting or corridor: **Sure** at a third of it or more (approved; a corridor's only with
    `G.REACH` of slack or less), **Weakly** at a tenth (approved; a square never looked at always passes it); a sighting or
    corridor wider than one plate's circle (508 squares) places nothing; each tier keeps only ground one can walk (`T.Floor`,
    the walking maps through `C.Ground`; a tile they cannot tell is ground, as with no walking maps: called none, it cut all of Kolark's) and no fragment of 3 squares or fewer (the narrowest band a reading gives, an
    interaction ring's 4.2 yd: a disc of it is 3.5 squares). Each record's bounds are kept as one event a
    record beside the life's bounds (`bound`'s events), which it reads. Measured: the simulator's orphans 99.9% of their
    true seconds at 5.5 times their ground, Kolark's held-out shadow walk 96.6% where looked (scratchpad agy/report.md);
    `tools/test_sim_places.py` holds standing creatures whole and says the tiers' recall; never a database's spawn: its spawns are claims about
    a world that changes by season, quest state and phase, the player, 2026-12-03), `Creatures.lua` (the facts folded,
    `C.Facts`, and what the game calls a creature, `C.NpcName`, `C.NpcTitle`: its tooltip's lines), `Book.lua` (pure, the
    entries the Compendium lists), `Find.lua` (the search's index), `MapArt.lua` (a map's
    art and explored overlays on a frame of ours, shaded under the pins; `LOOK` the maps' one palette, held to floors by
    the window test). **The Compendium tab** (`BookTab.lua`; the player, 2026-12-04: the endgame is an in-game
    Wowhead that discovers by itself and guides to its gaps; its navigation designed without reading this code,
    player/research/compendium-navigation-design-2026-12-04.md, the player: "go ahead w the design as long as we can
    revert if big miss": the tag `pre-compendium-nav` is the state before it): what Harvest saw and what the game says
    of a thing, nothing of a database. **Places one at a time, a stack** (Core's `Nav.lua`, `WC.Nav`, pure, `python -I tools/test_nav.py`):
    Home at the bottom, cross on a row pushes the place it names, circle pops one, nothing else changes depth; a place
    already on the stack pops back to it; the trail along the top is the stack's names (the middle folded into "N
    more", never an ellipsis), circle's word in the foot names the place behind ("Close" at Home), each entry keeps its
    filter, the thing its cursor was on (by identity) and its scroll. Four kinds of place: Home (no trail: the search,
    Nearby, To do and Zones with their counts, tiles for the needs with the nearest's distance: repair, mailbox, bank,
    flight master, innkeeper, auctioneer, stable master, trainers by `C_Trainer.GetTrainerType`'s kind; a need on a fact
    older records lack, `B.FACTS` (repair, a trainer's kind: `B.Fact` known yes, known no, or not known), lists the
    things none has checked under "Not checked yet", each saying what would check it, never an empty list); a List (Nearby:
    this map's things nearest first under "Within 100 yd", "Farther", "Spot not known", chips for a kind, `B.KINDS`; To do,
    `B.Todo`'s items under their sections, chips for a section; Zones under their continents; a zone's things, under the
    part of the zone the game names at each, "Not placed" last; a need's answers, here then elsewhere; Find, the box then
    the matches; all of a thing's section); a Thing (an NPC or object, an item: who sells, drops, gave or teaches it; a
    quest: who gives and takes it), its sections as headings in one order (services, what it gives, what it takes,
    "To fill in", where it was seen), a section past five rows cut to five and an "All n" door; the Map (triangle on a List
    or a Thing: that set on the ground across the page, one cursor with the List it came from, the fog of `G.Fog` over the
    unwalked cells in view (`tools/make_fog_art.py`'s edges), the d-pad stepping to the nearest thing that way, triangle
    to the nearest unwalked ground, square aiming there until it is walked; the mouse's wheel zooms, a drag pans, a click
    chooses and a second opens). **A list holds
    headings (never a stop) and rows** (one thing each, its icon, its words at the right, a chevron when it goes
    deeper); a press never changes the list it is in. Two columns at every size: rows (clamp(width x 0.55, 240, 340))
    and the preview of the row under the cursor (a map over what it is, where it stands, what is unknown, "?"); its map
    the cursor's thing, else the page's thing, else the page's zone, framed with the player with a fifth of margin, a
    camera with a target and a current eased frame-rate independently (no frame at rest), another map's art fading in;
    no plate behind an icon: the art dimmer and greyer (`MapArt`'s `Shade`), each icon its own shadow, the chosen one
    larger with Blizzard's gold ring pulsing once as the camera arrives; where a creature may stand apart from its
    spots its true shape (`Places.lua`'s `T.Shape`: Grid.lua's `G.Shape`, every 4 yd square some point its bounds allow
    may lie in, never the circle round them), and where a moving one may be its two tiers (`T.Tiers`; `G.Cells`) by fill, one edge only: Sure a
    stronger fill with the one bright edge, Weakly the same pale ice, lighter than any water (a deeper blue read as Orgrimmar's pond), fainter with none, fading past one plate's circle
    (508 squares) by the square root of how much wider it is (the critic, 2026-12-05: Kolark's two outlines read as "cracked ice"); a spot or
    area with
    an opaque edge round a translucent inside (the player, 2026-12-04): the edge round every square, never through one
    (`G.Outline`: marching squares over the squares' corners, thinned and rounded only by less than the clearance; a concave corner, where a cut only moves the edge out, rounded twice), the
    inside exactly what the edge holds (`G.Fill`'s trapezoids, a texture each with its corners moved), the heat the
    shapes' own squares, so neither spills past the edge; each inside, edge, open edge and heat map a layer laid once,
    in yards, into a frame of its own, in the page's slice (`UI.layWork`, first in it), then only shown or hidden, the
    camera scaling the frame that holds them (a moving creature's re-laid at each step and as the camera settled made
    Map frames of 10 to 14 ms), its lines' thickness alone set again when the scale settles past `laid.SPAN`; a layer
    being laid leaves the one it replaces of the same thing shown; their edges and insides made in the solver's slice
    (`prepare`) or the tiers' (never on the cursor's path), never a pin at its middle; R3 (the mouse: the map's Heat button) lays the
    chosen creature's heat map over it: its occupancy (`T.Occupancy`, the player, 2026-12-04: "if I've walked in
    places x y z and almost never see an orphan in place a from distance b, surely you can narrow it down"), for
    each 4 yd square how many times it was looked at (a trusted path point within `G.REACH`: had it stood there,
    its plate would most often have shown) and how many of those it was there (a plate of one of its lives showing, the
    square's middle within that life's ring round the player then: the calm edges' interaction distances and spell
    ranges held until the next changed them, `runs.st`), information only, never a cut of where it may stand; counts never a share without its sample; a stretch it was
    seen disturbed counts neither, a holiday's creature only its holiday's looks; the map's looks counted once for
    all creatures (`f.looks`), each creature's kept until its edges or the path grow (`f.occ`), made in
    the frame's slice first every other frame, else after the page's tick (none after a draw; a reader busy every frame left the shown creature's tiers none), the last shown meanwhile. Drawn (`UI.occView`) by its share in four steps where it was there, each square at the weight its
    sample earns, looks / (looks + `UI.OCC_EMPTY`), in four steps too (a 1 of 1 never as sure as 42 of 72), held to
    the ground drawn (`B.Drawn`: never past the shapes' edges), ground looked at `UI.OCC_EMPTY` (10) times or
    more and never holding it faintly grey, fewer looks no claim; the preview says the counts.
    **Never-looked ground is an open edge, never a fill** (`UI.openEdge`, the heat map on or off; the player, 2026-12-05:
    the journal is biased to where the player walks): each side of a moving creature's Weakly ground whose next square is
    looked at fewer than `UI.OCC_EMPTY` times and walkable (our walking maps at their 4.17 yd cells, `C.Ground`; the
    cell-wide `C.Off` held none of Orgrimmar's walls) is a dash half a square outside it, quieter than its edge (a fill of
    that ground, d32a8fb, made the orphan read 61% larger, 60% of it on walls and cliffs, and was reverted), on the Map only
    (at the preview's scale its dashes read as noise); the last edge
    made stays shown while the next occupancy's is made (one made only after each blinked as the player walked). Whether a point is in a place and how far it is from one are its shape's (`G.InShape`, `G.ShapeNear`,
    `G.ShapeFar`). The page is one stop for Blizzard's cursor and walks its own: d-pad
    up and down the rows (Home's tiles by line), left and right a List's chips (a tile on Home), cross in (or the
    row's one action: the search box types), circle out, square is the guide (one owner over `WC.Aim`): the cursor's thing's places (its spots, reached within a window's
    reach; the areas apart from them and where it moves, Sure then Weakly, reached by walking out of one unseen; a cell of unwalked
    ground, reached once walked; and the fog's cells across its open edge, each reached standing within `G.REACH` / 2 of
    its middle, `GD.unknown`), by rank (its spots, then its areas and Sure, then Weakly, then the open edge's cells), the nearest not reached first and then the next, a record that the player reached it (spoke to it, killed or looted it) letting go at once; outside an area the arrow at its
    shape's nearest point, inside it the arrow gives way (`WC.Aim.Hold`, never the middle) and one line says "you're in its
    area, N yd across"; its nameplate appearing (`R.UnitNpc`) says "<name> in view" and reaches every place within the
    plates' reach; none left, it lets go; with the mouse rows are hovered (the preview follows) and clicked, the trail's "<" and
    crumbs pop. A push slides in from the right over 0.15 s, a pop from the left; a filter does not slide. Lists that
    depend on where the player stands are ordered when entered and when popped back to, a thing new to the list after
    the rows held, put right once when what they waited on arrived (the cursor staying on its thing); a record draws
    the page again only when a row it shows would say something else (`rowSaying`, asked of that entry alone), a
    move only when a distance shown would read differently. Loading never blocks, and has one owner (`L` in BookTab:
    every background reader registered once, `C.BookReaders`, each its words, whether the place shown waits on it, how
    far it is and its slice of work, the page's frame loop running each): the journal, the search's index, the places,
    the Market's every item's facts; the page says ONE status from them, every reader it waits on by name over one bar
    (the first's own share, never going back while it leads, the wait ended when the page hides: averaged shares froze the bar as one reader finished, 2026-12-05), the bar while a list has nothing yet, else its last line
    ("Still reading your journal (62%)"), drawn in the frame it has all arrived (two at once, the Market's own line
    and the bar, 2026-12-04). A list is laid out as numbers and given frames only for what its view holds and a view
    either side, on a scroll of the page's own (`UI.slots`, `UI.paint`; the Market's 7,597 items once made 7,597
    buttons); a Market row's name and words are made when first painted. Find: `Find.lua`'s inverted index (exact prefix matching and ranking), built in the
    background from login; Home's search row made a box in place on cross (`WowCompanionFindBox`, focused, nothing
    more), the words' matches on Home itself under it (no place of its own; circle clears them); scored a slice a frame (`F.Match`, `F.Score`; the reader "Finding matches", first of
    the readers), the last search's rows shown whole until then, the first 100 kept in a bounded heap as they are
    scored (a first letter's 1,232 matches were 41 ms in one frame), the hits shown and drawn in a frame after the
    scoring's last; the box living while its row is on screen. The Map's fog is laid over the view at once
    and its margin a slice a frame after (`UI.fogMore`). `Book.lua`'s pure fold, `python -I tools/test_book.py`; the real journal `python -I tools/book_real.py` and
    through the real tab `python -I tools/book_replay.py` (counts only: what arrives said and bounded, every list in the
    order its words say, every entry reachable, no draw for a record that changes no row, frames under 8 ms at a
    player's pace, the preview framing its thing, every creature a window placed a spot, a thing's page under 8 ms).
    The solver against ground truth: `python -I tools/sim_places.py [seed] [minutes]` (a simulated city walk, sensed only as
    measured, written by Harvest's Model.lua and folded as the game folds it: each creature's true places while seen and
    over its lives in the drawn ground, the ground drawn over the ground stood on; `tools/test_sim_places.py` runs the
    seeds it once got wrong and fails unless every creature's true places are all drawn).
    **Every read of another addon is `Sources.lua`'s** (the walking maps and `S.EGLink`, `S.DropTables`, below; the test holds every other file to it). **The Compendium is the companion's source of places** (`Provide.lua`, the player, 2026-12-05): the `itemSource` capability (`npc`, `object`: its places; `sources`: every shop a read of ours or theirs holds an item, every creature whose corpses held it; `npcName`) and nav's `nearest` (its needs, the player's continent first) and `find`, so Errands, Loot's names and the agents read what Harvest and other players recorded, a creature's place asked of the solver in the background (`C.BookWarm`).
    **The walking maps are ours** (player/research/own-walking-maps-2026-12-04.md, docs/proposals/own-walking-maps.md),
    built offline from the game client's own files by `tools/nav/` (the developers' Python with numpy and scipy, not `-I`:
    `casc.py` reads the client's local storage, `geometry.py` terrain, holes, liquids, buildings and doodads' collision,
    `surfaces.py` each 1.04 yd sample's surfaces, walls, steps (1.6 yd), drops (14.57 yd) under the game's 50 degree
    slope, `reach.py` the map's walk components and one search from `TaxiNodes`' flight and transport nodes,
    `pack.py` the data addons; `build.py <map>`, `reach.py <map>`, `pack.py <map>`, about four minutes a continent,
    cached in `%LOCALAPPDATA%\wow-companion\nav\<build>\`; `compare.py` and `polestar_ref.py` measure against
    Polestar's maps, which are never an input; `python tools/test_walkmaps.py`). Each continent is load-on-demand data
    addons in the WowCompanion group needing the Compendium: `Compendium_Walk<map>` (its components' reach, the
    drops between them, which part holds each tile) and `Compendium_Walk<map>_<n>` (the tiles, about 2 MB each,
    every surface kept); Kalimdor 13.8 MB in 8, the Eastern Kingdoms 10.7 MB in 6. `Sources.lua` loads the map's
    addon when the map is first asked about and a part when a tile in it is, one load a call and never in a fight, reads
    a tile in slices (`S.Ground`, the last 4 kept) and seeds the reach from the player's walked points (`S.Reach`:
    a point seeds the floor it stood on, the one its height allows, nothing where more than one is), a walk over
    components and drops, not cells; an instance map with no maps (instances) is every cell ground, and a tile that
    cannot be told (a part that would not load) is ground too. **Other players' records are claims beside Harvest's, never folded into them** (the player, 2026-12-04: "integrate them, though the compendium still should distinguish between seen/unseen, even if subtly"): `Compendium_EGLink`, a data addon of our own in the WowCompanion group (install lays it down; loaded at login, 2.6 MB, read in 31 ms in Lua 5.1), holds EG Link's Forever data (Efficient Games, CC BY 4.0, credited in its `LICENSE-DATA.txt` and the Compendium's Credits page), made by `python -I tools/data/eglink_pack.py` (`tools/data/eglink.py` fetches the source at a pinned commit, cached in `%LOCALAPPDATA%\wow-companion\data\`; every build combined as EG Link combines contributions: facts the newest, counts added, positions unions), one string a record, parsed when first asked (`Claims.lua`). Beside it `Compendium_DropTables` (in the group, 651 KB, read in 9 ms in Lua 5.1), Forever Drop Tables' shared drop counts (valcheffnet/DropTables at a pinned commit, CC BY-SA 4.0, so the pack is CC BY-SA 4.0 too: its `LICENSE-DATA.txt` carries their credit and the notices of what they import), made by `python -I tools/data/droptables_pack.py`: each mob's kills, corpses, drops, coin, skinning, the cells of its 50 x 50 grid it was killed in, and how many of its corpses were counted on the Forever beta (Blackthornes Farmer's import; the merged counts never say which drops were); never its names (a mob no player named takes QuestieDB's, untold). `Cl.Npc` carries its counts as `drops`, a creature only it counted is an unseen entry placed in its cells (each on the zone the game puts at a continent's cell), and its pages and an item's show them under "(Drop Tables)" labels, its own source rows saying the beta's share, never summed with EG Link's. `Book.lua`'s `B.Claim` keeps a thing's claims beside its entry (`e.claims`) and makes one Harvest never recorded `unseen` (its maps the claims'; a record of ours makes it seen and its maps ours alone); its kind, services and quests count its claims, its one gap is a visit (none for a creature or an object: To do never floods with every mob others killed), `B.Claimed` says a fact of theirs (a need answered by it, as Repair's). The tab folds them a slice a frame once the journal is read; an unseen thing's row is a little greyer with its icon fainter, its pins fainter, its place theirs (`FX.claimPlace`: spots within a window's reach of where they stood at it, drawn fainter; else the ground within 42.3 yd of where it died, `G.Discs`, which answers how far and whether inside, drawn as faint dots where its killers stood, never a traced shape: a hundred discs' edge made each frame of the map's ease 15 ms); the search holds no creature or object only others saw (thousands: each letter's list was 52 ms), its rows made for its first 100 hits in its order (`FX.SHOWN`); a page shows theirs under "(others)" labels (services and quests ours lack, their shop or lessons, each ware confirmed or not by a whole read of ours, what its windows gave them by each way, `Cl.LootOf`'s keys of it, a group's corpses, its quest's drops and each gathering, skinning or opening spell's apart (a creature's, an object's, a container item's), beside ours, never a rate confirmed) and a Source section last (the build, how many players' files, the file's link at the commit). A quest's page has
    theirs too (its levels, the quests before and after it, what it asks and gives, who gives and takes it), an item's
    who sells it and each way it came with its sample ("2 of 5 looted"), a flight master's where they flew from its
    node (cost and time); a thing we saw keeps faint marks where they saw it on its map, never one of its places. **Every read of the game is `Game.lua`'s** (`HarvestChecklist.Game`, as
