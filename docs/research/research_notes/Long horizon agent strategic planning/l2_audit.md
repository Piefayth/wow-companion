# Audit of the L2 auction-house trading agent (Penny Fayth's 10 g fund)

Scope: everything local, read 2026-11-30 08:48 CST. Times below are local (CST); the
transcript's timestamps are UTC (subtract 6 h). Source shorthand:
- **T** = the L2 transcript, `C:/Users/Sean/.claude/projects/S--github-wow-companion/0595dfb8-3a5a-4a84-8990-2621d763517f.jsonl` (session named by `%LOCALAPPDATA%/wow-companion/thread-l2.txt`; 14.6 MB, 2026-11-28 10:01 to 2026-11-30 08:38 local).
- **SV** = trade record, `S:/World of Warcraft/_forever_/WTF/Account/SEANCRYAN/SavedVariables/WowCompanion_Market.lua` (`["trades"]`, saved 08:38).
- **N** = `player/notes-l2.md` (working tree; uncommitted diff against b20ab98).
- **TR** = `agent/trading.md`; **PB** = `docs/research/reports/Auction house trading playbook.md`; **BT** = `docs/research/research_notes/Auction house trading playbook/backtests.md`.

## Setup: what the agent knows between requests, how it plans, its tools and records

### Takeaway
The trader is one Claude Code conversation (L2) that is also a general helper and the developer of its own trading tools; its only durable strategic memory is a 4 KB hand-rewritten notes file, its only position truth is a trade record read through the screen strip, and it is woken by every scan with a one-line prompt and no review step. Nothing in the setup records a plan's thresholds over time, scores closed trades, or checks a decision against the research's own rules.

