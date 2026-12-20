local C = HarvestChecklist
LOCKDOWN = true
function InCombatLockdown() return LOCKDOWN end
local interactive = 0
WC.Schedule({ key = "combat_p0", combat = true, step = function() interactive = interactive + 1 return true end }, 0)
C.Read()
UNTIL(function() return interactive > 0 end, 0.016, 5, true, "combat P0 work")
assert(interactive == 1, "combat-opted P0 work must run during combat lockdown")
assert(not C.Ready(), "cold P3 journal read must pause in combat")
LOCKDOWN = false
UNTIL(C.Ready, 0.016, 20, true, "journal read after combat")
assert(C.Ready(), "cold P3 journal read must resume and finish after combat ends")
finish()
assert(HarvestChecklistDB.checkpoint.format == C.Checkpoint.FORMAT)
compare(HarvestChecklistDB.checkpoint)
return "ok"
