# Acting on things in our windows: one design for the controller and the mouse

A clean-room design, written forward from what the player does on each page. It does not
cover what the code is today except where it says what changes.

## 1. Principles

**One meaning per button, the same on every page.** The player should never have to remember
which page they are on before pressing.

- **Cross**: do the lit row's thing.
- **Circle**: back one level. It first clears what was typed, and its legend names the place it
  goes back to.
- **Triangle**: More. This is the one menu.
- **Square**: the page's second act. It is one named verb, the same on every row of that page,
  and only on pages that have one.
- **D-pad**: up and down move between rows. Left and right change the lit row's value, or the
  view.
- **L1 and R1**: change tab.

Square never opens anything, and nothing else opens a menu.

**Selecting is moving.** The controller's cursor and the mouse's selection are the same state.
Arriving on a row with the d-pad is the same as clicking it: the row stays lit and the pane
beside it shows it. When a row leaves (posted, bought, taken), the controller's cursor passes
to the row that now stands in its place, so a run of posts or buys is one hold per item. The
mouse's selection is cleared instead: its commit buttons sit in one place under the pane, and a
second quick click there must never act on a thing the player did not click (a cancel landed on
the next auction, 2026-12-09).

**Each row is one of four kinds, and its kind decides its click.**

- **Door**: a place you go into, marked by a chevron. Cross or one click goes in. With the mouse
  the pointer on it lights it as the cursor does and the pane shows what is behind it; it is
  never selected.
- **Thing**: something with details and verbs, such as an item to sell, a listing, a letter,
  an errand or a creature. With the controller you select it by arriving on it. With the mouse a
  click selects it, and a click on a row never acts.
- **Field**: a value to set, such as a price, a quantity, a name or a length. With the
  controller, left and right change it and cross types it. With the mouse you click or scroll
  the control itself.
- **Command**: an act of the page itself, such as Scan, Take all, Post or Buy. Cross or one
  click does it. With the mouse it is lit and shown under the pointer as a door is, never
  selected.

**A thing's verbs are one ordered list, and both modes read it.** The first verb is cross's,
the second is square's when the page has one, and the rest are triangle's. With the mouse, the
same list appears as named buttons at the foot of the pane, in the same order, with the first
one prominent. A right click opens the same menu that triangle opens. The page's own verbs,
such as Refresh or Hide tracker, come after the thing's verbs in triangle's menu, and with the
mouse they are the buttons at the right end of the header band. The controller and the mouse
cannot drift apart because neither has a list of its own.

**A cost needs deliberate input, and the deliberate input names its terms.** Spending,
selling, sending, cancelling or destroying something is a hold of cross on the controller,
because cross is also how the player moves. With the mouse it is one click on a button whose
label is the exact terms, for example "Buy 17 for 39s 95c" or "Post 4 for 1g 20s". In both
modes the terms are read again as the press is released. If they changed, nothing happens.
Free acts, such as taking mail, scanning or guiding, are a tap or a click.

**A form ends in its commit.** The form's rows run top to bottom, and the last one is the
commit command, named with its terms. With the mouse the commit is a clickable button. It is
never a right-click and never a menu entry.

**What the player uses stays visible.** Scan is a row in both modes. A thing the player
manages is never dim. Only its verb greys, with one word saying why ("Away", "Fight",
"Reading", "Cap"). A door that cannot open now is dim, and its words say where it opens ("At
the auction house").

**Discoverable from the screen.**

- With the controller, the legend always names cross's verb (with the hold ring when the verb
  must be held), circle's destination and square's verb. It says "More" on triangle whenever
  the menu holds anything, and the menu lists every remaining verb by name.
- With the mouse, every verb is a named button. Nothing exists only on a right click.

**Words are terse.** Rows and buttons show values and verbs. They never explain.

## 2. Each page

Counts start with the window open on the tab. "Hold" counts as one input.

### Counter home

**What the player does here, most often first:**

1. Go to Sell.
2. Go to Inbox.
3. Scan.
4. Go to Buy.
5. Go to Posts or Bids.
6. Go to Send.

**What they see:** under AT THE HOUSE, a Scan row (a command; its words say the age of the last
scan and the countdown to the next), then the doors Sell, Posts, Bids and Buy, each with its
count. Under AT THE MAILBOX are the doors Inbox and Send. Errands are the Errands tab's alone.
The labels are never stops. The pane shows what is lit: Sell's runs, the house's age, the
inbox's summary.

**Inputs:**

- Controller: the d-pad moves, cross does or enters, circle closes the window. There is no
  square here. Triangle opens a menu that holds Refresh.
- Mouse: a click on Scan scans, and a click on a door enters it.
- Counts: Scan takes 1 press or click. Each door takes 1 to 3 presses (the d-pad, then cross),
  or 1 click.

