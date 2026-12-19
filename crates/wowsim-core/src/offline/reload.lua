local options=...
local root, frames, settle, window = options.root, options.frames, options.settle, options.window
local timing,background={},{}
local function run(label,...)
    local ms,ok,ticks=RUN(label,...)
    timing[label]=(timing[label] or 0)+ms
    return ms,ok,ticks
end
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
            local _,_,ticks = run(name,who,fn,f,event,...)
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
        local spec=Specs[name]
        local source = window or (file:match("%.lua$") and Read(spec.root or root,path))
        if not source and spec.generated then source=Read(spec.generated,path) end
        if source then
            local fn,err = loadstring(source,"@Interface\\AddOns\\"..path:gsub("/","\\"))
            run("load "..path,name,fn or err,name,ns)
        end
    end
    if name=="WowCompanion" and options.report then
        local add,wrapped=WC.Background,{}
        WC.Background=function(job,...)
            if not wrapped[job] then
                local at=debug.getinfo(job,"S")
                local where=at.short_src..":"..at.linedefined
                wrapped[job]=function(stop)
                    local start=WOWSIM_WALL_MS()
                    local done=job(stop)
                    background[where]=(background[where] or 0)+WOWSIM_WALL_MS()-start
                    if done then wrapped[job]=nil end
                    return done
                end
            end
            return add(wrapped[job],...)
        end
    end
    for _,save in ipairs(Specs[name].saves or {}) do
        local t=WOWSIM_WALL_MS()
        local fn,err=loadstring(assert(Read(save.path)),"@"..save.scope.."/"..name..".lua")
        local parse=WOWSIM_WALL_MS()-t
        local key="saved "..save.scope.."/"..name
        run(key,name,fn or err)
        timing[key]=timing[key]+parse
    end
    if name=="Harvest" and not options.installed then
        local _,ok=RUN("saved fixtures/Harvest",name,Fixture)
        assert(ok, FIRSTERR[name] and FIRSTERR[name][1])
    end
end

