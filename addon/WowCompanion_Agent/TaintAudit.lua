-- The taint audit: every place Blizzard's Lua state holds a value an addon wrote.
-- WowCompanion_TaintAudit.Start() begins it; WowCompanion_TaintAudit.result fills in over the
-- next frames (python -I tools/taint_audit.py starts and reads it through the strip).
--
-- It walks every table reachable from Blizzard's globals (a global is Blizzard's when
-- issecurevariable says so; frames are tables too) and, in each, every entry:
--  * a string or number key: issecurevariable(t, k) names who wrote it;
--  * any other key (a frame or table used as a key, as Blizzard's action-button lists
--    are): issecurevariable refuses those ("Usage: issecurevariable([table,]
--    "variable")", measured 2026-11-24), so the key's owner is whoever wrote its own
--    fields (an object an addon made has its fields written by the addon).
-- It descends into every value Blizzard's code wrote, frames an addon made included
-- (Blizzard's loops read their fields too). Spread over frames, BUDGET_MS each.
local BUDGET_MS = 4
local MAX_HITS = 5000

WowCompanion_TaintAudit = {}

-- who wrote any of an object's string fields (the first found), else nil. The game
-- keeps a writer per value, never a creator per object (a frame from a Blizzard
-- template has its methods set by the game, securely, even when an addon made it), so
-- this is what "an addon's object" can mean.
local touched = {}
local function writerIn(object)
	if type(object) ~= "table" then return nil end
	local known = touched[object]
	if known ~= nil then return known or nil end
	local writer = false
	pcall(function()
		for field in next, object do
			if type(field) == "string" then
				local secure, by = issecurevariable(object, field)
				if not secure then writer = by or "?" return end
			end
		end
	end)
	touched[object] = writer
	return writer or nil
end

local function nameOf(value)
	if type(value) == "table" and type(rawget(value, 0)) == "userdata" then
		local ok, name = pcall(value.GetName, value)
		if ok and name then return name end
		return "<frame>"
	end
	return "<" .. type(value) .. ">"
end

local runner = CreateFrame("Frame")

function WowCompanion_TaintAudit.Start()
	local audit = { hits = {}, count = 0, tables = 0, entries = 0, addonGlobals = 0,
		started = debugprofilestop(), done = false }
	WowCompanion_TaintAudit.result = audit
	local seen, queue, head = { [_G] = true }, {}, 1

	local function hit(path, by)
		audit.count = audit.count + 1
		if #audit.hits < MAX_HITS then audit.hits[#audit.hits + 1] = by .. "\t" .. path end
	end
	local function push(t, path)
		-- a secret value (a fight's) cannot key a table, nor be walked
		if type(t) ~= "table" or issecretvalue(t) or seen[t] then return end
		seen[t] = true
		queue[#queue + 1] = { t = t, path = path }
	end

	-- the roots: every global Blizzard wrote that holds a table
	local names = {}
	for name in next, _G do
		if type(name) == "string" then names[#names + 1] = name end
	end
	audit.globals = #names
	for _, name in ipairs(names) do
		if issecurevariable(name) then
			push(rawget(_G, name), name)
		else
			audit.addonGlobals = audit.addonGlobals + 1
		end
	end

	-- one entry per step; a table's keys are taken in one pass (it must not be walked
	-- across frames while code adds to it)
	local current, keys, at
	local function step()
		if not current then
			local item = queue[head]
			if not item then return false end
			queue[head] = nil
			head = head + 1
			local list = {}
			if pcall(function() for k in next, item.t do list[#list + 1] = k end end) then
				current, keys, at = item, list, 0
				audit.tables = audit.tables + 1
			end -- else a forbidden frame, which refuses to be walked
			return true
		end
		at = at + 1
		local k = keys[at]
		if k == nil then current = nil return true end
		if issecretvalue(k) then return true end
		audit.entries = audit.entries + 1
		local t, path = current.t, current.path
		local v = rawget(t, k)
		local kt = type(k)
		if kt == "string" or kt == "number" then
			local secure, by = issecurevariable(t, k)
			local label = kt == "string" and (path .. "." .. k) or (path .. "[" .. k .. "]")
			if not secure then
				hit(label, by or "?")
			elseif type(v) == "table" then
				push(v, label)
			end
		else
			local by = writerIn(k) or writerIn(v)
			if by then hit(path .. "[" .. nameOf(k) .. "]", by) end
		end
		return true
	end

	runner:SetScript("OnUpdate", function(self)
		local stop = debugprofilestop() + BUDGET_MS
		repeat
			if not step() then
				self:SetScript("OnUpdate", nil)
				audit.done = true
				audit.ms = debugprofilestop() - audit.started
				table.sort(audit.hits)
				return
			end
		until debugprofilestop() >= stop
	end)
end

-- When Blizzard refuses an action (Sandbox.lua's hook on its "Interface action failed"
-- message), the audit runs once the fight is over: taint lasts until a reload, so it is
-- still there to be found, and BUDGET_MS a frame stays out of the fight. What it finds
-- is kept as WowCompanionAgentDB.blockedAudit (in the export's blocked section) and said
-- in the main conversation: the values each addon holds in Blizzard's state, agent code's
-- in full (it runs as WowCompanion_Agent, as the Companion window does), and the last
-- runs of agent code with their times. Nothing audits while nothing has failed.
local owed
function WowCompanion_TaintAudit.OnBlocked()
	if owed then return end
	owed = true
	WC.AfterCombat(function()
		WowCompanion_TaintAudit.Start()
		local audit = WowCompanion_TaintAudit.result
		local wait
		wait = C_Timer.NewTicker(1, function()
			if not audit.done then return end
			wait:Cancel()
			owed = nil
			local by, agent = {}, {}
			for _, h in ipairs(audit.hits) do
				local who, path = h:match("^(.-)\t(.*)$")
				by[who or "?"] = (by[who or "?"] or 0) + 1
				if who == "WowCompanion_Agent" and #agent < 15 then agent[#agent + 1] = path end
			end
			local counts = {}
			for who, n in pairs(by) do counts[#counts + 1] = ("%s %d"):format(who, n) end
			table.sort(counts)
			local runs = {}
			local kept = WowCompanionAgentDB.runs or {}
			for i = #kept, math.max(1, #kept - 4), -1 do
				local r = kept[i]
				runs[#runs + 1] = ("%s %s: %s"):format(date("%H:%M:%S", r.at or 0), tostring(r.label), tostring(r.outcome))
			end
			local text = ("audit after a refused action, %s: values addons hold in Blizzard's state: %s. Agent code's (WowCompanion_Agent, the Companion window's too): %s. Last runs of agent code: %s. A /reload clears all of it."):format(
				date("%H:%M:%S"), #counts > 0 and table.concat(counts, ", ") or "none",
				#agent > 0 and table.concat(agent, "; ") or "none",
				#runs > 0 and table.concat(runs, "; ") or "none")
			WowCompanionAgentDB.blockedAudit = text
			WC.Companion.remember("probe", text, nil, "")
		end)
	end)
end
