"""A research journal (player/journal-<of>.json): a conversation's own (its key: l2, main...), or
one every conversation shares (`--of money`: what has been learned about making gold). Its
beliefs, each as rival explanations with their probabilities and the evidence for them; the
questions being worked on; and predictions, which this tool scores against the scans and the
trade record. Agents write beliefs, questions and predictions; only `resolve` writes an
outcome. Every change is one entry, kept with when and why: the file is never rewritten whole
by hand.

    python -I tools/guard.py tools/journal.py show [--of <journal>]           the journal as it stands, its due predictions
                                                               scored in memory, each belief with its newest four
                                                               pieces of evidence (--of: by default the
                                                               conversation the agent runs as)
    python -I tools/guard.py tools/journal.py evidence B3                     a belief's every piece of evidence and change
    python -I tools/guard.py tools/journal.py belief "<about>" --alt "<explanation>=0.6" --alt "...=0.4"
                                      [--evidence "<where it shows>"] [--why "..."]
    python -I tools/guard.py tools/journal.py belief B3 [--alt ...] [--evidence ...] --why "<what changed it>"
    python -I tools/guard.py tools/journal.py retire B3 --why "..."
    python -I tools/guard.py tools/journal.py question "<question>" [--belief B3]
    python -I tools/guard.py tools/journal.py close Q2 --answer "<the answer and its evidence>"
    python -I tools/guard.py tools/journal.py defer Q2 --reason "<what it waits on>" [--hours N]
    python -I tools/guard.py tools/journal.py predict B3 --claim "<claim>" --p 0.7 --hours 24 [--why "..."]
    python -I tools/guard.py tools/journal.py withdraw P4 --why "..."          a prediction made in error, before it is due
                                                               (kept, shown as withdrawn, never scored)
    python -I tools/guard.py tools/journal.py resolve                         save scores due and show the journal
    python -I tools/guard.py tools/journal.py brief "<text>"                  what the last thinking left for next time

A belief keeps several explanations with their probabilities (summing to 1), not one
conclusion. A claim is one line the scans or the record settle, with no judgement:
    floor <item> <op> <money>         the cheapest unit each, at the first scan at or after `by`
    listed <item> <op> <units>        units listed then
    minfloor / maxfloor <item> <op> <money>    the lowest / highest floor of the scans between
                                      the prediction and `by`
    buyers <item> <op> <units a day>  units leaving at the floor, a day, over the scan pairs
                                      between the prediction and `by` (market.py's buyers)
    sold <item> <op> <units>          our own sales of it between the prediction and `by` (every
                                      character's trade record; in a replay, only a record given)
<item> is an id or a name in quotes; <op> is one of < <= > >= ==; <money> is coins, each named
as every tool says them (3s10c, 1g5s, 75c: game.money), never a bare number. A prediction is scored
by the Brier score of its probability against what happened (0 is perfect), shown beside the
score of always giving the share that happened.
"""
import argparse
from contextlib import contextmanager
import hashlib
import tempfile
import json
import os
import re
import sys
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import game  # noqa: E402
import itemdb  # noqa: E402
import saves  # noqa: E402
import scan_math  # noqa: E402
import scans  # noqa: E402

OPS = {"<": lambda a, b: a < b, "<=": lambda a, b: a <= b, ">": lambda a, b: a > b,
       ">=": lambda a, b: a >= b, "==": lambda a, b: a == b}
CLAIM = re.compile(r'^(floor|listed|minfloor|maxfloor|buyers|sold)\s+("[^"]+"|\d+)\s*(<=|>=|==|<|>)\s*(\S+)$')
MONEY_KINDS = ("floor", "minfloor", "maxfloor")


def claim_of(claim):
    """(kind, item word, op, the number it is held to: copper for a floor) of a claim, or None
    when it is not one: a floor's must be money words, a count's a number."""
    m = CLAIM.match(claim.strip())
    if not m:
        return None
    kind, item, op, word = m.groups()
    if kind in MONEY_KINDS:
        number = game.copper(word)
    else:
        number = float(word) if re.fullmatch(r"\d+(?:\.\d+)?", word) else None
    return None if number is None else (kind, item, op, number)