### Cited Findings
- **Memory between requests:** "Your notes" are sent with every request and are "this conversation's own memory... Your conversation is compacted when it grows and may be started over; the notes are sent with every request, so they are what you keep... Keep it under a page (4 KB: an answer is held until they are under it)." — [agent/rules.md:115-125](../../../../agent/rules.md)
- The 4 KB cap is enforced by a Stop hook; it fired in the middle of the sell decision (2026-11-30 08:15): "Your notes ... are 4.0 KB, over the 4 KB cap. Rewrite them under it now, then give the same answer" — the agent then spent three edits compressing the salmon history (dropping "Stacks are probably 20", the fishing-hours detail) before answering. — T, 14:15:49Z-14:16:10Z
- N's header rule: "Rewrite, never only append: what is true now, dated, measured or inferred. Under a page." N has no field for the plan's thresholds over time, no closed-trade ledger with outcomes, and no list of rules adopted/rejected. — [player/notes-l2.md](../../../../player/notes-l2.md)
- N is in git only at b20ab98 (2026-11-29 18:09, when it moved from `agent/market-notes.md`, first written 405ff5d 18:04); every later rewrite is uncommitted, so the history of the plan exists only inside T's Bash edit commands. — `git log -- player/notes-l2.md agent/market-notes.md`
- **Compaction:** conversations compact at 20% of the window (`AUTOCOMPACT_PCT = 20`, `CLAUDE_AUTOCOMPACT_PCT_OVERRIDE`), or when idle ≥10 min and past half that point. — [src/agent.rs:90-91, 360-362, 414](../../../../src/agent.rs). L2 ran at 105-120k tokens of a 1,000,000 window during trading (companion.log `kind = "context", slot = "l2", tokens = 107443..120066, window = 1000000`). T holds 7+ compaction summaries since 11-28; one fell inside the trading period (03:18Z on 11-30, i.e. 21:18 11-29), with a PreCompact hook telling the summarizer to keep player corrections verbatim and list a "Not yet in the notes" section. — T
- **One conversation, many jobs:** before and during the fund, L2 also answered druid PvE questions, placed Polestar map pins, built a Lua perf-testing suite, updated spell ranks, built the whole trading code (Trade.lua, `market.py dips`), the scan hook, the one-item lookup and Auctionator scan buttons; the last two were built while its 225-unit listing was live (08:17-08:38). — T (user turns 11-28 10:11 to 11-30 08:31)
- **How a scan wakes it:** `market::tell_watcher` sends the slot named by `scan_watch` the text "A new auction house scan was kept: {ids}. Read it against your notes and plan; tell the player only what needs them now." No other instruction (no re-run of the dip screen, no scoring). — [src/market.rs:55-64](../../../../src/market.rs)
- **Visit procedure** it is given: full scan, read `WC.Trade.Text()`, run `market.py dips` with the fund's gold, choose and say why, collect, "post each at its relist price, 2 h unless the record shows it does not sell in 2 h", reprice next visit, "Tell the score each visit: gold now, held and listed at floor less the cut, against the 10 g start." — [agent/trading.md](../../../../agent/trading.md) "A visit"
- **The dip rule as given to the agent** (TR "The rule"): floor 20-30% under 48 h median, 100+ units/day leaving, ≤¼ of a day's buyers per buy, "relisted at the median". "What lost": falling floors, never-clearing markets, dips gone before arrival, "resets and gap-filling". **TR omits PB's "never trade the clock"** (PB rule 11) and PB rule 8 ("never undercutting by a copper") and rule 10 ("Mark a position down at 48 hours"). — [agent/trading.md](../../../../agent/trading.md) vs [PB lines 34-52](../../reports/Auction%20house%20trading%20playbook.md)
- PB's portfolio picture: "The trading leg is about turnover, not capital. Each position is about 13 silver and sells 9 to 23 hours after the buy, about 20 buys a day"; "The median position was 0.13g and the largest 3.42g." — [PB](../../reports/Auction%20house%20trading%20playbook.md) lines 42, 56
- PB/BT measured the clock trade: "Buy evening, sell next afternoon | median −3.3%, 41% positive | ... | Never"; BT: "Evening 18-23 | Next afternoon, 12-20 h later | 593 | 4 | +3.5% | -3.3% | 41%"; caveat "The time-of-day sample is 3 to 5 days, with no scans between 03:00 and 07:59." — [PB line 22](../../reports/Auction%20house%20trading%20playbook.md); [BT lines 167, 205](../Auction%20house%20trading%20playbook/backtests.md)
- **Tools:** `market.py dips Horde <gold>` ranks dips by edge and allocates the gold greedily down the list ([tools/market.py `dips`](../../../../tools/market.py), `DIP, RATE, MED_H, MIN_SEEN, PAIR_MAX = 0.2, 100, 48, 5, 12*3600`); `WCAHBuy(id, units, limit)`, `WCAHPost(id, units, each, length)` (length 1 = 2 h, 3 = 24 h), `WCAHCancel`, `WCMailCollect`, and since commit 55926d9 (11-30 08:24) `WC.Trade.Look(id, fn)` (one item's live order book, Penny at the house only) and a Post that refuses when undercut. — [agent/trading.md](../../../../agent/trading.md), [addon/WowCompanion_Market/Trade.lua](../../../../addon/WowCompanion_Market/Trade.lua)
- The agent's per-item price-history tool is an ad-hoc script it wrote at `/tmp/look.py` (11-29 18:02), not in the repo; N tells future turns to use it ("Read the whole floor history (`/tmp/look.py`) first"), and every wake on 11-30 relied on it. — T 00:02:26Z, 04:32:32Z, 06:52:41Z, 14:14:10Z; N
- **Trade record format:** `WowCompanionMarketDB.trades["First Last"]`, forward only, events bought/posted/cancelled/expired/sold/collected; `posted` carries per-unit `each` and the house's `deposit`. — [Trade.lua:8-13](../../../../addon/WowCompanion_Market/Trade.lua)
- **Record defect:** the `sold` event stores `each = a.buyoutAmount` (Trade.lua:377), which in the save holds the listing total, not per-unit: Bank Fayth posted 28 × item 4338 at `each = 399` and the `sold` row says `each = 11172` (= 28 × 399). Scoring a sale from `sold.each` would overstate it 28×. — SV (`["Bank Fayth"]`), [Trade.lua:375-377](../../../../addon/WowCompanion_Market/Trade.lua)
- `WC.Trade.Text()` reads the *logged-in* character's record; on wakes while another character was on, the agent got Bank Fayth's gold and record, not Penny's (04:33Z: "Bank Fayth: 83g 84s 40c, house closed"), and fell back on N. — T 04:32:32Z

### Inferences
- The setup gives the agent a short-term working memory (N) but no long-horizon memory structure: thresholds, rules adopted on the player's say-so, and the research's rules live in three places (N, TR, PB) with no reconciliation step, which is how a rule PB measured as a loser (the clock trade) entered N unchallenged.
- The 4 KB cap is enforced at the worst moment (a decision turn) and pushes deletion of exactly the history a skeptic needs (prior thresholds, price ranges).
- A wake prompt that says only "read it against your notes" lets the agent check one held position and skip the opportunity screen (see below).

### Gaps
- No version history of N after 18:09 11-29 except as reconstructed from T's edit commands; intermediate wording of thresholds is reconstructed from T's `say` texts.
- Not checked: whether `a.buyoutAmount` is per-unit for some auction types (item vs commodity) in this client; the one sold row in SV is consistent with "total".

## Decisions and outcomes

### Takeaway
One trade in ~14 hours: 225 Raw Sunscale Salmon bought at 2s 14c (48% of the fund, ~37× the research's median position), held overnight through a 1s 99c-2s 21c trough, then posted at 2s 55c for 2 h after the agent's own stated exit target of "3s or more" was dropped without explanation. Outcome is still open at the time of reading: if all 225 sell, the fund ends ≈10.62 g (+6%); the other 5.18 g sat idle through four scan wakes with no dip screen run.

### Cited Findings
**Reconstructed ledger (Penny Fayth, SV):**
- Start 10 g; before the buy 9g 99s 95c (5 c spent on the trials). — T 00:01:39Z strip read
- `bought` 13760 × 225, total 48,188 c (2s 14.2c each), at=1795997175 (11-29 18:06). — SV
- `posted` 13760 × 225, each 255 c, length 1 (2 h), deposit 112 c, auction 290806640, at=1796048193 (11-30 08:16). — SV
- No sold/expired/collected rows for Penny as of the 08:38 save. Listing expires ≈10:16. — SV; T 14:38Z ("The listing runs until about 10:20")
- If all sell: 225 × 255 × 0.95 = 54,506 c; less cost 48,188 and deposit 112 → **+6,206 c (+62 s, ≈+6.2% on the fund)**; the agent quoted "about 63s profit". — computed from SV; T 14:16:14Z
- Other trial leftovers: "Two Sunscale Feather from the earlier test are still listed at 1c each"; the player: "your sunscale feathers will probably never sell". — T 00:16:54Z, 11-29 20:24Z

**Decision timeline (agent's words, T `say` texts):**
1. **11-29 17:59 plan.** Dips run at 9.99 g listed 13 items; the tool sized salmon at "buy 4 for 860 (limit 275 each), relist at 344 ... 1819 listed at or under it (2.0 days of buyers)". The agent rejected Bogling Root (flood), Plated Armorfish (spiked median), Red Power Crystal (12-day wall), Rage Potion (leveling), Major Discolored Healing Potion, Soft Frenzy Flesh, and put **225 units (≈4.8 g)** into salmon alone, limit 225 c. Rationale: "Right now is a flood: 2s 15c, with 603 units at that price"; "It's cheap when fishers flood the house with 4,000 to 6,700 units, and dear in the mornings"; "Don't post it now. It waits in the mail until the price recovers"; "If the floor is back near 3s or higher, I'll have you collect the mail and post." — T 00:01:29Z, 00:05:01Z
2. **11-29 18:09** re-offered the **Buy salmon** button after the player had already bought (it had not read the record). Player: "Are you not able to tell that I already bought the salmon?... I bought it like the moment you gave me the button." Agent: "I didn't read it before answering. From now on I read the trade record first, every time." — T 00:09:35Z, 00:16:21Z, 00:16:54Z
3. **11-29 21:08** (first scan hook wake, after building it): floor 2s 05c, 2,722 listed: "**We hold.** ... I'll check the next morning scan." Ran dips at 5.18 g: "Nothing else is worth buying." — T 03:08:01Z
4. **11-29 22:33** floor 1s 99c: "Buyers are still taking 200–700 an hour ... Nothing else in the scan is worth the fund's gold." **No dip screen was run on this wake** (tool calls: `/tmp/look.py 13760` and the strip read only). — T 04:32:32Z-04:33:22Z
5. **11-29 22:36** player: "You didn't have to buy immediately ... If you saw a pattern". Agent concedes "waiting for a flood would probably have saved about a quarter" and adopts "**Buy** in the evening, when 4,000+ are listed ... **Sell** in the morning, when the house is thin", written into N ("Timing") and the profile. — T 04:35:56Z, 04:36:14Z
6. **11-29 23:04** player: know the item before buying; agent researches salmon post hoc (web), "The plan doesn't change: hold the 225 and sell on a thin morning above 2s 26c." — T 05:04:19Z
7. **11-30 00:53** floor 2s 21c, 1,461 listed; N: "hold for 300+"; say: "**I'll tell you when a scan shows it at 3s or more, and that's the time to post.**" — T 06:52:59Z, 06:53:03Z
8. **11-30 08:14** scan (taken on Bank Fayth) floor 2s 56c, 680 listed: "**Time to sell the salmon.** It's the thin morning we were waiting for ... above our break-even of 2s 26c ... I'll price it from that fresh scan, not from this one." Two minutes later: "You don't need to scan again ... **Post 225 ... at 2s 55c each, for 12 hours.** That's 1c under the cheapest listing." The button was length 1 = **2 h**; corrected at 08:24 ("I told you ... 12 hours. The button posted it for 2 hours"). N's edit at 08:14 wrote "cheap side of the wall, 12 h". — T 14:14:43Z-14:24:31Z
9. **11-30 08:38** quick-scan wake: "The cheapest Raw Sunscale Salmon is ours, at 2s 55c, with 768 listed in all ... No one has undercut us." No dip screen. — T 14:38:11Z

**Market data the agent had (its own trace, T 00:04:04Z, `/tmp/cyc.py 13760`):**
- Salmon floors: 11-25 190-490; 11-26 169-319; **11-27 09:37 145 (2,952 listed)**, 18:26 160, 22:36 175; 11-28 00:52 514, 09:26 400 (837 listed), 11:12 586, then 497, 374, 388, 344, 290; 11-29 229, 299, 339 (09:56, 1,096 listed), 272, **215 at 17:59 with 2,209 listed**. Later: 205 (2,722), 199 (2,186), 221 (1,461), 256 (680 at 08:12). — T 00:04:04Z, 06:52:54Z, 14:14:23Z
- Per-pair inferred buyers at 08:14: "1.7h:25 1.4h:0 2.5h:68 2.2h:0 3.8h:0 1.8h:358 1.3h:602 8.0h:213 4.2h:0 3.8h:0 1.9h:694 1.2h:233 1.5h:450 2.3h:136 7.4h:269" (5 of 15 pairs zero). — T 14:14:23Z
- Order book at the post: "(256, 169), (257, 31), (259, 97), (260, 143), (274, 22), (275, 19), (299, 72), ..." — T 14:14:23Z

**Player corrections received (each caught by the human, not the agent):** record not read (re-offered a filled buy); deposits differ per item (11-29 20:22Z); buy timing (22:36); know the item before buying (23:04); "be mindful ... sometimes what the data on the service says isn't really what the data means" and the 40-60 leveling-phase thesis (18:00-18:03). — T

### Inferences
- **Abandoned exit plan.** The exit threshold drifted 300+ (18:00, N) → "near 3s" (18:16) → "hold for 300+" / "3s or more" (00:53) → posted at 255 (08:16). No turn states why 256 became acceptable; the only reason given is "above our break-even", which was never the plan's criterion. The research rule TR gives (relist at the median, 344 at buy time) was also not used. The 2-hour post means unsold units return in ~2 h, so "post into the thin morning" got two hours of the morning.
- **Inconsistent buy thesis.** The buy was justified as "a flood", but the agent's own definition of a flood was 4,000-6,700 listed; 2,209 were listed when it bought, mid-range. By its own later admission floods sat at 145-175. The thesis "dear in the mornings" rested on two mornings (11-28, 11-29) while its own trace shows the 11-27 morning at 145 with 2,952 listed — a counterexample on screen in the same turn.
- **Adopted a strategy its research measured as a loser.** "Buy evenings, sell mornings" is PB's "trade the clock" (median −3.3%, 41% positive, "Never"). The player proposed it; the agent agreed, wrote it as standing policy, and never cited PB/BT against it. TR, the distilled rules the agent reads, omits the clock rule, so the agent likely never saw it.
- **Concentration and sizing.** 48% of the fund in one item vs PB's median 0.13 g position and "about 20 buys a day"; the tool itself sized salmon at 4 units for that run. The agent applied only the "¼ of a day's buyers" cap (906/4 ≈ 226), using the tool's buyer estimate whose zero-heavy per-pair series it had itself called untrustworthy ("trust only steady departures").
- **Idle capital / no opportunity screen after the first buy.** `market.py dips` ran at 18:01 and 21:07 only; on the four later wakes (22:32, 00:52, 08:14, 08:38) it read salmon alone, yet at 22:33 told the player "Nothing else in the scan is worth the fund's gold" — an unsupported claim under money.md gate 4 ("Proof"). 5.18 g (52%) sat idle ~14 h.
- **Units errors in reasoning shown to the player.** "Buyers are still taking 200–700 an hour" (22:33) contradicts its own "about 900 a day" (it was 200-700 per 1.2-2 h scan pair); "12 hours" vs the 2-hour button. Both are money.md gate-1 ("Units") failures.
- **Forgetting the position.** Within 10 minutes of the buy it re-offered the buy button; the trade record was the fix, but on wakes while other characters were logged in the record it read was theirs, so position knowledge again depended on N.
- **"Sell-side" pricing undercut by 1 c**, against PB rule 8 (match, never undercut; newest-first order unmeasured on Forever). TR says only "Not measured: which of equal prices sells first", so the agent defaulted to the common undercut habit.

### Gaps
- Realized outcome unknown: the 2 h listing runs to ≈10:16 CST; the 08:38 save has no sold/expired rows. The ledger's net gold cannot be finalized yet.
- Whether the backtest's "clock" result would hold for salmon specifically (BT's clock sample is 3-5 days across all items) is untested; the claim here is only that the agent adopted a policy its own research rejected without weighing it.
- Thinking blocks in T were not read; reasons for the 08:14 threshold change may exist there unstated in `say` or N.

## Where a separate perspective would plausibly have caught a mistake

### Takeaway
Every correction in the record came from the player; the agent never reviewed its own decisions against its stated plan, its research, or the trade record before acting. At least six specific mistakes were checkable from data already in the agent's context at the time.

### Cited Findings
- **Skeptic at the buy (18:05):** the "flood" claim vs 2,209 listed and the agent's own 4,000+ definition; the morning pattern on n=2 with the 11-27 09:37 counterexample (145 c, 2,952 listed) in the same tool output; the tool's own size (4 units) vs the chosen 225. — T 00:01:29Z, 00:04:04Z, 00:05:01Z
- **Risk manager at the buy:** single item, 48% of fund, vs PB "median position was 0.13g and the largest 3.42g"; agent's own stated downside ("If salmon sinks [to 1s 45c] and stays, the loss is about 1.6 g") was a third of the fund's possible loss on one idea. — T 00:05:01Z; PB line 42
- **Research reviewer at 22:36 (policy adoption):** PB/BT "Buy evening, sell next afternoon ... Never" vs the newly written N "Timing" section. — PB line 22; BT line 167; N "Timing"
- **Plan-consistency checker at 08:14:** the stated exit "3s or more" (00:53) vs the post at 2s 55c, with no written reason; "price it from that fresh scan, not from this one" reversed two minutes later. — T 06:53:03Z, 14:14:47Z, 14:16:14Z
- **Execution checker at 08:16:** length 1 = 2 h in TR ("length 1 = 2 h, 2 = 8 h (inferred), 3 = 24 h") vs "for 12 hours" in the `say`; undercut 1 c vs PB rule 8. — TR; T 14:16:14Z
- **Bookkeeper at 18:09:** re-offering a filled buy; the record already showed it. — T 00:09:35Z, 00:16:54Z
- **Opportunity auditor on wakes:** "Nothing else ... worth the fund's gold" with no dips run. — T 04:32:32Z-04:33:22Z
- The money rules already ask for some of this ("Recheck the surprise. A result that changes the advice, either way, gets a second independent calculation before I say it") but it is self-applied, in the same turn and context as the decision. — [agent/money.md](../../../../agent/money.md) gate 6

### Inferences
- The failures cluster into: (a) plan drift with no record of why (exit threshold), (b) policy taken from a conversation without checking the research (clock trade), (c) bookkeeping/units slips (rebuy button, 12 h, "an hour"), (d) narrow attention on one position (no screen on wakes). (a), (b) and (d) are long-horizon failures that a reviewer reading N + TR + PB + the record at each decision would have flagged; (c) a mechanical checker (record diff, length table) would catch.
- A structural enabler: N is overwritten under a size cap, so a reviewer could not even see that the threshold had been 300+ unless it kept its own history; the plan's past lives only in the transcript, which compaction summarizes away.

### Gaps
- Whether a reviewer would have *changed* the outcome is unknowable from one trade; the evidence is that the checks were available and unrun.
- No data on how the agent behaves with multiple simultaneous positions; the fund has held one.
