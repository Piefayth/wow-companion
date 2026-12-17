# Following the navigation arrow

15 December 2026 · Navigation at `374806d7` · Offline review on `review/nav-experience`

**Fix passage completion first.** At three surveyed crossings the arrow can decide that the player has already left the passage while standing exactly at its entrance. Both directions failed on all three. The full walk to the Menethil boat lost its line and needle for the remaining 376.5 seconds of the simulation.

**Keep the new transport pricing.** All 17 timing comparisons went the right way under the shipped prices. Getting a direction, keeping it across a gap and actually reaching the boarding point are the remaining problems. No addon code, saved state or gate changed.

## What the player would see

The private run is `S:\wc-think\nav-experience\review.json`. It contains one score per trip, route history, contact results, recorded poses with the displayed world heading in radians, and the last rejected synthetic step where applicable. `review.txt` is the short listing. The full run took 92 seconds under the shared guard, including compilation, with 187 MiB peak reported. The two inputs answer different questions.

| Measurement | Recorded positions | Following the needle |
|---|---:|---:|
| Trips / frames | 92 / 166,777 | 78 / 347,496 |
| Visible needle frames | 102,870 | 254,800 |
| Frames waiting for the first direction, including unsuccessful starts and landings | 63,081 | 51,389 |
| Later gaps / recoveries / line withdrawals | 3 / 2 / 3 | 3 / 1 / 3 |
| Frames in those later gaps / longest gap | 734 / 615 | 41,236 / 22,590 |
| Faded visible needle / missing or mismatched line head while visible | 0 / 0 | 0 / 0 |
| World reversals in one frame / at the incident recorder cadence | 0 / 1 | 0 / 4 |
| Needle / line head behind last displacement, frames | 28 / 39 | 54 / 80 |
| Replacement routes / replacements keeping the same non-walk steps | 37 / 37 | 20 / 20 |

Arrival and boarding can legitimately have no needle. Riding time is charged separately. These counts describe the harness. In particular, time held between breadcrumbs is not a measurement of how long the HUD was blank in game.

**Recorded walks.** The verified Harvest snapshot contained 70,881 `at` records. I used the portion with millisecond positions and service interactions, keeping 759 positions across 92 trips ending at service windows. For each sequence I asked the arrow to take the player to the actual location of that interaction. Harvest does not say whether the player was asking for directions or what they were trying to do. This is a replay of a newly assigned destination. It is biased toward services, including repeated Orgrimmar mailbox and auction visits.

The 667 displacements totalled 6,919 straight-line yards over 2,772.045 elapsed seconds. On 409 departures a needle was visible at the sample. It pointed into the forward half-plane, including its boundary, relative to the next displacement 386 times and the opposite half-plane 23 times. There was no needle on 258 departures, including cold starts. A bend between samples can explain disagreement. Of 92 runs, 55 displayed a needle at some point. For the 52 with an initial planner quote, elapsed time was 1,724.20 s against 460.32 s quoted. The difference includes standing and unrelated activity. In `auctioneer-475651` alone, 225.53 s elapsed on a 0.032 s quote.

**Synthetic walks.** 50 reached the follower's near-end condition and one reached a dungeon entrance. Eight hit the repeated-plan condition, 13 stopped on a rejected mesh step, and six reached the observation limit. This is a deliberately adversarial set, including six probes of the three overlapping passage endpoints. Total simulated movement was 27,666 yd. The 51 finishes took 10,613.27 s including transport and startup, 34.01 s above the combined planner quotes. Excluding failed trips from that comparison matters. The Barrens road took 291.28 s following normally, 291.62 s after standing, 291.52 s after the wrong turn and 146.77 s with mounting. The Wailing Caverns approach took 194.65 s against 192.38 s quoted.

## Problems in order of player cost

I put complete loss of guidance with a reproducible cause first, followed by losses conditional on missing observations, then collision-model failures and visible disruption. There is no conversion from a flicker to seconds.

### 1. The passage can finish at its own entrance

Run `pier-lip`, `pier-return`, `passage-3-1`, `passage-3-2`, `passage-10-1`, `passage-10-2`, `passage-12-1` and `passage-12-2`. All eight had exact start and end contact. All eight repeatedly published a plan without ever showing a direction, including a second run (`lips.json`). The pier-to-dock trip had a 9.00 s route. In a diagnostic run without the repeated-plan stop (`focus.json`), it published 11,696 plans in 400 seconds without moving. The scoreboard stops at the repeated-plan condition.

* Menethil's south pier has 0.50 yd between stops and a 0.50 yd half-width. The Hyjal tunnel has 0.25 / 0.25 yd and Maraudon 0.25 / 0.50 yd. See `addon/WowCompanion_Travel/Travel.lua:185,201,205`.
* `Walk.lua:2832` checks the surveyed strip. `addon/WowCompanion_Nav/Arrow.lua:1076-1084` uses its half-width again as an exit radius. At the near stop the exit test already succeeds, so steering returns nothing. Lines 1504-1506 request a replacement. Lines 1030-1041 can publish it on unchanged starting contact without proving it can steer. Lines 1615-1623 withdraw the line and needle.
* On `harbor`, the 296.20 s plan included boat 292. At approximately (-3884.46, -659.93) the follower was still on the near side of the seam. The last target was the other lip (-3884.5, -659.5). The HUD spent 22,590 frames saying “Finding direction...” and never boarded. A stationary exact lip can replan continuously, while a point inside the gap may lack a legal new start.

