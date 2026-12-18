C.Read()
HARVEST_ON({kind="session",time=NOW,start="reload",character="c1",schema=31},true)
finish()
assert(C.Facts().seq==HarvestDB.seq+1)
