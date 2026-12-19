WC.Jobs={Model=function() return {Job=function() return {slot='',state='running',lead=1,attempt=1} end} end}
function WCAnswer(ok, text) assert(not RESULT) RESULT=text SUCCESS=ok end
function GetMoney() return 42 end
function WowCompanion_ExportText(n) return n end
C_Map.GetPlayerMapPosition=function() return {x=.3,y=.4} end
C_Map.GetMapInfo=function() return {name="Zone"} end
local p={map=1,x=3,y=4,name="Bank",locationKind="spot"}
calls={}
local function log(s) calls[#calls+1]=s end
WC.YardsTo=function() return 17 end
WC.Has=function(service,method) return service=="nav" and method=="aim" end
local services={
 compendium={observations=function(i) assert(i==4) return {{type="inside",container=3,at=42}},true end,thing=function(k,i)
   if i==2 then return {spots={p}} end
   if i==5 then return {locationKind="pending"} end
   return {spots={{map=1,x=3,y=4,name="Other",surfaces=i==6 and {} or nil,
     locationKind=({[3]="reference",[4]="area"})[i] or "spot"}}}
 end,travel=function(m) return {map=m} end},
 nav={find=function(q) assert(q.max==4) return {p} end},
 pins={set=function(layer,points)
    local q=points[1]
    if q.label=="Other" then return false end
    log(table.concat({"pin",layer,q.map,q.x,q.y,q.label},":"))
    return true
 end,clear=function(layer) log("clear:"..layer) return true end}}
WC.Use=function(k) return services[k] end
WC.Aim={Set=function(owner,key,points,name)
    local q=points[1]
    log(table.concat({"aim",owner,key,q.map,q.x,q.y,name},":"))
 end,Release=function() log("release") end}
WC.Market.Evidence=function(h,id) assert(h=="Horde" and id==2) return {sold=10} end
WC.LootData={Opening=function() return 22,"sample",0 end}
WC.ItemName=function() return "Ore" end
WC.QuestState=function(id) assert(id==4742) return "accepted","ready",123 end
WC.LiveValue={BankItems=function() return nil,"unavailable" end,Holdings=function(id) return {id=id} end,Inventory=function() return {} end}
local e={id=1,plan="town"}
WC.Errands={Get=function() return e end, List=function() return {e} end,
 Add=function(a) if a.text=="scan" then assert(a.done.scanned.house=="Alliance") end if a.text=="already" then return nil,"already done now" end e.text=a.text return 1 end,
 State=function() return {need="Do",press={fn=function() error("never") end}} end,Progress=function() end,
 Where=function() return p end,Edit=function(id,a) return id==1 and a.due==false end,
 Aim=function() return true end,Measured=function() return {eta=10} end,Remove=function() return true end,
 Route=function(plan,quiet,req) assert(not req.refusal()) req.finish() return true end,RouteText=function() return "ordered" end}
local value="1"
C_CVar={GetCVar=function() return value end,GetCVarDefault=function() return "1" end,
 GetCVarInfo=function(n) return value,"1",false,false,false,n=="locked",false end,
 SetCVar=function(n,v) assert(n=="uiScale" and v~=value) value=v=="0.3" and "0.4" or v return true end}
Enum.ConsoleCommandType={Cvar=0}
ConsoleGetAllCommands=function() return {{command="scaleCommand",commandType=1},{command="uiScale",commandType=0}} end
