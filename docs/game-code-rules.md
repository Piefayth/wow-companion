# Rules for game code

Every addon and module of ours, and every `lua` step an agent writes, follows these.
Measured in this game, each with its date; the whole taint model is in
`docs/taint-model.md`. The stories (`docs/history.md`), proposals, modules, tests,
`wc-dev check-deps` and Simple Controller addons named below are in the source
repository only, not in a release: a rule here stands without them.

- **Never write Lua state into Blizzard's frames (fields, scripts, functions),
  open their windows from code, or replace their globals.** That taints them, and
  Blizzard's controller state (the focus manager, the binding stack) then holds a
  value of ours and its protected calls are refused until a reload
  (`SetPreferredGamepadInteractTarget`, the focus switch). Chat text goes only into a box the player opened. Our
  frames are fine. **Their art is not state**: `SetAtlas`/`SetTexture` on their
  textures changes no Lua value (the controller pointer's texture swapped from
  agent code, 2026-11-12: no taint); Blizzard may set it back, so
  re-apply from a `hooksecurefunc` post-hook.
- **No new key without the player's agreement first; a feature opens from the
  Companion button or a tab of the Companion window** (the player's terms: as few
  bindings as possible). An agreed key is an addon keybinding in WoW's own
  Keybindings screen (a Bindings.xml per owning addon, category "WoW Companion"),
  never a slash command or an override binding that takes a key. The companion's own buttons (talk, the
  conversation chords) are the exception: the companion holds them, set on our
  settings page by pressing, and WoW's binding of the talk button is a copy our
  code writes (docs/proposals/settings-in-game.md). So are the starters of Simple
  Controller: Bars' own chords, bound from the chord held on its settings page.
