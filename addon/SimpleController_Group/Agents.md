# SimpleController_Group

Simple Controller: Group, the suite's party and raid frames (design:
player/research/group-frames-design-2026-12-04.md in the source repository).

- Ours stand over Blizzard's group frames, which stay alive and are only faded (Forever's
  d-pad group targeting walks them). `/scgroup off` brings Blizzard's back, `/scgroup on` ours.
- Hold L1 and press the d-pad: a ring moves over our cells and each press targets that
  member, in a fight too (through Simple Controller: Bars' `SetGroupCursor`).
- Auras are the game's own aura containers, made in this addon's files at login. Never
  make an aura container, or any frame for these cells, from a module or a `lua` step: made
  from tainted code it ran Blizzard's buff frame tainted (2026-12-04).
- Its log: `SimpleControllerGroupDB.log` (saved per character): `probe <part>: secret|plain`
  once per part, in and out of a fight; `TAINT` when a Blizzard gamepad footer turns ours;
  any action of ours the game blocked.
- Not possible on this build: deciding anything on auras in a fight (secret), moving or
  resizing cells in a fight, hiding Blizzard's group frames.
