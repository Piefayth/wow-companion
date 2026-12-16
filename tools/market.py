"""The archived auction house scans, read offline (no game needed).

The Market addon's scans are kept for good by the companion in
%LOCALAPPDATA%\\wow-companion\\market\\<seconds>.lua (src/market.rs). Blizzard's hourly
snapshots (tools/auctions.py, where its client is set) are scans here too, ids
`api:<house>@<time>`, for the hours auctions.py keeps them (MED_H). This reads every
scan and compares each house's last two:

  python -I tools/guard.py tools/market.py sales [house] [n]   what left each house between its
                                                last two scans, the top n by money
  python -I tools/guard.py tools/market.py gaps [n]            stackable goods that sold on both
                                                faction houses at different prices
  python -I tools/guard.py tools/market.py dips [house]         stackable goods listed now well under
                                                their 48 h floor, with buyers: what is
                                                listed under the line, its cost, the median
  python -I tools/guard.py tools/market.py board [house] [--stdout]   every item in the newest scan, one row
                                                each (gear: each version), to a file or stdout:
                                                floor now, over 48 h and 7 days, units
                                                listed, buyers a day, gold a day
  python -I tools/guard.py tools/market.py history <id|name> ... [--house H]   one item over the last
                                                30 scans: floor and units listed at
                                                each, the book now, buyers per pair;
                                                gear: every version, then each

Gone is sold or cancelled: a listing missing from the next scan whose
time-left band says it could not have expired in between (the band's fewest
seconds left, the scan's `bands`, beyond the gap). A cancel to repost at
another price counts too, so these are upper bounds. Gaps compare stackable
goods only (an item listed in a stack over one at least once): gear shares an
item id across its random suffixes ("of the Bear"), so a gear gap is two items.
Names are tools/items.py's. A scan and a snapshot of one
house within a minute are counted once (`_once`); a scan's items are read when a tool
first asks for them.
"""
import os
import sys
import time
from contextlib import nullcontext
from functools import cache
from collections import defaultdict

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import auctions  # noqa: E402
import game  # noqa: E402
import itemdb  # noqa: E402
from scan_math import (  # noqa: E402,F401
    CUT,
    DIP,
    MED_H,
    MIN_SEEN,
    RATE,
    buyer_pairs,
    buyer_rate,
    buyers,
    gone,
    goods,
    levels,
    rows_of,
)
from scans import AS_OF, MARKET, Scan, game_scans, now  # noqa: E402


@cache
def scans(since=0, until=AS_OF):
    """Combine observations for research, keeping the latest per house within a minute."""
    found = game_scans(since, until)
    for sid, house, taken, bands, read in auctions.scans(since, until):
        found[sid] = Scan(read, house, taken, bands)
    return research_series(found)


def research_series(found):
    """Thin close observations only after the source observations have been identified."""
    keep, latest = {}, {}
    for sid, scan in sorted(found.items(), key=lambda kv: kv[1]["taken"]):
        house = scan["house"]
        previous = latest.get(house)
        if previous and scan["taken"] - keep[previous]["taken"] <= 60:
            del keep[previous]
        keep[sid] = scan
        latest[house] = sid
    return keep


def demand(house):
    """The last day of Blizzard departures for this faction, as of the market read."""
    hid = auctions.house_of(house)
    return auctions.demand(hid, now=now()) if hid else ({}, 0)


def valuation(rows, stack, cell):
    """Gross copper per unit from purchases, else the ask for the last unit of one stack."""
    if cell and cell["clearing_copper"]:
        return cell["clearing_copper"], "filled"
    if not stack or stack < 1:
        return None, None
    needed, price = stack, None
    for price, units in sorted((b / n, n) for n, b, _ in rows if n > 0 and b > 0):
        stack -= units
        if stack <= 0:
            return price, "stack"
    return (price, f"thin {needed - stack}/{needed}") if price else (None, None)


def last_two():
    by_house = defaultdict(list)
    all_scans = scans()
    for s in all_scans.values():
        by_house[s["house"]].append(s)
    pairs = {}
    for house, lst in by_house.items():
        lst.sort(key=lambda s: s["taken"])
        if len(lst) >= 2:
            pairs[house] = (lst[-2], lst[-1])
    return pairs, all_scans


