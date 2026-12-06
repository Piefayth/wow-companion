"""The Mail tab (addon/WowCompanion_Bags/MailTab.lua) on Core's real tool page, the mailbox a stand-in.

    python -I tools/test_mail_tab.py      (needs lupa)

Walks the jobs the tab is for:
  - away from a mailbox: the errands done at one, and nothing of the mail;
  - at a mailbox, the inbox: the errands first, Take all (what Blizzard's Open All would take: a COD's
    and a GM's mail left), then the house's mail by kind (SOLD, BOUGHT, CAME BACK), then every other
    mail; each run's label on its first row; Take all presses WC.Mail.Collect;
  - a mail: its money and each attachment a row whose cross takes it; a COD's row pays it, and has no
    press while the gold is short; last Return or Delete (Blizzard's word for the mail), held, on the
    hold button; a press that sent nothing says why on its row;
  - a mail page follows its mail as the game closes mail before it (CLOSE_INBOX_ITEM, on the bus), and
    closes as the game closes its own, or when its place no longer holds it;
  - every text in its room at the window's three sizes.
"""
import os
import re
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import luagame  # noqa: E402
import test_auction_counter as counter  # noqa: E402 (its stand-in of the game and the window's widths)

ROOT = counter.ROOT
CORE, BAGS = counter.CORE, counter.BAGS

MAIL = r"""
TIMERS = {}
C_Timer = { After = function(_, fn) TIMERS[#TIMERS + 1] = fn end }
function RUN_TIMERS() local t = TIMERS TIMERS = {} for _, fn in ipairs(t) do fn() end end
MAILOPEN, CALLS = false, {}
local function call(s) CALLS[#CALLS + 1] = s end
function TAKECALLS() local s = table.concat(CALLS, " | ") CALLS = {} return s end
INBOX = {
	{ sender = "Horde Auction House", subject = "Auction successful: Light Leather", money = 1045, cod = 0, days = 29.5,
		invoice = "seller", name = "Light Leather", count = 10, house = true, items = {}, canDelete = true, icon = 1 },
	{ sender = "Horde Auction House", subject = "Auction won: Heavy Leather", money = 0, cod = 0, days = 29.5,
		invoice = "buyer", name = "Heavy Leather", count = 20, house = true, canDelete = true, icon = 1,
		items = { { slot = 1, id = 4234, n = 20, name = "Heavy Leather", icon = 2 } } },
	{ sender = "Horde Auction House", subject = "Auction expired: Stranglekelp", money = 0, cod = 0, days = 29.5,
		returned = true, house = true, canDelete = true, icon = 1,
		items = { { slot = 1, id = 3820, n = 3, name = "Stranglekelp", icon = 3 } } },
	{ sender = "Trader Joe", subject = "Your belt", money = 0, cod = 500, days = 2.5, canDelete = false, icon = 1,
		items = { { slot = 1, id = 9999, n = 1, name = "Bandit Cinch", icon = 4 } } },
	{ sender = "Game Master", subject = "Restored", money = 0, cod = 0, days = 0.5, gm = true, canDelete = false, icon = 1,
		items = { { slot = 1, id = 9998, n = 1, name = "Plate Helm", icon = 5 } } },
	{ sender = "Bank Alt", subject = "gold", money = 300, cod = 0, days = 30, canDelete = false, icon = 1,
		items = { { slot = 2, id = 2318, n = 5, name = "Light Leather", icon = 2 }, { slot = 7, id = 9997, n = 1, name = "Silk Gloves", icon = 6 } } },
}
MORE = 0
INBOX_ALL = {}
for i, m in ipairs(INBOX) do INBOX_ALL[i] = m end
ANSWER = nil -- what WC.Mail's presses answer: nil, true; else false and this
WC.Mail = {
	Open = function() return MAILOPEN end,
	Inbox = function()
		local out = {}
		for i, m in ipairs(INBOX) do m.index = i out[i] = m end
		return out, MORE
	end,
	Taking = function() return TAKING end,
	Collect = function(pick) call(pick and "collect some" or "collect all") end,
	Take = function(m, it, onDone) call(("take %s %s"):format(m.subject, it and it.id or "money")) if ANSWER then return false, ANSWER end return true end,
	Return = function(m) call("return " .. m.subject) if ANSWER then return false, ANSWER end return true end,
	Delete = function(m) call("delete " .. m.subject) if ANSWER then return false, ANSWER end return true end,
}
GetMoney = function() return GOLD end
GetTime = function() return 0 end
"""

