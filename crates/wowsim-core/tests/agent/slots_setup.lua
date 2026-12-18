local slotCount, nextSlot, BELLS, due, RELOAD_AT = 1, 1, 1, 1, 1
local attempts, reports = 0, {}
WC={Link={PromptReload=function() attempts=attempts+1 error("panel failed") end}}
local function say(message) reports[#reports+1]=message end
local function report(key,value) say(key .. value) end
