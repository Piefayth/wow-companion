CHAT = CreateFrame("Frame", nil, UIParent)
CHAT:SetAttribute("tab", 1)
SLOT, FOCUS, MOUSE, FIGHT = "one", true, false, false
local noop = function() end
BOUND = {}
WC.Saved = function() end
WC.Companion.window = function() return CHAT end
WC.Companion.built = function() return CHAT end
WC.IsFocused = function() return FOCUS end
WC.Mouse = function() return MOUSE end
WC.PanelShown = function() return true end
InCombatLockdown = function() return FIGHT end
WC.Conversations = { Label = tostring }
WC.Drawer = { Open = function() return false end, Close = noop, CancelHold = noop }
WC.ConvMenu = WC.Drawer
WC.Window = {}
WC.FocusArt = { Sync = noop }
WC.Pad = { State = function() return nil, {} end }
WC.AimCursor = noop
WC.Perf = { Wrap = function(_, fn) return fn end }
CHAT.GetWidth = function() return 400 end
CHAT.jobsLegend = { foot = { SetShown = noop, SetWidth = noop },
    legend = { Set = function(_, p) PROMPTS = p; return 1 end,
               Hold = function(_, seconds) RING=seconds end } }
CLOCK=1
GetTime = function() return CLOCK end
ClearOverrideBindings = function() BOUND = {} end
SetOverrideBindingClick = function(_, _, k, v) BOUND[k] = v end
GetBindingAction = function(k) return BOUND[k] and ("CLICK " .. BOUND[k] .. ":LeftButton") or "" end
SecureHandlerSetFrameRef = SecureHandlerSetFrameRef or noop
SecureHandlerWrapScript = SecureHandlerWrapScript or noop
WowCompanionAgentDB = {}
local jobs = { { slot="one", id=1, state="running" }, { slot="two", id=2, state="running" },
               { slot="one", id=3, state="queued" } }
WC.JobsModel = { new = function() return { jobs=jobs, Heard=function() return true end,
    Ordered=function() return jobs end, CancelJob=function(_,id) CANCELLED=id end } end }
