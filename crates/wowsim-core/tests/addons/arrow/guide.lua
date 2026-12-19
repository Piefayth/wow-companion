WowCompanionCompendium = {}
local facts = {rev={["3331:1454"]={n=1}}}
HarvestChecklist = {
    Map = function() return { w=1000,h=1000 } end,
    Sources = {},
    Book = { Facts=function() return {} end, Apart=function() return {} end, RecordKinds=function() return {} end },
    Game = { UnitNpc=function() return 3331 end, PlayerMap=function() end, MapOrigin=function(map)
        return 1,Maps[map].north0,Maps[map].west0
    end },
    Claims = { Npc=function() end, Object=function() end },
    LoadLog={}, BookIndex={install=function() end, subscribe=function() end}, Fused={Header=function() end},
    Facts=function() return facts end,
    BookFormat = { player=function()
        return 1454, Maps[1454].west0-Player.west, Maps[1454].north0-Player.north
    end },
}
local function noop() end
local c=HarvestChecklist
c.OnRecord,c.ReadWatched,c.OnNpcChanged,c.Kept,c.OnSeen,c.OnReset=noop,noop,noop,noop,noop,noop
WC.KeptEvents=noop
WC.Perf=WC.Perf or {}
WC.Perf.Wrap=function(_,fn) return fn end
WC.Say = function(words) if words:find("^Kareth") then SAID=words end end
