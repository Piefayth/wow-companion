local function fire(b, ev, ...)
	if b.scripts[ev] then b.scripts[ev](b, ...) end
	for _, h in ipairs(b.hooks and b.hooks[ev] or {}) do h(b, ...) end
end
-- MOUSE_WALK(tool, where, misses, settle) -> how many doors and commands it walked
function MOUSE_WALK(tool, where, misses, settle)
	WC.Mouse = function() return true end
	for _, fn in ipairs(BUS.INPUT_MODE or {}) do fn(true) end
	local acted
	-- every press's fn heard as it runs, whatever runs it (the row's click, the surface's macro)
	local heard = setmetatable({}, { __mode = "k" })
	local function hear(list)
		for _, it in ipairs(list or {}) do
			local p = it.action
			if p and p.fn and not heard[p] then
				local fn = p.fn
				p.fn = function(...) acted = true return fn(...) end
				heard[p] = true
			end
		end
	end
	local real = tool.Draw
	function tool:Draw(...)
		real(self, ...)
		hear(self.items)
		hear(self.fields)
	end
	local function draw()
		if settle then settle() end
		tool:Draw()
	end
	local function bad(here, why) misses[#misses + 1] = here .. ": " .. why end
	-- the frame the pointer is on for a row: the secure surface over it, where its press is protected
	local function target(row) return row.surface and row.surface:IsVisible() and row.surface or row end
	local function point(row, on)
		local b = target(row)
		HOVER = on and b or nil
		fire(b, on and "OnEnter" or "OnLeave")
		draw()
	end
	-- a left click as the game makes it: the press, then the release (a secure surface's macro run
	-- where it is the page's own, else said: the press's macro set is its act)
	local function click(row)
		local b = target(row)
		HOVER = b
		fire(b, "OnMouseDown", "LeftButton")
		if b == row then return fire(b, "OnClick", "LeftButton") end
		fire(b, "PreClick", "LeftButton", false)
		local text = b:GetAttribute("macrotext1")
		local own = text and text:match("^/run (WCTool%a+%b())$")
		if own then assert(loadstring(own))() elseif text and text ~= "" then acted = true end
		fire(b, "PostClick", "LeftButton", false)
	end
	local count, seen = 0, {}
	local function rows(list, form, here)
		local keys = {}
		for _, row in pairs(list.painted) do keys[#keys + 1] = row.entry.key end
		table.sort(keys)
		local thing
		for _, key in ipairs(keys) do
			draw()
			local row = list:RowOf(key)
			local it = row and row.entry
			local at = here .. " > " .. tostring(it and (it.name ~= "" and it.name or it.key))
			if it and it.kind == "thing" then thing = thing or key end
			if it and (it.kind == "door" or it.kind == "command") and WC.Row.IsStop(it) then
				count = count + 1
				local chosen, top = tool.chosen, tool:Top()
				if row.chosen then bad(at, "lit with the pointer away") end
				if chosen == key then bad(at, "selected") end
				point(row, true)
				row = list:RowOf(key)
				if not (row and row.chosen) then bad(at, "the pointer on it does not light it") end
				if row and row.hoverLight and row.hoverLight:IsShown() then bad(at, "the pointer on it takes the faint light") end
				if not form and tool.hovered ~= key then bad(at, "the pane is not its own under the pointer") end
				if tool.chosen ~= chosen then bad(at, "the pointer on it changed the selection") end
				point(row, false)
				row = list:RowOf(key)
				if row and row.chosen then bad(at, "still lit with the pointer gone") end
				if tool.hovered ~= nil then bad(at, "the pane still its own with the pointer gone") end
				acted = nil
				if row then click(row) end
				draw()
				if tool:Top() ~= top then
					if it.kind ~= "door" then bad(at, "a command went into a place") end
					local place = tool:Top()
					if not seen[place.id or place] then
						seen[place.id or place] = true
						rows(tool.list, false, at)
					end
					tool:Pop()
					draw()
				elseif it.kind == "door" then
					bad(at, "one click did not go in")
				elseif not acted then
					bad(at, "one click did not act")
				end
				HOVER = nil
				if tool:Top() == top then
					local after = list:RowOf(key)
					if tool.chosen == key then bad(at, "selected by its click") end
					if after and after.entry.key == key and after.chosen then bad(at, "left lit after its click") end
				end
			end
		end
		-- a thing, clicked, is selected and stays lit with the pointer gone
		if thing and not form then
			local row = list:RowOf(thing)
			click(row)
			draw()
			point(row, false)
			row = list:RowOf(thing)
			if tool.chosen ~= thing or not (row and row.chosen) then bad(here .. " > " .. thing, "a thing clicked is not selected and lit") end
			-- its form's commands (Sell's Post, a bid's Bid) are buttons too
			if tool.hasForm and tool:Top() and tool.formList then rows(tool.formList, true, here .. " > " .. thing) end
		end
	end
	draw()
	seen[tool:Top().id or tool:Top()] = true
	rows(tool.list, false, where)
	return count
end
