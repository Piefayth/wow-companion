WowCompanion_Build = "stamp"
WC = { Held = function() return HELD end }
FIGHT = nil
SENT = {}
strip = { Post = function(msg) SENT[#SENT + 1] = msg end }
WC.Link = {}
function WCAnswer(ok, text) SENT[#SENT + 1] = {ok=ok,text=text} end
LOADED = { WowCompanion = true, WowCompanion_Bags = true, WowCompanion_Counter = true }
C_AddOns = { IsAddOnLoaded = function(name) return LOADED[name] == true end }
function time() return 1000 end
ScriptErrorsFrame = { errorData = {} }
