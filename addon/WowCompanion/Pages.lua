-- Shared Companion address & page registry (WC.Pages): one application language shared across
-- Compendium, Errands, Counter, Settings, and the Chat side panel. Every tab registers its own
-- address domain here (no cross-addon coupling; dev-load safe via WC.Kept).
--
-- Canonical addresses (derived directly from how the tabs already key their pages):
--   Compendium things:  "item:<id>", "npc:<id>", "object:<id>", "quest:<id>", "recipe:<id>", "spell:<id>"
--                       (plus Compendium sub-levels: "known:<id>", "sell:<id>", "drop:<id>",
--                       "skin:<id>", "craft:<id>", "questget:<id>", "loot:<id>", "teachers:<id>",
--                       "learnhow:<id>", "questknown:<id>", "npcloot:<id>", "npcknown:<id>",
--                       "objloot:<id>", "objknown:<id>", "credits:1")
--   Compendium lists:   "zone:<mapID>", "compendium", "compendium:home", "compendium:nearby", "compendium:recent",
--                       "compendium:todo", "compendium:zones", "compendium:recipes[:<line>]",
--                       "compendium:profession:<line>", "compendium:pick:<need>",
--                       "compendium:market", "compendium:haul[:<mapID>]",
--                       "compendium:zonequests:<mapID>"
--   Price chart:        "chart:<itemID>[:<house>]"
--   Errands:            "errands", "plan:<name>", "errand:<id>"
--   Counter:            "counter", "counter:sell[:<key>]", "counter:buy[:<id>]",
--                       "counter:posts", "counter:bids", "counter:inbox", "counter:send"
--                       (aliases matching WC.Companion.Opens: "selling[:<key>]", "buy[:<id>]")
--   Settings:           "settings", "settings:<section>"
--   Equipped slot:      "equip:<slotID>" (resolves live to "item:<equippedID>" or empty slot)
WC.Pages = WC.Pages or {}
local Pages = WC.Pages

local K = WC.Kept("Core/Pages")
K.providers = K.providers or {}
K.destinations = K.destinations or {}

-- Named operations also accept structured places from other tabs.
function Pages.Opens(kind, fn, can)
	K.destinations[kind] = { open = fn, can = can }
end
local function destination(kind, arg)
	local d = K.destinations[kind]
	if d and (not d.can or d.can(arg) == true) then return d.open, arg end
end
function Pages.CanOpen(kind, arg)
	return destination(kind, arg) ~= nil
end
function Pages.Open(kind, arg, from)
	local open = destination(kind, arg)
	if open then return open(arg, from) end
end

function Pages.SetShowTab(fn) K.showTab = fn end
function Pages.SetCanShowTab(fn) K.canShowTab = fn end
function Pages.CanShowTab(name)
	return K.showTab ~= nil and (not K.canShowTab or K.canShowTab(name) == true)
end
function Pages.ShowTab(name)
	return Pages.CanShowTab(name) and K.showTab(name) == true
end

local COMPENDIUM_THINGS = {
	item = true, npc = true, object = true, quest = true, recipe = true, spell = true,
	instance = true, encounter = true, getroll = true, faction = true,
	known = true, sell = true, drop = true, skin = true, craft = true,
	questget = true, loot = true, teachers = true, learnhow = true,
	questknown = true, npcloot = true, npcknown = true, objloot = true,
	objknown = true, credits = true,
}

local COUNTER_SUBS = {
	sell = "sell", selling = "sell",
	buy = "buy", buying = "buy",
	posts = "posts", yours = "posts",
	bids = "bids",
	inbox = "inbox",
	send = "send",
}

local function trim(s)
	return type(s) == "string" and s:match("^%s*(.-)%s*$") or nil
end

local function extractItemString(s)
	if type(s) ~= "string" then return nil end
	local inner = s:match("|H(item:[^|]+)|h")
	if inner then return inner end
	return s:match("^(item:%d+.*)$")
end

-- Canonical numeric item ID from an item link, item string, or parsed address table.
function Pages.ItemID(addr)
	if type(addr) == "table" then
		if addr.itemID then return addr.itemID end
		addr = addr.link or addr.raw or addr.to or addr.address
	end
	local s = extractItemString(addr)
	return s and tonumber(s:match("^item:(%d+)")) or nil
end

