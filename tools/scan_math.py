"""Pure auction-scan constants and math shared across farm.py, journal.py, plan.py, and tests.

Zero I/O or tool dependencies beyond guard.py: operates strictly on in-memory scan dicts.
"""
from collections import Counter, defaultdict

# MED_H: the hours before the newest scan read scan by scan (medians, buyers), and so how
# long src/auctions.rs keeps Blizzard's snapshots
DIP, RATE, MED_H, MIN_SEEN, PAIR_MAX = 0.2, 100, 48, 5, 12 * 3600
CUT = {"Neutral": 0.15}


def levels(rows):
    """[(each copper, units)] cheapest first."""
    d = defaultdict(int)
    for n, buyout, _ in rows:
        if n > 0 and buyout > 0:
            d[round(buyout / n)] += n
    return sorted(d.items())


def rows_of(scan, good):
    """A good's listings in a scan: an item ID, every version of it; (item ID, bonuses),
    one version of a weapon or armour, read only from scans marked `versions` (gear
    rows carry their bonuses there; "" is the version with none)."""
    if isinstance(good, tuple):
        return scan["versions"].get(good, [])
    return scan["items"].get(good, [])


def goods(scan):
    """{good: rows} for a scan: each item by its ID, except an item with versions in
    this scan, which is one entry per version instead."""
    out = {item: rows for item, rows in scan["items"].items()}
    for (item, bonuses), rows in scan["versions"].items():
        out.pop(item, None)
        out[(item, bonuses)] = rows
    return out


def gone(a, b):
    """{item: (units, copper)} that left between scan a and the later scan b."""
    gap = b["taken"] - a["taken"]
    out = {}
    for item, rows in a["items"].items():
        still = Counter((n, buyout) for n, buyout, _ in b["items"].get(item, []))
        units, copper = 0, 0.0
        for n, buyout, band in rows:
            if n <= 0 or buyout <= 0:
                continue
            if still[(n, buyout)] > 0:
                still[(n, buyout)] -= 1
            elif a["bands"].get(band - 1, 0) > gap:
                units, copper = units + n, copper + buyout
        if units:
            out[item] = (units, copper)
    return out


def buyers(a, b, item):
    """The eligible units of item that left between a and b at or under the
    cheapest unit still listed (a cheapest-first house sells the cheap ones first,
    so a dearer unit gone was cancelled), less reposts; None when nothing of it
    stayed to compare with."""
    gap = b["taken"] - a["taken"]
    still = Counter((n, bo) for n, bo, _ in rows_of(b, item) if n > 0 and bo > 0)
    stayed, left = [], []
    for n, bo, band in rows_of(a, item):
        if n <= 0 or bo <= 0:
            continue
        if still[(n, bo)] > 0:
            still[(n, bo)] -= 1
            stayed.append(bo / n)
        elif a["bands"].get(band - 1, 0) > gap:
            left.append((bo / n, n))
    if not stayed:
        return None
    s = min(stayed)
    # a stack of the same count listed anew at another price is a repost, not a sale
    # (the research's NR rule: it took the dip backtest from 32.1 g to 20.1 g)
    new = Counter(n for (n, bo), c in still.items() for _ in range(c))
    sold = 0
    for each, n in sorted(left):
        if new[n] > 0:
            new[n] -= 1
        elif each <= s + 0.5:
            sold += n
    return sold


def buyer_pairs(window):
    """Eligible adjacent observations in one house, oldest first."""
    return [(a, b) for a, b in zip(window, window[1:]) if 600 < b["taken"] - a["taken"] <= PAIR_MAX]


def buyer_rate(pairs, item):
    """Units per day over comparable seconds only. A measured zero differs from no evidence."""
    seconds = units = 0
    for a, b in pairs:
        left = buyers(a, b, item)
        if left is not None:
            units += left
            seconds += b["taken"] - a["taken"]
    return units * 86400 / seconds if seconds else None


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


def purchase(n, levels, offers):
    """Least cost for at least n units. Each house unit can be used only once."""
    costs = {0: (0, [])}
    bought = total = 0
    for each, units in levels:
        for _ in range(min(n - bought, units)):
            bought += 1
            total += each
            costs[bought] = total, [("house", bought, total)]
        if bought == n:
            break
    for price, stack, seller, *limit in offers:
        if stack <= 0 or price < 0:
            raise ValueError("invalid vendor offer")
        available = limit[0] if limit else -1
        unlimited = available == -1
        for _ in range(1 if unlimited else min(available // stack, -(-n // stack))):
            for have in (range(n) if unlimited else range(n - 1, -1, -1)):
                if have not in costs:
                    continue
                cost, plan = costs[have]
                count = min(n, have + stack)
                if count not in costs or cost + price < costs[count][0]:
                    costs[count] = cost + price, plan + [(seller, stack, price)]
    got = max(costs)
    cost, plan = costs[got]
    return cost, plan, n - got