**Discoverable:** the doors carry chevrons. Scan's countdown is on its row, and while Scan
cannot act its row is dim.

### Sell

**What the player does here:**

1. Post at the suggested price.
2. Move the price along the other sellers' ladder.
3. Change the quantity or length.
4. Hold an item back, or put it back.

**What they see:** the item rows under TO POST, NO PRICE and HELD BACK, and POSTED THIS VISIT
below. Each row is a thing showing its name, count and asking price. The pane holds the item's
post form:

- the price
- the quantity
- the length
- the deposit
- what the post pays
- the chart and the ladder
- Post, last, with its terms

**A row under TO POST:**

- Cross held posts at the terms shown.
- Left and right step the price along the ladder.
- Square: none.
- Triangle opens Set up, Hold back and the page's Refresh.
- Set up moves the cursor into the pane's form (Price, Quantity, Length, Post). It does not
  open a new page. The trail reads "Sell > Linen Cloth", and circle takes the cursor back to
  the list.

**With the mouse:** a click selects the row, and the same form in the pane can be edited
directly. You click a rung of the ladder to take its price, type in the money field, or pick
the length. The foot holds [Post 4 for 1g 20s] and [Hold back]. The foot is anchored to the
bottom of the pane, so Post never moves.

**Other rows:**

- A NO PRICE row: cross is Set up, and the cursor starts on Price.
- A HELD BACK row: cross is Put back.

**Counts:**

- Post the whole TO POST run: 1 hold per item (the cursor passes to the next row), or 2 clicks
  per item (select, then Post).
- Price one step and post: 2 inputs.
- Set the quantity: triangle, cross, d-pad down, then left and right. With the mouse, a click
  in the field.
- Hold back: triangle, then a d-pad step and cross (3), or 2 clicks.

**Discoverable:** the legend reads "Post (hold) · Price ◀▶ · More". The menu names Set up and
Hold back.

### Buy and a listing

**What the player does here:**

1. Find an item, by search or on a shelf.
2. Buy a quantity of a commodity.
3. Buy one gear listing.
4. Bid.

**The front:**

- A search field. Cross types in it, and circle clears it first.
- The view chips are stepped with left and right.
- The doors Shelves, Under usual and Most sold.
- When words are typed, the matches appear as doors to item pages.
- Mouse: click the field and type, then click a match.

**A commodity's page:**

- Rows: Quantity (a field: left and right go one fewer or one more, cross types the number),
  then the command "Buy 17 for 39s 95c".
- The pane shows the chart and the ladder the order will take.
- Controller: hold cross on the Buy row.
- Mouse: click the same row, which is a button with those words.
- Count from the page: about 3 inputs (type the quantity, move down, hold), or 2 clicks.

**A gear item's page:**

- Each listing is a thing showing its price, how many and the time left.
- Cross held buys it at the price shown. Triangle holds Bid when the listing takes bids, and
  Bid opens the bid form in the pane (amount, then "Bid 2g 10s").
- Mouse: click the listing. The foot holds [Buy for 12g 40s] and [Bid].
- Count: 1 hold, or 2 clicks.

**Page verbs:** Refresh and Reverse order are in triangle's menu, and in the header band with
the mouse.

### Posts and Bids

**Posts:**

- What the player does: read what is up, and cancel a listing.
- Each auction is a thing. The pane shows its ladder looked at live.
- Cross held cancels, and the legend gives the fee ("Cancel 12s (hold)").
- With the mouse the foot holds [Cancel for 12s].
- Refresh is a page verb.
- Count: 1 hold, or 2 clicks.

**Bids:**

- What the player does: read whether they are leading, and raise an outbid bid.
- Rows run under LEADING, OUTBID and NOT SEEN.
- Cross on an outbid row moves into its bid form in the pane. Its last row is
  "Bid 2g 10s (hold)".
- With the mouse: click the row, then the form's button.

### Mail

**Inbox. What the player does:**

1. Take everything.
2. Take one letter.
3. Read a letter.
4. Return or delete a letter.

**Inbox. What they see:** the
Take all command with its sum. Then the letters under SOLD, BOUGHT, CAME BACK, OUTBID and MAIL.
The pane shows the lit letter in full.

**Inbox inputs:**

- Take all: cross, or a click.
- A letter's cross takes what it holds, which is free collection, so it is a tap.
- A letter sent COD has cross "Pay 1g (hold)".
- A letter with nothing to take has cross "Delete" or "Return" (hold).
- Square: none.
- Triangle opens:
  - Open, which moves the cursor into the pane: Money, each attachment, then Return or Delete.
  - Return or Delete, held.
