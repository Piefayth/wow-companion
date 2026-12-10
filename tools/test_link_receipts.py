"""Play mailbox-first, live-first and repeated deliveries through Link's dispatcher."""
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import luagame

link = Path(luagame.ROOT, "addon/WowCompanion_Link/Link.lua").read_text(encoding="utf-8")
dispatch = link[link.index("-- One message,"):link.index("-- Running low on slots")]
lua = luagame.runtime()
lua.execute("""
local seen, texts, presses = {}, 0, 0
local handlers = {
    log = function(m)
        if seen[m.n] then return "held already" end
        seen[m.n], texts = true, texts + 1
    end,
    press = function() presses = presses + 1 end,
}
local audit, report = function() end, error
local WC = { Perf = { Call = function(_, fn, m) return pcall(fn, m) end }, Send = function() end }
""" + dispatch + """
for n = 1, 2 do
    local line = { kind = "log", slot = "main", n = n }
    local live = { kind = "log", slot = "main", n = n, andThen = { kind = "press" } }
    if n == 1 then dispatch(line, "mailbox") end
    dispatch(live, "write")
    dispatch(line, "mailbox")
    dispatch(live, "write again")
    assert(texts == n and presses == n, ("delivery %d: texts=%d presses=%d"):format(n, texts, presses))
end
""")
