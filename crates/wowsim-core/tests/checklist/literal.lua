local function literal(v, out)
	local t = type(v)
	if t == "table" then
		out[#out + 1] = "{"
		for k, x in pairs(v) do
			out[#out + 1] = "["
			literal(k, out)
			out[#out + 1] = "]="
			literal(x, out)
			out[#out + 1] = ","
		end
		out[#out + 1] = "}"
	elseif t == "string" then out[#out + 1] = ("%q"):format(v)
	elseif t == "number" then
		out[#out + 1] = v ~= v and "0/0" or v == math.huge and "1/0" or v == -math.huge and "-1/0" or ("%.17g"):format(v)
	else out[#out + 1] = tostring(v) end
end
SAVE_LITERAL = function(v) local out = {} literal(v, out) return table.concat(out) end
