READ, ASKED, QUIET = {}, {}, 0
local ROUTING = { ["Model.lua:Line"] = true, ["Model.lua:rows"] = true, ["Checklist.lua:take"] = true, ["BookStore.lua:onZone"] = true }
local RAW = setmetatable({}, { __mode = "k" })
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
local paths = {}
local wrap
local function proxy(raw, path, deep)
	local existing = proxies[raw]
	if existing and getmetatable(existing).path == path then return existing end
	local mt = paths[path]
	if not mt then
		mt = {
			path = path,
			__index = function(p, k)
				local v, by = RAW[p][k], reader()
				if not by and not deep then return v end
				local at = path .. "." .. key(k)
				note(at, by)
				if deep then return wrap(v, at, by) end
				return v
			end,
			__newindex = function(p, k, v) RAW[p][k] = v end,
		}
		paths[path] = mt
	end
	local p = setmetatable({}, mt)
	proxies[raw], RAW[p] = p, raw
	return p
end
-- Lua 5.1 reads list slots directly with # and ipairs, so wrap them on delivery.
function wrap(v, path, by)
	if type(v) ~= "table" or RAW[v] then return v end
	local n = #v
	if n > 0 then
		local out, item = {}, path .. ".#"
		for i = 1, n do out[i] = wrap(v[i], item, by) end
		note(path, by)
		note(item, by)
		return out
	end
	return proxy(v, path, true)
end
WRAP = wrap
function next(t, k)
	local raw = RAW[t]
	if not raw then return rawnext(t, k) end
	note(getmetatable(t).path .. ".*", reader())
	return rawnext(raw, k)
end
function pairs(t)
	local raw = RAW[t]
	if not raw then return rawpairs(t) end
	local by, path = reader(), getmetatable(t).path
	note(path .. ".*", by)
	return function(_, k)
		local nk, v = rawnext(raw, k)
		if nk == nil then return nil end
		return nk, wrap(v, path .. "." .. key(nk), by)
	end, t, nil
end
function RECORD(rec)
	local path = "harvest:" .. rec.kind
	if type(rec.rows) == "table" then
		local rows, at = rec.rows, path .. ".rows"
		for i, r in ipairs(rows) do if type(r) == "table" then rows[i] = proxy(r, at) end end
	end
	return proxy(rec, path)
end
