-- The layer, by when: a "layer" record (where the player stood) each time the game moves the
-- character to another layer (SHARD_TRANSFER, Blizzard's shard transfer). Every record
-- between two of them, and from a session's start to the first, was on one layer;
-- tools/harvest.py's `layered` numbers those stretches. No API names a layer, and since build
-- 71037 a creature's GUID carries a number of its own in its server and zone parts, not the
-- layer's (2026-12-02: four creatures in Orgrimmar, four of each, steady over a read 6 s
-- later; LayerSwap's own finding of 20 Nov 2026), so the GUID's parts stay unread (Core.lua).
-- Whether every move fires it (a zone's border, a group joined, an instance left) is
-- unmeasured.
local H = Harvest

H.Events("Layers", {
	SHARD_TRANSFER = function()
		local map, x, y = H.Place()
		H.Write({ kind = "layer", map = map, x = x, y = y })
	end,
})
