MAILOPEN, GOLD = true, 100000
WC.Mail.draft.to = "Bank Alt"
local tool = WC.ToolPage(PAGE, WC.MailPlaces.inbox, "Counter", { "INPUT_MODE", "MAIL_TAKE", "MAIL_SEND" }, {})
WC.AuctionBuying.Tool = function() return tool end
for _, h in ipairs(PAGE.hooks.OnShow or {}) do h(PAGE) end
MISSES = {}
local n = MOUSE_WALK(tool, "Inbox", MISSES, RUN_TIMERS)
tool:Push(WC.MailPlaces.send)
n = n + MOUSE_WALK(tool, "Send", MISSES, RUN_TIMERS)
return table.concat(MISSES, "\n"), n
