"""Exercise the real tooltip boundary, event subscriptions, search index and an already typed query."""
import sys
from pathlib import Path
sys.path.insert(0,str(Path(__file__).resolve().parent))
from wowsim import compendium as b

def main():
    lua,_=b.setup(71309,chunks=[],packs=True)
    lua.execute(r"""
local c=HarvestChecklist; local f=c.BookIndex; local raw=C_TooltipInfo.GetHyperlink
local ids={900021,900022,900023,900024}
local word={"Orchid","Cobalt","Umber","Silver"}
local visible,handles,reads,changes={},{},{},{}
local serial=100
for i,id in ipairs(ids) do
 CompendiumEGLink.npc[id]=table.concat({word[i],"Packedtitle","","","","","","merchant","","","","1","","","","",""},'\t')
 visible[id]={}
end
local clock=0; GetTime=function() return clock end
local timers={}
C_Timer.After=function(t,fn) timers[#timers+1]={clock+t,fn} end
local function advance(s)
 clock=clock+s;local was=timers;timers={}
 for _,v in ipairs(was) do if v[1]<=clock then v[2]() else timers[#timers+1]=v end end
end
C_TooltipInfo.GetHyperlink=function(link,...)
 local id=tonumber(link:match("^unit:.*%-(%d+)%-0+$"))
 if not id then return raw(link,...) end
 reads[id]=(reads[id] or 0)+1; serial=serial+1;handles[id]=serial
 if not visible[id] then return {dataInstanceID=serial,lines={{leftText='Stable'..id},{leftText='Level 5',type=0}}} end
 local v=visible[id]
 if id==ids[4] and not v[1] then return nil end
 return {dataInstanceID=serial,lines={{leftText=v[1] or HIDDEN("hidden")},v[2] and {leftText=v[2],type=v[3]} or nil}}
end
c.OnNpcChanged(function(id) if id then changes[id]=(changes[id] or 0)+1 end;c.BookStore.npcChanged(id) end)
local function event(ev,arg)
 for _,fr in ipairs(FRAMES) do if fr.events and fr.events[ev] and fr.scripts.OnEvent then fr.scripts.OnEvent(fr,ev,arg) end end
end
local function drain()
 for i=1,80000 do
  clock=clock+1/60
  local any=false
  for _,fr in ipairs(FRAMES) do if fr:IsShown() and fr.scripts.OnUpdate then fr.scripts.OnUpdate(fr,.05);any=true end end
  if not any then return end
 end
 error('background did not settle')
end
local mapinfo=c.Game.MapInfo;c.Game.MapInfo=function(id)
 if id==MAP then return mapinfo(id) end
 return {mapID=id,mapType=3,name="Map"..id}
end
local function scored()
 -- Normal page work supplies a deadline. Drive just its scoring slice with an unexpired clock.
 local oldclock=debugprofilestop;debugprofilestop=function() return -1 end
 for i=1,80 do if not f.job then break end; c.BookStore.frameNo=i; c.BookStore.searchWork() end
 debugprofilestop=oldclock; assert(not f.job,"query did not complete")
end
c.Read();drain();assert(f.built)
for _,id in ipairs(ids) do
 assert(not reads[id])
 c.NpcName(id)
 c.BookStore.npcChanged(id)
end
drain()
local function check(i)
 local id=ids[i];local v=visible[id]
 local function clean(v) return type(v)=='string' and not issecretvalue(v) and v or nil end
 local name=clean(v[1]);local title=name and clean(v[2])
 if title and ((v[3] and v[3]~=0) or title:match("^Level ")) then title=nil end
 assert(c.NpcGameName(id)==name and c.NpcTitle(id)==title,"authority "..i)
 assert(c.NpcName(id)==(name or word[i]),"label "..i)
 local entry=f.ix.entries['npc:'..id];assert(entry and entry.has[(name or word[i]):lower()])
 assert(entry.has[(title or 'Packedtitle'):lower()])
end
for i=1,4 do check(i) end
local n=reads[ids[1]];local h=handles[ids[1]]
visible[ids[1]]={'Orchid'};for i=1,20 do event("TOOLTIP_DATA_UPDATE",h) end
event("TOOLTIP_DATA_UPDATE",HIDDEN("handle"));drain();check(1);assert(reads[ids[1]]==n+1 and changes[ids[1]]==1)
f.search('fixturemarigold');scored();assert(f.n==0,f.n)
visible[ids[2]]={'Fixturemarigold','Level 5',0};event("TOOLTIP_DATA_UPDATE",handles[ids[2]]);drain();scored()
check(2);assert(f.query=='fixturemarigold' and f.n==1 and f.hits['npc:'..ids[2]] and not f.ix.entries['npc:'..ids[2]].has.cobalt)
visible[ids[1]][2]='Tinsmith';event("TOOLTIP_DATA_UPDATE",h);drain();assert(c.NpcTitle(ids[1])==nil)
event("TOOLTIP_DATA_UPDATE",handles[ids[1]]);drain();scored();check(1);assert(changes[ids[1]]==2)
event("TOOLTIP_DATA_UPDATE",handles[ids[1]]);drain();assert(changes[ids[1]]==2 and not f.job)
visible[ids[2]]={};event("TOOLTIP_DATA_UPDATE",handles[ids[2]]);drain();scored();check(2);assert(f.n==0)
visible[ids[4]]={'Silver','Smith',0};advance(5);drain();scored();check(4)
UnitGUID=function(unit) if unit=='npc' then return 'Creature-0-0-0-0-'..ids[3]..'-a' end end
visible[ids[3]]={'Fixturemarigold','Rank',2};event("UNIT_NAME_UPDATE",'npc');drain();scored();check(3);assert(f.n==1)
local total=function() local n=0;for _,v in pairs(reads) do n=n+v end;return n end
local before=total();for i=1,100 do event('TOOLTIP_DATA_UPDATE',90000000+i);check(1);check(2) end
advance(60);drain();assert(total()==before)
-- An inactive broadcast is constant work. The first direct reader refreshes only its row.
f.search('');visible[ids[3]]={'Fixtureverdantprobe'};event('TOOLTIP_DATA_UPDATE');drain();assert(total()==before)
assert(c.NpcName(ids[3])=='Fixtureverdantprobe' and total()==before+1);drain()
f.search('fixtureverdantprobe');c.NpcIndexReady();drain();scored();assert(f.n==1 and f.hits['npc:'..ids[3]])
-- No keystroke after the active blanket invalidation. Overlapping notifications are coalesced.
visible[ids[1]]={'Fixtureverdantprobe'};for i=1,8 do event('TOOLTIP_DATA_UPDATE') end
drain();scored();assert(f.n==2);for i=1,4 do check(i) end
print("NPC identity: authority, partial title, superseded instance, idle, unkeyed retry, scoped/general invalidation and unchanged query OK")
""")
if __name__=='__main__':main()