local roots={}
for n in pairs(Specs) do
    if options.all or n:match("^WowCompanion") or n:match("^Harvest") or n:match("^SimpleController") or n:match("^Compendium_") then
        roots[#roots+1]=n
    end
end
local plan=Install(Specs,files,fire)
local step,problem=plan(roots)
if problem then
    if not options.installed then error(problem) end
    metrics.dependency=problem
end
while step() do end
if HarvestDB then HarvestDB.calendarKnown=true end
fire("PLAYER_LOGIN")
fire("PLAYER_ENTERING_WORLD",false,true)
fire("SPELLS_CHANGED")
fire("BAG_UPDATE_DELAYED")
fire("ZONE_CHANGED_NEW_AREA")
COUNTING=true
SAMPLING=options.heat and true or false
collectgarbage("stop")
local gc={runs=0,total=0,peak=0}
local live=collectgarbage("count")
local watch=function()
        local W = WowCompanionCompendium
        local E, laid = W.BookMap.E, W.BookMap.laid
        local mine, other, heat = 0, 0, 0
        -- every shape the look picked has drawn for it (a shape laid while a newer one of the same look is made stays shown)
        ONES = ONES or setmetatable({}, { __mode = "k" })
        if E.one then ONES[E.one.shape] = true end
        for _, l in ipairs(laid.pool) do
            if l.on and l.kind == "fill" then
                if ONES[l.key] then mine = mine + l.nt else other = other + l.nt end
            elseif l.on and l.kind == "heat" then heat = heat + l.nt end
        end
        local stars = 0
        for _, k in ipairs(E.marks or {}) do if k.other then stars = stars + 1 end end
        local w = W.BookUI.working and W.BookUI.working:IsShown() and E.work and E.work.words or nil
        return (mine > 0 and "the shape" or "no shape") .. (other > 0 and ", ANOTHER LOOK" or "") .. ", "
            .. stars .. " stars, " .. (heat > 0 and "heat drawn" or "no heat") .. (w and (", says: " .. w) or "")
    end
local jobs=function() local out = {} for slot, j in pairs(HarvestChecklist.BookStore.jobs) do out[#out+1] = slot .. (j.run and "*" or "") end
        table.sort(out) return table.concat(out, " ") end
local function pending()
    local bg = WC and WC.Kept and WC.Kept("Background")
    if bg then
        if #bg.jobs > 0 then return "bg.jobs (" .. tostring(bg.names[bg.jobs[1]]) .. ")" end
        if #bg.urgent > 0 then return "bg.urgent (" .. tostring(bg.names[bg.urgent[1]]) .. ")" end
        if #bg.first > 0 then return "bg.first (" .. tostring(bg.names[bg.first[1]]) .. ")" end
        if bg.deferred and bg.deferred.head then return "bg.deferred (" .. tostring(bg.deferred.head.key) .. ")" end
        if bg.repeatInput then return "bg.repeatInput" end
        for tier = 0, 3 do
            local n = bg.ready and bg.ready[tier] and bg.ready[tier].head
            while n do
                -- In offline stand_in without map DB2 tables, BookTab re-queues the 1-frame viewport task every tick while awaiting map metadata.
                if not (tier == 0 and n.key == "viewport" and not next(UIMAPS)) then
                    return "bg.ready[" .. tier .. "] (" .. tostring(n.key) .. ")"
                end
                n = n.next
            end
        end
    end
    local C = HarvestChecklist
    if C then
        local r = C.LoadLog and C.LoadLog.read
        if r and not (r.ended or r.error) then return "journal read active" end
        if r and r.kept and not (r.kept.ended or r.kept.error) then return "journal kept read active" end
        if C.BookStore and next(C.BookStore.jobs) ~= nil then
            return "BookStore job " .. tostring((next(C.BookStore.jobs)))
        end
    end
    for _, t in ipairs(TIMERS) do
        if not t.cancelled and not t.every then
            local info = type(t.fn) == "function" and debug.getinfo(t.fn, "S")
            local site = info and (info.source .. ":" .. info.linedefined)
            if t.at <= GAMETIME + 1/60 + 1e-9 or not (site and FIRED_TIMERS and FIRED_TIMERS[site]) then
                return "pending timer " .. (site or HandlerLabel(t, t.fn))
            end
        end
    end
    return nil
end
local function snapshot()
    local marks, active = 0, 0
    local st = WC and WC.Kept and WC.Kept("Startup")
    if st and st.marks then for _ in pairs(st.marks) do marks = marks + 1 end end
    for _, f in ipairs(UPDATERS) do
        if f.scripts.OnUpdate and f:IsVisible() then active = active + 1 end
    end
    local probs = WC and WC.Problems and #WC.Problems() or 0
    local solves = HarvestChecklist and HarvestChecklist.BookStore and HarvestChecklist.BookStore.solves or 0
    local built = HarvestChecklist and HarvestChecklist.BookIndex and HarvestChecklist.BookIndex.built and 1 or 0
    local claims = HarvestChecklist and HarvestChecklist.BookStore and HarvestChecklist.BookStore.claimsDone and 1 or 0
    local cat = WC and WC.AuctionBuying and WC.AuctionBuying.cat
    local catVer = cat and ((cat.version or 0) .. "/" .. (cat.ordered or 0)) or ""
    return table.concat({ ERRCOUNT, probs, marks, #FRAMES, #HOOKS, active, solves, built, claims, catVer, options.thing and watch() or "" }, ":")
end
local last, prevState, lastWhy, settled, errBase
local limit = settle or frames
local minFrame = (not window and options.open) and 2 or 1
for i=1,limit do
    if not window and options.open and i==2 then
        RUN("the Companion window opened on the Compendium","open",function()
            WC.Tap.Fire()
            WC.Companion.ShowTab("Compendium")
            if WowCompanionLog then WowCompanionLog:Show() end
            local C,W=HarvestChecklist,WowCompanionCompendium
            if W.BookUI and W.BookUI.shift then
                W.BookUI.shift:SetSize(720,460)
                W.BookUI.lay()
            end
            if options.open=="nearby" then W.BookNav:Push(C.BookPlaces.list("nearby",nil,"Nearby")) end
            if options.search then C.BookIndex.search(options.search) end
            if options.thing then
                W.BookMap.mini:SetSize(360,240)
                W.BookMap.view:SetSize(360,240)
                W.BookMap.setHeat(options.heat)
                W.BookNav:Push(C.BookPlaces.thing(options.thing))
            end
        end)
    end
    if i == minFrame then errBase = ERRCOUNT end
    FRAMENO=i
    local ms,ticks=Tick(1/60)
    if options.thing and i>=2 then
        local now=watch().." jobs "..jobs()
        if now~=last then metrics["map frame "..i]=now last=now end
    end
    timing.frames=(timing.frames or 0)+ms
    metrics.peak_frame=math.max(metrics.peak_frame,ticks)
    metrics.frames=metrics.frames+ticks
    if collectgarbage("count")>live*2 then
        local start=WOWSIM_WALL_MS()
        collectgarbage()
        local elapsed=WOWSIM_WALL_MS()-start
        gc.runs,gc.total,gc.peak=gc.runs+1,gc.total+elapsed,math.max(gc.peak,elapsed)
        live=collectgarbage("count")
    end
    if settle and i>=minFrame then
        local why = pending()
        if why then
            prevState, lastWhy = nil, why
        else
            local now = snapshot()
            if now == prevState then settled = i break end
            lastWhy = prevState and ("state changed " .. prevState .. " -> " .. now) or ("quiet " .. now)
            prevState = now
        end
    end
end
COUNTING=false
SAMPLING=false
collectgarbage("restart")
if settle then
    assert(settled, "did not settle within "..limit.." frames: "..tostring(lastWhy)..(LASTERR and (" (last error: "..LASTERR..")") or ""))
    metrics.settled_frame = settled
    assert(ERRCOUNT == errBase, "runtime error during frames: " .. tostring(LASTERR))
    local probs = WC and WC.Problems and WC.Problems()
    assert(not probs or #probs == 0, probs and probs[1] and probs[1].text)
end
for key,c in pairs(LONGEST) do
    metrics["peak "..key]=c.ticks
    metrics.peak_handler=math.max(metrics.peak_handler,c.ticks)
end
if options.again then metrics.again=Again(plan,options) end
fire("PLAYER_LOGOUT")
if options.report then
    metrics.wall_ms=timing
    metrics.background_ms=background
    metrics.gc_ms=gc
    metrics.handler_ms=WORK
    metrics.handler_growth_kb=GREW
    metrics.startup=WC and WC.StartupText and WC.StartupText()
    metrics.heapKB=collectgarbage("count")
    metrics.calls=LONGEST
    metrics.profile=PROFILE
end
assert(not OVER and #HUNG==0,OVER or HUNG[1])
for k,v in pairs(INSTRUCTIONS) do metrics[k]=v end
-- Missing answers from the offline API are recorded by RUN. Compare them too.
for name,errors in pairs(FIRSTERR) do metrics["errors "..name]=errors end
return metrics