- **In Blizzard's Settings list (Options > AddOns), no row shows or hides by a
  predicate** (even one built from Blizzard's own functions): its redraw on moving up
  or down then marked its rows for the controller tainted, "Interface action failed"
  (measured 2026-11-24, commit f0fbc13). A dropdown's options function (the API's only
  form) was measured clean (Bars' Order dropdowns, 2026-11-26); button text from a
  function is untested, never banned by analogy. Rows never show or hide by a setting; a second page is a second
  top-level entry (a controller cannot open a sub-page). Words beside a row are ours,
  drawn over it by reading the list (Simple Controller: Bars' Settings.lua).
- **Settings in our windows are one column of rows, as Blizzard's Settings
  are**: each row one controller stop (`WC.RowStop`, Rows.lua); left/right
  change its value (a slider steps, a dropdown cycles its choices), confirm
  opens a dropdown's list, up/down move between rows, a long page scrolls
  vertically; the window's legend shows the left/right prompt. Done with our
  own override bindings while the row has the cursor, never by hooking
  SmartNavigation or its prompted binding footer.
- **Protected things are a button the player presses**: a `SecureActionButtonTemplate`
  with `macrotext`, registered for `"AnyDown"` (other edges misfire, unless
  `useOnKeyDown` is false: then a key's macro runs on the up edge, which the
  panel's press uses to act on release). The
  cursor's cross presses from Lua, which runs PostClick but never the macro
  (measured 2026-11-14); a key bound to the button runs it, so cross is bound
  to the button while the page holds the pad (a page's `pad.crossButton`,
  WindowKeys.lua). With the mouse a press is a button of the window's foot whose
  macro is `/click` of that button on the edge it acts on, run as the left mouse
  button comes up (SecureActionButton_OnClick acts on a mouse press's up edge
  whatever the CVar: measured 2026-12-06). **A macro's `/click` of a button that
  is itself a macro's runs nothing** (the same night: the foot button's click
  ran, the hold button's release never did): for such a button the foot button
  takes its macro's text as its own click begins and runs it itself
  (WindowKeys.lua). `ReloadUI()` is
  protected.
- **A window of ours the controller can focus**: `SmartNavigation_MarkFrameFocusable`,
  an entry in `UIPanelWindows`, shown with `ShowUIPanel`, and `OnHide` calling
  `GamepadMode.FrameControlsManager:FrameHidden(self)`, or the bars stay dead after
  it closes. **Never fire the panel manager's events** (`EventRegistry:TriggerEvent(
  "UIParentPanelManager...")`): its focus code then runs tainted and
  `SetPreferredGamepadInteractTarget` is blocked (the bag window, 2026-11-10). The
  controls manager's `FrameShown` and `HandlePopupShown` are wrapped for addons
  (`SecureHelper:WrapFunction`, FrameControlsManager.lua): called out of a fight
  through Engine.lua's helpers (`WC.ReturnFocus`, `WC.PopupShown`), measured clean
  (DungeonNav's window opened, closed, then a fight: nothing refused, the pad and bars
  fine; the audit shows only the footprint any focusable window of ours leaves,
  2026-12-01). Its `Focus*` methods stay untried. `ShowUIPanel` called from a secure snippet's
  `CallMethod` tainted it too (the same night). Each of those was our insecure
  code calling the manager; a protected window whose secure OnShow does it keeps
  the focus, in a fight too (the Companion window and the bags, below).
  **Never set `useCustomNavigation` or define `FocusGamepad`/`UnfocusGamepad` on
  an unprotected window**: the manager reads them while switching focus, so the
  switch runs tainted (on a protected window: untested). And a window the
  controller manages must live in the addon's own files, never in a module
  (modules run ForceTaint_Strong). Both measured on the bag window, 2026-11-10.
  **Our unprotected windows open and close with `WC.ShowPanel` / `WC.HidePanel` and are
  asked open with `WC.PanelShown`, never a Hide of ours in a fight**:
  SmartNavigation hooks the hide of every window it has focused, and that hook
  is a wrapped call, refused in a fight (the window closed, "Interface action
  failed", and the pad stayed on it until the fight ended, 2026-11-14). As a
  fight begins (`ADDON_RESTRICTION_STATE_CHANGED`, Combat, Activating: during its
  dispatch the manager still takes our calls) each open unprotected window leaves
  the controller's focus and stays to be read; one closed in a fight is stowed off
  screen and hidden when the fight ends. **The Companion window is protected and
  keeps the controller** (WindowKeys.lua: minus opens and closes it, the Chat tab
  alone, its keys set by secure code): a protected window on Blizzard's `GamepadBaseDialogTemplate`, shown
  by a state driver, is focused, walked and pressed by the controller mid-fight
  (its OnShow calls `FrameShown` from a secure show; measured 2026-11-26,
  docs/history.md). Secure code tells a tap from a hold there too (the state
  driver's 0.2 s set-back as its clock) and sets the window's keys with
  `SetBindingClick` from a secure OnShow, and from protected buttons' wrapped
OnEnter, the window owning the bindings, so its keys follow the cursor; the
controller's own circle there clicks our `CloseButton` field as ours and is
refused, so circle is bound the same way (measured 2026-11-27).
  **Standing in for a Blizzard window works** out of combat (the bags,
  below): never close or set
  anything of theirs. React with
  `EventRegistry:RegisterCallback` (dispatched through secureexecuterange) and
  `hooksecurefunc` post-hooks (the caller stays secure); hide theirs with an alpha
  animation of ours aimed at their frame (`anim:SetTarget`, `SetToFinalAlpha`);
  drop it from the focus cycle with `GamepadMode.FrameControlsManager:FrameHidden`,
  the one manager call Blizzard wraps for insecure callers. Wrapped is not always
  clean: taking the spellbook's focus that way from our editor ran its binding
  update into `SetPreferredGamepadInteractTarget` tainted, refused (taint.log,
  2026-11-24); when only the controller's pointer must not show, hide
  `SmartNavigation.Pointer` with an alpha animation of ours instead. Calling their
  `CloseAllBags` from our code, by contrast, tainted the next focus switch.
- **The bags are a protected window of ours that Blizzard's bag path opens**
  (Simple Controller: Bags, 2026-11-28; trials in docs/history.md). Blizzard's bags
  cannot be the window: their footer binds the focus button to their search box
  (bags and search, never gameplay), sets it again at every cursor move, and a
  fight forbids setting it back. Ours is on `GamepadBaseDialogTemplate` (its secure
  OnShow focuses it); a protected child of `ContainerFrameCombinedBags` arms a secure
  clock as theirs shows, and the clock's set-back (0.2 s) shows ours after the
  manager has focused theirs, then hides theirs: ours keeps the focus, in a fight
  too. Its slots are Blizzard's `ContainerFrameItemButtonTemplate` made protected
  (bag from the parent holder's `GetID`, never the `bagid` attribute, whose handler
  would store our value for their click; slot from the button's), so a press runs
  Blizzard's own click code: use, pick up, put down, swap, sell, in a fight too.
  Each slot's wrapped OnEnter binds the window's keys (`SetBindingClick`) and its OnLeave clears them: cross
  its left click, square its right click, triangle our menu, circle our secure
  close. Over the grid, a bag row of ours (Blizzard's controller bags' bag buttons): on a
  bag its slots light up, square collapses it (per character; the keyring starts
  collapsed), cross picks it up or puts what is held in it. Never write Lua fields on
  those slot buttons; keep our data in a side table.
  Protected frames do not move in a fight, so the layout waits for its end.
  **SmartNavigation's `SecureHelper` wraps `FrameHidden` and `MarkFrame*`**: an
  addon calling one in a fight gets "Interface action failed" with no
  `ADDON_ACTION_BLOCKED`. Use `WC.FrameHidden(frame)`, which waits for the fight's
  end, and mark frames out of combat. `WowCompanionAgentDB.blockedNotices` records
  every such notice with our calling line.
- **Nothing of ours in Blizzard's shared state** (taint audit, 2026-11-24): a value our code
  writes where Blizzard's secure code later reads it runs that code as ours until a reload.
  So never a frame from Blizzard's action-bar button templates (`ActionBarButtonTemplate` and
  what inherits it, the gamepad bars' too: each joins Blizzard's button lists, walked with
  plain `pairs`; the shoulder switch and casts were refused), never `EditMacro`/`SetMacroSpell`
  at runtime (Blizzard's bars update inside the call), never `hooksecurefunc` on the game's API (`C_AuctionHouse.*`: the server refused
  our button's purchases for days, 2026-11-25; read its events).
- **A line in Blizzard's chat frame belongs to the addon that wrote it** (2026-11-24): the
  chat frame's visible lines hold its fields, so opening chat in a fight with the controller
  UI ran the focus switch as that addon ("Interface action failed", in bursts). It took all
  three: the controller UI, chat opened in a fight, an addon's line among the visible lines;
  when the line was written does not matter (Simple Controller: Bars' login notice did it).
  Any addon's line does it, and the player's other addons print there (Polestar,
  GearQuest), so the chat frame holds addon lines whatever we do, and in practice it was
  fine (the player, 2026-12-02): every notice and problem of ours is a chat line, through
  `WC.Say` and `WC.Problem` (Board.lua) and Simple Controller's `SimpleController.Say`,
  never a notice window of ours; `wc-dev luarules` allows `AddMessage` there only and
  `print` nowhere.
- **No frame is made with a parent once its window is built**: `CreateFrame` given a parent
  runs SmartNavigation's hook, which re-reads the window holding it, refused in a fight
  ("Interface action failed" nine at a time as a reply was drawn in the Companion window,
  2026-12-01). A frame made later (a pool's next, a lazily made row) is `WC.ChildFrame`'s,
  made with no parent and parented after. The combat test in `crates/wowsim-core/tests/agent/transcript_combat.lua`
  catches a planted parented frame, then checks transcript drawing, clearing and replay.
  `PlaceAction` from our editor was measured clean (the slot event comes after the call).
  `wow-companion taint-audit` before and after a change says which. **`docs/taint-model.md`
  is the whole model**: how taint spreads, and every thing measured safe or not.
- **Another addon is read through its API, never its saved table** (`WowCompanionMarketDB`,
  `HarvestDB`...): a save's shape is its owner's to change. Read another addon's globals only
  when it is loaded (`if Polestar then`, or the owner's own API), and our addons declare in their
  .toc every addon they read (`wc-dev check-deps`, the player's rule of 2026-12-04: clean module
  separation, no cycles, nothing depended on that could be done without). The sandbox refuses
  every installed addon's account and character saves by name in Lua steps and modules. A module keeps its
  data in `WC.Settings("ModuleName", defaults)`.
- **Look before calling.** `docs/api-surface.md` and `.tsv` give every
  function, C_ member and widget method a tier and its terms (protected, press only, out of combat, secret
  results in combat, read, change, dormant, Blizzard's own Lua). `docs/wow-ui-source`
  is Blizzard's UI for this exact build (gitignored; `git clone --depth 1 -b forever
  https://github.com/Gethe/wow-ui-source docs/wow-ui-source`, in the main checkout: a
  worktree's tools read that one, `tools/game.py`'s `UI_SOURCE`): read how Blizzard
  calls a thing. Never call the API blind or in bulk: one blind read crashed the
  client in C, which `pcall` cannot catch.
- The API is **retail 11.x behind a 1.60.1 version string**, with 12.0's secret
  values: `C_Spell`, `C_SpellBook`, `C_ClassTalents`; no `GetSpellInfo`. Forever's
  game type in Blizzard's manifests is `camelot`.
- New addon *folders* need a full game restart, not a reload. A new file added to
  an existing addon's .toc was picked up by a plain /reload (`Modules.lua`, measured
  2026-11-10: the game had run since 01:20, the file was added at 03:10).
