# LayerSwap

LayerSwap: changes layer by joining a host's group on another layer (hosts are
players running it who invite whoever asks). Read from its own source, 1.14.41; every name below is still in 1.14.47 (2026-11-23).

- **Swap**: `LayerSwap_SwapKey()` is a press of its panel's Swap button as it
  stands (asks for a host; while the layer is still unread it reads it first and
  the next press asks; in a swap group it leaves). Also an addon keybinding,
  "Swap layer" (category LayerSwap). A button for it: macrotext
  `/run LayerSwap_SwapKey()`, or `/ls swap`.
- **Panel**: `LayerSwap_PanelKey()` or `/ls`; `/ls mini` the small line,
  `/ls minimap` its minimap button.
- `/ls stop` stops asking, `/ls guild` asks the guild, `/ls host` toggles
  hosting, `/ls kick` removes the players it invited, `/ls status`.
- On builds from 71037 a layer can't be asked for by letter (`/ls swap B` is
  refused): Swap asks for any other layer.
- Saved: `LayerSwapDB` (its log is `LayerSwapDB.log`, on disk after a reload).
