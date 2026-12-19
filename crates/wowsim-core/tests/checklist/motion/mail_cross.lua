MAILOPEN, GOLD = true, 100000
WC.Mail.draft.to = "Bank Alt"
local tool = WC.ToolPage(PAGE, WC.MailPlaces.inbox, "Counter", { "MAIL_TAKE", "MAIL_SEND" }, {})
WC.AuctionBuying.Tool = function() return tool end
WC.Companion.window = function() return WINDOW end
WINDOW:SetAttribute('tab', 2) WINDOW.pages = { [2] = PAGE }
for _, h in ipairs(PAGE.hooks.OnShow or {}) do h(PAGE) end
MISSES = {}
CROSS_WALK(tool, PAGE, "Counter", MISSES, RUN_TIMERS)
-- A letter's destructive command lives in its form, entered via Open in More.
for _, row in ipairs(tool.items) do
    if row.fields and WC.Row.IsStop(row) then
        tool.chosen = row.ident
        tool:Draw()
        tool:EnterForm()
        assert(tool.formFocus)
        CROSS_WALK(tool, PAGE, "Letter", MISSES, RUN_TIMERS)
        tool:Pop()
        break
    end
end
tool:Push(WC.MailPlaces.send)
CROSS_WALK(tool, PAGE, "Counter", MISSES, RUN_TIMERS)
return table.concat(MISSES, "\n")