def said(kind, value):
    """A settled value as the claim's own words: a floor in coins, a count as it is."""
    return game.money(value) if kind in MONEY_KINDS else value


def path(of):
    return os.path.join(game.DATA, f"journal-{of}.json")


def load(of):
    try:
        return json.load(open(path(of), encoding="utf-8"))
    except FileNotFoundError:
        return {"beliefs": {}, "questions": {}, "predictions": {}, "brief": None, "next": {"B": 1, "Q": 1, "P": 1}}


@contextmanager
def locked(of):
    # Lock the canonical destination, independent of inode replacements.
    key = os.path.normcase(os.path.realpath(path(of)))
    name = "wc-journal-" + hashlib.sha256(os.fsencode(key)).hexdigest()
    with open(os.path.join(tempfile.gettempdir(), name), "a+b") as handle:
        if os.name == "nt":
            import msvcrt
            handle.seek(0)
            msvcrt.locking(handle.fileno(), msvcrt.LK_LOCK, 1)
        else:
            import fcntl
            fcntl.flock(handle, fcntl.LOCK_EX)
        yield


def save(of, j):
    target = path(of)
    tmp = tempfile.NamedTemporaryFile(mode="w", encoding="utf-8", dir=os.path.dirname(target), delete=False)
    try:
        with tmp:
            json.dump(j, tmp, indent=1, ensure_ascii=False)
        os.replace(tmp.name, target)
    finally:
        if os.path.exists(tmp.name):
            os.unlink(tmp.name)


def new_id(j, kind):
    n = j["next"][kind]
    j["next"][kind] = n + 1
    return f"{kind}{n}"


def alternatives(alts):
    out = []
    for a in alts:
        text, _, p = a.rpartition("=")
        try:
            out.append({"text": text.strip(), "p": float(p)})
        except ValueError:
            sys.exit(f"--alt takes '<explanation>=<probability>': {a!r}")
    if out and abs(sum(a["p"] for a in out) - 1) > 0.02:
        sys.exit(f"the explanations' probabilities sum to {sum(a['p'] for a in out):.2f}, not 1")
    return out


def item_id(word):
    word = word.strip('"')
    if word.isdigit():
        return int(word)
    hits = itemdb.named(word)
    if not hits:
        sys.exit(f"no item named {word!r}")
    return hits[0]


def hours_or_time(h):
    return int(scans.now() + float(h) * 3600)


# Scoring ---------------------------------------------------------------------

def home_scans():
    return sorted((s for s in scans.scans().values() if s["house"] == game.house()), key=lambda s: s["taken"])


def settle(claim, made, by, scan_list, record):
    """(value, whether a scan or the record can settle it yet)."""
    kind, item, op, number = claim_of(claim)
    item = item_id(item)
    after = [s for s in scan_list if s["taken"] >= by]
    if not after:
        return None, False
    window = [s for s in scan_list if made < s["taken"] <= after[0]["taken"]]
    if kind in ("floor", "listed"):
        lv = scan_math.levels(after[0]["items"].get(item, []))
        value = (lv[0][0] if lv else None) if kind == "floor" else sum(n for _, n in lv)
    elif kind in ("minfloor", "maxfloor"):
        floors = [scan_math.levels(s["items"].get(item, []))[0][0] for s in window if scan_math.levels(s["items"].get(item, []))]
        value = (min if kind == "minfloor" else max)(floors) if floors else None
    elif kind == "buyers":
        pairs = [(a, b) for a, b in zip(window, window[1:]) if 600 < b["taken"] - a["taken"] <= scan_math.PAIR_MAX]
        hours = sum(b["taken"] - a["taken"] for a, b in pairs) / 3600
        value = sum(scan_math.buyers(a, b, item) or 0 for a, b in pairs) / hours * 24 if hours else None
    else:
        # seen as sold on the house, or paid by invoice, whichever is more:
        # a commodity auction bought in several purchases shows as sold only once
        seen = sum(t.get("units", 0) for t in record if t.get("ev") == "sold" and t.get("id") == item
                   and made < t.get("at", 0) <= by)
        names = {t.get("name") for t in record if t.get("ev") == "posted" and t.get("id") == item and t.get("name")}
        paid = sum(t.get("count", 0) for t in record if t.get("ev") == "collected" and t.get("kind") == "seller"
                   and t.get("name") in names and made < t.get("at", 0) <= by)
        value = max(seen, paid)
    return value, True


