-- Every item a source names, as the game's answer would give it: written by `python -I tools/items.py
-- pack` from the items' census (the client's shipped tables, the server's rows the client cached over
-- them, and what the server answered when asked), in the client's English. Our addons read an item's
-- name here at once instead of asking the server for each (Buying's catalogue: thousands of items, most
-- not in the client's cache); a client in another language, or an item this holds no answer for, asks
-- the game as before.
--   WowCompanionItems.Get(id)   name, quality, the level it needs (nil each when none is known);
--                               nil alone for an item no source names
WowCompanionItems = { item = {} }
local item = WowCompanionItems.item

function WowCompanionItems.Get(id)
	local s = item[id]
	if not s then return nil end
	local name, quality, level = s:match("^([^\t]*)\t([^\t]*)\t([^\t]*)$")
	return name, tonumber(quality), tonumber(level)
end