WALK = r"""
TAB(PAGE)
local pad = PAGE.pad
for _, h in ipairs(PAGE.hooks.OnShow or {}) do h(PAGE) end
local tool = WC.MailTab.tool
local out = {}
local function rows()
	local t = {}
	for _, it in ipairs(tool.items) do t[#t + 1] = it.key .. (it.label and ("[" .. it.label .. "]") or "") end
	return table.concat(t, ",")
end
local function prompt(key)
	for _, p in ipairs(pad.prompts()) do if p[1] == key then return p[2] end end
end
local function choose(key) tool.chosen = key tool:Draw() end
local function item(key) for _, it in ipairs(tool.items) do if it.key == key then return it end end end
local fits = {}
local function fit()
	for _, w in ipairs(PAGE_WIDTHS) do
		for _, b in ipairs(FIT(tool, w)) do fits[#fits + 1] = b end
	end
end

-- away
tool:Draw()
out.away = rows()
out.away_empty = tool:Top().empty
fit()

-- at a mailbox
MAILOPEN = true
tool:Draw()
out.inbox = rows()
local all = item("all")
out.all_right, out.all_detail = all.right, all.detail
choose("all")
out.all_words = prompt("PAD1")
pad.cross()
out.all_call = TAKECALLS()
fit()
-- the errand's own button
choose("errand:7")
out.errand_button = pad.crossButton()
-- the COD mail's row: dim with the gold short
GOLD = 100
tool:Draw()
out.cod_dim = item("mail:4:Trader Joe:Your belt").dim
GOLD = 100000

-- a mail with money and two attachments
choose("mail:6:Bank Alt:gold")
pad.cross()
out.mail_title = tool:Top().title
out.mail_rows = rows()
fit()
choose("money")
out.money_words = prompt("PAD1")
pad.cross()
out.money_call = TAKECALLS()
choose("item:7")
pad.cross()
out.item_call = TAKECALLS()
-- a press that sent nothing says why on its row
ANSWER = "Changed"
pad.cross()
TAKECALLS()
out.item_said = item("item:7").detail
ANSWER = nil
choose("end")
out.end_words, out.end_button = prompt("PAD1"), pad.crossButton()
out.end_hold = item("end").press.hold
item("end").press.fn(item("end"))
out.end_call = TAKECALLS()
out.after_return = tool:Top().id

-- the COD mail: Pay, on the secure button; no press while the gold is short; Delete where the mail allows it
choose("mail:4:Trader Joe:Your belt")
pad.cross()
choose("item:1")
out.cod_words, out.cod_button = prompt("PAD1"), pad.crossButton()
GOLD = 100
tool:Draw()
out.cod_short = item("item:1").press == nil
GOLD = 100000
tool:Pop()
choose("mail:1:Horde Auction House:Auction successful: Light Leather")
pad.cross()
choose("end")
out.sold_end = prompt("PAD1")

-- the game closes a mail before the page's: the page follows its mail up one place; its own: closed
tool:Pop()
choose("mail:6:Bank Alt:gold")
pad.cross()
table.remove(INBOX, 2)
for _, fn in ipairs(BUS.MAIL_CLOSED_ITEM or {}) do fn(2) end
tool:Draw()
RUN_TIMERS()
out.followed = tool:Top().title .. " " .. rows()
for _, fn in ipairs(BUS.MAIL_CLOSED_ITEM or {}) do fn(5) end
RUN_TIMERS()
out.closed_by_game = tool:Top().id
INBOX = INBOX_ALL
-- the mail leaves its place with no word from the game (a mail come in at the top): its page closes
tool:Draw()
choose("mail:1:Horde Auction House:Auction successful: Light Leather")
pad.cross()
out.before_leaving = tool:Top().title
table.insert(INBOX, 1, { sender = "New", subject = "hi", money = 0, cod = 0, days = 30, canDelete = false, icon = 1, items = {} })
tool:Draw()
RUN_TIMERS()
out.left_place = tool:Top().id
out.fits = table.concat(fits, "\n")
return out
"""