def score(j, record=None):
    """Scores every prediction due; `sold` against `record` (the trade record's events), by default
    every character's in the Market save, and none in a replay (WC_MARKET_AS_OF): the save is not of
    that moment."""
    due = [(k, p) for k, p in j["predictions"].items()
           if p.get("outcome") is None and not p.get("void") and not p.get("withdrawn") and p["by"] <= scans.now()]
    if not due:
        print("nothing due")
        return
    scan_list = home_scans()
    if record is None and not scans.AS_OF:
        record = saves.records(saves.saved("WowCompanion_Market"))
    for key, p in due:
        if record is None and claim_of(p["claim"])[0] == "sold":
            print(f"{key}: no trade record of this moment to settle it by")
            continue
        value, ready = settle(p["claim"], p["made"], p["by"], scan_list, record)
        if not ready:
            print(f"{key}: waiting for a scan after {time.strftime('%m-%d %H:%M', time.localtime(p['by']))}")
            continue
        kind, _, op, number = claim_of(p["claim"])
        if value is None:
            # nothing to measure (not listed then, no scan pairs in the window): no score
            p.update(void="the scans give no value for it", resolved=scans.now())
            print(f"{key} {p['claim']}: no value in the scans: void, not scored")
            continue
        happened = OPS[op](value, number)
        p.update(outcome=happened, value=round(value, 1), resolved=scans.now(),
                 brier=round((p["p"] - (1 if happened else 0)) ** 2, 4))
        print(f"{key} {p['claim']}: {said(kind, value)} -> {'true' if happened else 'false'} (said {p['p']:.0%}; Brier {p['brier']})")
    return True


def resolve(of, record=None):
    with locked(of):
        j = load(of)
        if score(j, record):
            save(of, j)
    display(of, j)


# Reading -----------------------------------------------------------------------

def calibration(j):
    done = [p for p in j["predictions"].values() if p.get("outcome") is not None]
    if not done:
        return ["Predictions scored: none yet."]
    lines = []
    authors = sorted({p.get("author") for p in done}, key=str)
    for author in authors:
        mine = [p for p in done if p.get("author") == author]
        by = (f" by the {author}" if author else " before their makers were recorded") if len(authors) > 1 else ""
        rate = sum(p["outcome"] for p in mine) / len(mine)
        lines.append(f"Predictions scored{by}: {len(mine)}, mean Brier {sum(p['brier'] for p in mine) / len(mine):.3f} "
                     f"(0 perfect); {rate:.0%} happened, and always saying {rate:.0%} scores "
                     f"{rate * (1 - rate):.3f}; by the probability given:")
        for lo, hi in ((0, 0.2), (0.2, 0.4), (0.4, 0.6), (0.6, 0.8), (0.8, 1.01)):
            band = [p for p in mine if lo <= p["p"] < hi]
            if band:
                lines.append(f"  {lo:.0%}-{min(hi, 1):.0%}: {len(band)} said, {sum(p['outcome'] for p in band)} happened")
    return lines


def show(of, record=None):
    j = load(of)
    score(j, record)
    display(of, j)


