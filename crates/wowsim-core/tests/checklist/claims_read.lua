local perturb=(function()
local function of(p, form)
	if not form then return true end
	if form:sub(1, 1) == "=" then return p == form:sub(2) end
	return p:match("^%a+%d+$") ~= nil and p:match("^%a+") == form:sub(2)
end
local function change(v)
	if v == "" then return v end
	local a, num, b = v:match("^(.-)(%d+)(%D*)$")
	if num then return a .. (tonumber(num) + 1) .. b end
	return v .. "x"
end
-- a part changed: slot k of it, else each slot
local function part(p, k)
	local slots, q = {}, 0
	for sl in (p .. "/"):gmatch("([^/]*)/") do
		q = q + 1
		slots[q] = (not k or q == k) and change(sl) or sl
	end
	return table.concat(slots, "/")
end
return function(s, i, j, k, form)
	local out, n = {}, 0
	for f in (s .. "\t"):gmatch("([^\t]*)\t") do
		n = n + 1
		if n == i then
			local rows = {}
			for row in (f .. ";"):gmatch("([^;]*);") do
				local parts, m = {}, 0
				for p in (row .. ","):gmatch("([^,]*),") do
					m = m + 1
					if (not j or m == j) and of(p, form) then p = part(p, k) end
					parts[m] = p
				end
				rows[#rows + 1] = table.concat(parts, ",")
			end
			f = table.concat(rows, ";")
		end
		out[n] = f
	end
	return table.concat(out, "\t")
end
end)()
local diff=(function()
local function key(k) return type(k) == "number" and "#" or tostring(k) end
local function diff(a, b, path, out)
	if type(a) ~= "table" or type(b) ~= "table" then
		if a ~= b then out[path] = true end
		return
	end
	for k, v in pairs(a) do diff(v, b[k], path .. "." .. key(k), out) end
	for k, v in pairs(b) do if a[k] == nil then diff(nil, v, path .. "." .. key(k), out) end end
end
return function(a, b, path) local out = {} diff(a, b, path, out) return out end
end)()
local parser={
    ["eglink:npc"]= "Npc", ["eglink:object"]= "Object", ["eglink:quest"]= "Quest", ["eglink:questText"]= "QuestText", ["eglink:questObj"]= "QuestObjectives",
    ["eglink:encounter"]= "Encounter", ["eglink:roll"]= "Roll", ["eglink:instance"]= "Instance",
    ["eglink:turnIn"]= "TurnIn", ["eglink:creaturePay"]= "CreaturePay", ["eglink:factionRep"]= "FactionRep",
    ["eglink:vendor"]= "Vendor",
    ["eglink:trainer"]= "Trainer", ["eglink:loot"]= "Loot", ["eglink:route"]= "Routes", ["eglink:item"]= "Item",
    ["eglink:flight"]= "Flight", ["eglink:lootOf"]= "LootOf", ["eglink:builds"]= "Source", ["eglink:zoneQuests"]= "QuestsOn",
    ["eglink:lootQuest"]= "LootQuests", ["eglink:also"]= "AlsoDone",
    ["droptables:mob"]= "Drops",
    ["droptables:item"]= "Item",
}
ANSWERS={"Npc", "Object", "Quest", "QuestText", "QuestObjectives", "Encounter", "Roll", "Instance",
           "TurnIn", "CreaturePay", "FactionRep",
           "Vendor", "Trainer", "Loot", "Drops", "Item", "Routes", "Master", "Flight", "LootOf",
           "Source", "DropSource", "CREDITS", "QuestsOn", "ItemName", "ItemIds", "LootQuests", "AlsoDone"}
local cl=HarvestChecklist.Claims
cl.Stores()
local packs={eglink=CompendiumEGLink,droptables=CompendiumDropTables}
local function ask(fn,id)
    if fn=="QuestsOn" then return cl.QuestsOn(id,HarvestChecklist.BookStore.book.quests) end
    if fn=="LootOf" then
        local side,n=id:match("^(%w+):(%d+)$")
        return cl.LootOf(side,tonumber(n))
    end
    return cl[fn](id)
end
local function changes(shape,atom)
    local src,name,i,rest=shape:match("^(%w+):(%w+)%.f(%d+)(.*)$")
    local fn=parser[src..":"..name]
    local changed={}
    if not fn then return changed end
    local data=packs[src][name]
    local j,k,word=rest:match("%.p(%d+)"),rest:match("%.s(%d+)"),rest:match("[=~].*$")
    for n,id in ipairs(atom.more) do
        if n>3 and next(changed) then break end
        local original=data[id]
        cl.cache=nil
        local before=ask(fn,id)
        data[id]=perturb(original,tonumber(i),tonumber(j),tonumber(k),word)
        cl.cache=nil
        local after=ask(fn,id)
        data[id]=original
        for path in pairs(diff(before,after,fn)) do changed[path]=true end
    end
    cl.cache=nil
    return changed
end
local function ways(key)
    local loot=packs.eglink.loot
    for way in key:gmatch("|[^|]+") do
        local first,last=key:find(way,1,true)
        local bare=key:sub(1,first-1)..key:sub(last+1)
        local old=loot[bare]
        loot[bare]=loot[key]
        cl.cache=nil
        local fields=diff(cl.Loot(key),cl.Loot(bare),"Loot")
        fields["Loot.id"]=nil
        assert(next(fields),key.." loses "..way)
        loot[bare]=old
        cl.cache=nil
    end
end
local keys,zones,ids={},{},{npc={},object={}}
local function add(side,n)
    keys[side..":"..n]=true
    if ids[side] then ids[side][tonumber(n)]=true end
end
local function items(list)
    for i,it in ipairs(list and list.items or {}) do if i>3 then break end add("item",it.item) end
end
local side={npc="npc",mob="npc",vendor="npc",trainer="npc",flight="npc",creaturePay="npc",object="object",
    quest="quest",item="item",encounter="encounter",instance="instance",also="quest",questObj="quest",
    questText="quest",turnIn="quest",factionRep="faction"}
local function things(name,id)
    if side[name] then add(side[name],id)
    elseif name=="roll" then
        local n=id:match("^encounter:(%d+)|")
        if n then add("encounter",n) end
        items(cl.Roll(id))
    elseif name=="route" then
        local master=cl.Master(id)
        if master then add("npc",master) end
    elseif name=="loot" or name=="lootOf" then
        local s,n=id:match("^(%w+):(%d+)")
        if s=="npc" or s=="object" or s=="item" then add(s,n) end
        if name=="loot" then items(cl.Loot(id)) end
    elseif name=="zoneQuests" then zones[tonumber(id)]=true end
end
local function sorted(t)
    local a={}
    for k in pairs(t) do a[#a+1]=k end
    table.sort(a)
    return a
end
PARSED={}
for shape,atom in pairs(ATOMS) do
    PARSED[shape]={n=atom.n}
    if not shape:find("[",1,true) then PARSED[shape].paths=sorted(changes(shape,atom)) end
end
for shape,atom in pairs(ATOMS) do
    if shape:match("^eglink:loot%[") then ways(atom.more[1]) end
    local name=shape:match("^%w+:(%w+)")
    for i=1,math.min(3,#atom.more) do things(name,atom.more[i]) end
end
SHOW,IDS,ZONES=sorted(keys),{npc=sorted(ids.npc),object=sorted(ids.object)},sorted(zones)
