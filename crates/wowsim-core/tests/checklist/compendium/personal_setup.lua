EVENTS = {}
WC = {
    Saved=function() end,
    Module=function() return {On=function(_,_,fn) SCAN=fn end,
        Event=function(_,event,fn) EVENTS[event]=fn end} end,
    Use=function() error("factual query requested a valuation") end
}
Harvest = { On=function() end, Model={KEEP=600} }
function wipe(t) for k in pairs(t) do t[k]=nil end end
WowCompanionLootDB={party={}}
