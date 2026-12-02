# WowCompanion_Buffs

Watched buffs per character. Ours, standalone (needs WowCompanion only).

- Missing-buff reminders: `WowCompanion_WatchBuffs({'Spell', ...})` in a `lua` step sets
  the character's list (`{}` clears it); the export shows it as `buffs watched`, and
  BuffGlow lights the bar button that casts one, or opens a wheel holding one. Never
  add a proc or passive.
