TAB(PAGE)
for _, h in ipairs(PAGE.hooks.OnShow or {}) do h(PAGE) end
local t = TOOL
local E = WC.Errands
local function frame() for _, r in ipairs(REGIONS) do if r.scripts.OnUpdate then r.scripts.OnUpdate(r, 0.016) end end end
local function churn()
	for _ = 1, 5 do t:Draw() end
	for _ = 1, 30 do WC.Send("ERRANDS_MEASURED") WC.Send("ERRANDS_CHANGED") frame() end
end
OPEN = "Horde"
STANDING.done = { bought = { item = 3730, count = 5, got = 0, limit = 120 } }
local out, asked = {}, function() return #ASKED_LOOKS end
t.chosen = "plan:Town run" t:Draw()
local n = asked()
churn()
out.drawn = asked() - n
t.chosen = "errand:9" t:Draw()
out.selected = asked() - n
churn()
out.selected_drawn = asked() - n
LOOK = { id = 3730, commodity = true, full = true, rows = { { each = 100, units = 10 } } }
ANSWER_ITEM(3730)
t:Draw()
local st = E.State(STANDING)
out.answered = tostring(st.need) .. "|" .. tostring(st.words == ("5 for %s"):format(WC.Style.Money(500))) .. "|" .. tostring(st.tone) .. "|" .. tostring(WC.Row.Action(t:Chosen()) and WC.Row.Action(t:Chosen()).words == "Buy 5 for " .. WC.Style.Money(500))
t.chosen = "plan:Town run" t:Draw()
t.chosen = "errand:9" t:Draw()
out.reselected = asked() - n
-- a new visit, its read with no answer: No answer until a new selection asks again
E.Visit()
LOOK = nil
t:Draw()
out.new_visit = asked() - n
ANSWER_ITEM(3730)
churn()
st = E.State(STANDING)
out.no_answer = st.need .. "|" .. st.words .. "|" .. st.tone .. "|" .. tostring(WC.Row.Cant(t:Chosen())) .. "|" .. (asked() - n)
t.chosen = "plan:Town run" t:Draw()
t.chosen = "errand:9" t:Draw()
out.asked_again = asked() - n
ANSWER_ITEM(3730)
-- each need: its words, tone, verb and why not
local function say(e)
	local s = E.State(e)
	return ("%s|%s|%s|%s|%s"):format(s.need, s.words, s.tone, tostring(s.verb or nil), tostring(s.cant))
end
local buy = { id = 50, text = "Buy meat", done = { bought = { item = 4000, count = 5, got = 2, limit = 120 } }, added = 0 }
STEPS[#STEPS + 1] = buy
out.done = say({ id = 51, text = "x", done = {}, doneAt = 1, added = 0 })
out.wait = say({ id = 52, text = "x", done = {}, needs = { 3 }, added = 0 })
-- an order's terms: each its own fact, never joined into the state's words
local function facts(e)
	local o = {}
	for i, f in ipairs(E.State(e).facts) do o[i] = f.text .. "=" .. f.value end
	return (table.concat(o, ","):gsub(WC.Style.Money(120):gsub("%p", "%%%0"), "CAP"))
end
OPEN = nil
out.go = say(buy)
out.go_facts = facts(buy)
OPEN = "Horde"
out.unread = say(buy)
out.unread_facts = facts(buy)
E.Select(buy)
out.read = say(buy) .. "|" .. tostring(E.State(buy).wait)
LOOK = { id = 4000, commodity = true, full = true, rows = { { each = 100, units = 10 } } }
ANSWER_ITEM(4000)
out["do"] = say(buy):gsub(WC.Style.Money(300):gsub("%p", "%%%0"), "TOTAL")
GOLD = 1
out.blocked = say(buy)
GOLD = 100000
local fight = InCombatLockdown
InCombatLockdown = function() return true end
out.fight = say(buy)
InCombatLockdown = fight
LOOK = { id = 4000, commodity = true, full = true, rows = { { each = 200, units = 10 } } }
out.over_cap = say(buy)
LOOK = nil
STEPS[#STEPS] = nil
local r=out
want("no read from draws, the measure or frames", r.drawn, 0)
want("selecting the errand reads it, once", r.selected, 1)
want("its draws after read nothing more", r.selected_drawn, 1)
want("answered: Do, its terms, gold, Buy", r.answered, "Do|true|gold|true")
want("selected again in the visit: the read holds", r.reselected, 1)
want("a new visit: the selection read again", r.new_visit, 2)
want("no answer: Blocked, its word, amber, its verb greyed; nothing asked again by draws", r.no_answer, "Blocked|No answer|amber|No answer|2")
want("selected anew after no answer: asked again", r.asked_again, 3)
want("Done", r.done, "Done|Done|grey|nil|nil")
want("Wait", r.wait, "Wait|After: Step 3 at Mailbox|grey|nil|nil")
want("Go", r.go, "Go|Auction house|normal|Buy|Not here")
want("Go: the order's terms its own facts", r.go_facts, "Max average=CAP")
want("Unread", r.unread, "Unread|Not read|normal|Buy|Not read")
want("Unread: the order's terms its own facts", r.unread_facts, "Max average=CAP")
want("Read", r.read, "Read|Reading listings|normal|Buy|nil|true")
want("Do", r["do"], "Do|3 for TOTAL|gold|Buy 3 for TOTAL|nil")
want("Blocked: gold", r.blocked, "Blocked|Gold|amber|Buy|Gold")
want("Blocked: a fight", r.fight, "Blocked|Fight|amber|Buy|Fight")
want("Blocked: none under the cap", r.over_cap, "Blocked|None under cap|amber|Buy|None under cap")