def sales(house=None, n=12):
    pairs, _ = last_two()
    for h, (a, b) in sorted(pairs.items()):
        if house and h.lower() != house.lower():
            continue
        left = gone(a, b)
        hours = (b["taken"] - a["taken"]) / 3600
        print(f"{h}: scans {hours:.1f} h apart, {len(left)} items gone, "
              f"{sum(u for u, _ in left.values())} units, {game.money(sum(c for _, c in left.values()))}")
        for item, (units, copper) in sorted(left.items(), key=lambda kv: -kv[1][1])[:n]:
            print(f"   {itemdb.name(item) or item}: {units} gone, {game.money(copper)} ({game.money(copper / units)} each)")


def gaps(n=20):
    pairs, all_scans = last_two()
    if not ("Horde" in pairs and "Alliance" in pairs):
        print("needs two scans of both the Horde and the Alliance house")
        return
    stacks = {item for s in all_scans.values() for item, rows in s["items"].items() if any(r[0] > 1 for r in rows)}
    h, a = gone(*pairs["Horde"]), gone(*pairs["Alliance"])
    rows = []
    for item in (set(h) & set(a) & stacks):
        (hu, hg), (au, ag) = h[item], a[item]
        if hu < 2 or au < 2:
            continue
        hp, ap = hg / hu, ag / au
        lo, hi = min(hp, ap), max(hp, ap)
        rows.append(((hi * 0.95 - lo) * min(hu, au), item, hp, hu, ap, au))
    rows.sort(reverse=True)
    close = sum(1 for r in rows if (max(r[2], r[4]) - min(r[2], r[4])) / min(r[2], r[4]) <= 0.15)
    print(f"stackable goods gone 2+ units on both faction houses: {len(rows)}; within 15%: {close}")
    for _, item, hp, hu, ap, au in rows[:n]:
        way = "Alliance -> Horde" if ap < hp else "Horde -> Alliance"
        print(f"   {itemdb.name(item) or item}: Horde {game.money(hp)} each x{hu}, Alliance {game.money(ap)} each x{au} ({way})")


