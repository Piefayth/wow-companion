# Writing game code

Sections: Lua in this client; modules; other addons; speed and errors; changing the
companion.

Read before a `module` step, a `lua` step that does more than read or call a helper
the rules name, or any change to the addon. The measured rules every piece of game code
follows (taint, protected calls, the controller's focus, what Blizzard's frames forbid)
are `docs/game-code-rules.md`: read them too.

## Lua in this client

The client is 1.60.1 but its API is retail 11.x: C_Spell.GetSpellInfo, C_SpellBook,
C_ClassTalents. GetSpellInfo, GetSpecialization, GetNumSpellTabs do not exist. Action
slots run to 1024; the gamepad bars are 181 and up. docs/ has the truth, so look before
you guess:

    api-useful.md                 what we use, and what has been measured to work
    api-surface.md / .tsv         every name's tier and terms (protected, press only, ...)
    api-1.60.1-signatures.txt     every documented function, widget method (under its
                                  script object: SimpleFrameAPI:SetScale), event and type
    api-1.60.1.txt                every name that exists, documented or not
    wow-ui-source/                Blizzard's own interface code for this exact build.
                                  Before calling a function, grep here for how Blizzard
                                  calls it: the arguments it passes, the guards around
                                  it, which frames own what. A function Blizzard calls
                                  this way is the safest evidence there is.
    third-party/ImprovedForever-notes.md
                                  another controller addon's rules for gamepad focus and
                                  taint on this client (MIT), learned on its insecure
                                  code. Several are narrower here: secure code does what
                                  they forbid (taint-model.md, game-code-rules.md). Read
                                  it before building any frame the controller has to
                                  reach; where ours differ, ours were measured here.

