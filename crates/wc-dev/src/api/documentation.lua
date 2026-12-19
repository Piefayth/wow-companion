local systems = {}
-- a value named in the source: Enum.X.Y, NUM_BAG_SLOTS, and what arithmetic makes of them
local SYM = {}
local function sym(text, compound) return setmetatable({ text = text, compound = compound }, SYM) end
local function show(v)
	if getmetatable(v) == SYM then return v.compound and "(" .. v.text .. ")" or v.text end
	return tostring(v)
end
local function op(o) return function(a, b) return sym(show(a) .. " " .. o .. " " .. show(b), true) end end
SYM.__index = function(s, k) return sym(rawget(s, "text") .. "." .. tostring(k)) end
SYM.__add, SYM.__sub, SYM.__mul, SYM.__div, SYM.__mod, SYM.__pow = op("+"), op("-"), op("*"), op("/"), op("%"), op("^")
SYM.__unm = function(a) return sym("-" .. show(a), true) end
SYM.__call = function(f, ...)
	local args = {}
	for i = 1, select("#", ...) do args[i] = show((select(i, ...))) end
	return sym(show(f) .. "(" .. table.concat(args, ", ") .. ")")
end
SYM.__tostring = function(s) return rawget(s, "text") end
-- Enum and Constants: what the docs define, else the name
local defined = { Enum = {}, Constants = {} }
local function space(kind)
	return setmetatable({}, { __index = function(_, name)
		local values = defined[kind][name]
		if not values then return sym(kind .. "." .. tostring(name)) end
		return setmetatable({}, { __index = function(_, field)
			local v = values[field]
			if v ~= nil then return v end
			return sym(kind .. "." .. tostring(name) .. "." .. tostring(field))
		end })
	end })
end
local env = setmetatable({
	Enum = space("Enum"),
	Constants = space("Constants"),
	APIDocumentation = { AddDocumentationTable = function(_, t) systems[#systems + 1] = t end },
}, { __index = function(_, k) return sym(tostring(k)) end })

local SHAPE = { Name = true, Type = true, Arguments = true, Returns = true, Documentation = true, System = true }
local function describe(fields)
	local parts = {}
	for _, field in ipairs(fields or {}) do
		parts[#parts + 1] = ("%s: %s%s"):format(tostring(field.Name), tostring(field.Type), field.Nilable and "?" or "")
	end
	return table.concat(parts, ", ")
end
-- files: { name = source text }; the lines of every system they add
return function(files)
	local count = -1
	while true do
		systems = {}
		for name, text in pairs(files) do
			local chunk = assert(loadstring(text, name))
			setfenv(chunk, env)
			chunk()
		end
		local n = 0
		for _, system in ipairs(systems) do
			for _, entry in ipairs(system.Tables or {}) do
				local kind = entry.Type == "Enumeration" and "Enum" or entry.Type == "Constants" and "Constants"
				if kind then
					local values = defined[kind][entry.Name] or {}
					defined[kind][entry.Name] = values
					for _, v in ipairs(entry.Values or entry.Fields or {}) do
						local x = v.EnumValue ~= nil and v.EnumValue or v.Value
						-- a string typed as an enum names its member ("CustomOptionTattoo"), the
						-- client's value that member's number
						local enum = type(x) == "string" and defined.Enum[v.Type]
						if enum then x = enum[x] end
						if x ~= nil and getmetatable(x) ~= SYM and (enum or type(x) ~= "string" or v.Type == "string" or v.Type == "cstring") then
							values[v.Name], n = x, n + 1
						end
					end
				end
			end
		end
		if n == count then break end
		count = n
	end
	local lines = {}
	for _, system in ipairs(systems) do
		local prefix = system.Type == "ScriptObject" and (system.Name .. ":")
			or system.Namespace and (system.Namespace .. ".") or ""
		for _, fn in ipairs(system.Functions or {}) do
			local returns = describe(fn.Returns)
			local flags = {}
			for key, value in pairs(fn) do
				if not SHAPE[key] and (type(value) ~= "table" or getmetatable(value) == SYM) and type(value) ~= "function" then
					flags[#flags + 1] = ("%s=%s"):format(tostring(key), tostring(value))
				end
			end
			table.sort(flags)
			lines[#lines + 1] = ("%s%s(%s)%s%s"):format(prefix, tostring(fn.Name), describe(fn.Arguments),
				returns ~= "" and (" -> " .. returns) or "", #flags > 0 and (" [" .. table.concat(flags, " ") .. "]") or "")
		end
		for _, event in ipairs(system.Events or {}) do
			lines[#lines + 1] = ("event %s(%s)"):format(tostring(event.LiteralName or event.Name), describe(event.Payload))
		end
		for _, entry in ipairs(system.Tables or {}) do
			local kind = tostring(entry.Type)
			if kind == "Enumeration" or kind == "Constants" then
				local values = {}
				for _, value in ipairs(entry.Values or entry.Fields or {}) do
					values[#values + 1] = ("%s = %s"):format(tostring(value.Name),
						tostring(value.EnumValue ~= nil and value.EnumValue or value.Value))
				end
				lines[#lines + 1] = ("%s %s { %s }"):format(kind == "Enumeration" and "enum" or "constants",
					tostring(entry.Name), table.concat(values, ", "))
			else
				lines[#lines + 1] = ("struct %s { %s }"):format(tostring(entry.Name), describe(entry.Fields))
			end
		end
	end
	return lines
end