def dips(house=None):
    """The dip rule of the trading research (player/research/research_notes/Auction
    house trading playbook/backtests.md): the cheapest listing at least DIP under
    the median floor of the scans in the MED_H hours before the newest (seen in
    MIN_SEEN of them), and at least RATE units a day leaving at the floor over the
    pairs of scans in those hours under PAIR_MAX apart (12 h of them at least).
    Every unit listed under the line, its cost, and what it brings at the median."""
    house = (house or game.house()).capitalize()
    lst = sorted((s for s in scans().values() if s["house"].lower() == house.lower()), key=lambda s: s["taken"])
    if len(lst) < 2:
        print(f"{house}: fewer than two scans archived")
        return
    age = (now() - lst[-1]["taken"]) / 3600
    latest = lst[-1]
    back = [s for s in lst[:-1] if latest["taken"] - s["taken"] <= MED_H * 3600]
    floors = defaultdict(list)
    for s in back:
        for item, rows in s["items"].items():
            lv = levels(rows)
            if lv:
                floors[item].append(lv[0][0])
    pairs = buyer_pairs(back + [latest])
    hours = sum(b["taken"] - a["taken"] for a, b in pairs) / 3600
    print(f"{house}: newest scan {age:.1f} h old; {len(back)} scans in the {MED_H} h before it, "
          f"{len(pairs)} pairs covering {hours:.1f} h")
    if hours < 12:
        print("   under 12 h of scan pairs: no rate to trust; scan again under 2 h apart")
        return
    stack = {item for s in lst for item, rows in s["items"].items() if any(r[0] > 1 for r in rows)}
    cut = CUT.get(house, 0.05)
    found = []
    for item, rows in latest["items"].items():
        if item not in stack or len(floors[item]) < MIN_SEEN:
            continue
        med = sorted(floors[item])[len(floors[item]) // 2]
        lv = levels(rows)
        if not lv or lv[0][0] > (1 - DIP) * med:
            continue
        rate = buyer_rate(pairs, item)
        if rate is None or rate < RATE:
            continue
        line = int((1 - DIP) * med)
        under = [(each, n) for each, n in lv if each <= line]
        units = sum(n for _, n in under)
        cost = sum(each * n for each, n in under)
        gain = units * int(med) * (1 - cut) - cost
        # listed above the line up to the median: sold first, or beside a relist there
        # (which of equal prices sells first is not measured yet)
        ahead = sum(n for each, n in lv if line < each <= int(med))
        found.append((gain / cost, item, lv[0][0], med, rate, units, cost, line, int(med), gain, ahead))
    found.sort(reverse=True)
    print(f"   {len(found)} dips (floor {DIP:.0%}+ under its median, {RATE}+ a day buying); prices each:")
    m = game.money
    for edge, item, low, med, rate, units, cost, line, relist, gain, ahead in found:
        print(f"   {itemdb.name(item) or item} ({item}): floor {m(low)}, median {m(med)} ({1 - low / med:.0%} under), "
              f"{rate:.0f} a day; {units} listed under {m(line)} ({units / rate:.1f} days of buyers) for {m(cost)} in all; "
              f"at the median {m(relist)}: {'+' if gain >= 0 else ''}{m(gain)} in all after the {cut:.0%} cut; {ahead} more "
              f"listed from {m(line)} to it ({ahead / rate:.1f} days)")
    print("   before the deposit, which the house names per item at posting: lost if it does not sell")


BOARD = ("item", "version", "name", "stacks", "floor_copper", "median48_copper", "min7_copper", "max7_copper", "listed",
         "under48", "buyers_day", "copper_day", "days_listed", "next_level", "scans7", "filled_day", "cheap_day",
         "dear_day", "alone_day", "bc_mean_copper", "bc_median_copper")


def board(house=None, stdout=False):
    """One row per good in the newest scan (`goods`: a weapon or armour one row per
    version, its bonuses, from the scans marked with them; before those, its versions
    are one row), tab-separated, its money in copper, each column of it saying so
    (`_copper`): whether it is ever listed in a stack over one; its floor now (each); the median, lowest and highest
    floor over the scans of the last 48 h and 7 days; units listed now and under the
    48 h median; units a day leaving at the floor (`buyers`) over the scan pairs of the
    last 48 h under PAIR_MAX apart, and that at today's floor (`copper_day`); days of those
    buyers listed now; the second price level over the floor; scans of 7 days with it
    listed; from Blizzard's auction data over the last 24 h (tools/auctions.py `demand`,
    its `side`s and `demand_row`), the item's units a day (every version) filled, cheap,
    dear and alone, and the mean and median copper each of filled and cheap (the hours it
    covers are printed)."""
    house = (house or game.house()).capitalize()
    lst = sorted((s for s in scans().values() if s["house"].lower() == house.lower()), key=lambda s: s["taken"])
    if len(lst) < 2:
        print(f"{house}: fewer than two scans archived")
        return
    last = lst[-1]
    week = [s for s in lst if last["taken"] - s["taken"] <= 7 * 86400]
    back = [s for s in week if last["taken"] - s["taken"] <= MED_H * 3600]
    pairs = buyer_pairs(back)
    hours = sum(b["taken"] - a["taken"] for a, b in pairs) / 3600
    floors7, floors48 = defaultdict(list), defaultdict(list)
    for s in week:
        recent = last["taken"] - s["taken"] <= MED_H * 3600
        for item, rows in goods(s).items():
            lv = levels(rows)
            if lv:
                floors7[item].append(lv[0][0])
                if recent:
                    floors48[item].append(lv[0][0])
    stack = {item for s in week for item, rows in goods(s).items() if any(r[0] > 1 for r in rows)}
    api, api_hours = demand(house)
    path = os.path.join(os.path.dirname(MARKET), f"board-{house.lower()}-{last['taken']}.tsv")
    print(f"{house}: newest scan {(now() - last['taken']) / 3600:.1f} h old; {len(week)} scans in 7 days, "
          f"{len(pairs)} pairs covering {hours:.1f} h of the last 48 h (the buyers come from those)")
    print(f"   {', '.join(auctions.DEMAND_COLUMNS)}: Blizzard's data, {api_hours:.1f} h of the last 24 in pairs under 2 h")
    with nullcontext(sys.stdout) if stdout else open(path, "w", encoding="utf-8", newline="\n") as f:
        f.write("\t".join(BOARD) + "\n")
        for item, rows in goods(last).items():
            lv = levels(rows)
            if not lv:
                continue
            f48 = sorted(floors48[item])
            med = f48[len(f48) // 2] if f48 else None
            rate = buyer_rate(pairs, item)
            listed = sum(n for _, n in lv)
            row = (*(item if isinstance(item, tuple) else (item, "")), itemdb.name(item[0] if isinstance(item, tuple) else item) or "", int(item in stack), lv[0][0], "" if med is None else med,
                   min(floors7[item]), max(floors7[item]), listed,
                   "" if med is None else sum(n for each, n in lv if each < med),
                   "" if rate is None else f"{rate:.1f}",
                   "" if rate is None else round(rate * lv[0][0]),
                   f"{listed / rate:.1f}" if rate else "",
                   f"{lv[1][0] / lv[0][0]:.2f}" if len(lv) > 1 else "",
                   len(floors7[item]),
                   *("" if x is None else x for x in auctions.demand_row(
                       api.get(item[0] if isinstance(item, tuple) else item), api_hours).values()))
            f.write("\t".join(str(x) for x in row) + "\n")
    if not stdout:
        print(f"   {len(goods(last))} goods, one row each: {path}")
        print("   columns: " + ", ".join(BOARD))


def history(wanted, house=None, last=30):
    """Each item's floor and units listed at the house's last `last` scans, the book
    now (each, units), and the buyers between scan pairs under PAIR_MAX apart;
    a weapon or armour with versions in the newest scan, every version, then each
    (`goods`)."""
    house = (house or game.house()).capitalize()
    lst = sorted((s for s in scans().values() if s["house"].lower() == house.lower()), key=lambda s: s["taken"])
    if not lst:
        print(f"{house}: no scans archived")
        return
    now = lst[-1]
    day = lambda t: time.strftime("%d %H:%M", time.localtime(t))
    print(f"{house}: {len(lst)} scans from {day(lst[0]['taken'])}; newest {day(now['taken'])}")
    api, api_hours = demand(house)
    for w in wanted:
        item = int(w) if w.isdigit() else (itemdb.named(w) or [None])[0]
        if item is None:
            print(f"== {w}: no item by that name")
            continue
        versions = sorted(k for k in goods(now) if isinstance(k, tuple) and k[0] == item)
        for good in [item] + versions:
            print(f"== {itemdb.name(item) or item} ({item})" + (f" version {good[1] or 'without bonuses'}" if good in versions
                  else ", every version" if versions else ""))
            row = []
            for s in lst[-last:]:
                if good in versions and not s["versions"]:
                    row.append(f"{day(s['taken'])} versions not read")
                    continue
                lv = levels(rows_of(s, good))
                row.append(f"{day(s['taken'])} floor {game.money(lv[0][0]) if lv else '-'} n{sum(n for _, n in lv)}")
            print("   " + " | ".join(row))
            print("   book now, each x units:", ", ".join(f"{game.money(e)} x{n}" for e, n in levels(rows_of(now, good))[:14]))
            window = lst[-last:]
            pairs = buyer_pairs(window)
            print("   buyers per pair:", " ".join(f"{(b['taken'] - a['taken']) / 3600:.1f}h:{buyers(a, b, good)}" for a, b in pairs))
        if api or api_hours:
            got = auctions.demand_row(api.get(item), api_hours)
            print(f"   Blizzard's data, last 24 h ({api_hours:.1f} h in pairs under 2 h): "
                  + ", ".join(f"{k[:-len('_copper')]} {game.money(v)} each" if k.endswith("_copper") and v is not None
                              else f"{k} {v}" for k, v in got.items()) + f" (market_query gone, item {item})")


if __name__ == "__main__":
    args = sys.argv[1:]
    if args[:1] == ["sales"]:
        rest = args[1:]
        num = [int(x) for x in rest if x.isdigit()]
        word = [x for x in rest if not x.isdigit()]
        sales(word[0] if word else None, num[0] if num else 12)
    elif args[:1] == ["gaps"]:
        gaps(int(args[1]) if len(args) > 1 else 20)
    elif args[:1] == ["dips"]:
        rest = args[1:]
        dips(rest[0] if rest else None)
    elif args[:1] == ["board"]:
        board(next((a for a in args[1:] if a != "--stdout"), None), "--stdout" in args)
    elif args[:1] == ["history"] and len(args) > 1:
        rest = args[1:]
        house = rest[rest.index("--house") + 1] if "--house" in rest else None
        history([x for i, x in enumerate(rest) if x != "--house" and (i == 0 or rest[i - 1] != "--house")], house)
    else:
        print(__doc__)
