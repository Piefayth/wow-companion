"""What the mail holds of the auction house's (addon/WowCompanion_Market/MailModel.lua).

    python -I tools/test_mail.py      (needs lupa)

At a mailbox the list is the mailbox's own (a seller's invoice its money, a buyer's its items, a
return its items), live. Away it is the record's: each item's units still owed and the sales after
the last seller's invoice taken, said to be the record's (live false, as of the mailbox's last
opening). The cases the Auction critique drew: a "collected" note of a bought item (an errand's
take) must not empty the sales waiting; purchases are listed; a seller's invoice taken clears the
sales before it.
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
local W = WC.MailModel.Waiting
local out = {}
local function kinds(r)
	local t = {}
	for _, x in ipairs(r.rows) do t[#t + 1] = x.kind .. ":" .. tostring(x.id or x.name) .. ":" .. tostring(x.units) end
	return table.concat(t, " ")
end
-- away: one sale and one return waiting, then an errand's take of a bought item
local rec = {
	{ ev = "sold", at = 10, id = 4234, units = 20, total = 3700 },
	{ ev = "expired", at = 11, id = 2318, units = 5 },
	{ ev = "bought", at = 12, id = 2319, units = 40, total = 4000 },
	{ ev = "collected", at = 13, kind = "taken", id = 2319, count = 40 },
}
local r = W(nil, rec, 50)
out.awayLive, out.awayAsOf, out.awayMoney, out.away = r.live, r.asOf, r.money, kinds(r)
-- a seller's invoice taken: the sale before it is no longer waiting
rec[#rec + 1] = { ev = "collected", at = 14, kind = "seller", name = "Heavy Leather", money = 3515 }
r = W(nil, rec, 50)
out.afterSeller, out.afterSellerMoney = kinds(r), r.money
-- a purchase waiting is listed
r = W(nil, { { ev = "bought", at = 1, id = 4305, units = 3, total = 900 } }, 0)
out.purchase = kinds(r)
-- at the mailbox: the mailbox's own
r = W({ { invoice = "seller", name = "Heavy Leather", count = 20, money = 3515, items = {} },
	{ invoice = "buyer", name = "Bolt of Silk Cloth", count = 3, items = { { id = 4305, n = 3 } } },
	{ returned = true, items = { { id = 2318, n = 5 } } },
	{ items = { { id = 1, n = 1 } } } }, rec, 50)
out.liveLive, out.live_, out.liveMoney = r.live, kinds(r), r.money
return out
"""


def main():
    lua = luagame.runtime()
    o = dict(lua.execute(CASES).items())
    problems = []

    def want(cond, what):
        if not cond:
            problems.append(what)

    want(o["awayLive"] is False and o["awayAsOf"] == 50, "away the list is not said to be the record's as of the mailbox's last opening")
    want("sold:4234:20" in o["away"] and o["awayMoney"] == 3700, "an errand's take emptied the sale waiting: %r" % o["away"])
    want("back:2318:5" in o["away"], "the return waiting is not listed: %r" % o["away"])
    want("2319" not in o["away"], "the bought item taken is still listed: %r" % o["away"])
    want("sold" not in o["afterSeller"] and o["afterSellerMoney"] == 0, "a seller's invoice taken left the sale: %r" % o["afterSeller"])
    want(o["purchase"] == "bought:4305:3", "a purchase waiting is not listed: %r" % o["purchase"])
    want(o["liveLive"] is True, "at the mailbox the list is not the mailbox's own")
    want(o["live_"] == "sold:Heavy Leather:20 bought:4305:3 back:2318:5" and o["liveMoney"] == 3515,
         "at the mailbox the list is %r (%s)" % (o["live_"], o["liveMoney"]))
    for p in problems:
        print("FAIL", p)
    if problems:
        return 1
    print("mail: the mailbox's own at it, the record's away (as of its last opening), sales and purchases kept")
    return 0


if __name__ == "__main__":
    sys.exit(main())
