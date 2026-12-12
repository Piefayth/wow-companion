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

addon = Path(luagame.ROOT, "addon")
lua.execute("""
handlers, events, rows = {}, {}, {}
local function noop() end
local frame = setmetatable({}, {__index=function() return noop end})
function CreateFrame() return frame end
function frame:CreateTexture() return frame end
function frame:CreateFontString() return setmetatable({SetText=noop},{__index=frame}) end
function frame:SetScript(k,v) self[k]=v end
function frame:GetText() return rawget(self,"text") or "" end
function frame:SetText(t) self.text=t self:OnTextChanged() end
function strtrim(s) return s:match("^%s*(.-)%s*$") end
function time() return 10 end
function GetPhysicalScreenSize() return 1024,768 end
C_Timer = { NewTimer=function(_,fn) timeout=fn return {Cancel=noop} end,
            After=function(_,fn) confirm=fn end }
actual = {feedback="beep"}
WC = {Link={Handle=function(k,h) handlers[k]=h end, Unheard=noop, Settings=function() return actual end},
    Perf={Call=function(_,fn,...) return pcall(fn,...) end}, Kept=function() return {} end,
    Module=function() return {On=function(_,k,f) events[k]=f end} end,
    SettingsPage={Add=function(r) rows[r.key]=r end}, Say=noop, Problem=noop, Send=noop,
    Style={FONT={},BRONZE={},DIM={},CLEAR=1}, Transcript={PAD_X=1}, ChildFrame=CreateFrame,
    Conversations={Wire=function(s) return s end,Label=function(s) return s end,list={}}}
""")
for name in ("Strip", "CompanionSettings"):
    lua.execute((addon / f"WowCompanion_Link/{name}.lua").read_text(encoding="utf-8"))
lua.execute(link[link.index("function handlers.notice"):link.index("-- dev_load >>>")])
window = (addon / "WowCompanion_Agent/Window.lua").read_text(encoding="utf-8")
lua.execute(window[window.index("local function editor(slot)"):window.index("-- A deliberate click")] + """
local command, key = WC.Strip.Command
function WC.Strip.Command(...) key=command(...) return key end
local b=editor("l1")
b:SetText("question")
b:OnEnterPressed()
local first=key
handlers.read({kind="read",key=key})
assert(b:GetText()=="question")
b:OnEnterPressed()
assert(key==first)
handlers.notice({rejected=key,text="refused"})
assert(b:GetText()=="question")
b:OnEnterPressed()
assert(key==first)
timeout()
assert(b:GetText()=="question")
b:OnEnterPressed()
assert(key==first)
local read={kind="read",key=key,accepted=true,job=31}
handlers.read(read)
assert(read.slot=="l1" and b:GetText()=="")
b:SetText("question")
b:OnEnterPressed()
assert(key~=first)
handlers.read(read)
assert(b:GetText()=="question")
timeout()
WC.Strip.Receipt({kind="log",submission=key,job=32,n=1,slot="l1"})
assert(b:GetText()=="")
b:SetText("another")
b:OnEnterPressed()
b:SetText("replacement")
handlers.read({kind="read",key=key,accepted=true,job=33})
assert(b:GetText()=="replacement")
local compact=command("compact main")
handlers.notice({rejected=compact,text="failed"})
assert(command("compact main")==compact)
handlers.read({kind="read",key=compact,accepted=true,job=34})
local row=rows.feedback
row.set("rumble")
local old=key
handlers.read({kind="read",key=key})
confirm()
assert(row.get()=="rumble" and row.text():find("unconfirmed"))
row.set("both")
events.COMPANION_STATUS({submission=old,set={key="feedback",error="late"},settings=actual})
assert(row.get()=="both" and row.text():find("Applying"))
events.COMPANION_STATUS({submission=key,set={key="feedback",error="refused"},settings=actual})
assert(row.get()=="both" and row.text():find("refused") and row.text():find("beep"))
handlers.read({kind="read",key=key})
row.set("both")
events.COMPANION_HEARD(false)
assert(row.get()=="both" and row.text():find("Disconnected"))
actual.feedback="both"
events.COMPANION_STATUS({settings=actual})
assert(not row.text():find("Disconnected"))
""")
print("Link receipts, retries, draft revisions and settings application passed")
