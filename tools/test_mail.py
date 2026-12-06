"""What the mail holds of the auction house's (addon/WowCompanion_Market/MailModel.lua).

    python -I tools/test_mail.py      (needs lupa)

At a mailbox the list is the mailbox's own (a seller's invoice its money, a buyer's its items, a
return its items), live. Away it is the mailbox's last reading and what the record says came since
(no mailbox opened since, nothing taken). The case the player found (2026-12-04): 18 purchases
taken in Blizzard's own mailbox, which leaves no note in the record, were listed as waiting for
days; the record alone can never say what was taken. With no reading since the mailbox was last
opened, what it kept is unknown, said so, never a stale count.
"""
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import luagame  # noqa: E402

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
MODEL = open(os.path.join(ROOT, "addon", "WowCompanion_Market", "MailModel.lua"), encoding="utf-8").read()

CASES = r"""
WC = {}
""" + MODEL + r"""
-- a recorded sale pays the sale less a 5% share
local function W(a, b, c, d) return WC.MailModel.Waiting(a, b, c, d, function(total) return math.floor(total * 0.95) end) end
local out = {}
local function kinds(r)
	local t = {}
	for _, x in ipairs(r.rows) do t[#t + 1] = x.kind .. ":" .. tostring(x.id or x.name) .. ":" .. tostring(x.units) end
	return table.concat(t, " ")
end
-- the player's case: purchases on days 1 and 2, the mailbox opened on day 3 and emptied in
-- Blizzard's own mailbox (no note), read empty as it was left
local rec = {
	{ ev = "bought", at = 100, id = 6289, units = 60, total = 600 },
	{ ev = "bought", at = 200, id = 12207, units = 12, total = 1200 },
}
local r = W(nil, rec, { at = 300, rows = {}, more = 0 }, 300)
out.taken, out.takenUnknown = kinds(r), r.unknown
-- the same with the mailbox opened but never read (a save from before the readings): unknown
r = W(nil, rec, nil, 300)
out.unread, out.unreadUnknown, out.unreadAsOf = kinds(r), r.unknown, r.asOf
-- never opened: every purchase waits, known
r = W(nil, rec, nil, nil)
out.never, out.neverUnknown = kinds(r), r.unknown
-- left in the mail at the last reading, then a sale, a return and two buys of one item after it
r = W(nil, {
	{ ev = "bought", at = 100, id = 6289, units = 60 },
	{ ev = "sold", at = 400, id = 4234, units = 20, total = 3700 },
	{ ev = "expired", at = 410, id = 2318, units = 5 },
	{ ev = "bought", at = 420, id = 2319, units = 40 },
	{ ev = "bought", at = 430, id = 2319, units = 10 },
}, { at = 300, rows = { { kind = "bought", id = 6289, units = 20 } }, more = 0 }, 290)
out.since, out.sinceMoney, out.sinceAsOf, out.sinceUnknown = kinds(r), r.money, r.asOf, r.unknown
-- a reading that could not see every mail (past the server's first 50): unknown
r = W(nil, {}, { at = 300, rows = {}, more = 12 }, 290)
out.partial = r.unknown
-- at the mailbox: the mailbox's own
r = W({ { invoice = "seller", name = "Heavy Leather", count = 20, money = 3515, items = {} },
	{ invoice = "buyer", name = "Bolt of Silk Cloth", count = 3, items = { { id = 4305, n = 3 } } },
	{ returned = true, items = { { id = 2318, n = 5 } } },
	{ items = { { id = 1, n = 1 } } } }, rec, nil, 50)
out.liveLive, out.live_, out.liveMoney = r.live, kinds(r), r.money
-- an outbid's refund (the house's by its subject, no invoice): its gold waits with the house's
r = W({ { houseKind = "outbid", subject = "Outbid on Tangy", money = 250, items = {} },
	{ houseKind = "outbid", subject = "Outbid on Dew", money = 0, items = {} } }, rec, nil, 50)
out.outbid, out.outbidMoney = kinds(r), r.money
return out
"""


def main():
    lua = luagame.runtime()
    o = dict(lua.execute(CASES).items())
    problems = []

    def want(cond, what):
        if not cond:
            problems.append(what)

    want(o["taken"] == "" and not o["takenUnknown"], "mail taken in Blizzard's mailbox is still listed: %r" % o["taken"])
    want(o["unread"] == "" and o["unreadUnknown"] is True and o["unreadAsOf"] == 300,
         "a mailbox opened but never read is not unknown since its opening: %r %r" % (o["unread"], o["unreadUnknown"]))
    want(o["never"] == "bought:6289:60 bought:12207:12" and not o["neverUnknown"], "never opened, the purchases are not all waiting: %r" % o["never"])
    want(o["since"] == "bought:6289:20 sold:4234:20 back:2318:5 bought:2319:50" and o["sinceMoney"] == 3515
         and o["sinceAsOf"] == 300 and not o["sinceUnknown"], "the reading and what came since: %r (%s)" % (o["since"], o["sinceMoney"]))
    want(o["partial"] is True, "a reading short of every mail is not unknown")
    want(o["liveLive"] is True, "at the mailbox the list is not the mailbox's own")
    want(o["live_"] == "sold:Heavy Leather:20 bought:4305:3 back:2318:5" and o["liveMoney"] == 3515,
         "at the mailbox the list is %r (%s)" % (o["live_"], o["liveMoney"]))
    want(o["outbid"] == "outbid:Outbid on Tangy:nil" and o["outbidMoney"] == 250,
         "an outbid's refund is not among what waits: %r (%s)" % (o["outbid"], o["outbidMoney"]))
    for p in problems:
        print("FAIL", p)
    if problems:
        return 1
    print("mail: the mailbox's own at it; away its last reading and what came since; unknown when unread")
    return 0


if __name__ == "__main__":
    sys.exit(main())
