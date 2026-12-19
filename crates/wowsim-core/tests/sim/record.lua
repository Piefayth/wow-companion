-- Repeat the same observations across timed chunks. Counts must survive even
-- when none of the original journal text remains on the next login.
local chunks = ...
local H, M = Harvest, Harvest.Model
local tick = debug.getregistry().dispatch.tick
for n = 1, chunks do
    if n > 1 then
        tick(900)
        -- A path sample reserves its line until the following frames read its anchors.
        while H.HeightBusy() do tick(1/60) end
    end
    local guid = ("Creature-0-1-1-1-9-%010X"):format(n)
    local now, model = GetServerTime(), H.Session()
    H.Write({kind="life", life=n, npc=9, guid=guid})
    M.Kill(model, guid, now, {npc=9, group=0, map=1454, x=500, y=500})
    M.Window(model, now, 0, {{window="kill", src="npc", id=9, guid=guid, group=0,
        map=1454, x=500, y=500, items={[8170]=1}}})
end
FIRE("PLAYER_LOGOUT")
assert(H.Chunks() == chunks, ("closed %d of %d chunks"):format(H.Chunks(), chunks))
