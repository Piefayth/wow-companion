local runner = WC.Kept("Background").runner
function CROSS_TICK()
	if runner:IsShown() then runner.scripts.OnUpdate(runner, 0.016) end
	WC.Motion.Step(.016)
end
local tick = CROSS_TICK
-- a script of a button's run as the game runs it, its hooks after (stand-ins that keep them apart)
function CROSS_SCRIPT(b, name, ...)
	if b.scripts[name] then b.scripts[name](b, ...) end
	for _, h in ipairs(b.hooks and b.hooks[name] or {}) do h(b, ...) end
end
local script = CROSS_SCRIPT

WALKED = {} -- every row the walk stood on: where, its shape, why it cannot act now
-- CROSS_WALK(tool, page, name, misses, settle): every place behind the tool's top, walked; misses, a
-- list of what went wrong, each with where; settle(), the world answering what the page asked of it
-- (the house's reads) before each stop is pressed
function CROSS_WALK(tool, page, name, misses, settle)
	local acted
	-- every press's fn heard as it runs, whatever runs it (a key's Lua, the secure button's macro
	-- through the gate, a hold's release), then run
	local heard = setmetatable({}, { __mode = "k" })
	local function hear(list)
		for _, it in ipairs(list or {}) do
			local p = it.action
			if p and p.fn and not heard[p] then
				local fn = p.fn
				p.fn = function(...)
					acted = "fn"
					return fn(...)
				end
				heard[p] = true
			end
		end
	end
	local draw = tool.Draw
	local said = {}
	function tool:Draw(...)
		draw(self, ...)
		hear(self.items)
		hear(self.fields)
		-- every list drawn: its rows each their own identity, one of them lit (luagame.rows)
		local where = name .. " > " .. tostring(self:Top().title)
		for _, bad in ipairs({ ROWS_LIST(self.list, where) or false, self.hasForm and ROWS_LIST(self.formList, where .. "'s form") or false }) do
			if bad and not said[bad] then
				said[bad] = true
				misses[#misses + 1] = bad
			end
		end
	end
	local seen = {}
	local function shape(it)
		local p = WC.Row.Action(it)
		local how = not p and "none" or p.hold and "hold" or p.secure and "secure" or p.macro and "macro" or p.fn and "fn" or "words"
		-- each door its own: what is behind it is walked
		return table.concat({ tostring(it.kind), how, it.dest and tostring(it.dest.place.id or it.dest.place.title) or "", tool.formFocus and "field" or "" }, "/")
	end
	local function promised()
		for _, p in ipairs(page.pad.prompts()) do
			if p[1] == "PAD1" and not p.dim then return p[2] end
		end
	end
	-- the button cross is bound to, pressed as the game presses it: the macro it runs is heard
	local function cross(press)
		local b = assert(_G[BOUND.PAD1], "cross bound to nothing")
		if b:GetAttribute("type") ~= "macro" then return b.scripts.OnClick(b, "LeftButton", true) end
		local function edge(down)
			script(b, "PreClick", "LeftButton", down)
			local text = b:GetAttribute("macrotext")
			local onDown = b:GetAttribute("useOnKeyDown") ~= false
			if text and text ~= "" and down == onDown then
				local own = text:match("^/run (WCWinPress%(%))$")
				if own then assert(loadstring(own))()
				else acted = acted or (press and text == press.macro and "macro") or ("a macro not its press's: " .. text) end
			end
			script(b, "PostClick", "LeftButton", down)
		end
		edge(true)
		-- a hold held its time: the game's clock past it as the key comes up
		local clock = GetTime
		if press and press.hold then
			local let = clock() + press.hold + 0.1
			GetTime = function() return let end
		end
		edge(false)
		GetTime = clock
	end
	local walk
	-- the stops of what the d-pad walks now (the place's rows, or a form's fields), top to bottom
	local function stops(where, depth)
		local done, last, same = {}, nil, 0
		for _ = 1, 400 do
			if settle then
				settle()
				tool:Draw()
			end
			tick()
			local it = tool:InputRow()
			if not it then break end
			-- the list's end: down no longer moves (a row of slots takes down to walk its own first)
			same = it.ident == last and same + 1 or 0
			if same > 16 then break end
			last = it.ident
			local sig = shape(it)
			if not done[sig] then
				done[sig] = true
				local here = where .. " > " .. tostring(it.name or it.key) .. " [" .. sig .. "]"
				WALKED[#WALKED + 1] = here .. (WC.Row.Cant(it) and (" cant " .. tostring(WC.Row.Cant(it))) or "")
				local press = WC.Row.Action(it)
				local want = "WCWinCross"
				if BOUND.PAD1 ~= want then
					misses[#misses + 1] = here .. ": cross bound to " .. tostring(BOUND.PAD1) .. ", wanted " .. want
				end
				local says = promised()
				if says and BOUND.PAD1 then
					acted = nil
					local top, form, deep = tool:Top(), tool.formFocus, tool.nav:Depth()
					-- out by circle to where this row stands: its place, in its form or not
					local function back()
						for _ = 1, 10 do
							if tool.nav:Depth() <= deep and not tool.formFocus == not form and not tool.editing then break end
							page.pad.circle()
							tool:Draw()
						end
					end
					cross(press)
					tool:Draw()
					if tool:Top() ~= top then
						if not seen[tool:Top().id or tool:Top().title] and depth < 4 then walk(here, depth + 1) end
						back()
					elseif tool.formFocus and not form then
						stops(here, depth + 1)
						back()
					elseif tool.editing then
						back()
					elseif type(acted) == "string" and acted:find("^a macro") then
						misses[#misses + 1] = here .. ": " .. acted
					elseif not acted then
						misses[#misses + 1] = here .. ": the legend says cross is " .. tostring(says) .. ", and cross did nothing"
					end
					-- back on this row (a press may have moved the cursor) to walk on from it
					if tool:Top() == top and not tool.formFocus == not form then
						if form then tool.formChosen = it.ident else tool.chosen = it.ident end
						tool:Draw()
					end
				end
			end
			page.pad.move(0, 1)
		end
	end
	function walk(where, depth)
		seen[tool:Top().id or tool:Top().title] = true
		tool:Draw()
		stops(where .. " > " .. tostring(tool:Top().title), depth)
	end
	walk(name, 1)
	tool.Draw = draw
end
