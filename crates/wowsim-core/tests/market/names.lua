want("the item table names Light Leather's one id", table.concat(WowCompanionItems.Named('Light Leather'), ','), "2318")
want("a name no item has: none", #WowCompanionItems.Named('No Such Thing Here'), 0)
want("a name's part is no name", #WowCompanionItems.Named('Light Leat'), 0)
-- an item is found alike whatever was asked before it: rising, falling, missing between and past the last
do
	local ids, names, bad = {}, {}, 0
	for id, name in WowCompanionItems.Names() do
		id = tonumber(id)
		ids[#ids + 1], names[id] = id, name
	end
	local function ask(id) if WowCompanionItems.Get(id) ~= names[id] then bad = bad + 1 end end
	for i = 1, #ids, 7 do ask(ids[i]) ask(ids[i] + 1) end
	for i = #ids, 1, -7 do ask(ids[i]) end
	for i = 1, 2000 do ask(ids[i * 7919 % #ids + 1]) end
	ask(ids[#ids]) ask(ids[#ids] + 1) ask(0)
	want("every packed item answers by its ID in any order", bad, 0)
end
