"""Tests for the fund's ledger (addon/WowCompanion_Market/Ledger.lua): positions worked
out from a trade record, and the rule a fund's buy must fit.

    python tools/test_ledger.py      (needs `pip install lupa`)

Runs under LuaJIT, the game's Lua 5.1, with `date` from os.date.
"""
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import luagame  # noqa: E402

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
lua = luagame.runtime()
lua.execute("WC = {} date = os.date")
lua.execute(open(os.path.join(ROOT, "addon", "WowCompanion_Market", "Ledger.lua"), encoding="utf-8").read())
L = lua.eval("WC.TradeLedger")

T0, H = 1796000000, 3600


def record(rows):
    return lua.table_from([lua.table_from(r) for r in rows])


SALMON, CLOTH = 13889, 4338
rows = [
    # bought before any plan: the first plan of the item adopts it
    {"ev": "bought", "at": T0, "id": SALMON, "units": 225, "total": 48188, "commodity": True},
    {"ev": "bought", "at": T0 + 10, "id": CLOTH, "units": 5, "total": 2000},
    {"ev": "plan", "at": T0 + H, "pos": 1, "id": SALMON, "units": 225, "limit": 220, "target": 300,
     "sellBy": T0 + 48 * H, "giveUp": 230, "expect": "sells over 24 h at 3s", "why": "a dip"},
    {"ev": "posted", "at": T0 + 2 * H, "auction": 11, "id": SALMON, "units": 100, "each": 300, "length": 1, "deposit": 100},
    {"ev": "revise", "at": T0 + 3 * H, "pos": 1, "target": 255, "why": "the floor fell to 256"},
    {"ev": "posted", "at": T0 + 4 * H, "auction": 12, "id": SALMON, "units": 125, "each": 250, "length": 3, "deposit": 300},
    {"ev": "sold", "at": T0 + 5 * H, "auction": 11, "id": SALMON, "units": 100, "total": 30000},
    {"ev": "expired", "at": T0 + 6 * H, "auction": 12, "id": SALMON, "units": 125},
    # a sale of an auction no position posted is nobody's
    {"ev": "sold", "at": T0 + 6 * H, "auction": 99, "id": SALMON, "units": 7, "total": 700},
    {"ev": "plan", "at": T0 + 7 * H, "pos": 2, "id": CLOTH, "units": 10, "limit": 400, "target": 480,
     "sellBy": T0 + 30 * H, "giveUp": 380, "expect": "x", "why": "y"},
    {"ev": "close", "at": T0 + 8 * H, "pos": 2, "why": "test close"},
    # after a close: waits for the item's next plan
    {"ev": "bought", "at": T0 + 9 * H, "id": CLOTH, "units": 3, "total": 1200},
]
lst = record(rows)
failures = []


def check(what, got, want):
    if got != want:
        failures.append(f"{what}: got {got!r}, want {want!r}")


ps = L.Positions(lst)
check("positions", len(ps), 2)
salmon, cloth = ps[1], ps[2]
f = salmon.facts
check("salmon bought (adopted)", (f.bought, f.cost), (225, 48188))
check("salmon posted, sold, back", (f.posted, f.sold, f.proceeds, f.back), (225, 100, 30000, 125))
check("salmon on the house, in bags or mail", (f.listed, f.held), (0, 125))
check("salmon target revised", salmon.plan.target, 255)
check("salmon first target kept", salmon.first.target, 300)
check("cloth adopted the buy before its plan", cloth.facts.bought, 5)
check("cloth closed", cloth.closed, T0 + 8 * H)

ok, why = L.Fits(lst, SALMON, 1, 200)
check("salmon plan full", ok, False)
check("salmon why", "room for 0" in why, True)
ok, why = L.Fits(lst, CLOTH, 2, 300)
check("no plan after a close", (ok, "no open plan" in why), (False, True))

def fits(*a):
    r = L.Fits(*a)
    return r if isinstance(r, tuple) else (r, None)


one = record([{"ev": "plan", "at": T0, "pos": 3, "id": 1, "units": 10, "limit": 100, "target": 150,
               "sellBy": T0 + H, "giveUp": 90, "expect": "e", "why": "w"}])
check("fits within plan", fits(one, 1, 5, 100)[0], True)
check("over the units", "room for 10" in fits(one, 1, 11, 100)[1], True)
check("over the limit", "over the plan's" in fits(one, 1, 1, 101)[1], True)
check("no limit given", "give the buy its limit" in fits(one, 1, 1, None)[1], True)
check("next position", L.Next(lst), 3)

text = L.Text(lst, lua.table_from({"name": lambda i: f"item{i}", "money": lambda c: f"{int(c or 0)}c", "now": T0 + 10 * H, "gold": 106313, "scanAt": T0 + 10 * H - 420}))
for want in ["Never in a position since the record began", "Fund: 106313c gold; 1 open position holding 26771c at cost; last buy 11-29", "(10 h ago)", "(7 min old)", "so far: net +6683c over 10 h held", "#1 item13889", "revised", "target 300c -> 255c", "posted 125 at 250c each, length 3, deposit 300c, under the plan's target of 255c then",
             "posted 100 at 300c each, length 1, deposit 100c\n",  # at the target then: no remark
             "sold 100 for 30000c", "expired 125", "in bags or mail 125", "sell-by in 38 h", "closed", "test close"]:
    if want not in text:
        failures.append(f"text lacks {want!r}")
if "700" in text:
    failures.append("text counts a sale no position posted")

# the salmon of 2026-11-30, as the record holds it: sold out with no `sold` row, only the
# seller's invoice (after the cut, the deposit back), naming the item by name alone
salmon_rows = record([
    {"ev": "bought", "at": T0, "id": 13760, "units": 225, "total": 48188, "commodity": True},
    {"ev": "posted", "at": T0 + H, "auction": 7, "id": 13760, "name": "Raw Sunscale Salmon", "units": 225, "each": 255,
     "length": 1, "deposit": 112},
    {"ev": "plan", "at": T0 + 2 * H, "pos": 1, "id": 13760, "units": 225, "limit": 215, "target": 255,
     "sellBy": T0 + 30 * H, "giveUp": 200, "expect": "e", "why": "w"},
    {"ev": "collected", "at": T0 + 3 * H, "kind": "seller", "name": "Raw Sunscale Salmon", "count": 225, "money": 54618},
    {"ev": "collected", "at": T0 + 3 * H, "kind": "seller", "name": "Copper Ore", "count": 20, "money": 900},
    {"ev": "close", "at": T0 + 4 * H, "pos": 1, "why": "sold out"},
])
f = L.Positions(salmon_rows)[1].facts
check("invoice counts as the sale", (f.sold, f.paid, f.paidMoney, f.listed, f.held), (225, 225, 54618, 0, 0))
salmon_text = L.Text(salmon_rows, lua.table_from({"name": lambda i: f"item{i}", "money": lambda c: f"{int(c or 0)}c", "now": T0 + 5 * H}))
for want in ["collected the sale of 225: 54618c", "net +6318c"]:
    if want not in salmon_text:
        failures.append(f"salmon text lacks {want!r}")

if failures:
    print(text)
    print(salmon_text)
    print("\n".join(failures))
    sys.exit(1)
print(f"ledger: all checks pass")
