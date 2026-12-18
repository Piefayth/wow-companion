WC.Perf = { Wrap = function(_, fn) return fn end, Call = function(_, fn, ...) return pcall(fn, ...) end }
WC.Say = function() end
WC.Problem = function(msg) error("WC.Problem: " .. tostring(msg), 2) end
WC.Problems = function() return {} end
WC.ProviderProblems = function() return {} end
WC.Chat = { Line = function() end }
WC.Tap = { Fire = function() end }
WC.Pad = { State = function() return nil, {} end, Chord = function() return {} end }
WC.Companion = {
	LOG_KEEP = 300, modules = function() return {} end, clear = function() end,
	CanRename = function() return true end,
	Rename = function() RENAMED = (RENAMED or 0) + 1 end, ConvList = function() end, seen = function() end,
}
WC.CanType = function() return false end
