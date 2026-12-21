assert(start(1,1)) calibrated() play(true) play(true) drain(1)
local panel
local model = WC.JobsModel.new({store={},lines={},now=GetTime,wall=time,heard=function() return true end,command=function() end})
model:Mail({{kind="job",job=42,state="running",slot="",lead=42,attempt=1,through=5}})
for _,v in ipairs(views) do
    if v.kind == "panel" then
        panel = v.body
    else
        assert(v.through==6)
        assert(model:Preview(v))
    end
end
assert(model:Job(42).through==6 and model.store.jobs[42].through==6)
assert(model.views[""].caption=="Hi" and model:Job(42).reply.text==expected)
assert(panel.title=="Live" and panel.sections[1].rows[1].n==42 and #panel.sections[2].entries[1].label==1500)
assert(not model.store.jobs[42].reply and not model.store.jobs[42].details)
-- from a cancel's press on, the job's stream shows nothing more: a newer
-- view is shown before the press and refused after it
local last
for _,v in ipairs(views) do if v.kind == "activity" then last = v end end
local function newer(by)
    local v = {}
    for k, x in pairs(last) do v[k] = x end
    v.revision = last.revision + by
    return v
end
assert(model:Preview(newer(1)))
model:CancelJob(42)
assert(not model:Preview(newer(2)))
-- Failing the job clears its chat reply, never the slot's live panel.
model:Mail({{kind="job",slot="",job=42,state="failed"}})
assert(panel.title=="Live" and not model:Job(42).reply and not model.store.jobs[42].reply)
