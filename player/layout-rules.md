# Pietra's layout rules (the player's words, gathered 2026-11-09; correct me here)

Every layout is derived from these and checked against them before it is sent.

1. Every castable spell has a home (bar, wheel or macro), except ones the player
   drops: Attack, Cultivation.
2. No duplicates: a spell lives in exactly one place.
3. Forms come from our own four-way Forms wheel on Simple Controller: Bars' Extra button 1 (229),
   bound to L3:
   up Travel/Aquatic (by swimming), right Cat, down Bear. No Caster slot: recasting
   the form (the wheel's button again) leaves it. Blizzard's forms flyout stays
   gone; never offer it back.
4. Help/harm macros to save space. Caster, no target: the friendly spell on self.
   In a form, no target: the form ability.
5. Pair by role across forms: a caster attack shares a button with feral attacks;
   never a cat or bear attack on the same button as a caster heal.
6. Button value: L2/R2 face buttons first (pressable while moving), then the
   L2/R2 d-pads, then L2+R2 for situational and long-cooldown things (crowd
   control, Rebirth). Naked d-pad: below the modifier bars.
7. Heals where they were: L2 triangle, circle, cross.
8. Crowd control is situational: L2+R2.
9. Wheels are moving to four-way (2026-11-20). Buffs: up Mark of the Wild, right
   Thorns, down Track Humanoids, left Teleport: Moonglade. Potions on R1+R2 d-pad left
   (221): potions, elixirs, scrolls, bandages, explosives. Food on R1+R2 d-pad right
   (223): food and drink. Camp on L2+R2 d-pad left (201): up campfire, right tent,
   down chair. A wheel's default icon is never a Druid spell's, even one not learned yet.
10. War Stomp on R2 triangle, usable in every form (to try).
11. Stance page on for R2 (GamepadStanceBarOverride 3): plain spells per form page.
12. Plain spells wherever possible; macros only where nothing else works (wheels).

## Tried and rejected (the final layout must avoid every one)

- Form-shift buttons (GoCat, GoBear): forms live on the Forms wheel.
- "Help/harm" heals that only chose friend or self, with no enemy branch.
- The same heal on two bars (L2 heals plus R2 help/harm heals; a second Regrowth).
- Consumables and racials on the naked d-pad.
- Heals on a d-pad: the left thumb is moving.
- Buffs folded into attack macros (Thorns, Mark of the Wild on a friend branch),
  and the Buffs wheel stripped of Thorns as a result.
- Crowd control moved off L2+R2 onto main buttons.
- An Items wheel that listed things you cannot use.
- Cat and bear attacks on the same button as caster heals, so caster attacks
  look absent in caster form.
- Attack, Cultivation, Teleport: Moonglade on bar slots.
- Macro icons showing "?".
- A layout that left a spell out (Feral Charge (Cat), the first time).
- Macros where a plain spell would do: once help/harm went, the native stance
  page already swaps R2 per form, so every HH_ macro was clutter with a name label.

## Current layout (21:53, measured)

- Naked d-pad: up War Stomp.
- L2: left Faerie Fire / Feral Charge (both forms), up Cure Poison (friend or self);
  triangle Healing Touch, circle Rejuvenation, cross Regrowth (friend or self, drop form).
- R2 (caster / bear / cat): square Wrath / Maul / Claw, circle Moonfire / Swipe / Rip,
  cross Starfire / Demoralizing Roar / Shred; d-pad left Growl|Prowl, up Bash, right Enrage.
- L2+R2: left Items wheel, up Buffs wheel, down Rez; square Hibernate, circle Roots,
  cross Nature's Grasp.
- Free: naked left/right/down, L2 right/down/square, R2 down/triangle, L2+R2 right/triangle.

## Changes since (2026-11-18)

- Bear R2 d-pad down: Lacerate; Challenging Roar moved to naked d-pad right (183).
- Cat R2 cross: macro Shred (`/cast [stealth] Ravage; Shred`). Forever has no Prowl
  page: prowling keeps the cat page (bonus offset 1, measured 2026-11-18).
- 2026-11-19 (level 36): Regrowth rank 5 on L2 cross; Pounce on cat R2 d-pad down
  (268); Frenzied Regeneration on L2 square (189, the only free button reachable in bear).
  Feral spells and name-based macros/wheels upgrade ranks by themselves.
- 2026-11-20: Cat R2 square: macro Claw (`/cast [stealth] Pounce; Claw`), like Shred/Ravage;
  Pounce's own button (268, cat R2 d-pad down) emptied, now free.
- 2026-11-20 (level 38): new ranks placed: Healing Touch 8903 (190), Hibernate 18657 (205),
  Soothe Animal 8955 (206), Entangling Roots 5196 (207). Track Humanoids (new, cat only)
  went on the Buffs wheel: it's a utility spell, so not on the combat bars.
- 2026-11-20: Challenging Roar moved to L1+L2 d-pad right (215).
- 2026-11-20: Forms wheel moved to its own L3 button (229). Plain d-pad left (181)
  and right (183) emptied for the player to decide; wheels there are welcome.
  The duplicate test spells on the L1+L2 and R1+R2 bars removed.
- 2026-11-20: Items wheel split into four-way Potions (221) and Camp (223); L2+R2 d-pad
  left (201) emptied.
- 2026-11-20: Buffs four-way. World Refresh on L1+L2 d-pad left (213), Reload on L1+L2
  d-pad down (216). Food wheel on 223; Camp moved to L2+R2 d-pad left (201).
- 2026-11-20: Reload moved off the combat chords to the third page (257, was the dead
  Shop macro); 216 emptied. Forms wheel lost its Caster slot. Names on the Quest, Guide,
  Food and Potions wheels.
- 2026-11-20: Quest wheel four-way, moved to L1+L2 d-pad left (213); 203 emptied. Shop
  macro deleted. Guide is the last eight-way wheel.
- 2026-11-20: World Refresh moved to the third page. A wheel button shows and uses a default until one is picked: the form you are in, else Forms Cat, Buffs Mark of the Wild, Camp campfire, others their first slot.
- 2026-11-21: Feral Charge on R1+R2 circle (227), macro Charge: cat and bear charge, caster shifts to Bear first. Cat R2 right (267) and bear R2 triangle (286) emptied.
- 2026-11-22: Veteran Adventurer's Loyal Companion on the Switch pad's RSL rail button (PADPADDLE4, measured), through macro Mount, module ExtraButtons.
- 2026-11-23: Captions macro on the third page (260): toggles the cast video's captions; the video wheel stays four-way.
- 2026-11-23: Gear wheel on L1+L2 d-pad up (214), four-way, macro Gear: every item with a Use: effect, worn first, then bags (the `gear` rule).
- 2026-11-23 (level 44): Healing Touch 9758 (190); Barkskin on R1+R2 triangle (226).
- 2026-11-25 (level 46): Rejuvenation 9839 (191), Moonfire 8928 (199). New Bash, Dash, Pounce, Shred, Rebirth and Tranquility ranks upgrade themselves (by name).
