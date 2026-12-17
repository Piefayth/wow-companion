# Market search trial

**Measured, passed on 2026-12-16.** The coordinator called variant A from
the strip's sandboxed agent Lua in the player's game at an open auction house.
Both calls returned full commodity results with status `ok`.

| Call | Item | Lowest (copper) | Listed |
|---|---|---:|---:|
| `WC.Market.Search({2589})` | Linen Cloth (2589) | 20 | 9,984 |
| `WC.Market.Search({2318, 4306})` | Light Leather (2318) | 39 | 18,102 |
| Same batch | Silk Cloth (4306) | 196 | 10,177 |

The house log (`tools/houselog.py`) showed one `SendSearchQuery` per item.
Answers arrived in 0.15–0.65 s and `THROTTLED_READY` in 0.67–1.13 s.
`C_AuctionHouse.IsThrottledMessageSystemReady()` was true after every search.
After a reload, a search with the house closed returned `closed` without a send.
`taint.log` showed nothing involving Market, the house or the searches.
It did show eight blocked `SetPreferredGamepadInteractTarget` actions from
module logging errors in the panel and binding paths (see the
[taint model](../taint-model.md)).

## What crosses the boundary

A direct agent browse went unanswered on 2026-12-05 and held the throttle
until client exit. Here the agent enqueues a look. `WC.Market.Search(ids, onAnswer)`
copies unique IDs from one dense list or a single number. A zero-delay Market
timer starts each item and Market's queue sends on its own turn. Overlapping
submissions get `busy`. The measurement covers these commodity searches only.

## Widget protocol for a repeat trial

1. Use a build containing the fix and a full UI reload. The queue, Trade,
   sandbox and gate live for the session. Use a persistent `module` step
   with name `market_search_trial` and code equal to the full contents of
   [market-search-trial.lua](market-search-trial.lua). The companion must
   regenerate the installed Modules.lua. A loose file or a one-shot Lua
   step will disappear from the trial on reload.
2. Close other live panels. While the house is closed, enter
   `/console taintLog 1` and then `/reload`. Confirm the module loaded.
   There is only one dispatch mode. Leave the Counter and Blizzard's
   shopping controls alone throughout.
3. Open the auction house. Wait for the automatic owned and bids reads to
   finish. Open the Companion Chat tab. Record the baseline with this
   **player chat command**, also used after each measurement.

```
/run WC.Say("AH throttle ready="..tostring(C_AuctionHouse.IsThrottledMessageSystemReady())..", Market ready="..tostring(WC.Trade.Ready()))
```

Both values must be true. The agent callback cannot attest to readiness
because the queue excludes agent code. If the baseline never clears, stop.
For an audit, run `python -I tools/guard.py tools/taint_audit.py` now.

## Measure one known commodity first

1. Ask the agent to draft a panel page holding the section
   `{"id":"trial","kind":"widget","name":"market_search_trial"}` and click
   **Search Linen Cloth** once. Check chat and the widget for item **2589**, its lowest buyout
   if present, listed count and a complete answer. A partial book, missing
   entry or any failure is inconclusive. Stop and capture the visit.
2. After settlement, repeat the player command above. Require both values
   true. If still waiting, record further samples without sending anything.
   One early false or nil cannot establish a wedge.
3. Compare the optional audit in this same session before reloading.
   Close the trial panel and house. Use `/reload` or logout to flush
   `Logs\taint.log` and Market's house log. Save the log and the output
   of `python -I tools/guard.py tools/houselog.py 1` before another visit.
4. Check the recorded visit, including owned and bids. Require an actual
   `SendSearchQuery 2589 ready` or `RefreshCommoditySearchResults 2589 ready`
   with a matching `answer: COMMODITY_SEARCH_RESULTS_UPDATED 2589` or
   `COMMODITY_SEARCH_RESULTS_ADDED 2589`. Check each additional
   `RequestMoreCommoditySearchResults` for the same ID and its own matching
   answer. Stop on a missing send, mismatched ID, missing evidence,
   `answer: none`, drop, error, unexpected traffic, or a related blocked
   action or taint involving Agent, Market or C_AuctionHouse.
5. Only after all checks pass, start a fresh visit with logging on and
   repeat the baseline. Use `/run WCMarketSearchTrialFollowup()`
   once. Repeat the same checks for **both** Light Leather (2318) and
   Silk Cloth (4306), in that order, including all batches and the separate
   player readiness check. Keep the second visit's evidence too.

## Failure and recovery

Invalid lists return false and deliver nil plus an error. For valid IDs,
inspect each result even on normal batch completion. `closed`, `combat` and
`busy` are refusals. `failed` includes preparation and house errors.
Only an explicit dropped message reports `dropped`. The ReadModel dispatch
budget (10 seconds) can expire during loading or waiting for a turn
(`unsent`). A sent request without an answer by the reply budget (5 seconds)
reports `unanswered` and leaves remaining IDs `unsent`. Neither deadline
measures throttle state. The send retains the wire until answer, error or
close. Delivery waits out combat and restrictions.

If readiness stays false, stop without retrying, browsing or shopping.
Capture the affected visit as above. Inspect
`python -I tools/guard.py tools/houselog.py --unanswered` as well. A persistent
wedge requires a **full client quit and relaunch**. A UI reload alone did
not clear the earlier wedge. Verify a fresh baseline before any future
measurement.

## Cleanup

Close the trial panel with `/run WC.Panel.Close()` and close the house.
After capturing the evidence, use a persistent `module` step with
`name="market_search_trial"` and `remove=true`. Turn logging off with
`/console taintLog 0` and `/reload` to clear the module's running code.
