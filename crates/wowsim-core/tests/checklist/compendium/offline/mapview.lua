local _clock = 0
function WC.Background(job) DRAW = job end
function FRAME() return DRAW(debugprofilestop() + WC.SLICE) end
function debugprofilestop()
    _clock = _clock + 0.8
    return _clock
end
local rgba = {HarvestChecklist.BookLayers.FusedColor(1,15,false)}
assert(#rgba == 4)
for _, v in ipairs(rgba) do assert(type(v) == "number") end
