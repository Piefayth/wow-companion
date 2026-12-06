"""A paper fund for a replay (tools/replay.py): the fund's trading tools as of a moment in
the archived scans, with what sold settled by the scans that came after. It does what
WC.Trade and the presses do in the game, and writes the same trade record, so its ledger
is Ledger.lua's own (market.py's visit shows it):

    python -I tools/paper.py ledger                     the fund's ledger now
    python -I tools/paper.py look <id>                  the book at the newest scan: each x
                                                        units, cheapest first
    python -I tools/paper.py plan --id ID --units N --limit C --target C --hours H
                                  --give-up C --expect "..." --why "..." [--tests B5]
    python -I tools/paper.py revise POS [--units --limit --target --hours --give-up
                                  --expect --tests] --why "..."
    python -I tools/paper.py close POS --why "..."
    python -I tools/paper.py buy ID UNITS LIMIT [--at "MM-DD HH:MM" [--until "MM-DD HH:MM"]]
    python -I tools/paper.py post ID UNITS EACH LENGTH [--at ... [--until ...]]
    python -I tools/paper.py cancel AUCTION
    python -I tools/paper.py value [--fills low|high]   the fund's value: gold plus what it
                                                        holds and has listed at the floor,
                                                        less the cut

As in the game: a buy fits an open plan; it is bought only when the cheapest UNITS
average LIMIT or less (copper each), all or nothing. A post is refused when anyone lists
under EACH. LENGTH 1 = 2 h, 2 = 8 h, 3 = 24 h; its deposit is 5%, 20% or 60% of the
item's vendor price a unit (the vanilla guide's shares; 5% matched the salmon's 2 h
post, the one the house has named, 2026-11-28), at least 1 c; it is lost unless the lot
sells. A cancel loses the deposit and the rest comes back. A sale's money is collected at
once: after the 5% cut, with its share of the deposit back.

Without --at an act happens now, against the newest scan (the player at the house now).
With --at it waits for the player to be at the house: it happens at the first scan from
--at to --until (default 2 h after), against that scan, or lapses if none was taken
then; the ledger says which. A scan is any moment the book is known (market.scans): the
game's, and Blizzard's hourly snapshots, which do not say the player was there.

What sold is read from the scans, which see departures, not buyers, so a lot's sales are
counted two ways, each from the units that left the house between two scans in its life
(a lot whose life holds no two scans sells nothing):
  low   buyers took the cheapest first, and only units that left with time to spare
        (not expiry), less reposts (market.buyers' rule), with no cheaper unit left
        standing, and less the units the fund itself bought from the house (their real
        buyers may not have paid the fund's price); the lot sells what is left of them
        after every unit listed at or under its price, others' new listings included:
        last in line at its price
  high  every unit that left the house counts as bought, expiry too; the lot sells what
        is left after the units listed under its price: first in line at its price
The fund lives by the low count (its gold, what it holds); `value --fills high` settles
the same acts by the high one. The truth is between them. Not modelled: buyers who would
have bought the units the fund bought, then buying elsewhere.
"""
import argparse
import json
import os
import sys
import time
from collections import Counter, defaultdict

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import game  # noqa: E402
import items  # noqa: E402
import market  # noqa: E402

m = game.money  # every money value said, its coins named

START = 100000  # the fund's 10 g, unless the replay gave it another (`start`)
CUT = 0.05
HOURS = {1: 2, 2: 8, 3: 24}
DEPOSIT = {1: 0.05, 2: 0.20, 3: 0.60}


def path(of):
    return os.path.join(game.DATA, f"paper-{of}.json")


def load(of):
    try:
        return json.load(open(path(of), encoding="utf-8"))
    except FileNotFoundError:
        return {"start": START, "acts": []}


def save(of, paper):
    tmp = path(of) + ".part"
    json.dump(paper, open(tmp, "w", encoding="utf-8"), indent=1)
    os.replace(tmp, path(of))


def vendor(item):
    """What a vendor pays for one; None when no source says."""
    it = items.get(item)
    return it.sell if it else None


