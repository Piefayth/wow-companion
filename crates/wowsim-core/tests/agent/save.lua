WC = {}
PROBLEMS = {}
function WC.Problem(text) PROBLEMS[#PROBLEMS + 1] = text end
FRAMES = {}
LISTENERS = {}
function CreateFrame()
	local f = { events = {}, scripts = {} }
	function f:RegisterEvent(e)
		if self.events[e] then return end
		self.events[e] = true
		LISTENERS[e] = LISTENERS[e] or {}
		LISTENERS[e][#LISTENERS[e] + 1] = self
	end
	function f:UnregisterEvent(e)
		if not self.events[e] then return end
		self.events[e] = nil
		local list = LISTENERS[e]
		if list then
			for i = 1, #list do
				if list[i] == self then table.remove(list, i) break end
			end
		end
	end
	function f:SetScript(k, fn) self.scripts[k] = fn end
	FRAMES[#FRAMES + 1] = f
	return f
end
LOADING = {}
LOADED = {}
C_AddOns = {
	IsAddOnLoaded = function(name)
		return not not (LOADED[name] or LOADING[name]), not not LOADED[name]
	end,
}
function FIRE(event, ...)
	if event == "ADDON_LOADED" then
		local name = ...
		LOADING[name] = nil
		LOADED[name] = true
	end
	local list = LISTENERS[event]
	if not list then return end
	local snap = {}
	for i = 1, #list do snap[i] = list[i] end
	for _, f in ipairs(snap) do
		if f.events[event] and f.scripts.OnEvent then f.scripts.OnEvent(f, event, ...) end
	end
end
function CopyTable(t)
	local o = {}
	for k, v in pairs(t) do o[k] = type(v) == "table" and CopyTable(v) or v end
	return o
end
geterrorhandler = function() return error end
unpack = unpack or table.unpack
