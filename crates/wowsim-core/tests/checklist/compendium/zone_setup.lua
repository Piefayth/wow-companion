local c=HarvestChecklist;local r=c.Game;local orig=r.MapInfo
local rect=r.MapRect
Q={};local function count(k)Q[k]=(Q[k] or 0)+1 end
r.MapInfo=function(m) count('info:'..m)
 if m==213 or m==279 then return nil end -- actual 71309 client; no source-map lookup is needed
 if m==1414 or m==1415 then if STAGE==0 then return {mapID=m} end;return {mapID=m,mapType=2,name='wide'} end
 if m==MAP then return orig(m) end;return {mapID=m,mapType=3,name='zone'..m} end
r.MapAt=function(m,x,y) count('at:'..m..':'..x..':'..y)
 if STAGE==1 and x<.5 then return nil end
 return x<.5 and {mapID=MAP,mapType=3} or {mapID=m,mapType=2} end
r.MapRect=function(m,on) count('rect:'..on);if STAGE==2 then return 0,0,0,0 end; return .1,.9,0,1 end
local vendor=table.concat({'Test Vendor','','','','','','','merchant','1414,250,400','','','1','','','','',''},'	')
CompendiumEGLink.npc[900011]=vendor;CompendiumEGLink.npc[900012]=vendor
function step()for _,fr in ipairs(FRAMES) do if fr:IsShown() and fr.scripts.OnUpdate then fr.scripts.OnUpdate(fr,.05) end end end
function drain()
 local x=HarvestChecklist.BookIndex; for i=1,90000 do step()
 if x.built and x.qh>x.qt then
   if not WC.Kept('Background').runner:IsShown() then return i end
 end end;error('work did not drain') end
function timer() RUN_TIMERS() return drain() end
PUBLISHED=0;local apply=c.BookStore.applyClaim;c.BookStore.applyClaim=function(...)PUBLISHED=PUBLISHED+1;return apply(...)end