- Agent Lua runs out of combat and out of the game's restrictions, which outlast a fight with secret values (sent then, it waits; a read is told WAITING at once) in a sandbox that refuses a short list by name
  (deleting items, sending chat, trading, gold, leaving groups, the auction house's actions and
  queries, and known ways to obtain
  the real environment, a global by name or code from text including getfenv, GetCurrentEnvironment, getglobal,
  loadstring...). Our own acts and queries are refused where they act, never by name: a post, a bid,
  a buy, a cancel, a scan, a mail sent, returned or deleted and a COD paid do nothing outside a
  player press (`WC.Press`, `WC.Pressing`). Direct house queries refuse calls while
  `WC.AgentCode()` is true. A direct agent browse went unanswered and held the throttle
  until client exit (2026-12-05). Agent code can enqueue a look with `WC.Market.Search`.
  Market's queue sends on its own turn. All three commodity searches answered, the
  throttle recovered each time and no related taint was logged (2026-12-16).
  The strip can also ask with `strip --look`.
  An action Blizzard
  refuses is recorded with its stack (blocked notices). `PlaceAction` was measured clean.
  Agent code makes plain widget types only (secure templates on them allowed): the sandbox
  refuses Blizzard's own frame types (AuraContainer, ItemButton...), its action-bar button
  templates, any frame that comes out forbidden, and `C_AuraContainerUtil` (2026-12-04: a module's AuraContainer,
  made tainted, ran Blizzard's buff frame tainted; it threw on secret aura IDs until the game
  disabled the Agent addon for every character). Auras shown in a fight belong in an addon of ours.

- **Never `SetIsFrameBuffer` on a window** (2026-12-04, measured on the Companion window):
  it stripped every texture from the whole game's UI (GPU errors) until a reload.

- **Never `SetClipsChildren` on the Companion window's page room** (2026-12-09, the page frame
  trial): every page in it drew nothing, its header's words (anchored on the band, outside the
  room) too, with every frame shown at a sane rect and alpha 1 and no Lua error. A page keeps
  inside its room by its own bounds (its wells reach no further than it); a panel's own
  `SetClipsChildren` (ToolPage's detail) stays as measured.

- **Blizzard's controller cursor never stays on a hidden frame of ours**: hide what it is on and
  move it first (our window's tabs aim it at the new page; a page that is one stop makes its stop a
  frame shown at every place). With a hidden current button, Blizzard's quest log update focuses the
  world map whether it is open or not; unopened that session, it is a Lua error and every window's
  cursor suspended until a reload (2026-12-05, after an agent's `WC.Companion.ShowTab`).
