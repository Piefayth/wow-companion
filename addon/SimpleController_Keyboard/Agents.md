# SimpleController_Keyboard

Simple Controller: Keyboard, the controller keyboard over any focused text box. Ours,
standalone; with it loaded, our addons do more:

- **Whispers by name**: `WowCompanion_ResolveWhisper('Name message')` (target, message,
  label, or nil and why; print the why with `WowCompanion_Recent(slot, why)`) finds who
  the player means among the people the game can see; resolve before a whisper's chat
  line. Dictated whispers are resolved the same way.
- **Links seen in chat**, every kind: the keyboard keeps the last 40, each once, through
  reloads. Compendium Home > Recent reads item links through `WC.Use("chatLinks").recent("item")`.
  The provider uses `SimpleControllerKeyboard.Links(kind)` (nil: all; "item", "trade",
  "quest"...), newest first (link, data, kind, label, from, where, at).
  `WCShowLink(n)` / `WowCompanion_ShowItem(n)` opens the item viewer on the nth item
  linked (1 = newest).
- **Profession links** ([Tailoring], [Enchanting]) from other players: offer a `press`
  with `/run WCOpenTradeLink(n)`, n from what `strip --chat` prints (or a name,
  `WCOpenTradeLink("Mira")`, matching who linked it or the profession; or a test,
  `WCOpenTradeLink(function(e) return e.label:find("Enchanting") end)`, under 255). It
  opens the profession window as a chat click would; it must be the player's press.
  Never look the link up first in a `lua` step: give the press directly. None caught:
  ask in /2 Trade for a link; chat history itself is lost at a reload.
- **Dictation into a text box**: dictation goes into a focused text box other than chat
  (a mail recipient, a search field) when the keyboard's rule says addon text may go
  there. The auction search is never written to: Search passes the words to Market's queue.
  With the keyboard installed alone it calls `C_AuctionHouse.SendBrowseQuery` directly.
