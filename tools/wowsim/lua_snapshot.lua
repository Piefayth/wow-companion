-- Exact Lua 5.1 graph snapshot and restore for lupa-hosted WoWSim VMs.
-- Returns { take = fn, restore = fn } without adding any globals to _G.
local type, next, rawget, rawset, rawequal = type, next, rawget, rawset, rawequal
local getmetatable, setmetatable = debug.getmetatable, debug.setmetatable
local getupvalue, setupvalue = debug.getupvalue, debug.setupvalue
local getfenv, setfenv, getinfo = debug.getfenv, debug.setfenv, debug.getinfo
local costatus, corunning = coroutine.status, coroutine.running
local gc, error, tostring, traceback = collectgarbage, error, tostring, debug.traceback

local NIL = {}

local function take()
	gc("collect")
	local running = corunning()
	local seen = {}
	local queue, qhead, qtail = {}, 1, 0
	local tables, ntables = {}, 0
	local closures, nclosures = {}, 0

	local function visit(v)
		local tv = type(v)
		if tv == "table" then
			if not seen[v] then
				seen[v] = true
				qtail = qtail + 1
				queue[qtail] = v
			end
		elseif tv == "function" then
			if not seen[v] then
				seen[v] = true
				local info = getinfo(v, "S")
				if info and info.what == "Lua" then
					qtail = qtail + 1
					queue[qtail] = v
				end
			end
		elseif tv == "thread" then
			if v ~= running and costatus(v) ~= "dead" then
				error("cannot snapshot live coroutine: " .. tostring(v) .. "\n" .. traceback(v), 2)
			end
		end
	end

	-- Protect this snapshot's own internal tables/closures from traversal if anything captures them.
	seen[seen] = true
	seen[queue] = true
	seen[tables] = true
	seen[closures] = true
	seen[NIL] = true

	visit(_G)
	local string_mt = getmetatable("")
	if string_mt ~= nil then
		visit(string_mt)
	end

	while qhead <= qtail do
		local obj = queue[qhead]
		qhead = qhead + 1
		local tobj = type(obj)
		if tobj == "table" then
			local mt = getmetatable(obj)
			if mt ~= nil then
				visit(mt)
			end
			local entries = {}
			local count = 0
			for k, v in next, obj do
				entries[k] = v
				count = count + 1
				visit(k)
				visit(v)
			end
			ntables = ntables + 1
			tables[ntables] = { obj, mt, entries, count }
		elseif tobj == "function" then
			local env = getfenv(obj)
			if env ~= nil then
				visit(env)
			end
			local upvals = {}
			local i = 1
			while true do
				local name, val = getupvalue(obj, i)
				if name == nil then
					break
				end
				if val == nil then
					upvals[i] = NIL
				else
					upvals[i] = val
					visit(val)
				end
				i = i + 1
			end
			nclosures = nclosures + 1
			closures[nclosures] = { obj, env, upvals, i - 1 }
		end
	end

	return {
		tables = tables,
		ntables = ntables,
		closures = closures,
		nclosures = nclosures,
		string_mt = string_mt,
	}
end

local function restore(snap)
	if getmetatable("") ~= snap.string_mt then
		setmetatable("", snap.string_mt)
	end

	local tables = snap.tables
	for i = 1, snap.ntables do
		local rec = tables[i]
		local t, mt, entries, count = rec[1], rec[2], rec[3], rec[4]
		if getmetatable(t) ~= mt then
			setmetatable(t, mt)
		end
		local matched = 0
		for k, cur in next, t do
			local want = entries[k]
			if want == nil then
				rawset(t, k, nil)
			else
				if not rawequal(cur, want) then
					rawset(t, k, want)
				end
				matched = matched + 1
			end
		end
		if matched < count then
			for k, want in next, entries do
				if rawget(t, k) == nil then
					rawset(t, k, want)
				end
			end
		end
	end

	local closures = snap.closures
	for i = 1, snap.nclosures do
		local rec = closures[i]
		local fn, env, upvals, nups = rec[1], rec[2], rec[3], rec[4]
		if getfenv(fn) ~= env then
			setfenv(fn, env)
		end
		for j = 1, nups do
			local _, cur = getupvalue(fn, j)
			local want = upvals[j]
			if want == NIL then
				want = nil
			end
			if not rawequal(cur, want) then
				setupvalue(fn, j, want)
			end
		end
	end

	gc("restart")
end

local function has_live_coroutine()
	gc("collect")
	local running = corunning()
	local seen = {}
	local queue, qhead, qtail = {}, 1, 0

	local function visit(v)
		local tv = type(v)
		if tv == "table" then
			if not seen[v] then
				seen[v] = true
				qtail = qtail + 1
				queue[qtail] = v
			end
		elseif tv == "function" then
			if not seen[v] then
				seen[v] = true
				local info = getinfo(v, "S")
				if info and info.what == "Lua" then
					qtail = qtail + 1
					queue[qtail] = v
				end
			end
		elseif tv == "thread" then
			if v ~= running and costatus(v) ~= "dead" then
				return v
			end
		end
		return nil
	end

	seen[seen] = true
	seen[queue] = true
	visit(_G)
	local string_mt = getmetatable("")
	if string_mt ~= nil then
		visit(string_mt)
	end

	while qhead <= qtail do
		local obj = queue[qhead]
		qhead = qhead + 1
		local tobj = type(obj)
		if tobj == "table" then
			local mt = getmetatable(obj)
			if mt ~= nil then
				local live = visit(mt)
				if live then return live end
			end
			for k, v in next, obj do
				local live = visit(k) or visit(v)
				if live then return live end
			end
		elseif tobj == "function" then
			local env = getfenv(obj)
			if env ~= nil then
				local live = visit(env)
				if live then return live end
			end
			local i = 1
			while true do
				local name, val = getupvalue(obj, i)
				if name == nil then break end
				if val ~= nil then
					local live = visit(val)
					if live then return live end
				end
				i = i + 1
			end
		end
	end
	return nil
end

local function settle_coroutines(step)
	local frames = 0
	while true do
		local co = has_live_coroutine()
		if co == nil then
			return frames
		end
		while costatus(co) ~= "dead" do
			step()
			frames = frames + 1
		end
	end
end

return { take = take, restore = restore, settle = settle_coroutines }
