# WoWSim frame budgets under shared load, 2026-12-20

**The premise that checklist `cache::scale` asserts wall time was false.**
All 19 frame counts matched exactly across seven runs. The slowest restore
took 898 ms with all 20 CPU tickets held. The same work took 283 ms on an
idle machine. Both peaked at 391,446 instructions on frame 17, 1,770 below
the limit. The reported 0.0012 ms overrun did not recur. Its cause remains
unknown.

## What the test measures

Paths below are relative to `crates/wowsim-core/` at `d3718a98d`.

- `src/vm.rs:418` defines `debugprofilestop()` as `debug.instructions() / 131072`.
  The VM counts Lua instructions across coroutines (`lua/build.rs:259`,
  `lua/src/count.h:97–115`). Waiting for CPU adds no instructions.
- `tests/checklist/main.rs:103–108` saves that clock before the fixture
  replaces it. `tests/checklist/cache.rs:170` calls `useClock()` to enable the
  counter and restore the saved clock before `scaleRestore()`.
- `tests/checklist/cache.lua:716–719` checks each full `TICK` against
  `WC.SLICE` (3 simulated ms). Division by 2¹⁷ is exact for these counts.
  The existing limit is therefore 393,216 instructions.

## Run comparison

Ran `wc-dev verify --suite checklist -- cache::scale --nocapture` on
`3ce77aef3`, whose tree matches `d3718a98d`. A temporary recorder appended
`ms * 131072` immediately after each original assertion. The Rust test
sampled broker status, UTC and Windows `GetSystemTimes` around the restore
and page navigation. The uninstrumented test passed again after removing
the recorder.

| Run | Restore start UTC | Tickets held at start/end | Waiting at start/end | CPU idle during restore | Elapsed |
| --- | --- | ---: | ---: | ---: | ---: |
| 7, idle | 08:46:58.561 | 10 / 10 | 0 / 0 | 95.0% | 283 ms |
| 2, loaded | 08:39:30.128 | 20 / 20 | 5 / 4 | 64.0% | 898 ms |

The idle designation uses measured CPU activity. Windows reported 97.2%
idle before run 7 and 96.0% afterward. No other build or verification job
was visible in either process snapshot. The broker still reported nine
tickets held at rest, plus one during the test.

| Frame | Idle instructions | Loaded instructions |
| ---: | ---: | ---: |
| 1 | 328177 | 328177 |
| 2 | 328173 | 328173 |
| 3 | 261582 | 261582 |
| 4 | 333547 | 333547 |
| 5 | 330600 | 330600 |
| 6 | 330359 | 330359 |
| 7 | 330359 | 330359 |
| 8 | 331126 | 331126 |
| 9 | 330624 | 330624 |
| 10 | 330373 | 330373 |
| 11 | 330373 | 330373 |
| 12 | 330627 | 330627 |
| 13 | 330893 | 330893 |
| 14 | 329868 | 329868 |
| 15 | 331708 | 331708 |
| 16 | 331705 | 331705 |
| 17 | 391446 | 391446 |
| 18 | 329877 | 329877 |
| 19 | 386980 | 386980 |

## Wall-clock assertions in the sim suites

**None.** The four test paths that read `WOWSIM_WALL_MS` use the results
only for diagnostics.

| Test path under `tests/` | What happens to elapsed time |
| --- | --- |
| `addons/arrow/follow.lua` | Records arrow and job times in columns 30 and 31. The ride assertions ignore both columns. |
| `addons/arrow/plan_replay.lua` | Returns total and worst elapsed times. Tests check directions, routes and simulated frame counts. |
| `addons/load_all/drive.lua` | Reports elapsed handler times. The watchdog and peak comparisons use instruction deltas, as does `src/offline/reload.lua`. |
| `checklist/compendium/travel.lua` | `packs.rs:59` binds `cpu=WOWSIM_WALL_MS`. The fixture returns encode and decode times. Assertions cover count, page size, successful decoding and encoded size. |

The Rust sweep found HUD timing printed in `tests/addons/arrow/navigation.rs`,
a timestamp for a temporary directory in `tests/lua.rs` and immediate lock
deadlines in `tests/agent/preview.rs`. The lock test checks availability
before and after the holder exits. None compares elapsed time to a limit.

The latency suite enables instruction counting in `tests/sim/latency.rs`.
Its press and peak budgets use addon instructions. The stream suite measures
VM instruction deltas, and the market fixture derives its clock from
`debug.instructions`. No performance threshold needed changing.
