local S = WC.Style
WC.Pages.SetShowTab(function(name) SHOWN_TAB = name return true end)
for _, kind in ipairs({ "compendium", "thing", "errands", "counter", "chart" }) do
	WC.Pages.Opens(kind, function(arg, from) OPENED_TAB = { kind = kind, arg = arg, from = from } end)
end
WC.Pages.Register("compendium", {
	tab = "Compendium",
	row = function(p, key, step)
		local id = tonumber(p.arg)
		local comp = WC.Use("compendium")
		local info = id and comp.thing(p.sub, id)
		local r = { name = info and info.name or p.raw, key = key .. p.raw, kind = "door", dest = WC.Row.To(p.raw),
			spot = info and info.spots and info.spots[1], detail = info and info.where }
		if step and step.service then r.spot = comp.map(p.sub, id, step.map, step.service).place end
		if p.sub == "item" then
			r.name, r.icon = WC.ItemName(id), WC.ItemIcon(id)
			if step then
				local lv = WC.LiveValue.Read({ kind = "bag_count", id = id, need = step.need or 1 })
				r.state = { words = lv.done and "Done" or "Collect", count = lv.value }
				r.done = lv.done
			end
		elseif p.sub == "quest" then
			local lv = WC.LiveValue.Read({ kind = "quest", id = id })
			r.done, r.name, r.icon, r.atlas = lv.done, lv.label, lv.mark or S.QUEST.offered, true
			r.state = { words = lv.value, tone = lv.tone }
		end
		r.secondary = WC.Aim.Guide("Panel", r.spot)
		return r
	end,
	build = function(parsed, ctx)
		if parsed.kind == "thing" and parsed.sub == "item" and tonumber(parsed.arg) == 8170 then
			return {
				address = "item:8170", title = "Rugged Leather", tab = "Compendium",
				lines = {
					{ kind = "head", text = "ITEM" },
					{ text = "In bags", value = "12 (13 bank)" },
					{ text = "Auction floor", value = S.Money(1464) },
				},
				items = {
					{ kind = "door", key = "src:11735", label = "GET IT", name = "Stonelash Scorpid",
						detail = "Silithus (53.3, 31.3)", right = "4% (2/55)", dest = WC.Row.To("npc:11735"),
						spot = { map = 1451, x = 53.3, y = 31.3, name = "Stonelash Scorpid" },
						secondary = WC.Aim.Guide("Compendium", { map = 1451, x = 53.3, y = 31.3, name = "Stonelash Scorpid" }) },
					{ kind = "door", key = "src:15170", name = "Rutgar Glyphshaper",
						detail = "Silithus (51.2, 38.9)", right = "25% (1/4)", dest = WC.Row.To("npc:15170"),
						spot = { map = 1451, x = 51.2, y = 38.9, name = "Rutgar Glyphshaper" } },
					{ kind = "door", key = "price:chart", label = "PRICE", name = "History", right = "2 scans", dest = WC.Row.To("chart:8170") },
					{ kind = "door", key = "yours:sell", label = "YOURS", name = "12 in bags", dest = WC.Row.To("counter:sell:8170") },
				},
				hasLive = true,
			}
		end
		if parsed.kind == "thing" and parsed.sub == "npc" and tonumber(parsed.arg) == 11735 then
			return {
				address = "npc:11735", title = "Stonelash Scorpid", tab = "Compendium",
				map = { map = 1451, marks = { { x = 53.3, y = 31.3, atlas = "Waypoint-MapPin-Untracked", lit = true, label = "Stonelash Scorpid", key = "s1" } } },
				placeSpot = { map = 1451, x = 53.3, y = 31.3, name = "Stonelash Scorpid" },
				lines = { { kind = "head", text = "CREATURE" }, { text = "Level", value = "54–55" } },
				items = {
					{ kind = "door", key = "where:1451", label = "WHERE", name = "Silithus", dest = WC.Row.To("zone:1451") },
					{ kind = "command", key = "tgt:11735", label = "CREATURE", name = "Target and mark",
						action = { words = "Target and mark", macro = "/targetexact Stonelash Scorpid" } },
					{ kind = "door", key = "item:8170", label = "DROPS", name = "Rugged Leather", right = "4%", dest = WC.Row.To("item:8170") },
					{ kind = "door", key = "item:8170", label = "SKINNED", name = "Rugged Leather", right = "30%", dest = WC.Row.To("item:8170") },
				},
			}
		end
		if parsed.kind == "thing" and parsed.sub == "npc" and tonumber(parsed.arg) == 15170 then
			return {
				address = "npc:15170", title = "Rutgar Glyphshaper", tab = "Compendium",
				placeSpot = { map = 1451, x = 51.2, y = 38.9, name = "Rutgar Glyphshaper" },
				lines = { { kind = "head", text = "NPC" } },
				items = { { kind = "door", key = "where:1451", label = "WHERE", name = "Silithus", dest = WC.Row.To("zone:1451") } },
			}
		end
		if parsed.kind == "zone" and tonumber(parsed.arg) == 1451 then
			local filter = (ctx and ctx.viewKey) or "all"
			local items = {
				{ kind = "door", key = "z:11735", label = "CREATURES", name = "Stonelash Scorpid", dest = WC.Row.To("npc:11735") },
			}
			if filter == "vendors" then
				items = { { kind = "door", key = "z:15170", label = "VENDORS", name = "Rutgar Glyphshaper", dest = WC.Row.To("npc:15170") } }
			end
			return {
				address = "zone:1451", title = "Silithus", tab = "Compendium",
				views = { { key = "all", name = "All" }, { key = "vendors", name = "Vendors" } },
				viewKey = filter,
				map = { map = 1451, marks = {} },
				lines = { { kind = "head", text = "ZONE" }, { text = "Walked", value = "62%", progress = 0.62 } },
				items = items,
			}
		end
		return nil
	end,
	openTab = function(parsed, from)
		WC.Companion.Open("compendium", parsed, from)
		return true
	end,
})
WC.Pages.Register("chart", {
	tab = "Compendium",
	build = function(parsed, ctx)
		local span = (ctx and ctx.viewKey) or "7d"
		return {
			address = parsed.raw, title = (WC.ItemName(parsed.arg) or "Item") .. " Prices", tab = "Compendium",
			views = { { key = "24h", name = "24h" }, { key = "7d", name = "7d" }, { key = "30d", name = "30d" } },
			viewKey = span,
			chart = { reads = WC.Use("market").history(parsed.arg), line = 1653, span = 7 * 86400, words = "none" },
			lines = { { kind = "head", text = "HORDE MARKET" }, { text = "Floor", value = S.Money(1464) } },
			items = { { kind = "door", key = "c:item", label = "ITEM", name = WC.ItemName(parsed.arg), dest = WC.Row.To("item:" .. parsed.arg) } },
			hasLive = true,
		}
	end,
	openTab = function(parsed, from)
		WC.Companion.Open("chart", { item = parsed.arg, house = parsed.sub }, from)
		return true
	end,
})
WC.Pages.Register("settings", {
	tab = "Settings",
	build = function(parsed)
		return {
			address = parsed.raw, title = parsed.arg or "Settings", tab = "Settings",
			lines = { { kind = "head", text = "STATUS" }, { text = "Companion app", value = "connected" } },
			items = {}, hasLive = true,
		}
	end,
	openTab = function() WC.Pages.ShowTab("Settings") return true end,
})