-- Parse any canonical address string into { raw, domain, kind, arg, sub, itemID?, link? }.
function Pages.Parse(addr)
	if type(addr) == "table" then addr = addr.to or addr.address end
	addr = trim(addr)
	if not addr or addr == "" then return nil end

	local unwrapped = addr:match("|H(item:[^|]+)|h")
	if unwrapped then addr = unwrapped end

	local head, rest = addr:match("^([^:]+):(.*)$")
	local lower = (head or addr):lower()

	if COMPENDIUM_THINGS[lower] and rest and rest ~= "" then
		if lower == "spell" and not rest:match("^%d+$") then return end
		local out = { raw = lower .. ":" .. rest, domain = "compendium", kind = "thing", sub = lower, arg = rest }
		if lower == "item" then
			out.itemID = tonumber(rest:match("^(%d+)"))
			if rest:find(":", 1, true) then out.link = out.raw end
		end
		return out
	end
	if lower == "zone" and rest and rest ~= "" then
		local num = tonumber(rest)
		return { raw = "zone:" .. rest, domain = "compendium", kind = "zone", arg = num or rest }
	end
	if lower == "compendium" then
		if not rest or rest == "" or rest:lower() == "home" then
			return { raw = "compendium:home", domain = "compendium", kind = "home" }
		end
		local set, arg = rest:match("^([^:]+):(.*)$")
		set = (set or rest):lower()
		local num = arg and tonumber(arg)
		return { raw = addr, domain = "compendium", kind = "list", sub = set, arg = num or arg }
	end
	if lower == "chart" and rest and rest ~= "" then
		local idStr, house = rest:match("^(%d+):(.+)$")
		local id = tonumber(idStr or rest)
		if id then
			return { raw = house and ("chart:" .. id .. ":" .. house) or ("chart:" .. id),
				domain = "chart", kind = "chart", arg = id, sub = house }
		end
	end
	if lower == "errands" and (not rest or rest == "") then
		return { raw = "errands", domain = "errands", kind = "front" }
	end
	if lower == "plan" and rest and rest ~= "" then
		return { raw = "plan:" .. rest, domain = "errands", kind = "plan", arg = rest }
	end
	if lower == "errand" and rest and rest ~= "" then
		local id = tonumber(rest)
		if id then return { raw = "errand:" .. id, domain = "errands", kind = "errand", arg = id } end
	end
	if lower == "counter" then
		if not rest or rest == "" then
			return { raw = "counter", domain = "counter", kind = "front" }
		end
		local subRaw, arg = rest:match("^([^:]+):(.*)$")
		local sub = COUNTER_SUBS[(subRaw or rest):lower()]
		if sub then
			return { raw = arg and ("counter:" .. sub .. ":" .. arg) or ("counter:" .. sub),
				domain = "counter", kind = sub, arg = arg }
		end
	end
	if lower == "selling" or lower == "buy" then
		local sub = COUNTER_SUBS[lower]
		return { raw = rest and ("counter:" .. sub .. ":" .. rest) or ("counter:" .. sub),
			domain = "counter", kind = sub, arg = (rest and rest ~= "") and rest or nil }
	end
	if lower == "settings" then
		return { raw = (rest and rest ~= "") and ("settings:" .. rest) or "settings",
			domain = "settings", kind = (rest and rest ~= "") and "section" or "front", arg = (rest and rest ~= "") and rest or nil }
	end
	if lower == "equip" and rest and tonumber(rest) then
		return { raw = "equip:" .. tonumber(rest), domain = "equip", kind = "equip", arg = tonumber(rest) }
	end
	return nil
end

-- Convert a Compendium P.* place or cross-tab link table into its canonical address string.
function Pages.FromPlace(place)
	if type(place) == "string" then return place end
	if type(place) ~= "table" then return nil end
	if place.to then return place.to end
	if place.kind == "thing" and place.key then return place.key end
	if place.kind == "home" then return "compendium:home" end
	if place.kind == "chart" and place.item then
		return place.house and ("chart:" .. place.item .. ":" .. place.house) or ("chart:" .. place.item)
	end
	if place.kind == "link" and place.open then
		if place.open == "selling" then
			return place.arg and ("counter:sell:" .. tostring(place.arg)) or "counter:sell"
		elseif place.open == "buy" then
			return place.arg and ("counter:buy:" .. tostring(place.arg)) or "counter:buy"
		elseif place.open == "thing" and place.arg then
			return tostring(place.arg)
		end
	end
	if place.kind == "list" and place.set then
		if place.set == "zone" and place.arg ~= nil then
			return "zone:" .. tostring(place.arg)
		end
		if place.set == "haulhere" and place.arg ~= nil then
			return "compendium:haul:" .. tostring(place.arg)
		end
		if place.arg ~= nil and place.arg ~= "" then
			return "compendium:" .. place.set .. ":" .. tostring(place.arg)
		end
		return "compendium:" .. place.set
	end
	if place.planName then return "plan:" .. place.planName end
	return nil
