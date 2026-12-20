for _,suffix in ipairs({"Backdrop","BackdropColor","BackdropBorderColor"}) do
    REGION_METHODS["Get"..suffix]=nil
    REGION_METHODS["Set"..suffix]=nil
end
function C_Container.GetContainerItemEquipmentSetInfo() return false end
local specs,roots=unpack(...)
local loaded={}
local function files(name)
    assert(not loaded[name],name) loaded[name]=true
    local ns={}
    SIM_ADDON_TABLES[name]=ns
    for _,e in ipairs(specs[name].files) do
        if e.source then
            assert(not loaded[e.name],e.name) loaded[e.name]=true
            assert(loadstring(C_EncodingUtil.DecodeBase64(e.source),"@Interface/AddOns/"..e.name))(name,ns)
        else Element(e) end
    end
end
function Event(ev,...)
    for i=1,#FRAMES do
        local f=FRAMES[i]
        local events=_SIM_FRAME_EVENTS[f]
        if f._allEvents or events and events[ev] then TRIGGER(f,"OnEvent",ev,...) end
    end
end
function Clean()
    assert(#SIM_LUA_ERRORS==0,table.concat(SIM_LUA_ERRORS,"\n"))
    if WC and WC.Problems then local p=WC.Problems()[1] if p then error(p.text) end end
end
local settle=debug.getregistry().settle
function Settle(dt, ready)
    settle.run({
        dt=dt,
        step=function(_, d) TICK(d,true) Clean() end,
        pending=function() return settle.pending() or (ready and not ready() and "addon UI") end,
        state=function() return #FRAMES end,
    })
end
function Slash(cmd)
    for key,v in pairs(_G) do
        if type(v)=="string" and v:lower()==cmd then
            local tag=key:match("^SLASH_(.+)%d+$")
            if tag and SlashCmdList[tag] then return SlashCmdList[tag]("") end
        end
    end
    error(cmd)
end
function Click(label)
    for _,f in ipairs(FRAMES) do
        local scripts=f.scripts or {}
        if f:IsVisible() and (f.kind=="Button" or f.kind=="CheckButton" or scripts.OnClick or scripts.OnMouseDown or scripts.OnMouseUp) then
            local words={}
            local function add(text) if type(text)=="string" then table.insert(words,text) end end
            add(f.name) add(f.text)
            if type(f.fontString)=="table" then add(f.fontString.text) end
            for _,parts in ipairs({f.regions or {},f.children or {}}) do
                for _,r in ipairs(parts) do if r.kind=="FontString" then add(r.text) end end
            end
            if table.concat(words," "):lower():find(label:lower(),1,true) then
                TRIGGER(f,"OnMouseDown","LeftButton")
                if f.Click then BUTTON_EVENT(f,"LeftButton",false,false) end
                TRIGGER(f,"OnMouseUp","LeftButton")
                return
            end
        end
    end
    error("no button "..label)
end
local plan=install(specs,files,Event)
for k,v in pairs(C_AddOns) do _G[k]=v end
SIM_ARM_SECURITY()
local step,err=plan(roots,true)
assert(not err,err)
while step() do end
SIM_LOGGED_IN=true
Event("VARIABLES_LOADED")
Event("PLAYER_LOGIN")
Event("PLAYER_ENTERING_WORLD",true,false)
Settle()