**Proposed fix.** Give the directed passage ownership of the handoff. Keep steering to the exit while inside the surveyed strip until the outgoing walk can actually take over on its surface. Use the same steering proof for publishing a replacement as for keeping it. A smaller radius still confuses lateral clearance with progress.

### 2. Missing height and rejected service contacts prevent a start or strand the player

37 replays never displayed a needle. 22 asked for a floor, nine rejected the destination surface, five reported no footing and one ended during initial planning. These are distinct failures with different evidence.

* In `gossip-455805` the needle and line vanished at 12.69 s and stayed gone through the interaction at 22.88 s on Thunder Bluff's spiral. The last 12 samples say “Need your floor”. In `lift`, the follower rode lift 4171 then lost the needle near (-1191.47, 29.38) for 310.75 s. The generated `approach-43` and `approach-389` starts had multiple floors with no measured height, so the entire 400 s runs waited. `Walk.lua:956-960,1161-1169` refuses ambiguity. `Arrow.lua:852-879,1484-1488,1524,1569-1572` retries height and withholds a start. The harness supplies only available heights. A missing journal measurement cannot establish a live probe failure.
* `mailInfo-493829` ended at (1660.40, -4429.80, 17.1). Fresh location returned no surface. Of 625.97 s elapsed, the first 621.90 s contained no new recorded position. Do not count that interval as walking time lost. `auctioneer-475440` had the inverse problem, unsupported start and exact goal. `Walk.lua:949-969,3219-3228,3285-3288` requires support for a measured pin. `Arrow.lua:1009-1013` cannot launch a walk from a projection.

**Proposed fix.** For the spiral, carry the proven entry surface through a surveyed crossing and bind the exit to its outgoing contact. For the service points, compare the recorded height intervals against the collision bake at the failing coordinates. Repair missing floor geometry or use verified interaction surfaces for that service. Keep ambiguous floors unresolved until measured. A replay with a measured start and landing height would separate a live height failure from sparse recording.

### 3. A needle can remain visible without a traversable next step

All five coast variants stopped. In `coast-follow`, after 55.58 s with 741.90 yd left, facing and displayed needle agreed at (-66.666632, -4791.145799), aiming toward (-305.208333, -4814.062500). The forward ray covered zero of that segment. `t303-2-1` chose the faster swim but stopped with 10.94 yd of its current approach left. `gnomeregan` and `to-flight` ran to the horizon with the needle still visible, never getting closer than 57.83 and 33.74 remaining route yards on their last walking legs. There were no exact same-route coordinate revisits after movement. A near-stationary slide can escape an exact-repeat test.

`Walk.lua:2800-2826,2994-3060` chooses and prunes corners. `Walk.lua:2560-2613` raycasts through portals and stops at a speed change or an impassable edge. The harness checks horizontal support and projects attempted steps at `crates/wowsim-core/examples/nav_experience/hud.lua:134-165`. Vertex contact and the game's wall sliding remain uncertain. This is a reproducible mesh disagreement, with client collision still unverified. Replay the saved pose and next corner against swept collision. If the obstruction is real, keep the intervening portal until the outgoing segment is traversable. If collision is clear, correct the mesh seam or shared-vertex traversal. Do not tune the spring from these stops.

### 4. Route churn and short outages are different

Seven recorded trips account for all 37 replacements. 36 were labelled “compare trips” and one “lost route”. `gossip-474771` had 11 replacements in 82.09 s and a two-frame gap. `gossip-448445` had eight and a 117-frame gap starting around 16.65 s. All kept the same sequence of non-walking steps. `Arrow.lua:1611-1614` challenges a corridor after a departure. Lines 1185-1207 and 1513-1516 decide whether a competing way wins. A new route object can reuse exactly the same drawing at lines 1113-1147.

**Proposed fix.** Compare remaining geometry and the next instruction at adoption. Preserve the published guidance when both are identical, and record the old and new prices, bearings and reason on a genuine change. The counts alone do not justify increasing the one-second reversal veto.

## Transport audit

Twenty cross-map comparisons boarded a service. In the 17 same-map tests, 15 took the faster ride and two declined a slower boat. Six master pairs and both tram directions were included. No priced direct alternative beat the initial plan in these cases.

| Case | Ride including approach where applicable | Ground alternative | Outcome |
|---|---:|---:|---|
| `t301-2-1`, Undercity to Grom'gol | 217.31 s | at least 2,066.85 s walking | Zeppelin |
| `t303-1-2`, Feathermoon pier | 164.75 s | 221.02 s | Boat |
| `t303-2-1`, reverse | 284.39 s | 221.02 s | Swim selected, later step blocked |
| `ferry-mounted`, Feathermoon master | 178.06 s | 145.84 s | Swim, finished in 150.37 s |