end

function Pages.Register(domain, provider)
	if type(domain) == "string" and type(provider) == "table" then
		K.providers[domain] = provider
	end
end

function Pages.Provider(domain)
	return K.providers[domain]
end

-- Built-in live equip:<slotID> resolver: delegates to the worn item's preserved link/variant.
local function equipLinkAndID(slot)
	local link = GetInventoryItemLink and GetInventoryItemLink("player", slot)
	if issecretvalue and issecretvalue(link) then link = nil end
	local itemID = GetInventoryItemID and GetInventoryItemID("player", slot)
	if issecretvalue and issecretvalue(itemID) then itemID = nil end
	local addr = extractItemString(link) or (itemID and ("item:" .. itemID)) or nil
	return link, itemID or Pages.ItemID(addr), addr
end

Pages.Register("equip", {
	tab = "Compendium",
	build = function(parsed, ctx)
		local slot = parsed.arg
		local link, _, addr = equipLinkAndID(slot)
		if addr then
			local subCtx = {}
			for k, v in pairs(ctx or {}) do subCtx[k] = v end
			subCtx.link = link or addr
			subCtx.equipSlot = slot
			local resolved = Pages.Resolve(addr, subCtx)
			if resolved then
				resolved.address = addr
				resolved.link = link or addr
				return resolved
			end
		end
		return {
			address = parsed.raw,
			title = "Slot " .. tostring(slot),
			lines = {
				{ kind = "head", text = "EQUIPPED" },
				{ text = "Slot " .. tostring(slot), value = "Empty", kind = "dim" },
			},
			items = {},
			hasLive = true,
		}
	end,
	canTab = function(parsed)
		local _, itemID = equipLinkAndID(parsed.arg)
		return itemID ~= nil and Pages.CanOpenTab("item:" .. itemID)
	end,
	openTab = function(parsed, from)
		local _, itemID = equipLinkAndID(parsed.arg)
		if itemID then return Pages.OpenInTab("item:" .. itemID, from) end
		return false
	end,
})

function Pages.CanResolve(addr)
	local p = Pages.Parse(addr)
	if not p then return false end
	local prov = K.providers[p.domain]
	if not (prov and prov.build) then return false end
	if prov.can then return prov.can(p) == true end
	return true
end

function Pages.Resolve(addr, ctx)
	local p = Pages.Parse(addr)
	if not p then return nil end
	local prov = K.providers[p.domain]
	if not (prov and prov.build) then return nil end
	local page = prov.build(p, ctx or {})
	if page then
		page.address = page.address or p.raw
		page.tab = page.tab or prov.tab
	end
	return page
end

-- A provider can use the step context for quantities and service selection.
function Pages.Row(addr, key, context)
	local p = Pages.Parse(addr)
	local prov = p and K.providers[p.domain]
	return prov and prov.row and prov.row(p, key, context) or nil
end

function Pages.TabOf(addr)
	local p = Pages.Parse(addr)
	local prov = p and K.providers[p.domain]
	return prov and prov.tab or nil
end

-- A specific destination owns both availability and execution. A generic
-- tab opener has no authority to substitute a front page for that target.
local function resolveTab(addr)
	local p = Pages.Parse(addr)
	local prov = p and K.providers[p.domain]
	if not prov or prov.tab and not Pages.CanShowTab(prov.tab) then return end
	if p.domain == "counter" then
		if p.kind == "sell" then return destination("selling", p.arg) end
		if p.kind == "buy" then
			if p.arg and not tonumber(p.arg) then return end
			if p.arg then return destination("buy", tonumber(p.arg)) end
			if not Pages.CanOpen("buy") then return end
		end
	end
	if prov.canTab and prov.canTab(p) ~= true then return end
	return prov.openTab, p
end

function Pages.CanOpenTab(addr)
	return resolveTab(addr) ~= nil
end

function Pages.OpenInTab(addr, from)
	local open, arg = resolveTab(addr)
	if not open then return false end
	-- Named operations perform the navigation directly and can explicitly decline.
	return open(arg, from) ~= false
end
