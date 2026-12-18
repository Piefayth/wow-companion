READ, ASKED, QUIET = {}, {}, 0
local ROUTING = { ["Model.lua:Line"] = true, ["Model.lua:rows"] = true, ["Checklist.lua:take"] = true, ["BookStore.lua:onZone"] = true }
local RAW, PATH = setmetatable({}, { __mode = "k" }), setmetatable({}, { __mode = "k" })
local rawpairs, rawnext = pairs, next
local function key(k) return type(k) == "number" and "#" or tostring(k) end
-- the reader level frames up: "File.lua:function"
local function who(level)
	local i = debug.getinfo(level + 1, "Sn")
	if not i then return "?" end
	return (i.source:match("^@(.*)$") or "test") .. ":" .. (i.name or "?")
end
local function note(path, at)
	-- the test's own code (its chunks: "test", or a call from Rust) is no reader
	if QUIET ~= 0 or ROUTING[at] or at == "?" or at:sub(1, 5) == "test:" then return end
	local r = READ[path] or {}
	READ[path] = r
	r[at] = true
end
local proxies = {}
local wrap
local function proxy(raw, path, deep)
	local existing = proxies[raw]
	if existing and PATH[existing] == path then return existing end
	local p = {}
	proxies[raw] = p
	RAW[p], PATH[p] = raw, path
	return setmetatable(p, {
		__index = function(_, k)
			local v = raw[k]
			local at, by = path .. "." .. key(k), who(2)
			note(at, by)
			if deep then return wrap(v, at, by) end
			return v
		end,
		__newindex = function(_, k, v) raw[k] = v end })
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
	return proxy(v, path, true)
end
WRAP = wrap
function next(t, k)
	local raw = RAW[t]
	if not raw then return rawnext(t, k) end
	note(PATH[t] .. ".*", who(2))
	return rawnext(raw, k)
end
function pairs(t)
	local raw = RAW[t]
	if not raw then return rawpairs(t) end
	local by = who(2)
	note(PATH[t] .. ".*", by)
	return function(_, k)
		local nk, v = rawnext(raw, k)
		if nk == nil then return nil end
		return nk, wrap(v, PATH[t] .. "." .. key(nk), by)
	end, t, nil
end
-- a Harvest record: its own keys noted under its kind, its rows' under kind.rows
function RECORD(rec)
	local kind = rec.kind
	if type(rec.rows) == "table" then
		local rows = {}
		for i, r in ipairs(rec.rows) do rows[i] = type(r) == "table" and proxy(r, "harvest:" .. kind .. ".rows") or r end
		rec.rows = rows
	end
	return proxy(rec, "harvest:" .. kind)
end
