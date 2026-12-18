local root, frames, window = unpack(...)
local metrics = {peak_frame=0, peak_event=0, peak_handler=0, frames=0}
local make = CreateFrame
function CreateFrame(...)
    local f = make(...)
    f.addon = CURRENT
    return f
end

local function fire(event,...)
    local label = event=="ADDON_LOADED" and event.." "..(...) or event
    local total = 0
    local listeners = {}
    for i,f in ipairs(EVENTS[event] or {}) do listeners[i]=f end
    for _,f in ipairs(listeners) do
        local fn = f.scripts.OnEvent
        if fn then
            local who = f.addon or "?"
            local name = label.." on "..HandlerLabel(f,fn).." ("..who..")"
            local _,_,ticks = RUN(name,who,fn,f,event,...)
            total = total + ticks
            metrics.peak_event = math.max(metrics.peak_event,ticks)
        end
    end
    metrics[label]=total
end

local function files(name)
    local ns = {}
    for _,file in ipairs(Specs[name].files) do
        local path = name.."/"..file
        local source = window or Read(root.."/"..path)
        if source then
            local fn = assert(loadstring(source,"@Interface\\AddOns\\"..path:gsub("/","\\")))
            RUN("load "..path,name,fn,name,ns)
        end
    end
    if name=="Harvest" then
        local _,ok=RUN("saved fixtures/Harvest",name,Fixture)
        assert(ok, FIRSTERR[name] and FIRSTERR[name][1])
    end
end

local roots={}
for n in pairs(Specs) do
    if n:match("^WowCompanion") or n:match("^Harvest") or n:match("^SimpleController") or n:match("^Compendium_") then
        roots[#roots+1]=n
    end
end
local step,problem=Install(Specs,files,fire)(roots)
assert(not problem,problem)
while step() do end
if HarvestDB then HarvestDB.calendarKnown=true end
fire("PLAYER_LOGIN")
fire("PLAYER_ENTERING_WORLD",false,true)
fire("SPELLS_CHANGED")
fire("BAG_UPDATE_DELAYED")
fire("ZONE_CHANGED_NEW_AREA")
COUNTING=true
collectgarbage("stop")
local live=collectgarbage("count")
for i=1,frames do
    if not window and i==2 then
        RUN("the Companion window opened on the Compendium","open",function()
            WC.Tap.Fire()
            WC.Companion.ShowTab("Compendium")
            if WowCompanionLog then WowCompanionLog:Show() end
        end)
    end
    FRAMENO=i
    local _,ticks=Tick(1/60)
    metrics.peak_frame=math.max(metrics.peak_frame,ticks)
    metrics.frames=metrics.frames+ticks
    if collectgarbage("count")>live*2 then
        collectgarbage()
        live=collectgarbage("count")
    end
end
COUNTING=false
collectgarbage("restart")
for key,c in pairs(LONGEST) do
    metrics["peak "..key]=c.ticks
    metrics.peak_handler=math.max(metrics.peak_handler,c.ticks)
end
fire("PLAYER_LOGOUT")
assert(not OVER and #HUNG==0,OVER or HUNG[1])
for k,v in pairs(INSTRUCTIONS) do metrics[k]=v end
-- Missing answers from the offline API are recorded by RUN. Compare them too.
for name,errors in pairs(FIRSTERR) do metrics["errors "..name]=errors end
return metrics
