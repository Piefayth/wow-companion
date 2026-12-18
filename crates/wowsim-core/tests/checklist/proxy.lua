READ, ASKED, QUIET = {}, {}, 0
local ROUTING = { ["Model.lua:Line"] = true, ["Model.lua:rows"] = true, ["Checklist.lua:take"] = true, ["BookStore.lua:onZone"] = true }
local RAW, PATH = setmetatable({}, { __mode = "k" }), setmetatable({}, { __mode = "k" })
local rawpairs, rawnext = pairs, next
local function key(k) return type(k) == "number" and "#" or tostring(k) end
local function reader()
	if QUIET ~= 0 then return end
	local i = debug.getinfo(3, "Sn")
	if not i or i.source:sub(1,1) ~= "@" then return end
	return i.source:sub(2) .. ":" .. (i.name or "?")
end
local function note(path, at)
	-- Claims also passes callers directly from its answer wrappers.
	if not at or ROUTING[at] or at:sub(1,5) == "test:" then return end
	if not READ[path] then READ[path] = {} end
	READ[path][at] = true
end
local proxies = setmetatable({}, { __mode = "kv" })
local wrap
local function metatable(deep)
	return {
		__index = function(p, k)
			local v, by = RAW[p][k], reader()
			if not by and not deep then return v end
			local at = PATH[p] .. "." .. key(k)
			note(at, by)
			if deep then return wrap(v, at, by) end
			return v
		end,
		__newindex = function(p, k, v) RAW[p][k] = v end }
end
local record, answer = metatable(false), metatable(true)
local function proxy(raw, path, mt)
	local existing = proxies[raw]
	if existing and PATH[existing] == path then return existing end
	local p = setmetatable({}, mt)
	proxies[raw], RAW[p], PATH[p] = p, raw, path
	return p
end
-- a Claims answer as a consumer sees it: a list a copy of its elements wrapped (# and ipairs are
-- raw in Lua 5.1; the list handed over notes its elements read), anything else a proxy whose values
-- are wrapped as they are asked
function wrap(v, path, by)
	if type(v) ~= "table" or RAW[v] then return v end
	local n = #v
	if n > 0 then
		local out = {}
		for i = 1, n do out[i] = wrap(v[i], path .. ".#", by) end
		note(path, by)
		note(path .. ".#", by)
		return out
	end
	return proxy(v, path, answer)
end
WRAP = wrap
function next(t, k)
	local raw = RAW[t]
	if not raw then return rawnext(t, k) end
	note(PATH[t] .. ".*", reader())
	return rawnext(raw, k)
end
function pairs(t)
	local raw = RAW[t]
	if not raw then return rawpairs(t) end
	local by = reader()
	note(PATH[t] .. ".*", by)
	return function(_, k)
		local nk, v = rawnext(raw, k)
		if nk == nil then return nil end
		return nk, wrap(v, PATH[t] .. "." .. key(nk), by)
	end, t, nil
end
-- a Harvest record: its own keys noted under its kind, its rows' under kind.rows
function RECORD(rec)
	local path = "harvest:" .. rec.kind
	if type(rec.rows) == "table" then
		local rows = {}
		for i, r in ipairs(rec.rows) do rows[i] = type(r) == "table" and proxy(r, path .. ".rows", record) or r end
		rec.rows = rows
	end
	return proxy(rec, path, record)
end