def name(item):
    return items.name(item) or f"item {item}"


def deposit(item, units, length):
    """The house's deposit, from the vendor price; None when no source says it."""
    each = vendor(item)
    return None if each is None else max(1, int(each * units * DEPOSIT[length]))


def horde():
    return sorted((s for s in market.scans().values() if s["house"] == game.house()), key=lambda s: s["taken"])


def book(scan, item):
    """[(copper each, units)] cheapest first."""
    return market.levels(scan["items"].get(item, []))


def demand(a, b, item, fills):
    """Units of `item` bought between scans a and b, by the count `fills` names."""
    gap = b["taken"] - a["taken"]
    still = Counter((n, bo) for n, bo, _ in b["items"].get(item, []) if n > 0 and bo > 0)
    stayed, left, lapsed = [], [], 0
    for n, bo, band in a["items"].get(item, []):
        if n <= 0 or bo <= 0:
            continue
        if still[(n, bo)] > 0:
            still[(n, bo)] -= 1
            stayed.append(bo / n)
        elif a["bands"].get(band - 1, 0) > gap:
            left.append((bo / n, n))
        else:
            lapsed += n
    if fills == "high":
        return sum(n for _, n in left) + lapsed
    cap = min(stayed) if stayed else float("inf")
    reposts = Counter(n for (n, bo), c in still.items() for _ in range(c))
    sold = 0
    for each, n in sorted(left):
        if reposts[n] > 0:
            reposts[n] -= 1
        elif each <= cap + 0.5:
            sold += n
    return sold


def new_at_or_under(a, b, item, each):
    """Units listed at b at or under `each` that were not at a: others' listings made between."""
    was = Counter((n, bo) for n, bo, _ in a["items"].get(item, []) if n > 0 and bo > 0)
    units = 0
    for n, bo, _ in b["items"].get(item, []):
        if n <= 0 or bo <= 0:
            continue
        if was[(n, bo)] > 0:
            was[(n, bo)] -= 1
        elif bo / n <= each:
            units += n
    return units


