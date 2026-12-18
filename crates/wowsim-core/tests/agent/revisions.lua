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
WC = {Link={SetStrip=function(api) strip=api end, Handle=function(k,h) handlers[k]=h end, Unheard=noop, Settings=function() return actual end,
    Loads=function() return WowCompanionLinkDB and WowCompanionLinkDB.loads or 0 end},
    Perf={Call=function(_,fn,...) return pcall(fn,...) end}, Kept=function() return {} end,
    Module=function() return {On=function(_,k,f)
        local prev=events[k]
        events[k]=function(...) if prev then prev(...) end f(...) end
    end} end,
    SettingsPage={Add=function(r) rows[r.key]=r end}, Say=function(text) said=text end, Problem=noop,
    Send=function(event,...) if events[event] then events[event](...) end end,
    Style={FONT={},BRONZE={},DIM={},CLEAR=1}, Transcript={PAD_X=1}, ChildFrame=CreateFrame,
    Conversations={Wire=function(s) return s end,Label=function(s) return s end,list={}}}