- Mouse: the pane's foot holds [Take] (or [Pay 1g]) and [Return], and the attachments in the
  pane can be clicked one by one.
- Counts: take everything takes 1, and take one letter takes 1 after the d-pad.

**Send:**

- A form: To (left and right step through your own characters, cross types a name), Subject,
  the attached slots, Money or COD, and last "Send for 30c (hold)".
- With the mouse it is the same rows, clicked, ending in the button [Send for 30c].

### Errands and a plan

**What the player does here, most often first:**

1. Guide to the next stop.
2. Do the errand's act (buy, post, take).
3. Read a plan's route.
4. Remove an errand.
5. Hide or show the tracker.

**The front:**

- Plans run under FOLLOWING and WAITING, then the errands under STANDING.
- A plan row is a thing with an inside. The pane shows its route.
- Cross opens the plan.
- Square, Guide me, aims at the plan's next stop. This replaces "Follow", because following a
  plan is guiding to its next stop.
- Mouse: a click selects the plan. The foot holds [Open] and [Guide me], and a double-click
  opens it.

**A plan:**

- Its stops are labels, and its steps are things, each a state row that is never dim.
- Cross is the step's own verb ("Buy 5 for 3g (hold)", or greyed "Away").
- Square is Guide me.
- Triangle opens Remove errand (held) and, as a page verb, Hide tracker.
- With the mouse, the foot holds the verb with its terms and Guide me. A right click holds
  Remove errand, which asks for a named confirmation.

**Counts:**

- Guide to the next stop: 1 press from the front.
- Buy an errand: d-pad, then hold, so 2.

### Compendium

**What the player does here:**

1. Find a thing.
2. Guide to it.
3. Read its page.
4. See it on the map.

**Home:**

- The search field.
- The doors Nearby, To do and Zones.
- The need tiles, walked with the d-pad's four ways. Cross enters a need's answers, and square
  guides to the nearest one.

**A list:**

- The things, under labels. The preview pane shows the lit one.
- Cross opens it. Square is Guide me.
- Triangle opens Show on map and the page's Map.
- Left and right step the Kind chips. Where a list has no chips, left and right switch the
  preview between Map and Prices.
- Mouse: a click selects. The foot holds [Open], [Guide me] and [Show on map], and a
  double-click opens.

**A thing's page:**

- Its sections. The rows in them are things or doors and follow the same rule.
- Square guides to the page's thing when the lit row has no place of its own.

**The Map:**

- The d-pad moves between pins. Cross opens the chosen pin's thing, and square guides to it.
- Triangle opens Unwalked, Heat and Fit map.
- Circle goes back.
- Mouse: click a pin to select it, double-click to open it, scroll to zoom, drag to pan. A right
  click opens the same menu.

**Counts:**

- Guide to a thing found in a list: 1 press.
- Its map: 2 presses (triangle, cross).
- Its page: 1 press.

### Chat and conversations

**What the player does here:**

1. Read the reply.
2. Switch conversation.
3. Press a button the companion offered.
4. Cancel what is running.
5. Use the menu: send queued now (when queued), panels, conversation actions, tabs, start over.

**Controller:**

- D-pad left and right change the conversation. Up and down scroll.
- Cross presses the companion's offered button.
- Square is Cancel, which cancels the newest job of this conversation. This is the chat's
  second act.
- Triangle opens More: Send queued now (when queued), Panels, Conversation
  (Model, Compact, Rename, Voice shortcut, Hold to archive), Tabs (New
  conversation, Move, Restore archived) and Hold to start over.
- Minus opens and closes the window.

**Mouse:**

- Click a conversation in the band.
- Each job's line carries its own Cancel icon.
- A right click on the chat, or on the conversation's name, opens the same menu.
- Ask takes the keyboard when the tab is entered.
- Counts: Cancel takes 1 press or 1 click.

### Settings

- One column of rows.
- Left and right change the lit row's value. Cross opens a dropdown or presses a button, and on
  a key row cross waits for the buttons to be pressed.
- Square and triangle: none.
- Mouse: click the control.
- Counts: any change takes the d-pad to the row, then 1 input.

## 3. What today already does well, and stays

- One cursor, the lit row. Labels are never stops, nothing opens or closes in place, and the
  levels are a stack whose trail and circle legend name where you are.
- Holds that charge the row and snap to gold when they may be let go, and terms read again at
  release. Mouse buttons named with their exact terms, anchored to the bottom of the pane.
- Errands are never dim. Only their verb greys, with one word.
- Away from the house, doors that cannot open are dim, and their words say where they open.
- The Sell row: cross held posts, left and right step the price along the ladder, and Hold
  back and Set up are in triangle's menu.
