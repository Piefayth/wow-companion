for _, name in ipairs({ "Compose", "Send", "Return", "Delete", "Take" }) do
	local real = WC.Mail[name]
	local out
	local function press(...) WC.Press("the test's press", function(...) out = { real(...) } end, ...) end
	WC.Mail[name] = function(...)
		out = {}
		press(...)
		return unpack(out)
	end
end
