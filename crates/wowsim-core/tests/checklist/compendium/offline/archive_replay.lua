HarvestChecklistDB.checkpoint = {format=C.Checkpoint.FORMAT-1}
C.journal.before = HarvestDB.seq
C.Read()
finish()
assert(C.LoadLog.read.restored == 2 and C.LoadLog.read.restoredFrom == "archive")
assert(HarvestChecklistDB.checkpoint.format == C.Checkpoint.FORMAT)
compare(EXPECTED)
