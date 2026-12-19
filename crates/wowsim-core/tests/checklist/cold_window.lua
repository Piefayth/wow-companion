local C = HarvestChecklist
LOCKDOWN = true
function InCombatLockdown() return LOCKDOWN end
local interactive = 0
WC.Schedule({ key = "combat_p0", combat = true, step = function() interactive = interactive + 1 return true end }, 0)
C.Read()
for _ = 1, 5 do TICK(0.016, true) end
assert(interactive == 1, "combat-opted P0 work must run during combat lockdown")
assert(not C.Ready(), "cold P3 journal read must pause in combat")
LOCKDOWN = false
for _ = 1, 20 do
	if C.Ready() then break end
	TICK(0.016, true)
end
assert(C.Ready(), "cold P3 journal read must resume and finish after combat ends")
finish()
assert(HarvestChecklistDB.checkpoint.format == C.Checkpoint.FORMAT)
compare(HarvestChecklistDB.checkpoint)
return "ok"
