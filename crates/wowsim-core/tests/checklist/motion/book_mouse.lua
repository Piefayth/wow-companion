local C, p = HarvestChecklist, BOOKPAGE
local u, nav, rows = WowCompanionCompendium.BookUI, WowCompanionCompendium.BookNav, WowCompanionCompendium.BookList
MOUSE = true
-- Home: its doors (Nearby, To do, Zones), its need tiles and its search field
p:Show(); WowCompanionCompendium.BookMode(#WowCompanionCompendium.BookModes)
local function frames(n)
	for _ = 1, n do
		TICK(0.6)
	end
end
local function fire(b, ev, ...) local f = b:GetScript(ev) if f then f(b, ...) end end
MenuUtil = { CreateContextMenu = function(_, build)
	build(nil, { CreateButton = function() end, CreateRadio = function() end, CreateTitle = function() end })
end }
SETTLE(0.6, 300)
local misses, doors = {}, 0
local keys = {}
for stop, b in pairs(rows.painted()) do
	if b.entry and WC.Row.PointerLit(b.entry) then keys[#keys + 1] = stop end
end
table.sort(keys)
for _, stop in ipairs(keys) do
	local b = rows.painted()[stop]
	local it = b.entry
	local here = "Compendium > " .. tostring(it.name or it.key)
	doors = doors + 1
	local sel = rows.selected()
	if b.isLit then misses[#misses + 1] = here .. ": lit with the pointer away" end
	fire(b, "OnEnter")
	if not b.isLit then misses[#misses + 1] = here .. ": the pointer on it does not light it" end
	if WowCompanionCompendium.BookList.shownStop() ~= stop then misses[#misses + 1] = here .. ": the preview is not its own under the pointer" end
	if rows.selected() ~= sel then misses[#misses + 1] = here .. ": the pointer on it changed the selection" end
	fire(b, "OnLeave")
	if b.isLit then misses[#misses + 1] = here .. ": still lit with the pointer gone" end
	if WowCompanionCompendium.BookList.shownStop() ~= rows.selected() then misses[#misses + 1] = here .. ": the preview still its own with the pointer gone" end
	fire(b, "OnMouseDown", "RightButton"); fire(b, "OnClick", "RightButton")
	if rows.selected() == stop then misses[#misses + 1] = here .. ": a right click selected it" end
end
-- one click on a door goes in
for stop, b in pairs(rows.painted()) do
	local it = b.entry
	if it and WC.Row.PointerLit(it) and it.dest and it.dest.place.kind ~= "link" then
		local depth = nav:Depth()
		fire(b, "OnEnter"); fire(b, "OnClick", "LeftButton"); frames(2)
		if nav:Depth() ~= depth + 1 then misses[#misses + 1] = "Compendium > " .. tostring(it.name) .. ": one click did not go in" end
		u.pop(); frames(2)
		break
	end
end
return table.concat(misses, "\n"), doors
