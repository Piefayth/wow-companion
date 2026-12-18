# The checklist, quest states and phasing

Proposed 2026-12-02. Step 1, the recording, is built (Harvest schema 7, §9: what was measured
and how it differs from §4); the rest is a design on paper. It
continues `player/research/data-harvest/plan.md` (the store with confidence, the generated
checklist, rules T1 to T5) and uses its marks: **[M]** measured in this repository, **[C]** read
in another addon's code, **[D]** read in the client's API documentation, **[I]** inferred and
still to be measured. Every figure marked [M] without another date was measured on 2026-12-02
from the installed game (build 71139, Polestar 0.4.4.2) and this install's journal (94 chunks,
16,871 records, 652 KB).

The player's ask: "can't we reason about npc quest states in a more useful way — like have you
talked to the npc in every quest state (or, based on your completed quests, the ones that were
possible for you anyway) — same sorta thing when it comes to phasing right".

## 1. In plain words

**What is wrong today.** A quest giver's task is done the first time a window listing its quests
is recorded (`TaskRules.lua:199-204`, `f.offers`). But a giver shows only what this character can
take at that moment. Dendrite Starblaze in Moonglade is the plain case, from Polestar's data: he
takes "A Lesson to Learn" (27), then gives "Trial of the Lake" (28), later takes "Trial of the
Sea Lion" (30) and gives "Aquatic Form" (31). One visit records one of those four moments, and
the checklist calls him finished. This is the usual case, not a corner: of the 5,416 places
where Polestar's data says a creature starts a quest, 3,012 (56%) have a prerequisite, and 1,148
of the 1,966 quest-giving creatures (58%) have at least one such quest [M].

**What I would build.** Three things, in this order.

1. **Harvest writes down who the character was, as it changes**: which quests are done, which
   are in the log and whether each is ready to hand in, the level, the reputation standings.
   Today the journal holds none of the first two. With them, every list a giver ever showed can
   be read later as "this is what a character in *this* state was offered". This comes first
   because it cannot be made up afterwards: a list recorded without the character's state is
   evidence half lost, and the lists began being recorded today (schema 6).
2. **A giver's task becomes "is there a state of this giver you can see right now and nobody
   has recorded?"**: a quest that should be on offer now (you finished what it needed since you
   last looked), or a quest in your log that is ready and whose hand-in window at this NPC is
   not recorded. One visit always finishes it, whatever the visit shows; it never asks you to
   accept, complete or spend anything. What you cannot see yet (it needs a quest you have not
   done, a level, a standing) is listed as information with its reason, and blocks nothing.
3. **Disagreements become facts, on the PC**: "the database expects quest Y here for a
   character like this; the list read on that day did not hold it" and "this giver offered a
   quest the database does not know" are kept with their evidence and counts, never as a
   verdict about who is wrong.

**Phasing is the same idea applied to the ground**: stamp every sighting with the character's
quest state, and compare what a cell showed before and after a quest. I would not generate
"walk it again" tasks from a guess about where phases are. The data to compare accrues from
ordinary play once the state is recorded; a re-walk task appears only when a comparison has
found a difference worth confirming. What a single character can prove about a phase is
limited, and section 6 says exactly how limited.

**What it costs.** About 10 KB once per character and a few hundred bytes per quest handed in,
against a journal that grows 7 KB per 15 minutes today. One API call nobody here has measured
(`C_QuestLog.GetAllCompletedQuestIDs`) carries most of it, so step 0 is measuring that.

**The decisions this asks for are in section 10.**

## 2. What is true (checked)

### 2.1 What Harvest records about quests today

| Record | What it holds | Where | What it lacks for this |
|---|---|---|---|
| `offer` | per giver and window kind (gossip, greeting, detail): each quest's ID and `offer` or `active`; written when the list changes in a session | `Offers.lua:12-21`, `:34-35`, `:53-54`, `:59`; `Model.lua` FIELDS/ROWS | whether an active quest is ready to hand in (`isComplete` is in the same row the code already reads [D], unread); the character's state |
| `handin` | at the reward window (`QUEST_COMPLETE`): quest, who takes it, items asked, currencies given, "whether or not the player then completes it" | `Handins.lua:25-37` | it is the window, not the turn-in: **nothing in the journal says a quest was completed** |
| `quest` | the unfinished *item* objectives in the log (`quest.index`), on change and in each header | `Quests.lua:8-21`, `Journal.lua:53` | the log itself: a quest with no item objective is invisible; no accept, no ready |
| `session` header, every chunk | level, class, race, faction, professions and ranks, time | `Journal.lua:47-54` | completed quests, reputation; level between headers (a level gained mid-chunk is unseen for up to 15 minutes) |
| `dialog` | a window opened on a giver, with the player's place | `Units.lua:59-66` | which of greeting, detail, progress or complete it was (`what = "quest"` for all four) |
| `unit` | a creature seen, **once per creature GUID and way of seeing per UI session** | `Units.lua:46-47` | a second look at the same living creature later in the session writes nothing (section 6) |
| `questline` | the quests the map says are on offer | `Questlines.lua` | **Forever supplies none**: 837 lists read, 0 holding anything (m16) [M]. The map never tells us what is offered; only the giver's own window does |

No `offer` record exists yet: the save is still schema 5 and holds none (`harvest.py offers`:
"no giver's window has shown it yet") [M]. So no claim below about what Forever's quest windows
do is measured here; each is marked.

