assert(C.LoadLog.read.restored==HarvestDB.seq and not C.LoadLog.read.kept)
compare(HarvestChecklistDB.checkpoint)
for map in K.Keys(C.Stores().clear) do assert(C.ClearStamp(map)>0) end
