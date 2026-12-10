# UI layout: how a well is put together

The Companion window (addon/WowCompanion_Agent/Window.lua) is one Blizzard
panel (`ButtonFrameTemplate`): its header band and gold rule at the top, the
foot (the band turned over: the same rule over the band's slate) at the bottom,
and between the two rules the room, from the rim's gold border to the other,
holding the chat or a page (the page frame's pick, docs/looks.md 2026-12-10).
Things went wrong in one way all day on 2026-11-11: each piece was placed with
its own offsets, so backings, shadows and the scroll bar drifted a few pixels
apart (stone short of the top, stone under the scroll bar, a border drawn
twice). The rule that ended it:

**Inside the room there are rects, and everything anchors to a rect.** No piece
gets a number of its own.

The chat, for example, two rects, one over the other:

- the **transcript** (`messages.scroll`), the whole chat. The turns' stone and
  dividers fill its width, on behind the bar to the edge, the first from its
  top (Transcript.lua); text keeps `PAD_X` (the header's line, `Style.HEAD_PAD`)
  from its left and from the bar's room (`WC.ScrollBar.ROOM`), and `PAD_TOP`.
- the **scroll column** (ScrollBar.lua, 20 wide), over the transcript's right
  end: a groove carved in the stone between bark borders, the arrows over its
  ends, the thumb riding in it; each divider's Joint scrolls with its turn and
  meets the groove's left border.

A page's wells stand at the page's edges and their contents `Style.PANEL_PAD`
in from every edge, at the border as at a divider, at the top as at the foot.
A border is Blizzard's own border art at its own size, never a rotated strip or
a piece of a border stretched past its corners (a lone inset edge stretched to
full height ended abruptly at the top): `SetRotation` turns a texture inside
its rect without turning the rect, and files from other clients may not exist
in this one (`UI-Character-ScrollBar` does not; check an atlas with
`C_Texture.GetAtlasInfo` first).

To add a piece: decide which rect it belongs to and anchor it to that rect's
points. To change the bar's width, change ScrollBar.lua's `WIDTH`; nothing else
moves on its own. Check the result at full resolution (`ImageGrab.grab()` after
`SetProcessDPIAware()`, not tools/shot.ps1, which halves the screen), around
every edge the change touches.