def display(of, j):
    when = lambda t: time.strftime("%m-%d %H:%M", time.localtime(t))
    if scans.AS_OF:
        print(f"A replay as of {when(scans.AS_OF)}: the scans up to then.")
    out = [f"Journal ({of})"]
    if j.get("brief"):
        out.append(f"Brief from {when(j['brief']['at'])}: {j['brief']['text']}")
    out.append("Beliefs:")
    for k, b in j["beliefs"].items():
        if b.get("retired"):
            continue
        tested = [p for p in j["predictions"].values() if p["belief"] == k]
        scored = [p for p in tested if p.get("outcome") is not None]
        out.append(f"  {k} {b['about']} (since {when(b['at'])}; {len(tested)} predictions, {len(scored)} scored, "
                   f"{sum(p['outcome'] for p in scored)} came true)")
        for a in b["alternatives"]:
            out.append(f"     {a['p']:.0%} {a['text']}")
        # the newest four: one alone scored worse in a replay (2026-11-30, Brier 0.250 vs 0.203)
        for e in b["evidence"][-4:]:
            out.append(f"     evidence: {e}")
        if len(b["evidence"]) > 4:
            out.append(f"     ({len(b['evidence']) - 4} older: journal_query evidence, subject {k})")
        if b["history"]:
            h = b["history"][-1]
            out.append(f"     last changed {when(h['at'])}: {h['why']}")
    out.append("Open questions:")
    for k, q in j["questions"].items():
        if q["status"] == "open":
            out.append(f"  {k} {q['text']}{' (' + q['belief'] + ')' if q.get('belief') else ''}, open since {when(q['at'])}")
        elif q["status"] == "deferred":
            out.append(f"  {k} {q['text']}: deferred, {q['reason']}"
                       + (f" (until {when(q['until'])})" if q.get("until") else ""))
    out.append("Predictions open:")
    for k, p in j["predictions"].items():
        if p.get("withdrawn"):
            continue
        if p.get("outcome") is None and not p.get("void"):
            out.append(f"  {k} ({p['belief']}) {p['claim']} by {when(p['by'])}: {p['p']:.0%}")
        elif p.get("void"):
            out.append(f"  {k} ({p['belief']}) {p['claim']}: void, {p['void']}")
    out.append("Recently scored:")
    done = sorted((p for p in j["predictions"].items() if p[1].get("outcome") is not None), key=lambda kp: kp[1]["resolved"])
    for k, p in done[-6:]:
        out.append(f"  {k} ({p['belief']}) {p['claim']}: was {said(claim_of(p['claim'])[0], p['value'])}, "
                   f"{'true' if p['outcome'] else 'false'} "
                   f"at {p['p']:.0%} (Brier {p['brier']})")
    out += calibration(j)
    print("\n".join(out))


def evidence(of, key):
    j = load(of)
    b = j["beliefs"].get(key)
    if not b:
        sys.exit(f"no belief {key}")
    when = lambda t: time.strftime("%m-%d %H:%M", time.localtime(t))
    out = [f"{key} {b['about']} (since {when(b['at'])})"]
    out += [f"  evidence {n}: {e}" for n, e in enumerate(b["evidence"], 1)]
    for h in b["history"]:
        was = "; ".join(f"{a['p']:.0%} {a['text'][:60]}" for a in h.get("from", []))
        out.append(f"  changed {when(h['at'])}: {h['why']}" + (f" (was {was})" if was else ""))
    print("\n".join(out))


# Writing -----------------------------------------------------------------------

def main(argv):
    if not argv or argv[0] in ("-h", "--help"):
        return print(__doc__)
    ap = argparse.ArgumentParser(add_help=False)
    ap.add_argument("cmd")
    ap.add_argument("subject", nargs="?")
    # the conversation the agent runs as (the companion sets it for every agent)
    ap.add_argument("--of", default=os.environ.get("WOW_COMPANION_SLOT"))
    ap.add_argument("--alt", action="append", default=[])
    ap.add_argument("--evidence", action="append", default=[])
    ap.add_argument("--why")
    ap.add_argument("--belief")
    ap.add_argument("--answer")
    ap.add_argument("--reason")
    ap.add_argument("--hours", type=float)
    ap.add_argument("--claim")
    ap.add_argument("--p", type=float)
    a = ap.parse_args(argv)
    if not a.of:
        sys.exit("whose journal? name the conversation (--of l1, main, ...), or run it in one")
    if a.cmd == "show":
        return show(a.of)
    if a.cmd == "resolve":
        return resolve(a.of)
    if a.cmd == "evidence":
        return evidence(a.of, a.subject)
    with locked(a.of):
        update(a)


