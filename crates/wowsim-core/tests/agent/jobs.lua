HEARD, COMBAT = false, false
InCombatLockdown = function() return COMBAT end
WC.AfterCombat = function(fn) if COMBAT then AFTER = fn else fn() end end
WowCompanionAgentDB, DRAWN, BUTTONS = {}, {}, {}
GetTime = function() return 100 end
CANCEL = "Cancel"
WC.Safely = function(_, fn, ...) return fn(...) end
WC.Perf = { Call = function(name, fn, text, ...)
	if name == "Link strip draw" then DRAWN[#DRAWN + 1] = text return true end
	return fn(text, ...)
end, Wrap = function(_, fn) return fn end }
C_Timer.NewTimer = function() return { Cancel = function() end } end
local listeners = {}
WC.Module = function() return { On = function(_, key, fn)
	listeners[key] = listeners[key] or {}
	table.insert(listeners[key], fn)
end } end
WC.Send = function(key, ...) for _, fn in ipairs(listeners[key] or {}) do fn(...) end end
WC.Link = { SetStrip = function() end, Loads = function() return 1 end, Audit = function() end, Handle = function() end, UNHEARD = "companion not heard from",
	Unheard = function() return not HEARD and "companion not heard from" or nil end }
WC.Conversations = { Agent = function() end, Wire = function(k) return k == "" and "main" or k end, Serve = function() end }
WC.MarkIgnored = function(b) b.ignored = true end
function FrameCreated(f)
	if f.kind == "Button" then
		BUTTONS[#BUTTONS + 1] = f
		f.SetNormalAtlas = function(self, atlas) self.icon = atlas end
	end
end
