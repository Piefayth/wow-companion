"""A trading rule run over the archived scans by the paper fund's own rules (tools/paper.py):
its buys, posts and cancels checked and done as the game and the paper fund do them, its
lots' sales settled by the scans after, by both of paper.py's counts:

    python -I tools/backtest.py RULE.py [--from "MM-DD HH:MM"] [--to "MM-DD HH:MM"] [--gold G]

RULE.py is your own code. It defines `act(at)`, called once at each Horde scan, oldest
first, after the scan has settled what sold since the one before:
  at.scan       the scan just taken (market.py's form: taken, bands, items, versions)
  at.before     every scan before it, oldest first; nothing after it is reachable, and
                market.py's functions on scans (levels, buyers, rows_of...) work on them
  at.gold       the fund's copper; at.bags {item: units held}; at.lots {auction: lot}
                (id, units, left, each, deposit, ends); at.events the trade record so far
  at.plan(id, units, limit, target, give_up, hours, expect, why)  a position's plan
  at.buy(id, units, limit)       the cheapest `units`, all or nothing, if they average
                                 `limit` copper each or less and fit an open plan
  at.post(id, units, each, length)   length 1, 2 or 3 (2, 8 or 24 h); refused when
                                 anyone lists under `each`; returns the auction number
  at.revise(pos, why, **fields), at.close(pos, why), at.cancel(auction)
Each is done against at.scan's book at once; a refusal returns its reason as a string
(`at.refused` lists them all), never raises.

The rule runs twice, once on each count (its own choices may differ as the fund's gold
does). Printed: the fund's value at the end by each, at the last scan's floor less the cut,
and its acts and refusals counted. `run(act, start, end, gold)` returns the two funds for
your own code ({"low": paper.Fund, "high": paper.Fund}; each fund's `acts` is what the rule
did, in paper.py's form: a paper fund given them is the same fund).

The low count is the one the fund lives by; the truth is between the two. The scans see
departures, not buyers: the counts, and what neither models, are paper.py's docstring.

The developers' tool: the agents are never pointed at it.
"""
import argparse
import importlib.util
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import market  # noqa: E402
import paper  # noqa: E402


class At:
    def __init__(self, fund, scan, before):
        self.fund, self.scan, self.before, self.refused = fund, scan, before, []

    @property
    def gold(self):
        return self.fund.gold

    @property
    def bags(self):
        return dict(self.fund.bags)

    @property
    def lots(self):
        return {k: dict(v) for k, v in self.fund.lots.items()}

    @property
    def events(self):
        return list(self.fund.events)

    def _do(self, t):
        t["at"] = self.scan["taken"]
        self.fund.acts.append(t)
        ok, why = self.fund.attempt(t, self.scan)
        if not ok:
            self.refused.append((paper.describe(t), why))
            return why
        return None

    def plan(self, id, units, limit, target, give_up, hours, expect, why, tests=None):
        if paper.ledger_lib().Open(paper.lua_list(self.fund.events), id):
            return f"a position holds {id} open; revise or close it"
        pos = paper.ledger_lib().Next(paper.lua_list(self.fund.events))
        return self._do(dict(ev="plan", pos=pos, id=id, units=units, limit=limit, target=target, giveUp=give_up,
                             sellBy=int(self.scan["taken"] + hours * 3600), expect=expect, why=why,
                             **({"tests": tests} if tests else {})))

    def revise(self, pos, why, **fields):
        names = {"give_up": "giveUp"}
        t = dict(ev="revise", pos=pos, why=why)
        for k, v in fields.items():
            if k == "hours":
                t["sellBy"] = int(self.scan["taken"] + v * 3600)
            else:
                t[names.get(k, k)] = v
        return self._do(t)

    def close(self, pos, why):
        return self._do(dict(ev="close", pos=pos, why=why))

    def buy(self, id, units, limit):
        return self._do(dict(ev="buy", id=id, units=units, limit=limit))

    def post(self, id, units, each, length):
        if length not in paper.HOURS:
            return "length is 1 (2 h), 2 (8 h) or 3 (24 h)"
        auction = 1 + max([e.get("auction", 0) for e in self.fund.events] + [0])
        why = self._do(dict(ev="post", id=id, units=units, each=each, length=length, auction=auction))
        return why if why else auction

    def cancel(self, auction):
        return self._do(dict(ev="cancel", auction=auction))


def run(act, start=None, end=None, gold=paper.START):
    """{"low": fund, "high": fund}: `act` run at every Horde scan from `start` to `end`
    (seconds; None for the archive's ends), each fund settled by its count."""
    scans = [s for s in paper.horde() if (start is None or s["taken"] >= start) and (end is None or s["taken"] <= end)]
    out = {}
    for fills in ("low", "high"):
        fund = paper.Fund({"start": gold, "acts": []}, None, fills)
        fund.refused, fund.acts, fund.scans = [], [], len(scans)
        for k, s in enumerate(scans):
            fund.step(s)
            at = At(fund, s, scans[:k])
            act(at)
            fund.refused += at.refused
        if scans:
            fund.finish(scans[-1]["taken"])
        out[fills] = fund
    return out


def main(argv):
    ap = argparse.ArgumentParser()
    ap.add_argument("rule")
    ap.add_argument("--from", dest="start")
    ap.add_argument("--to", dest="end")
    ap.add_argument("--gold", type=float, default=paper.START / 1e4)
    a = ap.parse_args(argv)
    spec = importlib.util.spec_from_file_location("rule", a.rule)
    rule = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(rule)
    funds = run(rule.act, a.start and paper.moment(a.start), a.end and paper.moment(a.end), int(a.gold * 1e4))
    for fills, fund in funds.items():
        kinds = {}
        for e in fund.events:
            kinds[e["ev"]] = kinds.get(e["ev"], 0) + 1
        print(f"{fills} count: {market.gold_text(a.gold * 1e4)} -> {market.gold_text(fund.value())} "
              f"({market.gold_text(fund.gold)} gold, {market.gold_text(fund.value() - fund.gold)} held or listed at the "
              f"last floor less the cut); " + ", ".join(f"{n} {k}" for k, n in sorted(kinds.items())) +
              f"; {len(fund.refused)} refused")
        for what, why in fund.refused[:5]:
            print(f"   refused: {what}: {why}")
    if funds["low"].newest:
        print(f"over {funds['low'].scans} scans to {paper.when(funds['low'].newest['taken'])}")


if __name__ == "__main__":
    main(sys.argv[1:])
