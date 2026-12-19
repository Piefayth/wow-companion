local held
function reset() held={} end
function update(v)
    local kept=held[v.who] or {}
    held[v.who]=kept
    local rec
    if v.done then
        local now={}
        for _,id in ipairs(v.done) do now[id]=true end
        rec=M.Done(kept.done,now)
        if not rec then
            for id in pairs(kept.done or {}) do assert(now[id]) end
            for id in pairs(now) do assert(kept.done[id]) end
        elseif v.on then kept.done=now end
    else
        rec=M.Standings(kept.rep,v.rows)
        if rec and v.on then
            kept.rep=kept.rep or {}
            for _,row in ipairs(v.rows) do kept.rep[row.faction]=row.reaction end
        end
    end
    if rec and v.on then return M.Line(rec,v.dt) end
end