def update(a):
    now = scans.now()
    j = load(a.of)
    if a.cmd == "belief" and a.subject in j["beliefs"]:
        b = j["beliefs"][a.subject]
        if not a.why:
            sys.exit("a change to a belief says why (--why)")
        change = {"at": now, "why": a.why}
        if a.alt:
            change["from"] = b["alternatives"]
            b["alternatives"] = alternatives(a.alt)
        b["evidence"] += a.evidence
        b["history"].append(change)
        print(f"{a.subject} changed")
    elif a.cmd == "belief":
        if not a.subject or not a.alt:
            sys.exit('a new belief: belief "<about>" --alt "<explanation>=p" --alt ...')
        key = new_id(j, "B")
        j["beliefs"][key] = {"about": a.subject, "alternatives": alternatives(a.alt), "evidence": a.evidence,
                             "at": now, "history": [], "why": a.why}
        print(key)
    elif a.cmd == "retire":
        if a.subject not in j["beliefs"] or not a.why:
            sys.exit("retire B<n> --why '...'")
        j["beliefs"][a.subject]["retired"] = {"at": now, "why": a.why}
        print(f"{a.subject} retired")
    elif a.cmd == "question":
        key = new_id(j, "Q")
        j["questions"][key] = {"text": a.subject, "belief": a.belief, "status": "open", "at": now}
        print(key)
    elif a.cmd in ("close", "defer"):
        q = j["questions"].get(a.subject)
        if not q:
            sys.exit(f"no question {a.subject}")
        if a.cmd == "close":
            if not a.answer:
                sys.exit("a question closes with its answer and the evidence for it (--answer)")
            q.update(status="closed", answer=a.answer, closed=now)
        else:
            if not a.reason:
                sys.exit("a deferred question says what it waits on (--reason)")
            q.update(status="deferred", reason=a.reason, until=hours_or_time(a.hours) if a.hours else None)
        print(f"{a.subject} {a.cmd}d")
    elif a.cmd == "predict":
        if a.subject not in j["beliefs"]:
            sys.exit("predict B<n> --claim '...' --p 0.7 --hours 24: a prediction tests a belief")
        if not a.claim or not claim_of(a.claim):
            sys.exit("the claim is one line the scans settle: see the docstring (floor 13760 <= 2s50c, listed 13760 >= 400)")
        if a.p is None or not 0 <= a.p <= 1 or a.hours is None:
            sys.exit("--p (0 to 1) and --hours are needed")
        item_id(claim_of(a.claim)[1])
        key = new_id(j, "P")
        j["predictions"][key] = {"belief": a.subject, "claim": a.claim.strip(), "p": a.p, "made": now,
                                 "by": hours_or_time(a.hours), "why": a.why,
                                 # the request's round and model that made it (src/agent.rs ROUND_ENV)
                                 **({"author": os.environ["WOW_COMPANION_ROUND"]} if os.environ.get("WOW_COMPANION_ROUND") else {})}
        print(key)
    elif a.cmd == "withdraw":
        p = j["predictions"].get(a.subject)
        if not p or not a.why:
            sys.exit("withdraw P<n> --why '...'")
        if p.get("outcome") is not None or p.get("void") or p["by"] <= now:
            sys.exit(f"{a.subject} is due or scored: it stands")
        p["withdrawn"] = {"at": now, "why": a.why}
        print(f"{a.subject} withdrawn")
    elif a.cmd == "brief":
        j["brief"] = {"at": now, "text": a.subject}
        print("brief kept")
    else:
        print(__doc__)
        return
    save(a.of, j)


if __name__ == "__main__":
    main(sys.argv[1:])
