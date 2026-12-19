local kept = HarvestChecklist.LoadLog.read and HarvestChecklist.LoadLog.read.kept
if kept and not (kept.ended or kept.error) then return false end
return next(HarvestChecklist.BookStore.jobs) == nil
