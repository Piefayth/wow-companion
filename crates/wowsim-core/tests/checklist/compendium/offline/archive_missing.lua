local original = {format=19}
HarvestChecklistDB.checkpoint = original
HarvestArchiveDB = {format=18, blocks={}}
local problems = 0
WC.Problem = function() problems = problems + 1 end
C.journal.before = HarvestDB.seq
C.Read()
finish()
assert(problems == 1 and C.LoadLog.read.missing == HarvestDB.seq - 1)
assert(not C.LoadLog.read.restored and HarvestChecklistDB.checkpoint == original)