class Fund:
    """The paper fund as of `upto`, its acts replayed against the scans with sales counted
    by `fills`: gold, bags, lots on the house, and the trade record as the game writes it."""

    def __init__(self, paper, upto=None, fills="low"):
        """Replayed through every scan to `upto`; with none, at no scan yet, for `step`
        (tools/backtest.py)."""
        self.fills = fills
        self.gold, self.bags, self.lots, self.events, self.notes = paper.get("start", START), Counter(), {}, [], []
        self.bought_at = defaultdict(Counter)  # scan taken -> item -> units the fund took from it
        self.pending, self.todo, self.newest = [], sorted(paper["acts"], key=lambda t: t["at"]), None
        if upto is None:
            return
        for s in horde():
            if s["taken"] <= upto:
                self.step(s)
        self.finish(upto)

    def step(self, s):
        """Scan s is taken: the acts made before it, against the scan before; the lots it
        outlived; the sales since the scan before; the acts that waited for a scan."""
        prev = self.newest
        while self.todo and self.todo[0]["at"] < s["taken"]:
            act = self.todo.pop(0)
            if act.get("window"):
                self.pending.append(act)
            elif prev:
                self.act(act, prev)
        self.expire(s["taken"])
        if prev:
            self.settle(prev, s)
        for act in [a for a in self.pending if a["at"] <= s["taken"] <= a["window"]]:
            self.pending.remove(act)
            self.act(act, s)
        for act in [a for a in self.pending if a["window"] < s["taken"]]:
            self.pending.remove(act)
            self.notes.append((act["window"], f"{describe(act)}: no scan from {when(act['at'])} to "
                                              f"{when(act['window'])}, so no book to act on: lapsed"))
        self.newest = s

    def finish(self, upto):
        """The acts made after the newest scan, against it, and the lots ended by `upto`."""
        for act in self.todo:
            if act.get("window"):
                self.pending.append(act)
            elif self.newest:
                self.act(act, self.newest)
        self.todo = []
        self.expire(upto)

    def record(self, ev, at, **fields):
        self.events.append(dict(fields, ev=ev, at=at))

    def act(self, t, scan):
        """Do act t against `scan`'s book; a refusal is noted, never raised."""
        ok, why = self.attempt(t, scan)
        if not ok:
            self.notes.append((max(t["at"], scan["taken"]), f"{describe(t)}: not done: {why}"))

    def attempt(self, t, scan):
        at = max(t["at"], scan["taken"])
        if t["ev"] in ("plan", "revise", "close"):
            self.record(t["ev"], t["at"], **{k: v for k, v in t.items() if k not in ("ev", "at")})
            return True, None
        item = t.get("id")
        if t["ev"] == "buy":
            fits = ledger_lib().Fits(lua_list(self.events), item, t["units"], t["limit"])
            fits, why = fits if isinstance(fits, tuple) else (fits, None)
            if not fits:
                return False, why
            got, total = 0, 0
            for each, n in self.book(scan, item):
                take = min(n, t["units"] - got)
                got, total = got + take, total + take * each
                if got >= t["units"]:
                    break
            if got < t["units"]:
                return False, f"only {got} listed at the scan of {when(scan['taken'])}"
            if total / got > t["limit"]:
                return False, f"{got} cost {m(total)} ({m(total / got)} each) at the scan of {when(scan['taken'])}, over the limit of {m(t['limit'])} each"
            if total > self.gold:
                return False, f"costs {m(total)} and the fund has {m(self.gold)}"
            self.gold -= total
            self.bags[item] += got
            self.bought_at[scan["taken"]][item] += got
            self.record("bought", at, id=item, units=got, total=total, house=game.house(), commodity=True)
            return True, None
        if t["ev"] == "post":
            if self.bags[item] < t["units"]:
                return False, f"the fund holds {self.bags[item]}"
            under = [(each, n) for each, n in self.book(scan, item) if each < t["each"]]
            if under:
                return False, f"someone lists {under[0][1]} at {m(under[0][0])} each, under {m(t['each'])} (the scan of {when(scan['taken'])})"
            dep = deposit(item, t["units"], t["length"])
            if dep is None:
                return False, "its deposit is unknown: no source says its vendor price (tools/items.py)"
            if dep > self.gold:
                return False, f"its deposit is {m(dep)} and the fund has {m(self.gold)}"
            self.gold -= dep
            self.bags[item] -= t["units"]
            self.lots[t["auction"]] = {"id": item, "units": t["units"], "left": t["units"], "each": t["each"],
                                      "deposit": dep, "ends": at + HOURS[t["length"]] * 3600, "from": scan["taken"]}
            self.record("posted", at, id=item, units=t["units"], each=t["each"], length=t["length"], deposit=dep,
                        auction=t["auction"], name=name(item), house=game.house())
            return True, None
        if t["ev"] == "cancel":
            lot = self.lots.pop(t["auction"], None)
            if not lot:
                return False, "no such lot on the house"
            self.bags[lot["id"]] += lot["left"]
            self.record("cancelled", at, auction=t["auction"], units=lot["left"])
            return True, None
        return False, "unknown act"

    def book(self, scan, item):
        """The scan's book of `item` less what the fund bought from it, cheapest first."""
        taken, out = self.bought_at[scan["taken"]][item], []
        for each, n in book(scan, item):
            gone = min(n, taken)
            taken -= gone
            if n > gone:
                out.append((each, n - gone))
        return out

    def expire(self, upto):
        for auction, lot in list(self.lots.items()):
            if lot["ends"] <= upto:
                del self.lots[auction]
                self.bags[lot["id"]] += lot["left"]
                self.record("expired", lot["ends"], auction=auction, units=lot["left"])

    def settle(self, a, b):
        """The lots on the house through scans a and b sell what the buyers between reached."""
        by_item = defaultdict(list)
        for auction, lot in self.lots.items():
            if lot["from"] <= a["taken"] and b["taken"] <= lot["ends"]:
                by_item[lot["id"]].append((lot["each"], auction, lot))
        for item, lots in by_item.items():
            wanted = demand(a, b, item, self.fills)
            taken = self.bought_at[a["taken"]][item]
            if self.fills == "low":
                # units the fund bought from scan a that left the house were bought by someone
                # in the real market; whether that buyer would have paid the fund's price
                # instead is not in the scans
                wanted = max(0, wanted - taken)
            ours = 0
            for each, auction, lot in sorted(lots, key=lambda x: x[0]):
                if self.fills == "low":
                    ahead = sum(n for e, n in book(a, item) if e <= each) - taken + new_at_or_under(a, b, item, each)
                else:
                    ahead = sum(n for e, n in book(a, item) if e < each) - taken
                sold = min(lot["left"], max(0, wanted - max(ahead, 0) - ours))
                ours += lot["left"]
                if not sold:
                    continue
                lot["left"] -= sold
                money = int(sold * each * (1 - CUT)) + lot["deposit"] * sold // lot["units"]
                self.gold += money
                self.record("sold", b["taken"], auction=auction, id=item, units=sold, total=sold * each)
                self.record("collected", b["taken"], kind="seller", name=name(item),
                            count=sold, money=money)
            for each, auction, lot in lots:
                if lot["left"] == 0:
                    del self.lots[auction]

    def value(self):
        """Gold plus what is held and listed, each at the newest scan's floor less the cut."""
        worth = self.gold
        for item in set(self.bags) | {lot["id"] for lot in self.lots.values()}:
            units = self.bags[item] + sum(lot["left"] for lot in self.lots.values() if lot["id"] == item)
            lv = book(self.newest, item) if self.newest else []
            worth += int(units * (lv[0][0] if lv else 0) * (1 - CUT))
        return worth


