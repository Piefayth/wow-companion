now, timers, undos = 0, {}, 0
WowCompanion_Build = "stamp"
function GetTime() return now end
C_Timer = { After = function(s, fn) table.insert(timers, {at=now+s, fn=fn}) end }
function advance(s)
    local until_ = now + s
    while #timers > 0 do
        table.sort(timers, function(a,b) return a.at < b.at end)
        if timers[1].at > until_ then break end
        local t = table.remove(timers, 1)
        now = t.at
        t.fn()
    end
    now = until_
end
WC.AfterCombat = function(fn) deferred = fn end
win = CreateFrame("Frame", nil, UIParent)
win.shown, win.opening = false, 0
win:SetAttribute("tab", "Settings")
win.pages = {Chat=CreateFrame("Frame", nil, win), Settings=CreateFrame("Frame", nil, win)}
win.Tabs = {{Text={GetText=function() return "Chat" end}}, {Text={GetText=function() return "Settings" end}}}
function win:GetLeft() return 1 end
function win:GetRight() return 10 end
function win:GetTop() return 20 end
function win:GetBottom() return 5 end
function win:GetEffectiveScale() return 1 end
function GetPhysicalScreenSize() return 1024,768 end
function logFrame() return win end
WC.Companion = { built=logFrame,
    ShowTab=function(tab)
        win:SetAttribute("tab", tab)
        if tab=="Chat" and drawPage then drawPage() end
    end }
WC.Tap = { Fire=function() win.shown=not win.shown if win.shown then win.opening=win.opening+1 end end }
WC.HidePanel = function(w) w.shown=false end
WC.Link = WC.Link or {}
WC.PanelShown = win.IsShown
WC.WindowStore = { Built = logFrame }
store = { Built = logFrame }
