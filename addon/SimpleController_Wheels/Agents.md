# SimpleController_Wheels

Simple Controller: Wheels, radial wheels opened from a bar slot, secure, in fights too.
Ours, standalone.

- `WCWheel.Set(name, {label=, slots={...}})`: the radial wheels. The player fills them
  without us too, in Simple Controller's editor (bare Cross on Blizzard's bind screen or
  Edit Action Bars). The export's reach lists what each wheel casts.
- With it loaded, dictation's chat channel is picked on a ring while L1+R1 is held with
  the talk button; without it, `WCChatChannel("/p")` picks it.
