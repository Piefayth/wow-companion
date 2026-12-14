"""Link reload fixtures."""
from pathlib import Path

LINK = Path(__file__).resolve().parents[1] / "addon/WowCompanion_Link/Link.lua"

GAME = r"""
WowCompanion_Build = "stamp"
WC = { Held = function() return HELD end }
FIGHT = nil
SENT = {}
WowCompanion_Strip = { Send = function(text) SENT[#SENT + 1] = text end }
LOADED = { WowCompanion = true, WowCompanion_Bags = true }
C_AddOns = { IsAddOnLoaded = function(name) return LOADED[name] == true end }
function time() return 1000 end
ScriptErrorsFrame = { errorData = {} }
"""

# the installed Style.lua's shape, and a page file that took it at its load
STYLE = """local Style = {}
WC.Style = Style
Style.GOLD = { 1, 0.8, 0 }
function Style.Name() return "old " .. Style.GOLD[1] end
"""
PAGE = "local S = WC.Style\nfunction PAGE_DRAWS() return S.Name(), S.NEW end\n"
# the worktree's Style.lua: a value, a function and a new field changed; a function that writes its table
NEW_STYLE = """local Style = {}
WC.Style = Style
Style.GOLD = { 0.5, 0.8, 0 }
Style.NEW = "new field"
function Style.Name() return "new " .. Style.GOLD[1] end
function Style.Remember(v) Style.remembered = v end
"""
