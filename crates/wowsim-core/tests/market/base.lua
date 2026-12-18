WORK_INSTRUCTIONS = debug.instructions
debug.counter()
function debugprofilestop() return WORK_INSTRUCTIONS() / 131072 end
function want(label, actual, expected)
	if type(expected) == "table" then
		assert(#actual == #expected, label .. " length " .. #actual .. " expected " .. #expected)
		for i, value in ipairs(expected) do want(label .. "[" .. i .. "]", actual[i], value) end
	else
		assert(actual == expected, label .. ": got " .. tostring(actual) .. ", expected " .. tostring(expected))
	end
end
function contains(text, part) return string.find(text, part, 1, true) ~= nil end
function starts(text, prefix) return text:sub(1,#prefix) == prefix end
function Unknown(k) error("unknown widget method "..k,3) end
local methods = ...
function Known(k) return methods[k] end
Widget = Known
