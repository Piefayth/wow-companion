"""A provider may decline a call or crash. Both try the next provider, and a crash is reported."""
from pathlib import Path
import sys

sys.path.insert(0, str(Path(__file__).resolve().parent))
import luagame

lua = luagame.runtime()
lua.execute("""
Enum = {}
function CreateFrame() return setmetatable({}, { __index = function() return function() end end }) end
function InCombatLockdown() return false end
""")
lua.execute((Path(luagame.ROOT) / "addon/WowCompanion/Engine.lua").read_bytes())
lua.execute("""
local reports = {}
WC.Problem = function(text) reports[#reports + 1] = text end
WC.Provide("price", "first", { auction = function(crash)
	if crash then error("broken", 0) end
end }, { rank = 1 })
WC.Provide("price", "second", { auction = function() return 100 end })
local price = WC.Use("price")
assert(price.missing == nil, "the facade invented a missing method")
assert(price.auction(false) == 100 and #reports == 0 and #WC.ProviderProblems() == 0)
assert(price.auction(true) == 100)
WC.Provide("price", "first", { auction = function() return 250 end }, { rank = 1 })
assert(price.auction() == 250)
local problems = WC.ProviderProblems()
assert(#reports == 1 and reports[1] == "price/first: auction: broken")
assert(#problems == 1 and problems[1].cap == "price" and problems[1].provider == "first")
assert(problems[1].why == "auction: broken")
WC.Provide("gear", "reader", {}, { check = function() return false, "offline" end })
assert(WC.Use("gear") == nil)
WC.Provide("gear", "reader", {}, { check = function() return true end })
assert(WC.Use("gear") and #WC.ProviderProblems() == 1)
""")