- Guide me on square in the Compendium and the Errands.
- The cursor passing to the row that takes a departed row's place (the controller's only).
- The whole Settings page. Chat's Cancel icons on the job lines. Right click on a conversation
  for its menu.
- L1 and R1 for tabs, and minus for the window.

## 4. What changes, and why

1. **Triangle has one meaning, More.** Today triangle is a row's "more" on some rows (Sell's
   Set up, a listing's Bid), the drawer menu on others, and in the Compendium it is Map,
   Unwalked or Range depending on the page. Every one of these becomes an entry of the one
   menu. The player learns one button, and the legend's "More" tells them it holds something.
2. **Square has one verb per page, named.** Today it is Hold back, Refresh, Take letter,
   Reverse, Follow, Guide here and Guide me.
   - Follow and Guide here become Guide me, the same act under one name.
   - Hold back, Refresh and Reverse move to the menu. They are rarely used, and on those pages
     nothing is the second act.
   - Take letter becomes the letter's cross (see 5).
   The player no longer has to read the legend to know what square will do.
3. **Scan is a row in both modes.** With the mouse today it is a button in the header band,
   while the controller has a row. One row removes that drift and keeps Scan in sight.
4. **A thing's form is its pane in both modes.**
   - Sell: the controller's separate Set up page and the mouse's form in the pane become one
     form in the pane. The controller enters it with Set up, and the list stays in view.
   - A letter: the same. The controller's letter page and the mouse's letter pane become one
     pane.
   - Buy: the mouse's "Order total" row and its foot button, and the controller's Buy row,
     become one commit row named with its terms in both modes.
   In each case there is one set of rows, and the two modes stop drifting apart.
5. **A letter's cross takes it.** Taking is the act done most often, and reading needs no
   input because the pane shows the lit letter. Open, and Return or Delete, are in the menu.
6. **R3 no longer toggles Heat.** Heat goes into the map's menu. R3 has no meaning on any other
   page, and one place for extras is easier to discover. The cost is one more press.
7. **Mouse verbs come from the same list as the controller's.** Each page today decides
   per mode which rows are things, which have a press, a `more` or a `go`, and whether Scan is
   a row. Under this design a page states its rows once, and nothing in it tests the mode.

## 5. What the input system must provide

- **One statement of each row:**
  - its kind (door, thing, field or command);
  - its ordered verbs, each with its words, whether it costs, its terms (read again at
    release), the word for why it cannot act now, and its secure macro when the game needs a
    hardware press;
  - the page's own verbs.
  From that one statement come:
  - the legend, the hold, and triangle's menu for the controller;
  - the click, the foot buttons, the header buttons, the right-click menu and the named
    confirmation for the mouse.
- **One selection**, shared by the cursor and the mouse, passed on when a row leaves (the
  controller's; the mouse's is cleared), and
  kept for each level of the stack.
- **The pane as a level.** "Set up" or "Open" moves the controller's cursor into the pane's
  rows and pushes a crumb onto the trail. Circle returns the cursor to the list, still on the
  same thing. With the mouse the pane's rows can be clicked at any time.
- **Secure presses in both modes:**
  - a hold on cross bound to a secure button, acting on release once it has been held long
    enough and the terms are unchanged;
  - with the mouse, a secure surface over the named button or the command row, acting on the
    click's release under the same check of the terms.
  No click on a thing's row may ever reach a secure act.
- **Greying by kind.** A thing is never dim, and only its verb greys, with a word. A door or a
  command that cannot act is dim. Verbs that are macros grey with "Fight" during a fight, in
  the menu as well.
- **Stable layout.** The foot buttons and the commit row keep their place while data loads,
  and what the player has typed survives a redraw.
- **Typing in both modes:** fields typed through the controller's keyboard, or directly with
  the keyboard, from the same field definition.

## 6. What still needs the player's call

- **The controller's Set up and Open stay in the pane instead of opening a page.** This keeps
  the list in view and matches the mouse. The cost is a narrower form at the window's smallest
  size. If the player prefers the controller's form full width, the trail and the rows stay the
  same and only the place they are drawn changes.
- **The letter's cross takes instead of opens.** This is my reading of how often each is done.
  If the player usually reads letters before taking them, Open belongs on cross.
- **The Compendium's Map becomes 2 presses, and Heat moves into the menu.** This follows "Guide
  me matters more than Map", but the player has used triangle-for-Map and R3 for Heat, and only
  their play says whether the extra press costs them.
- **Square is Cancel on the Chat tab.** It is that page's second act, not Guide me. The rule
  is "one named verb per page", not "Guide me everywhere". The player should agree that this
  reads as one rule.
- **The chat's menu is reached by right click with the mouse.** The player asked for this on
  2026-12-07. It is the one mouse verb with no visible button, so whether it needs a visible
  button too is the player's call.
