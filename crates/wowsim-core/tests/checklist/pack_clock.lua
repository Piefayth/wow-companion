local c=HarvestChecklist; local f,b=c.BookIndex,c.Book
c.Read()
for i=1,60000 do
 for _,g in ipairs(FRAMES) do if g:IsShown() and g.scripts.OnUpdate then g.scripts.OnUpdate(g,.05) end end
 if f.built then break end
end
assert(f.built)
local matches,entries=0,0
for _,set in ipairs({c.BookStore.catalogue.npcs,c.BookStore.catalogue.objects}) do
 for _,e in pairs(set) do
  entries=entries+1
  for _,p in ipairs(f.PICKS) do
   local want="no"
   if p.services then
    for _,svc in ipairs(b.Services(e)) do if p.services[svc] then want="yes" end end
   elseif b.Holds(e,p.of) then
    local v=b.Fact(e,p.fact); if v==nil then v=b.Claimed(e,p.fact) end
    want=v==nil and "unchecked" or v==p.want and "yes" or "no"
   end
   if want~="no" then matches=matches+1 end
   assert((f.ans[e] and f.ans[e][p.key] or "no")==want,p.key)
  end
 end
end
local id=887777
local claim={windows={merchant=true},offers={},takes={}}
local e=c.BookStore.applyClaim("npc",id,claim)
local function changed(plus,unknown)
 f.mark(e);local got=c.BookListModel.nearestAll({e}).repair
 assert(got.all==plus and got.unchecked==unknown,"stale at unchanged player position")
end
changed(0,1);claim.repairs=true;changed(1,0);claim.repairs=false;changed(0,0)
e.facts={repair=true};changed(1,0);e.facts.repair=nil;claim.windows.merchant=nil;changed(0,0)
local rows=c.Sources.EGLink().npc
for i,value in ipairs({"0","1",""}) do
 local key=id+i; assert(rows[key]==nil)
 local fs={}; for col=1,17 do fs[col]="" end; fs[12]=value
 rows[key]=table.concat(fs,string.char(9))
 local r=c.Claims.Npc(key).repairs
 assert((i==1 and r==false) or (i==2 and r==true) or (i==3 and r==nil),"repair tri-state")
 rows[key]=nil
end
local oldInfo,oldSize=c.Game.MapInfo,c.Game.MapSize
c.Game.MapInfo=function() return nil end; c.Game.MapSize=function() return 0,0 end
assert(not c.Map(id))
c.Game.MapInfo=function() return {mapType=Enum.UIMapType.Zone} end
assert(not c.Map(id))
c.Game.MapSize=function() return 900,700 end; assert(c.Map(id).w==900)
c.Game.MapInfo,c.Game.MapSize=oldInfo,oldSize
return ("Full pack: %d entries, %d non-no answers agree with fresh scan; unknown/yes/no, service removal and late map info passed"):format(entries,matches)