Direct prices come from `Travel.lua:98,117,339` and the tram transfer. Cross-map travel has no direct walk. For same-map pairs, straight-line distance at the fastest locomotion speed bounds an unassisted walk from below. Where that cannot decide the comparison, a fresh plan without a side or masters removes ships, tram and flights while retaining public lifts and passages. The mounted test adds the approach to the pier. Transport time is the quoted fare in seconds, with a taxi or loading transition and a fresh plan on landing. No departure phase or actual vehicle motion was measured. Vessel speed (30 yd/s), the tram's extra 25 s and the loop wraps of 293 and 303 still need timed observations.

## Measurement contract and rerunning

* The launcher uses the verified Harvest reader, `tools/nav/walkedpath.py` whole-map conversion and the Arrow stand-in. A Rust example hosts the shipped Lua 5.1 planner, Arrow, Background, Travel and Walk on maps 0, 1 and 2991. Each trip starts cold. The follower tests horizontal support with `T.Sight` and `T.Locate`, including reverse rays at shores and vertices, and allows crossings inside surveyed passage strips. It has no game physics. Recorded sequences break on non-chunk session boundaries, instance and travel events, invalid positions, map changes or non-increasing clocks. They start at the previous interaction or the first usable sample and end at the next interaction. The last pose is held between observations. Height arrives only at measured points. Speeds use the latest recorded change or 7 / 4.72 yd/s. Historical flight knowledge and casts are unknown and omitted.
* At 60 Hz the synthetic player follows the displayed needle with the 180°/s keyboard turn used by `tools/arrow_follow.py`. The perturbations specify player inputs. After one second of steering the player stops for half a second, makes a quarter turn, or mounts at 14 yd/s. Overshoot holds the old heading for half a second at the first target change. Cases also cover both factions, ghost override, a recorded inn landing, Hearthstone and dungeon entrances. A blocked step stops on an identical rejected pose, heading, target and route with no pending runner. Three identical stationary lost-route publications without steering inside five seconds use the thrash window at `Arrow.lua:1538-1545`.
* The follower uses the existing 3 yd near-end convention and 400 s horizon excluding carried time. The addon's exact arrival condition is separate at `Plan.lua:23`. “Best” is the unsliced production plan at the start, respecting reachable surface and drop policy, with immediate mounted speed for mount comparisons. The benchmark measures the planner’s own cost model. It cannot establish a global optimum or predict actual travel time. A moving corridor can shorten a quote. A failed trip has no finish-time delta.
* A gap is a visible-to-hidden transition during guidance, a recovery the return of the needle. A line loss measures withdrawal at the Pins boundary. A stale head is detached, on the wrong map or different from the current needle target. Behind means a negative dot product with the last displacement. This includes legitimate turns. A reversal is over 90° of world bearing, sampled both frame-to-frame and at the first frame at least 0.2 s later as in `tools/test_arrow_incidents.py`. Fading counts visible needle body alpha below one (`Arrow.lua:1653` uses 0.65 for an unmapped bearing). No faded needle was observed. Screen compositing and live flicker remain unverified.
* Frame cost is elapsed wall time around Arrow OnUpdate and the real Background runner (`Background.lua:222`), separately. The latter includes planning, map loading and paint. These timings exclude movement and the post-run comparisons. Recorded means were 0.097 / 0.052 ms, synthetic 0.078 / 0.033 ms. Combined work exceeded the 16 ms spike marker from `Arrow.lua:1663` on 79 recorded frames and 80 synthetic frames. The respective peaks were 40.37 and 90.26 ms. Shared-machine preemption affects both peaks and slice counts. Per-trip p99, totals and maxima are in the JSON. No GPU cost or client CPU claim.

From the review worktree in PowerShell, the serial guard changes directory, so pass the absolute launcher path.

```powershell
$queue = 'S:\wc-think\review-swarm-1215\serial.py'
$tool = (Resolve-Path tools\nav_experience.py).Path
$dir = 'S:\wc-think\nav-experience'
python $queue python -B $tool --list
python $queue python -B $tool pier-lip pier-return t301-2-1 t303-1-2
python $queue python -B $tool --walks "$dir\walks.json" gossip-455805
python $queue python -B $tool --walks "$dir\walks.json" --json "$dir\rerun.json"
python $queue python -B $tool --capture "$dir\new-walks.json"
```

Omit `--walks` for synthetic only. Capture writes a new private file and exits. Keep the frozen input for before/after comparisons. Only the report and tools belong in Git.

**Gate candidate.** Assert a steerable first direction from both exact lips of passages 3, 10 and 12 and both pier approaches, then check that a crossing hands off on the far surface. The same eight failures reproduced after a warm build. Add the two directed ferry choices and the mounted approach to a semantic check. Assert the decisions independently of timing. The three native metric tests passed. Leave journal, wall times and end-to-end driving on demand. No gate was added.