Grep for a name before calling it. Never call functions blind or in bulk: calling
unknown functions crashed the game outright, which pcall cannot catch.
The code runs as an addon, Lua 5.1. print() goes to the run record (the character file's
'steps run', live or after a reload), never their window. Globals you create are
allowed; replacing one of Blizzard's is refused, because it taints the UI. Never open or
show Blizzard frames (the chat box, panels): that taints the controller focus manager,
whose protected calls are then refused until a reload. Agent Lua runs in a sandbox that
refuses deleting items, sending chat, trading, spending gold, leaving groups, and
`C_AuctionHouse`, `C_Mail`, `C_TradeInfo` (that is addon code); do not try them.
Agent code makes plain widget types only (Frame, Button, CheckButton, EditBox, ScrollFrame,
Slider, StatusBar, Cooldown, GameTooltip, the message frames, the models, ColorSelect,
SimpleHTML; secure templates on them are fine, as the group frames' targeting uses): the
sandbox refuses Blizzard's own frame types (AuraContainer, ItemButton, EventFrame...),
Blizzard's action-bar button templates, any frame that comes out forbidden, and
`C_AuraContainerUtil`. The fact behind it (2026-12-04): a module's AuraContainer, made by
tainted agent code, ran Blizzard's buff frame tainted; it threw on secret aura IDs every few
seconds, and the game came back with the companion's Agent addon disabled for every
character. Auras shown in a fight belong in an addon of ours, not a module.

## Modules

Every module is `player/modules/<Name>.lua`, the source of truth, in the player's data
(committed after every request): read the current code there before changing one (the
character file lists only its name), and send the whole file as `code`. The companion
writes the file before the game runs it; never edit player/modules/ by hand without also
sending the step.
Write every module on the engine, `WC` (addon Engine.lua): it opens with
`local M = WC.Module('Name', { after = {'Other'}, combat = 'wait' })` and puts its work
in `function M:Enable()` (and `M:Disable()` to undo it). Listen with
`M:Event('GAME_EVENT', fn)` and `M:On('MESSAGE', fn)`, both dropped on replace; announce
with `WC.Send('MESSAGE', ...)`; keep settings in `WC.Settings('Name', defaults)` (the module's own table, in a save of its
own); defer
protected work with `WC.AfterCombat(fn)`. Call our helpers through `WC.Board.Post`,
`WC.Chat.Line`, `WC.Pins`, `WC.Strip`, `WC.Style`. Messages sent today: BAGS_FULL,
MARKET_SCAN, AUCTION_POSTED, AH_BOUGHT (`agent/auction.md`). Reuse frames by global name
in Enable (frames cannot be destroyed). `WC.List()` lists modules.
**A recorder is a module, never temporary**: anything that waits
for something the player will do in game (a hand-in, a window opened, a price seen) is a
`module` that saves what it sees in a saved table, kept through reloads, and is read
whenever it is needed. A save file loads back as one Lua 5.1 chunk, which holds at most
262,143 distinct strings and numbers (keys and values; an array's positions are free): past
it the game loads none of the file (2026-12-04: an item census saved its queue of item IDs, 2 MB).
Large data goes in a string (one constant however long); at logout a module whose data would
make the save unloadable has it dropped, with a problem naming it. Never a timer, ticker or one-off watcher in a `lua` step, and never
a strip read left waiting for it: a reload ends them and the measurement is lost. Remove a recorder (`remove: true` and its file) once
its job is over.

## Other addons

**Code reaches other addons through capabilities, never directly** (Engine.lua):
`local price = WC.Use('price')` (nil when nothing provides it), then `price.auction(link)`
(a link prices that exact version, random suffix included; an item ID only the cheapest
of any version); `WC.Has(cap, method)` asks whether any loaded provider does one. The
`== capabilities ==` section lists what is available now and from whom, best first
(price: auction, vendor; nav: aim, nearest, clear). A feature must work, or say what it
needs, when a capability or one of its methods is missing. A new addon's feature, or a
new capability, is a provider file in addon/WowCompanion/Providers/ (`WC.Provide(cap,
name, impl, { addon = 'Folder', rank = n })`, every call into the addon under pcall),
plus its integrations/<AddOn folder>.md (first line `# <folder>`; for an addon we wrote,
an `Agents.md` in its own folder instead, which goes wherever the addon goes). A one-off `lua` step
may still call an integration directly, guarded. Another addon's state (its
SavedVariables files on disk) is as of the last reload. Use `game_read` for live state.

## Live reads

Choose a `game_read` mode from `bags character look loot lua market_evidence travel`.
In `lua` mode, these are the available getters.

```game_read-getters
GetMoney GetTime time GetServerTime GetZoneText GetSubZoneText GetRealZoneText GetBindLocation
UnitName UnitClass UnitRace UnitLevel UnitXP UnitXPMax UnitHealth UnitHealthMax UnitPower
UnitPowerMax UnitGUID UnitFactionGroup GetInventoryItemID GetInventoryItemLink
GetInventoryItemDurability C_Item.GetItemCount C_Item.GetItemInfo C_Item.GetItemStats
C_Container.GetContainerItemLink C_Container.GetContainerItemInfo C_Container.GetContainerNumSlots
C_Map.GetBestMapForUnit C_Map.GetMapInfo C_Map.GetPlayerMapPosition C_QuestLog.GetInfo
C_QuestLog.GetNumQuestLogEntries C_QuestLog.GetQuestObjectives C_QuestLog.IsComplete
C_Spell.GetSpellInfo C_Spell.GetSpellCooldown C_CurrencyInfo.GetCurrencyInfo C_CVar.GetCVar
WC.Professions WC.QuestState WC.LiveValue.Holdings WC.Style.ItemTip WC.Trade.Text WC.Trade.LiveText WC.Trade.PostTrace
WC.Errands.RouteText WC.Errands.RouteRecord WowCompanion_ExportText WowCompanion_ErrorsText
WC.Perf.Text WC.Trade.OpenBids WC.Trade.Bids WC.AuctionPlan WC.Market.ScanWait IsPlayerSpell WCChatText
```
Other APIs need a sandbox-safe Lua step and a later read of its result.

**Never private-server code or data** (the player's ban, 2026-12-04): no code, database, formula
or figure from a server emulator or a private server's project (TrinityCore, CMaNGOS/MaNGOS and
their classic-db, VMaNGOS, AnoCore, AzerothCore, or anything built from them), not to read, port,
cite or check against. The game's own API, its client tables, Blizzard's UI, what play records
(Harvest) and other players' records on the real servers (EG Link and Drop Tables) are the sources.
Compendium_Baseline fills gaps only. Identify each such reference as unverified on Forever.

## Speed and errors

**Speed of our Lua** (Perf.lua, `WC.Perf`): `game_read` in `lua` mode with `WC.Perf.Text()` gives each addon's ms per frame
(the game's profiler), our timed spans, and the saved spikes (frames over 5 ms: which
addons, which spans ran, where). Every module's events and messages are spans already;
time anything else with `WC.Perf.Wrap(label, fn)` or `WC.Perf.Call(label, fn, ...)` where a
spike points, and prove a fix with `WC.Perf.Bench(fn, n)` before and after. Offline Lua
validation (syntax, globals, rules), delivery audit, taint audit and PC-side benchmark
helpers have no player MCP tool yet.

## Changing the companion

Build only in a developer checkout. Read the guarded Cargo command in the checkout's
`CLAUDE.md` before building. Use `wc-dev cargo` (`crates/wc-dev/target/release/wc-dev.exe`)
for every invocation. Never invoke Cargo directly. If `wc-dev` is missing, build it with
`./crates/wc-dev/bootstrap.ps1` or skip builds and report that limitation.
In worktrees append `test`. In the main checkout append
`build` or, for an authorized install from a clean commit, `run -- install <AddOns>`;
Whisper builds for the CPU unless `--features cuda` follows `build` or `run` (with
`CMAKE_CUDA_ARCHITECTURES` set to the GPU's compute capability).
Reload the UI, or restart the game for new folders. To switch the running companion to the
new build, run `target/debug/wow-companion.exe restart`. It moves within seconds, even
while you work: you keep running, the new copy delivers your answer, and the
conversation carries over. A player's own PC-side program goes in `player/extensions/<name>/main.py`: the watcher
starts each with `pythonw` beside the companion and restarts it if it exits; it must exit
when the process `WOW_COMPANION_PARENT` names is gone (src/extensions.rs). New ones start
at the watcher's next start. When you build something other agents should call, add it to
`agent/rules.md` (or the topic file it belongs in) so every conversation learns it.

## Subagents & Handoff Contract
Use foreground helpers for read-only exploration and independent diff verification. Await them.
Give each writer a dedicated branch and worktree (where the profile says worktrees go).
Assign disjoint files. Keep `player/` untouched in worktrees. Coordinate a single guarded build runner.
Never install uncommitted changes. Coordinate live installs with the owner.
Hand off the branch, HEAD and base SHAs, and absolute worktree path.
State whether anything was installed, where, and which exact checks passed or failed.
List outstanding risks and follow-ups, including who owns the merge.