def when(t):
    return time.strftime("%m-%d %H:%M", time.localtime(t))


def describe(t):
    if t["ev"] == "buy":
        return f"buy {t['units']} of {t['id']} at most {m(t['limit'])} each"
    if t["ev"] == "post":
        return f"post {t['units']} of {t['id']} at {m(t['each'])} each, length {t['length']}"
    if t["ev"] == "cancel":
        return f"cancel {t['auction']}"
    return t["ev"]


def ledger_lib():
    return market.ledger_lua()[1]


def lua_list(events):
    lua = market.ledger_lua()[0]
    return lua.table_from([lua.table_from(e) for e in sorted(events, key=lambda e: e["at"])])


def record(of, fills="low"):
    """The paper fund's trade record and gold as of now: what market.py's visit and
    journal.py's `sold` read in a replay."""
    fund = Fund(load(of), market.now(), fills)
    return sorted(fund.events, key=lambda e: e["at"]), fund.gold


def ledger(of):
    fund = Fund(load(of), market.now())
    newest = fund.newest["taken"] if fund.newest else None
    text = market.ledger_text(sorted(fund.events, key=lambda e: e["at"]), fund.gold, newest, CUT)
    for at, note in sorted(fund.notes):
        text += f"\n{when(at)} {note}"
    for t in fund.pending:
        text += f"\nwaiting: {describe(t)}, at the first scan from {when(t['at'])} to {when(t['window'])}"
    return text


def moment(text):
    """'MM-DD HH:MM' in the replay's year, as seconds."""
    year = time.localtime(market.now()).tm_year
    return int(time.mktime(time.strptime(f"{year}-{text}", "%Y-%m-%d %H:%M")))