The journal's quest evidence so far: 70 `handin` records of 66 quests, every one a quest
Polestar's data has, every one handed to the creature that data names as its ender (0 of 69
differ; one record carried from the old FavorLog has no quest); 60 givers with quest windows,
55 creatures all known to the data as givers or enders, 4 objects, 1 item [M].

### 2.2 What the game tells an addon about a quest

| Question | API | Tier (`docs/api-surface.tsv`) | Standing |
|---|---|---|---|
| Is quest q done, now? | `C_QuestLog.IsQuestFlaggedCompleted` | read; 42 Blizzard uses in Forever | [M] in use here (`Tasks.lua:54`, `Errands.lua:121`). **Only now: no API gives when** |
| Every done quest, now | `C_QuestLog.GetAllCompletedQuestIDs` | **dormant** (documented, no Blizzard caller in Forever) | [D]; [C] Polestar calls it guarded (`Quests/QuestDB.lua:768-773`, used at `Quests/Tracker.lua:1099`) and Polestar Recorder tracks it as a stream (`addons.md:712`). **Never called by us: unmeasured** |
| Is q in the log; ready? | `C_QuestLog.IsOnQuest`, `IsComplete`, `ReadyForTurnIn`, `GetInfo` | read | [D]; `GetInfo` [M] (`Quests.lua:11`). [C] the ready flag has been seen set with an item line at 0/1 (Polestar `Core/Compat.lua:470-477`) |
| A quest was accepted, removed, turned in | `QUEST_ACCEPTED`, `QUEST_REMOVED`, `QUEST_TURNED_IN` | events, documented | [D]; `QUEST_TURNED_IN` [M] in use (`Tasks.lua:46`) |
| What a giver offers now | `C_GossipInfo.GetAvailableQuests/GetActiveQuests` (rows: `questID`, `isTrivial`, `repeatable`, `frequency`, `isComplete`), `GetAvailableQuestInfo`, `GetActiveQuestID`, `GetActiveTitle` | read | [D]; read by `Offers.lua` since today, no record yet |
| Why a quest is *not* offered | nothing | | **Unknowable from the client.** No API states a quest's prerequisites, level need, standing need or exclusive group; plan.md §7 already lists "quest conditions" as not exposed. A refusal's error number (plan's `refuse` record, unbuilt) is the only shadow |
| Which phase the character is in | nothing | | `UnitPhaseReason(unit)` says only that a *party member* is out of phase, and is secret under restriction; the `cell` line's "phase if the API names one [I]" in plan.md has no API behind it |
| Which layer | nothing; the creature GUID's server and zone parts change with the layer | | [C] LayerSwap (`LayerSwap.lua:2093-2097`, its own measurement, 2026-09-19). Harvest drops those parts by its privacy rule (`Core.lua:41-57`) |

Three cautions about the done flags, all read in Polestar's code, none measured here:
- a quest can be past and never flagged ("Seeking the Kor Gem", `Core/Engine.lua:166-169`);
- a repeatable quest is never flagged (`Core/Engine.lua:5810`);
- flags may exist per account (`IsQuestFlaggedCompletedOnAccount`, 2 Blizzard uses in Forever):
  whether Forever hides a quest because another character did it is unknown [I].

### 2.3 What Polestar knows (the only database of quest conditions here)

The installed game has **two** Polestar quest sets, with the same 6,196 quest IDs [M]:

| | `Polestar_QuestDB` (`Polestar.QuestDB`) | `Polestar_Codex` (`Polestar.Codex`, what `Sources.lua` reads today) |
|---|---|---|
| Starters, enders (creature, object), start item | yes | yes |
| Level, minimum level, race mask, class mask, faction | 6,174 / 6,073 / 3,943 / 1,087 / 3,950 quests | the same fields |
| Prerequisites, every one needed | `preAll`, 146 quests | `pre`, 169 quests |
| Prerequisites, any one needed | `pre`, 3,058 | `preAny`, 3,045 |
| Exclusive quests | `excl`, 616 quests, 2,140 links; one-way for about 1 in 15 (`QuestDB.lua:594-596`) | `closedBy` (the same links turned round), 735 quests, 2,357 links: every `excl` link and 217 more |
| Profession | `skill`, 230 | `skill` and rank, 230 |
| Reputation standing | none | `repFaction`, `repStanding`, 405 quests, documented as "the standing its *rewards* need" (Polestar's `tools/lib/codex/pack.js:62`): **not clearly a condition to be offered** |
| Holiday | `holiday`, 342 quests; Polestar never calls one available (`QuestDB.lua:484`) | none |
| Repeatable | none | `repeatable`, 905 |
| Parent that must be in the log | none | `parent`, 43 |
| Handed in at one talk, never in the log | none | `direct`, 772 |
| One of a rotating set | none | `rotation`, 4 |
| "No recording has shown it on Forever yet" | none | `unseen`, 55 (all Forever's own) |
| Never flagged; proven done by a later quest | `doneBy`, 1 | none |
| A vendor that sells only after a quest | | `vendorAfter` on the creature (already used: `Sources.lua:101`) |

- **The two disagree with each other**: the any-one-of list differs for 14 quests and the
  every-one list for 24 [M]. A database is a claim, and here are two versions of it.
- **Breadcrumbs are dropped from both** by Polestar's compiler ("breadcrumbs are in neither",
  `QuestDB.lua:303-304`). The breadcrumb mark survives only in the source tables on the PC
  (`S:\github\polestar\forever-db\data\quest_prereq.jsonl`, GPL-3.0).
- **Forever's own quests are in it**: 1,826 quests with IDs from 60,000 (to 99,670), 887 of
  them with a prerequisite, 57 with no known starter [M]. So "a quest the database does not
  know" will be rarer than "a quest the database has wrong". The client's own `QuestV2` table
  lists 6,626 quest IDs and nothing else about them (`fields.md:91`): at least 430 IDs exist
  that Polestar's data lacks.
- **No phases anywhere**: no field of either set, and nothing in Polestar's documents, names a
  phase or a condition on a spawn (searched) [M]. `vendorAfter` is the single "changes after a
  quest" fact it holds.
- **Sources of the data**: pfQuest, QuestieDB (Questie-Forever), two web databases, the client
  tables, and Polestar's recordings (`Polestar_QuestDB/LICENSE-DATA.txt`). Classic's conditions
  carried over, corrected by hand where a player reported one.
- Polestar has the availability rule as a function taking the state as arguments:
  `Q.CheckAvailable(id, ctx, isDone, isOn, opts)` (`QuestDB.lua:503-548`: eligibility, done, in
  log, minimum level, grey, every-one and any-one prerequisites, exclusives, skill). It reads
  `Polestar_QuestDB`, which loads only while one of Polestar's own quest features is switched
  on (`Q.IsWanted`, `QuestDB.lua:787-793`), so the checklist cannot count on it being loaded.
  Race masks go past 32 bits (Skyborne's two bits are 2^32 and 2^33; `QuestDB.lua:450-455`).

## 3. The fact we want

For a giver X and a quest q, the fact is **a table of observations: what X's window showed for
q, against the state the character was in for q at that moment.**

What a window can show for q:

| Shown | Read from |
|---|---|
| `offer` | the gossip window's available list, the greeting's available list, or a detail window |
| `active` | the active list, not complete |
| `ready` | the active list, complete (`isComplete`; `GetActiveTitle`'s second value), or the reward window (the `handin` record) |
| absent | a whole list was read (no ID hidden) and q is not in it |

The state the character is in for q, from Harvest's own records plus, where a database is
installed, its conditions:

| State | Means | Known from |
|---|---|---|
| `done` | flagged completed | the completed set (new record, §4) |
| `held` / `ready` | in the log, not complete / complete | the log (new record, §4) |
| `open` | not done, not in the log, and every condition the database names is met | the conditions below |
| `before` | a named condition is not met | the same, with which one |
| `closed` | it can never be offered to this character: wrong class, race or side, or an exclusive quest was taken | header; database |
| unknown | no state was recorded at that time, or no database | |

"Possible for you at that time" is `open`. What goes into it, one condition at a time:

| Condition | The requirement comes from | The character's side comes from | How far to trust it |
|---|---|---|---|
| Prerequisite quests | Polestar (two sets, disagreeing on 38 quests) | the completed set; **when** each was completed only from the day Harvest starts recording it. Everything done before is "done by the first snapshot's time", no earlier date exists anywhere | the requirement is a claim; the completion is the game's word, with the never-flagged caution |
| Level | Polestar `minLevel` | header per chunk; a `level` line at each level gained (new) | Classic's value carried over; the level itself exact |
| Class, race, side | Polestar masks and faction | header (`class`, `race`, `faction` as IDs) | the mask is exact arithmetic; whether Forever kept each restriction is a claim. The header's race ID to mask bit for Skyborne is [I] |
| Reputation | Codex only, 405 quests, and documented as what the *rewards* need | not recorded today; a `standing` record (new) | **weak on both sides.** I would record the standing and show the claim, and never let it decide `open` until a discrepancy pass says the field behaves as a condition |
| Profession | both sets, 230 quests; Codex has the rank | header `prof` | fine at chunk grain |
| Exclusive groups | `excl` / `closedBy`; one-way 1 in 15; the two sets differ by 217 links | completed set and log | the least reliable list; a miss shows as "expected, not shown" |
| Breadcrumbs | not in the installed data | | **unknowable in game.** A breadcrumb that has closed looks like "expected, not shown". On the PC, forever-db's mark can explain it |
| Holiday and event quests | QuestDB `holiday`, 342 | the header's date; no table says when an event runs | never expected; when one is offered that is recorded like any offer |
| Repeatable, rotating, daily | Codex `repeatable` 905, `rotation` 4; the gossip row's own `repeatable` and `frequency` [D] | | a repeatable is `open` again after `done`; what a rotation offers today is unknowable |
| Parent in the log | Codex `parent`, 43 | the log | fine |
| Started by an item | 486 quests, 406 by an item only | the giver is the item (`offer` with an item source; one seen so far) | never a task: it would ask for a drop (T2) |
| Time of day, hidden server flags, phases, account-wide completion | nothing | | **unknowable.** They surface only as discrepancies |

So `open` is always "open *as far as the database's named conditions go*". The design never
treats it as truth: it decides where a visit is worth asking for, and what a visit's result is
filed as.

## 4. What Harvest must record that it does not

Journal schema 7. Each is IDs and numbers only, read without changing anything, through
`H.Read` like every other read.

| Record | Written when | Fields | Size |
|---|---|---|---|
| `done` | at login and reload; after `QUEST_TURNED_IN`; when the log's set of quests changes; at each chunk's start | the quest IDs **added to and removed from** the completed set since this character's last `done` line; the first one is the whole set, marked as the base | base: one ID per completed quest, about 6 bytes each. Unmeasured for this character; a level 58 with several hundred quests is 3 to 9 KB, once. Then about 10 bytes a quest |
| `log` (replaces `quest`) | when the log's quests or any one's state changes | per quest: ID, `held` or `ready`, its open item objectives (what `quest` holds now) | up to about 200 bytes a change; a handful an hour |
| `level` | `PLAYER_LEVEL_UP` | the level | 10 bytes |
| `standing` | login; when any faction's standing (not its points) changes | faction ID and standing, as the reputation list gives them; marked partial when a header is collapsed, since a collapsed header hides its rows [I] and Harvest expands nothing | about 300 bytes |
| `offer`, widened | as now | each row's state gains `ready`; a detail, progress or reward window that opened with no list window before it in the same talk is marked `direct`; the gossip window's option IDs (`gossipOptionID`, numbers [D]) | a few bytes |
| header | each chunk | `log` in place of `quest`; a session-local layer number (§6) | 150 bytes |

Why these shapes:
- **The completed set as changes, not snapshots.** A snapshot in every header would be 3 to 9 KB
  every 15 minutes, more than the whole journal writes now. The character's last written set
  is kept in `HarvestCharacterDB` so the next login writes only the difference: that also
  catches what happened while recording was off or on another PC, and flags the server set
  with no turn-in at all (hidden tracking quests, which is what a phase would key on if
  Forever has any).
- **A turn-in needs no record of its own**: a quest leaving the log while entering the
  completed set is a turn-in; leaving without entering is an abandon; who took it and where is
  the `handin` line just before. `QUEST_TURNED_IN` is only a moment to sample, needed because
  772 quests are handed in at one talk and never enter the log.
- **`log` replaces `quest`** rather than sitting beside it: one record of the quest log, with
  the item objectives the loot denominator already reads in it. `harvest.py` and `Records.lua`
  keep reading the older schema's `quest` lines, as they do every older schema.
- **`direct` exists because of a hole in today's rule.** A detail window "is not the list, so
  it does not finish the task" (`TaskRules.lua:97`). On Classic's servers a giver with exactly
  one quest and no other gossip opens that quest's window with no list at all [I, from the
  open-source server code; unmeasured on Forever]. If Forever does the same, a one-quest giver
  can never be finished today, against T2. A window that opened directly *is* the whole list.
- **Gossip option IDs** are the other thing a giver's window changes with quest state, and they
  are numbers. Recording them costs nothing and is the only view of gossip that is not text.

What stays impossible to record: when anything was completed before the first `done` line;
why a quest is absent; the phase.

**The order matters.** `offer` records start accumulating with the next reload. Each one written
before schema 7 can only ever be filed under "state unknown". Step 1 of the build is therefore
the recording, before any task logic.

## 5. The tasks

### 5.1 The rule

For a giver X placed in a cell, with the character as it is now:

| Task | Open when | Finished by | Blocks the cell |
|---|---|---|---|
| **Visit: never read** | no whole list of X is recorded (today's rule, kept) | one window of X listing its quests with no ID hidden, or one opening directly | yes |
| **Visit: something new should be on offer** | some quest q that X starts is `open` now, q has never been recorded as offered at X by this install, and no whole list of X has been read **since q became open** | one whole list of X read now. If q is in it, the fact is recorded; if not, the disagreement is (§5.3). Either way the task is done | yes |
| **Visit: a hand-in window not recorded** | q is in the log and ready, X is where it is handed in (the database's ender, or a creature Harvest saw it active at), and no `ready` or `handin` of q at X is recorded, nor a whole list of X since q became ready | opening X's window: the reward window writes `handin` without the quest being completed (`Handins.lua:5`) | yes (a decision: §10, D3) |
| Information: in progress | q is held, not ready, and X takes it | | no |
| Information: later | q is `before`: listed with the condition not met ("after Trial of the Sea Lion", "at level 40") | | no |
| Information: not for this character | q is `closed` | | no; it is another character's task (T4, plan.md's "Other side") |
| Information: disagreement | a whole list read while q was `open` did not hold it | | no |

"Since q became open" needs one time per quest: the latest of the times its named conditions
were met (a prerequisite's `done` line, a `level` line). A condition already met in the first
`done` snapshot counts as met at that snapshot's time, so a list read before Harvest recorded
any state never closes a task: one more visit does.

The wording the window would show, from the fields the task carries (the window's look is not
this document's): "Dendrite Starblaze: Aquatic Form should be on offer now (you completed
Trial of the Sea Lion on 12-03; his list was last read on 12-01)."

### 5.2 Against the plan's rules

- **T2, one sitting.** Every blocking task above is finished by opening one window once,
  whatever it shows. This is the property the tests hold (§9): for any journal and any
  database, appending one whole-list record of X at the present time closes every blocking
  quest task of X. Nothing blocks on a quest being completed, a level gained or a drop found.
- **T5, never spend.** The tasks ask for a window opened. Never to accept a quest (a log slot
  is the player's), complete one, or choose a reward. A quest that would need an item bought,
  a quest started by a dropped item, and anything behind a prerequisite are information.
- **T4, who can do it.** `closed` quests make no task for this character.
- **A complete cell can reopen.** Completing a quest can make a finished giver's cell open
  again. I think that is right and should be said on screen rather than hidden: "complete"
  means "nothing more this character can record here *now*". Two more levels follow from the
  same data and can be shown as counts: cells where this character has nothing left ever
  (every quest of its givers done or closed), and cells only another class, race or side can
  finish.
- **The fact is the install's, the task the character's.** A quest seen offered at X by any
  character of this install is recorded for X; a second character is not asked to see it again.

### 5.3 Disagreements as facts

Computed on the PC by `tools/harvest.py`, from every chunk, with the store's evidence fields
(plan.md §5.1: `n`, `k`, `against`, `first`, `last`, `builds`, `source`). Each is an
observation with the state it was made in; none says which side is wrong.

| Finding | The observation | What it is filed as | Explanations it cannot tell apart alone |
|---|---|---|---|
| Expected, not shown | a whole list of X while q was `open` by the database, q absent | `against` +1 on "X starts q" (source: the named database and its version), with the character's state: level, the prerequisites done and when, class, race, side | wrong starter; a condition the data lacks (standing, hidden flag, time, event); a breadcrumb closed; an exclusive link the data lacks; a never-flagged prerequisite read the other way; removed from Forever; an account-wide completion |
| Shown, not expected | q offered at X while `before`, `closed`, or `done` and not repeatable; or X is not a starter of q in the data | `k` +1 on "X starts q", source measured; `against` +1 on the condition that said no, named | the condition is wrong; Forever changed it |
| Unknown quest | q is in neither set | a measured fact with no database side; its title from the client's quest cache on the PC (`tools/wdb.py`) | |
| Absent before, present after | q absent from whole lists of X in `before`, then offered once the condition was met | `k` +1 **for** the condition: the negative evidence plan.md §1.2 says nobody publishes | with one character, everything else that changed between the two visits is a candidate too; the finding lists them all |
| Hand-in elsewhere | `handin` of q at a creature that is not the data's ender | measured ender; `against` on the data's | so far 0 of 69 [M] |
| Flagged, never seen | a quest ID entering the completed set with no log entry and no window | a "hidden flag" fact with its time and the place then | the candidates for what a phase keys on |

With two or more characters or installs the candidates narrow by themselves: a quest absent
for a character with the prerequisite done and present for another with the same prerequisite
points at something else that differs between them. That is the pipeline's ordinary counting,
no new rule.

**The first useful output needs no game change beyond the recording**: `harvest.py givers`,
a table per giver of quest against states seen, with the disagreements. Because Forever is
Classic's quest data carried over and edited, I expect this list to be where the store first
tells Polestar's data something it does not know; that is a guess, and the list will say.

## 6. Phasing

### 6.1 What is true

- No database lists a phase, for Classic or Forever (§2.3). Whether Forever phases at all is
  not known here: nothing has been measured, and Classic had none.
- No API names the character's phase (§2.2).
- So a phase can only be **seen as a difference**: the same ground showing different things to
  characters in different quest states.

### 6.2 Why today's journal cannot show one

1. **No quest state is recorded** (§2.1). Two walks of a cell cannot be put on either side of a
   quest.
2. **A creature is written once per GUID per UI session** (`Units.lua:46-47`). Walk a cell,
   hand a quest in, walk it again in the same session: every creature still standing there
   writes nothing the second time, so the second walk looks empty. What a cell showed on one
   pass cannot be rebuilt.
3. **Layers.** Forever has them (the player runs LayerSwap). Another layer has the same spawns
   but different lives: a creature dead there is absent for a reason that is no phase. Harvest
   drops the GUID parts that tell layers apart.
4. **Absence is weak evidence anyway**: killed by someone, on patrol, out by night, plates not
   reaching (the Walk rule covers the last).

### 6.3 What I would record

- **The quest state**, as §4. Every `at`, `unit`, `vendor`, `offer`, `vignette` and `poi` line
  then has a state by its time.
- **A sighting per creature per quest state**: when the completed set gains a quest, the
  "already written this session" table of `Units.lua` is emptied, so each creature then seen
  is written once more. One rule, no new record. Cost: the creatures in plate range after each
  turn-in. The journal averages 35 `unit` lines per session header now [M], so tens of lines, about 1 KB,
  per quest handed in; the journal's 70 hand-in windows would have added at most about 100 KB
  to its 652 KB if every one emptied a full table [I: an upper bound, to be measured].
- **A layer number local to the session**: 1 for the first server-and-zone pair two creatures
  agree on, 2 for the next, and so on, written when it changes. It names nothing outside the
  session, so the privacy rule's purpose holds, but it is a change to that rule's letter
  ("server, instance, zone and spawn parts are dropped", plan.md §3.1) and is the player's to
  allow (§10, D5). Whether a *phase* changes that pair too is unmeasured, and worth one look
  (m23).
- Already recorded and free to compare: vendor lists (a vendor selling after a quest is the
  one known case), gossip offers and option IDs, map POIs (`poi` lines, per map), vignettes.

### 6.4 What would establish a phase (the player's design, 2026-12-02)

The player: "given 1000s of users and all of their quest statuses, having visited a location
at different states, which quest states if any contribute to the changes in the location".

Computed on the PC (`harvest.py phases`), per place and per creature or object ID:

- **The observations.** Every pass through the place, by any character of any install, that
  would have seen it if it stood there: the path within the nameplate reach, plates on (the
  session header), the same layer (each sighting's layer, `harvest.py`). Each observation is
  (the character's quest state then, seen or not).
- **The separation.** A quest Z gates the thing when Z's state separates the observations
  exactly: every pass that saw it had Z one way, every pass that did not had Z the other way.
  No single quest separates them: the smallest conjunction that does (Z done and Y not).
  Exact, with no threshold: a quest separates every observation or it does not.
- **Where it stops, said in the finding.** Quests always done together (a chain) cannot be told
  apart: "Z or Y (always done together in every observation)". Absence has other causes
  (a kill, a respawn, a layer), so a single pass never makes a gate: the finding carries the
  count on each side, and one observation against an exact split ends it.
- **What a single player has.** Their own history and alts; one character cannot go back
  before Z. With many installs pooled (plan.md's site), most places gain both sides.

### 6.5 The questions

The checklist lists open questions, never "complete" (the player, 2026-12-02): a place seen
only before Z, never after (or only after), has the question "seen after Z?", a fact (no
observation in that state exists), not a guess about phasing. A suspect separation names the
side that would test it. Nothing blocks and nothing is finished; a question closes when an
observation answers it either way.

## 7. Without Polestar

`Sources.lua` stays the only file that names it; everything above degrades to Harvest's own
records, with nothing special-cased.

- **Recording is unchanged**: Harvest needs no database for any record of §4.
- **The fact per giver is unchanged**: every quest seen at X, in which shown state, with the
  character's state for it as far as Harvest alone knows it: done, held, ready, or neither.
  `open`, `before` and `closed` collapse into "neither": no conditions are known.
- **Tasks**: "never read" as today. The hand-in task remains for a quest Harvest itself saw
  active or ready at X. "Something new should be on offer" has no source of expectation, so it
  becomes information: "his list was last read before you completed 9 quests and gained a
  level". It cannot block, since nothing says a visit would show anything new, and a task that
  reopens on every turn-in for every giver would break T2 in spirit.
- **A second character of the install** is the one expectation Harvest has by itself: quests
  another character of the same side was offered at X, which this character has neither done
  nor been offered. One whole-list visit finishes it (shown or not), so it may block.
- **Disagreements with a database** vanish; "absent before, present after" remains and is how
  the store learns prerequisites by itself, as candidates with counts (`fields.md:196`: "order of accepts over many characters ... derived offline").
- **Phasing** is unchanged: it never used the database.

## 8. Volumes, costs, and where each thing is computed

| | Size or cost | Basis |
|---|---|---|
| The journal today | 652 KB in 94 chunks: 6.9 KB a chunk, 39 bytes a record | [M] |
| `done` base | 3 to 9 KB once per character | [I]: the completed count is unmeasured |
| `done` changes, `log`, `level`, `standing` | under 1 KB an hour of questing | [I] from the line shapes |
| Re-sighting after a turn-in | about 1 KB per quest handed in, as an upper bound | [I], §6.3 |
| `GetAllCompletedQuestIDs` | one table of N numbers per call; unmeasured. Sampled a few times an hour, never per frame; if it is slow the chunk-start sample goes first | step 0 |
| In game, the database's quest links | one more table from the pass `Sources.lua` already makes over 6,196 quests (222 ms in total, spread 4 ms a frame, out of a fight [M], `Sources.lua:65-66`): starter and ender to quest IDs, about 11,000 numbers | [M] counts |
| In game, a quest's conditions | read when a map's lists are made, for that map's givers only: about 36 µs a quest by the same measurement, so some hundreds of quests cost under 10 ms, inside the list building that takes 2.3 ms on The Barrens today | [I] from [M] parts |
| In game, the journal fold | the fold that exists (94 ms for the whole journal, in parts [M]) gains three small tables: quest to time done, the log, per giver the quests seen with their shown states and the time of its last whole list | |

**In game** (pure, in `QuestionRules.lua`, tested from Python as now): the present-state questions of
§5.1 (asked as questions, §10: nothing blocks). They need only the present state, the positive observations, and one time per quest.
No history is replayed in game.

**On the PC** (`tools/harvest.py`): everything that needs the state *at a past time*: every
disagreement, the per-giver table, learned prerequisites, phase suspects.

## 9. Build order

Each step is useful by itself and is tested in seconds by a Python run (`lupa` for the Lua
rules), as the plan's stages are. A journal schema change needs a reload, not a restart.

**0. Measure (one play session, Harvest's counts and one module; nothing designed on a guess
after it).**

| | Question | How |
|---|---|---|
| m20 | Does `GetAllCompletedQuestIDs` answer on Forever; how many IDs for this character; how long does it take; does it agree with `IsQuestFlaggedCompleted` for the 66 quests the journal saw handed in; how many of its IDs does Polestar's data lack (hidden flags)? | one call out of a fight at login, timed, counted. The call is documented and takes no argument; Polestar already makes it on clients where its quest tracker runs |
| m21 | Does a one-quest giver open the quest's window with no list first? | count detail windows with and without a list window before them in the same talk |
| m22 | Are grey quests in the gossip list (`isTrivial` rows)? Are quests above the character's level? | count rows by flag against the level |
| m23 | Does the creature GUID's server-and-zone pair change at a turn-in, with no layer change? | log the pair around turn-ins for a session |
| m24 | How many quests does the log hold; does the reputation list hide rows under a collapsed header? | read both once |

Tests: `harvest.py measure` prints each; the counting code is removed once read, as the
plan's earlier measurements were.

**Measured 2026-12-02** (build 71139, live, read-only, out of a fight, on a level 1 bank
character with no quest done: it shows whether each call works, not its cost at scale):

- m20: `GetAllCompletedQuestIDs` answers, a table, 0 IDs, in 2.5 to 2.6 ms (twice). Asking
  `IsQuestFlaggedCompleted` for every ID from 1 to 120,000 (5,000 a frame, 34 ms in all, 0.28 µs
  each) found none flagged either, so the two agree here; whether the set holds what a
  levelled character has done, and its time with hundreds of IDs, is unmeasured. So the
  seeding by flags was not built; Harvest counts, for each quest turned in, whether the next
  read's set holds it and whether its flag is set (`m20.turnin`, `.set`, `.flag`).
- m23 settled otherwise: a creature GUID's server and zone parts are each creature's own
  (four creatures in Orgrimmar, four of each, two of them of one ID; steady over 6 s), as
  LayerSwap found from build 71037. They name no layer, so D5's "the layer per sighting" is
  recorded by time instead: a `layer` line at each `SHARD_TRANSFER`, every sighting between
  two of them on one layer. What a login lands on is unknown; whether every move fires the
  event is unmeasured.
- When the completed set is loaded at login: no documented event says so (every event of the
  build's documentation read). Blizzard reads completion only after PLAYER_ENTERING_WORLD (the
  new-player tutorial starts at SETTINGS_LOADED, "emitted only after VARIABLES_LOADED and
  PLAYER_ENTERING_WORLD", Blizzard_Game/Mainline/EventRouting.lua; Forever's own [Game] code reads
  none at login) and inside QUEST_LOG_UPDATE (its tutorials' quest manager). So the log and the set
  are read from the first QUEST_LOG_UPDATE after PLAYER_ENTERING_WORLD of each UI session.
  Measured by Harvest at each login (m25): whether the set grew between those two moments. A
  drop of a quest Polestar's Codex does not mark repeatable can only be a read made too early;
  `harvest.py measure` lists any.
- m24: the log was empty; the reputation list held 5 factions under one expanded header, read
  in 0.27 ms. Whether a collapsed header hides its rows is unmeasured (counted:
  `rep.collapsed`); Harvest reads each faction it held before by its ID as well.

Built (Harvest schema 7, `addon/Harvest/Quests.lua`, `Character.lua`, `Layers.lua`): §4's
`log`, `done` (kept in `HarvestCharacterDB.held`), `level` and `rep` (as changes of reaction),
`layer`, the re-sighting of §6.3, and `offer`'s `ready` state; `harvest.py quests` and `reps`.
Not built: `offer`'s `direct` mark and gossip option IDs, and the session-local layer number
(D5 replaced it).

**1. Record the state (Harvest schema 7).** §4's records; `log` replaces `quest`; the header
changes; `harvest.py` and `Records.lua` read both schemas. Tests (`crates/wowsim-core/tests/market/lives.rs`,
property-tested): folding any sequence of `done` lines gives the set the game reported at each
sample; a turn-in and an abandon are told apart from `log` and `done` alone; every new line
round-trips through `Model.Line` and both readers; an older chunk reads as before.
*Useful at once: every offer recorded from here has its state.*

**2. The per-giver table and the disagreements, on the PC.** `harvest.py givers [id]` and
`harvest.py state <time>`; the findings of §5.3 with their evidence. Reads Polestar's data
from the installed pack files, on the PC, as a named source. Tests: synthetic journals with a
planted gated quest, a planted wrong starter, a planted unknown quest, and records with no
state (which must land in "unknown" and count against nothing).
*Useful with no change to the checklist: the first list of where Forever and the data differ.*

**3. The quest-state tasks in game.** `Sources.lua` gains the quest facts behind its own
interface (per creature and object: the quests it starts and ends; per quest: its conditions
as plain fields); `QuestionRules.lua` gains the questions of §5.1 and §6.5 **in place of** today's
single giver question ("which quests it offers") and its `f.offers`; the open-directly window finishes a one-quest giver. Tests
(`crates/wowsim-core/tests/checklist/properties.rs`, properties):
- one whole-list record of X at the present time closes every blocking quest task of X, for
  any journal and database;
- no blocking task exists for a quest that is `before`, `closed`, held, or started by an item;
- with no database the tasks are exactly §7's;
- a quest seen offered at X never makes a task again;
- adding a `done` line reopens X only for quests whose conditions that line met.

**Built 2026-12-02, as §10 decided** (questions, never tasks; `QuestionRules.lua`, property-tested
against an independent statement of the rules in `crates/wowsim-core/tests/checklist/properties.rs`):
- `Sources.lua` gives each Codex quest as plain fields (`S.Quest`: level, minimum level, side, races and
  classes as ID sets, the two Skyborne bits as races 95 and 96 (`C_CreatureInfo.GetRaceInfo`), every-one
  and any-one prerequisites, `closedBy`, `parent`, profession, standing, repeatable, unseen, rotation,
  direct) and `S.Starts`/`S.Ends` per creature. Polestar's `CheckAvailable` is neither called nor copied.
- The fold keeps each character's state as histories (the `done` base and changes, `log`, `level`, the
  headers' level, class, race, side and professions), so the state at any time is read whatever order
  the records arrive in (`T.State`); before a character's first `done` base its state is unknown and
  counts for and against nothing. Each record carries its session header's character.
- The availability rule (`T.Possible`): closed (side, race, class, a `closedBy` quest held or turned in),
  in the log, turned in (unless repeatable), before (level, every-one, any-one, parent in the log,
  profession rank), else open. Standing never decides (D8). It cannot know: breadcrumbs, holidays and
  events, a rotation's quest of the day, hidden server flags, phases, account-wide completion, whether
  grey quests are listed (m22), and anything the database has wrong; each surfaces as a fact.
- Per giver: **"what it offers now that you have turned in Z / reached level N"**, open while some quest it
  gives is open now, was never seen offered by it, and no whole list of it was read (by any character)
  while that quest was open for the reader; answered by any such list, whatever it shows (an empty one
  too). Asked once the giver has been read at all; before, its "which quests it offers" question names
  the quests possible now. **"What its hand-in window of Z shows"**, for a quest ready in the log now at
  the database's taker or a giver whose list showed it in the log; answered by the reward window, the
  quest shown ready in its list, or a whole list read while it was ready. **"Whether it offers Z"**,
  answered facts only: not in its list on n of m reads while possible by the database; offered though
  the database does not know it, names other givers, or says a condition was unmet. Each list read
  (the band's line): what it listed, the character's level and quests turned in then, and what the
  database had possible then.
- Without Polestar: only Harvest's own records; nothing is expected (no "now" and no disagreement), the
  hand-in question only where Harvest saw the quest in the giver's list.
- Not built: the `direct` window (the one-quest giver), objects as givers, `harvest.py givers` on the PC.

**4. Phasing: record and compare.** The re-sighting rule, the layer number (if allowed),
`harvest.py phases`. Tests: synthetic journals with a planted swap (must be a suspect, with
its counts), a planted kill of a hostile creature (must not be), a second pass in one session
(must see the creatures again), a layer change (passes on different layers never compared).

**5. Later, with pooled data.** Re-walk tasks and other-character tasks reaching the game
(the plan's `Tasks.lua` question); the party out-of-phase read; a `refuse` record.

## 10. Decisions (the player, 2026-12-02)

- D1, D2: yes; the completed set may also be seeded by asking each known quest ID's flag, in
  measured batches.
- D3, D4: there is no "complete": each cell lists its open questions, anything that could be
  filled in or disproven; a question closes when a record answers it.
- D5: no session layer number: the layer per sighting (a creature GUID's zone field, to be
  measured), so fast layer changes are recorded as they happen.
- D6: phases by exact separation over observations (6.4), no guesses.
- D7: the Codex (it has reputation), our own availability rule, the 38 disagreements findings.
- D8: reputation is recorded and matters (a vendor's hostility); it enters a question's
  condition when findings show how.
- D9: recording first.

The options as first written follow.

### Options as first written

What is true is above; these are the points where I chose and the player or the lead may
choose otherwise. Each says what I would build.

- **D1. Record the character's quest state in Harvest at all** (completed quests, the log,
  standings), as IDs under the random character ID. It is the base of everything here and it
  widens what the journal says about the character, so it is the player's yes. I would.
- **D2. Call `GetAllCompletedQuestIDs`**, an API with no Blizzard caller on Forever, after
  measuring it (m20). If it does not answer, the fallback is `QUEST_TURNED_IN` alone plus
  asking the flag for the quests Harvest has seen, which loses hidden flags and everything
  done before.
- **D3. Which states block a cell.** I would block on "should be on offer now" and on "ready,
  hand-in window not recorded", and list "in progress at its ender" as information. The
  player's words were "every quest state", which would also block on in-progress; it is one
  visit too, and teaches the least.
- **D4. A complete cell reopening when a quest is handed in**, shown as such, with the two
  further counts (nothing left for this character ever; only another character can finish).
- **D5. A session-local layer number in the journal**, against the letter of the privacy rule
  and within its purpose. Without it phase comparisons cannot tell a layer's dead creature
  from a phase's missing one, and are weaker for hostile creatures.
- **D6. No re-walk tasks from a guess** about where a quest phases; only from a measured
  difference. The alternative (re-walk the cells of a quest's own giver, ender and objectives
  after each turn-in) is a heuristic and needs the player's explicit permission.
- **D7. Which Polestar set the checklist reads.** I would keep the Codex (already read, always
  loadable, has `closedBy` with more links, `parent`, `repeatable`, `direct`) and write the
  availability rule as our own tested Lua over `Sources.lua`'s plain fields, never calling
  Polestar's `CheckAvailable` (its data may not be loaded) and never copying it (GPL). The
  Codex has no holiday mark: holiday quests would then be expected like any other and show up
  as "expected, not shown" outside their event, unless `Sources.lua` also asks
  `Polestar.QuestDB` when it happens to be loaded. On the PC both sets are read and their 38
  disagreements are findings of their own.
- **D8. Reputation never decides `open`** until the findings show Polestar's field behaves as
  a condition to be offered; it is recorded and shown.
- **D9. The order**: recording first (step 1), because lists recorded without state cannot be
  repaired; the PC table second; the in-game tasks third; phasing fourth.
