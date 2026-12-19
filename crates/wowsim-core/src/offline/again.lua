local rerun = function(path, text)
        local fn, problem = loadstring(text, "@Interface\\AddOns\\" .. path:gsub("/", "\\"))
        if not fn then return "x1 " .. tostring(problem) end
        local errors = ScriptErrorsFrame and ScriptErrorsFrame.errorData or {}
        local from = #errors
        -- The calls made by this check are not gameplay timing samples. Leave the accumulated
        -- measurements in place so losing them is still observable.
        local perf = WC.Perf
        local measure = perf and perf.Call
        local function call(_, fn, ...) return pcall(fn, ...) end
        if measure then perf.Call = call end
        local ok, err = pcall(DEV_LOAD_AGAIN, fn, path:match("^[^/]+"))
        if measure and perf.Call == call then perf.Call = measure end
        if not ok then return "x1 " .. tostring(err) end
        if #errors > from then return "x1 " .. tostring(errors[from+1].message) end
    end

function Again(plan, options)
    local ours, only = {}, {}
    for name,spec in pairs(Specs) do if spec.ours then ours[#ours+1]=name end end
    for _,path in ipairs(options.again) do only[path]=true end
    table.sort(ours)
    local step,problem=plan(ours,true)
    assert(not problem,problem)
    local files={}
    for name in step do
        if Specs[name].ours then
            for _,rel in ipairs(Specs[name].files) do
                local path=name.."/"..rel
                if rel:match("%.lua$") and (#options.again==0 or only[path]) then files[#files+1]=path end
            end
        end
    end
    probes()
    Tick(1/60)
    Tick(1/60)
    local was=DEVCHECK_SIG()
    local refused,broken={},{}
    local function check(path,text)
        local never=("\n"..text):match("\n%-%- dev%-load: never %(([^\r\n]+)%)\r?\n")
        if never then refused[path]=never return end
        collectgarbage()
        BORN=BORN+1
        local compare=snapshot(path)
        local error=rerun(path,text)
        local loss=compare()
        local now=DEVCHECK_SIG()
        for i=1,3 do Tick(1/60) end
        local lost=loss()
        local later=DEVCHECK_SIG()
        local changes={}
        if error then changes[1]=error:match("^[^\r\n]*"):sub(1,200) end
        for i,b in ipairs(was) do
            local key=b:match("^%S+")
            local after=later[i]
            if key=="drawn" or ((key=="events" or key=="updates" or key=="hooks") and now[i]==b) then after=now[i] end
            if b~=after then changes[#changes+1]=b.." -> "..tostring(after) end
        end
        if lost then changes[#changes+1]="changed published state at "..lost end
        if error and error:find("its addon's private table",1,true) then
            refused[path]="it uses its addon's private table, which the game hands only to the addon's own load"
        elseif #changes>0 then
            broken[path]="its second run left the session broken: "..table.concat(changes,"; ")
        end
        was=later
    end
    for _,path in ipairs(files) do
        local text=Read(options.root,path)
        if text then only[path]=nil check(path,text) end
    end
    for path in pairs(only) do broken[path]="no such file in loaded addons" end
    return {refused=refused,broken=broken,files=#files}
end
