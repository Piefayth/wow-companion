PANEL_REV, PANEL_PAGE, PANEL_TURN, PANEL_CLOSED, PANEL_JOB, PANEL_RUNNING = 0, {}, {}, {}, 0, {}
WC.Panel.SetRunning(function(job) return PANEL_RUNNING[job] or false end)
function PANEL_NUMBER(slot, spec, ends)
    PANEL_REV = PANEL_REV + 1
    local job = PANEL_TURN[slot]
    if not job or PANEL_CLOSED[slot] then PANEL_PAGE[slot] = PANEL_REV end
    if not job then
        PANEL_JOB = PANEL_JOB + 1
        job = PANEL_JOB
        PANEL_TURN[slot], PANEL_RUNNING[job] = job, true
    end
    PANEL_CLOSED[slot] = not spec
    if ends then PANEL_TURN[slot], PANEL_RUNNING[job] = nil, nil end
    return PANEL_REV, PANEL_PAGE[slot], job
end
local function revision(slot, body, ends)
    local rev, page, job = PANEL_NUMBER(slot, body, ends)
    return {kind="panel", slot=slot, rev=rev, page=page, job=job, writer=job, body=body}
end
function PANEL(body, slot)
    return LINK_HANDLERS.panel(revision(slot or "", body, true))
end
function PANEL_STREAM(slot, body)
    return LINK_HANDLERS.panel(revision(slot, body, false))
end
-- a new turn: its first write starts a page
function PANEL_NEW(slot)
    local job = PANEL_TURN[slot or ""]
    if job then PANEL_RUNNING[job] = nil end
    PANEL_TURN[slot or ""] = nil
end