def main(argv):
    ap = argparse.ArgumentParser()
    ap.add_argument("cmd")
    ap.add_argument("args", nargs="*")
    ap.add_argument("--of", default=os.environ.get("WOW_COMPANION_SLOT"))
    for k in ("id", "units", "limit", "target", "give-up"):
        ap.add_argument("--" + k, type=int)
    ap.add_argument("--hours", type=float)
    for k in ("expect", "why", "tests", "at", "until"):
        ap.add_argument("--" + k)
    ap.add_argument("--fills", choices=("low", "high"), default="low")
    a = ap.parse_args(argv)
    if not a.of:
        sys.exit("--of: the replay's conversation")
    if not market.AS_OF and a.cmd not in ("ledger", "value"):
        sys.exit("a paper fund trades only inside a replay (WC_MARKET_AS_OF)")
    now = market.now()
    paper = load(a.of)
    acts = paper["acts"]
    if a.cmd == "ledger":
        print(ledger(a.of))
        return
    if a.cmd == "value":
        fund = Fund(paper, now, a.fills)
        print(f"{m(fund.value())} by the {a.fills} count: {m(fund.gold)} in gold and {m(fund.value() - fund.gold)} "
              f"held or listed, at the floor less the cut; started at {m(paper.get('start', START))}")
        return
    if a.cmd == "look":
        newest = horde()[-1]
        lv = book(newest, int(a.args[0]))
        print(f"LOOK {game.house()} {when(newest['taken'])} {a.args[0]} ({name(int(a.args[0]))}): "
              f"{sum(n for _, n in lv)} listed, each, cheapest first: " + ", ".join(f"{m(e)} x{n}" for e, n in lv[:20]))
        return
    t = {"at": now}
    if a.cmd == "plan":
        missing = [k for k in ("id", "units", "limit", "target", "give_up", "hours", "expect", "why") if getattr(a, k) is None]
        if missing:
            sys.exit("Not planned: it needs " + ", ".join(missing))
        if ledger_lib().Open(lua_list(Fund(paper, now).events), a.id):
            sys.exit(f"Not planned: a position holds {a.id} open; revise or close it")
        pos = ledger_lib().Next(lua_list(Fund(paper, now).events))
        t.update(ev="plan", pos=pos, id=a.id, units=a.units, limit=a.limit, target=a.target, giveUp=a.give_up,
                 sellBy=int(now + a.hours * 3600), expect=a.expect, why=a.why, **({"tests": a.tests} if a.tests else {}))
    elif a.cmd == "revise":
        if not a.why:
            sys.exit("Not revised: say why (--why)")
        t.update(ev="revise", pos=int(a.args[0]), why=a.why)
        for k, field in (("units", "units"), ("limit", "limit"), ("target", "target"), ("give_up", "giveUp"),
                         ("expect", "expect"), ("tests", "tests")):
            if getattr(a, k) is not None:
                t[field] = getattr(a, k)
        if a.hours is not None:
            t["sellBy"] = int(now + a.hours * 3600)
    elif a.cmd == "close":
        t.update(ev="close", pos=int(a.args[0]), why=a.why or "")
    elif a.cmd == "buy":
        t.update(ev="buy", id=int(a.args[0]), units=int(a.args[1]), limit=int(a.args[2]))
    elif a.cmd == "post":
        if int(a.args[3]) not in HOURS:
            sys.exit("LENGTH is 1 (2 h), 2 (8 h) or 3 (24 h)")
        t.update(ev="post", id=int(a.args[0]), units=int(a.args[1]), each=int(a.args[2]), length=int(a.args[3]),
                 auction=1 + max([x.get("auction", 0) for x in acts] + [0]))
    elif a.cmd == "cancel":
        t.update(ev="cancel", auction=int(a.args[0]))
    else:
        print(__doc__)
        return
    if a.at:
        t["at"] = moment(a.at)
        t["window"] = moment(a.until) if a.until else t["at"] + 2 * 3600
        if t["window"] < t["at"] or t["at"] < now:
            sys.exit("--at is a moment from now on, --until after it")
        acts.append(t)
        save(a.of, paper)
        print(f"waiting: {describe(t)}, at the first scan from {when(t['at'])} to {when(t['window'])}")
        return
    before = Fund(paper, now)
    notes = len(before.notes)
    after = Fund(dict(paper, acts=acts + [t]), now)
    if len(after.notes) > notes:
        sys.exit(after.notes[-1][1])
    acts.append(t)
    save(a.of, paper)
    print(ledger(a.of))


if __name__ == "__main__":
    main(sys.argv[1:])
