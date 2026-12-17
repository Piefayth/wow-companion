CLOCK = 0
GetTimePreciseSec = function() return CLOCK end
debugprofilestop = function() CLOCK = CLOCK + 0.01 return CLOCK end
InCombatLockdown = function() return false end
SCROLLS = 0
local page = { pad = { scroll = function() SCROLLS = SCROLLS + 1 end } }
WIN = CreateFrame("Frame", "WowCompanionLog")
WIN:SetAttribute("tab","Chat")
WIN.pages = { Chat = page }
WC = {
	Problem = function(t) error(t) end,
	Perf = { Wrap = function(_, fn) return fn end },
	Mouse = function() return false end,
	IsFocused = function(f) return f == WIN end,
	PanelShown = function() return true end,
	InCombat = function() return false end,
	AfterCombat = function(fn) fn() end,
	Module = function() return { On = function() end } end,
	WindowStore = {
		Built = function() return WIN end,
		Window = function() return WIN end,
		Panel = function() return nil end,
		PanelProvider = function() return nil end,
	},
	FocusArt = { Sync = function() end },
	AimCursor = function() end,
	Motion = {
		Group = function(_, _)
			return {
				Track = function(_, o)
					local v = o.value or 1
					return { Get = function() return v end, Target = function() return v end, To = function(_, x) v = x end }
				end,
				OnCommit = function() end,
				Flush = function() end,
			}
		end,
	},
}
Startup()
Background()
WindowKeys()
assert(WC.Kept("Frames")["Window/Mouse"] == nil, "fresh boot must not create Window/Mouse frame")
-- Simulate predecessor state (b03f3db4 + cf337f65) mid-hold: K.scrolling=1, no K.repeating,
-- old repeat callback in Background, old Window/Mouse listener, and old K.keys updater.
local bgK = WC.Kept("Background")
local wkK = WC.Kept("Window/Keys")
local oldRepeatRan = 0
bgK.repeatInput = function() oldRepeatRan = oldRepeatRan + 1 end
bgK.runner:Show()
wkK.scrolling = 1
wkK.focusedRoot = WIN
local oldMouse = WC.KeptEvents("Window/Mouse", {"GLOBAL_MOUSE_DOWN", "GLOBAL_MOUSE_UP"}, function() end)
assert(oldMouse:IsEventRegistered("GLOBAL_MOUSE_DOWN"))
wkK.keys = CreateFrame("Frame")
wkK.keys:RegisterEvent("UPDATE_BINDINGS")
wkK.keys:SetScript("OnUpdate", function() end)
local oldKeys = wkK.keys
Background()
WindowKeys()
assert(bgK.runner:IsShown(), "runner must stay shown while hold continues across reload")
bgK.runner:GetScript("OnUpdate")(bgK.runner, 0.016)
assert(SCROLLS == 1 and oldRepeatRan == 0,
	"new repeatHeld must take over on reload (scrolls=" .. SCROLLS .. ", old=" .. oldRepeatRan .. ")")
assert(not oldKeys:IsShown() and not oldKeys:IsEventRegistered("UPDATE_BINDINGS") and oldKeys:GetScript("OnUpdate") == nil,
	"predecessor K.keys frame must be retired on reload")
-- Release Down.
WCWinDown:GetScript("OnClick")(WCWinDown, "LeftButton", false)
assert(bgK.repeatInput == nil, "stale repeatInput remained after release")
assert(not bgK.runner:IsShown(), "runner remained shown after release")
assert(not oldMouse:IsEventRegistered("GLOBAL_MOUSE_DOWN") and not oldMouse:IsEventRegistered("GLOBAL_MOUSE_UP"),
	"predecessor Window/Mouse stayed registered for mouse events")
assert(oldMouse:GetScript("OnEvent") == nil, "predecessor Window/Mouse kept its OnEvent script")
local f = EnumerateFrames()
while f do
	assert(not f:IsEventRegistered("GLOBAL_MOUSE_DOWN") and not f:IsEventRegistered("GLOBAL_MOUSE_UP"),
		"stale global mouse listener remained registered after release")
	f = EnumerateFrames(f)
end
-- A button release whose press already acted and queued background work must not yield that work.
local ran = 0
WIN.pages.Chat.pad.crossDown = function()
	WC.Background(function() ran = ran + 1; return true end)
end
WCWinCross:GetScript("PreClick")(WCWinCross, "LeftButton", true)
WCWinCross:GetScript("PreClick")(WCWinCross, "LeftButton", false)
bgK.runner:GetScript("OnUpdate")(bgK.runner, 0.016)
assert(ran == 1, "dead Cross release yielded work newly scheduled by Cross down (ran=" .. ran .. ")")
WIN.pages.Chat.pad.crossDown = nil
WIN.pages.Chat.pad.move = function()
	WC.Background(function() ran = ran + 1; return true end)
end
WCWinDown:GetScript("OnClick")(WCWinDown, "LeftButton", true)
WCWinDown:GetScript("OnClick")(WCWinDown, "LeftButton", false)
bgK.runner:GetScript("OnUpdate")(bgK.runner, 0.016)
assert(ran == 2, "dead Down release yielded work newly scheduled by Down press (ran=" .. ran .. ")")
WIN.pages.Chat.pad.move = nil