def main():
    lua = luagame.runtime()
    luagame.strict(lua)
    lua.execute(counter.GAME)
    lua.execute(MAIL)
    engine = open(os.path.join(CORE, "Engine.lua"), encoding="utf-8").read()
    child = re.search(r"(?ms)^(\s*)function WC\.ChildFrame\(.*?^\1end$", engine)
    if not child:
        sys.exit("WC.ChildFrame not found in Engine.lua")
    lua.execute(child.group(0))
    # the errands: one done at a mailbox with a button, one elsewhere, one at a mailbox done; their
    # press and failed words are Errands' own (E.PressOf, E.FailedWords)
    errands = open(os.path.join(ROOT, "addon", "WowCompanion_Errands", "Errands.lua"), encoding="utf-8").read()
    lua.execute("local E = {} WC.Errands = E function E.Pressing() end "
                "function E.List() return { "
                "{ id = 7, text = 'Collect 3 sales', place = { nearest = 'mailbox' }, press = { label = 'Collect', macro = '/run WCMailCollect()' } }, "
                "{ id = 8, text = 'Buy leather', place = { nearest = 'auction' }, press = { label = 'Buy', macro = '/run WCAHBuy(1)' } }, "
                "{ id = 9, text = 'Done one', doneAt = 1, place = { nearest = 'mailbox' }, press = { label = 'x', macro = '/run x()' } } } end")
    for name in ("PressOf", "FailedWhy", "FailedWords"):
        fn = re.search(r"(?ms)^function E\.%s\(.*?^end$" % name, errands)
        if not fn:
            sys.exit("E.%s not found in Errands.lua" % name)
        lua.execute("local E = WC.Errands " + fn.group(0))
    for path in (os.path.join(CORE, "Background.lua"), os.path.join(CORE, "Style.lua"), os.path.join(CORE, "ScrollBar.lua"),
                 os.path.join(CORE, "Chart.lua"), os.path.join(CORE, "Nav.lua"), os.path.join(CORE, "ToolPage.lua"),
                 os.path.join(BAGS, "MailTab.lua")):
        lua.execute(open(path, encoding="utf-8").read())
    lua.execute("PAGE = CreateFrame('Frame') PAGE.host = { head = CreateFrame('Frame', nil, PAGE) }")
    lua.execute("PAGE_WIDTHS = { %s }" % ", ".join(str(w) for w in counter.page_widths()))
    o = lua.execute(WALK)
    problems = []

    def want(name, got, expect):
        if got != expect:
            problems.append("%s:\n    got    %r\n    wanted %r" % (name, got, expect))

    want("away: the errands done at a mailbox, nothing of the mail", o["away"], "errand:7[ERRANDS]")
    want("away: says there is no mailbox", o["away_empty"], "No mailbox")
    want("at a mailbox: errands, Take all, the house's by kind, then the rest", o["inbox"],
         "errand:7[ERRANDS],all,"
         "mail:1:Horde Auction House:Auction successful: Light Leather[SOLD],"
         "mail:2:Horde Auction House:Auction won: Heavy Leather[BOUGHT],"
         "mail:3:Horde Auction House:Auction expired: Stranglekelp[CAME BACK],"
         "mail:4:Trader Joe:Your belt[MAIL],mail:5:Game Master:Restored,mail:6:Bank Alt:gold")
    want("Take all counts what Open All takes: no COD, no GM", (o["all_right"], o["all_detail"]), ("1345c", "4 items"))
    want("Take all's press", (o["all_words"], o["all_call"]), ("Take all", "collect all"))
    want("an errand's cross is its own button", o["errand_button"], "WCToolCrossMail")
    want("a COD mail is dim while the gold is short", o["cod_dim"], True)
    want("a mail's page: its sender", o["mail_title"], "Bank Alt")
    want("its rows: money, each attachment, then its end", o["mail_rows"], "money,item:2[ATTACHED],item:7,end[MAIL]")
    want("money: Take", (o["money_words"], o["money_call"]), ("Take", "take gold money"))
    want("an attachment taken by its own cross", o["item_call"], "take gold 9997")
    want("a press that sent nothing says why on its row", o["item_said"], "Changed")
    want("Return is held, on the hold button", (o["end_words"], o["end_button"], o["end_hold"]), ("Return", "WCToolHoldMail", 0.8))
    want("Return pressed, back to the inbox", (o["end_call"], o["after_return"]), ("return gold", "inbox"))
    want("a COD's attachment is paid by its press, on the secure button", (o["cod_words"], o["cod_button"]), ("Pay 500c", "WCToolCrossMail"))
    want("a mail closed before the page's: the page follows its own up", o["followed"], "Bank Alt money,item:2[ATTACHED],item:7,end[MAIL]")
    want("the game closing the page's own mail closes it", o["closed_by_game"], "inbox")
    want("no press while the gold is short", o["cod_short"], True)
    want("Delete where Blizzard's would", o["sold_end"], "Delete")
    want("a mail that left its place closes its page", (o["before_leaving"], o["left_place"]), ("Light Leather", "inbox"))
    if o["fits"]:
        problems.append("texts out of their room:\n    " + o["fits"].replace("\n", "\n    "))

    for p in problems:
        print("FAIL", p)
    if problems:
        return 1
    print("mail tab: errands, Take all, the house's mail first, a mail's takes, COD paid by its press, return and delete held")
    return 0


if __name__ == "__main__":
    sys.exit(main())
