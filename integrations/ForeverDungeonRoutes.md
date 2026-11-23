# ForeverDungeonRoutes

Dungeon maps, boss order and tips (MIT code; its map pictures are not MIT).
Global `ForeverDungeonRoutes`. Opens with `/fdr`, its minimap button, or the
binding `FOREVERDUNGEONROUTES_TOGGLE`; `ForeverDungeonRoutes:ToggleWindow()`.

Controller: `addon/WowCompanion/Providers/DungeonRoutes.lua` puts its window,
menu list and dialogs in the game's focus cycle. On a stop, cross ticks it done.
