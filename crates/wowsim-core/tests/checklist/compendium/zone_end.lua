local c=HarvestChecklist;local f=c.BookIndex;local r=c.Game
local claim={windows={},offers={},takes={},points={[213]={{x=250,y=400}}}}
c.Claims.cache.object[990003]=claim
local e=c.BookStore.applyClaim('object',990003,claim)
assert(c.LoadLog.pendingClaimZones==1)
local info=r.MapInfo;r.MapInfo=function(m)if m==213 then return {mapID=m,mapType=2} end;return info(m) end
c.BookStore.wake();timer();assert(c.LoadLog.pendingClaimZones==0 and e.maps[MAP] and not e.maps[213])
assert(c.Claims.Drops(11318).betaReports[1].kills==4 and not c.BookStore.entry("npc",11318).maps[MAP])
