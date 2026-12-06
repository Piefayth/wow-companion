"""The archived auction house scans, read offline (no game needed).

The Market addon's scans are kept for good by the companion in
%LOCALAPPDATA%\\wow-companion\\market\\<seconds>.lua (src/market.rs). Blizzard's hourly
snapshots (tools/auctions.py, where its client is set) are scans here too, ids
`api:<house>@<time>`, for the hours auctions.py keeps them (MED_H). This reads every
scan and compares each house's last two:

  python -I tools/market.py sales [house] [n]   what left each house between its
                                                last two scans, the top n by money
  python -I tools/market.py gaps [n]            stackable goods that sold on both
                                                faction houses at different prices
  python -I tools/market.py dips [house]         stackable goods listed now well under
                                                their 48 h floor, with buyers: what is
                                                listed under the line, its cost, the median
  python tools/market.py visit [conversation]   what a visit opens from: its predictions
                                                due, scored; the fund's ledger (Ledger.lua,
                                                through lupa); the conversation's journal
  python -I tools/market.py board [house]        every item in the newest scan, one row
                                                each (gear: each version), written to a file (its path printed):
                                                floor now, over 48 h and 7 days, units
                                                listed, buyers a day, gold a day
  python -I tools/market.py history <id|name> ... [--house H]   one item over the last
                                                30 scans: floor and units listed at
                                                each, the book now, buyers per pair;
                                                gear: every version, then each

Gone is sold or cancelled: a listing missing from the next scan whose
time-left band says it could not have expired in between (the band's fewest
seconds left, the scan's `bands`, beyond the gap). A cancel to repost at
another price counts too, so these are upper bounds. Gaps compare stackable
goods only (an item listed in a stack over one at least once): gear shares an
item id across its random suffixes ("of the Bear"), so a gear gap is two items.
Names come from the client's own item table (gamedata.py). A scan and a snapshot of one
house within a minute are counted once (`_once`); a scan's items are read when a tool
first asks for them.
"""
import glob
import os
import re
import sys
from collections import Counter, defaultdict

# journal.py and game.py beside it, under -I too (which leaves the script's folder off the path)
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import game  # noqa: E402

MARKET = os.path.join(os.environ.get("LOCALAPPDATA", ""), "wow-companion", "market")
# the market as it stood at a moment (seconds), for a replay (tools/replay.py): no scan
# taken after it exists, and nothing of the live game is read
AS_OF = int(os.environ["WC_MARKET_AS_OF"]) if os.environ.get("WC_MARKET_AS_OF") else None


def now():
    import time
    return AS_OF or int(time.time())
_NAMES = None


def item_names():
    """Item names from the client's own ItemSparse table (gamedata.py, cached once a build): {}
    when it cannot be fetched."""
    global _NAMES
    if _NAMES is None:
        import gamedata  # lazy: gamedata reads harvest, which reads this
        try:
            _NAMES = {int(i): n for i, n in gamedata.names("item").items() if n}
        except (Exception, SystemExit):
            _NAMES = {}
    return _NAMES


def scan_tables(text):
    """Each scan's table in a save, by brace depth under ["scans"]."""
    start = text.find('["scans"]')
    if start < 0:
        return []
    depth, cur, out = 0, None, []
    for m in TOKENS.finditer(text, text.index("{", start)):
        c = m.group()
        if c == "{":
            depth += 1
            if depth == 2:
                cur = m.start()
        elif c == "}":
            if depth == 2:
                out.append(text[cur:m.end()])
            depth -= 1
            if depth == 0:
                break
    return out


# a string (its braces are not the table's) or a brace
TOKENS = re.compile(r'"[^"\\]*(?:\\.[^"\\]*)*"|[{}]')


def bands_of(table):
    """{band: fewest seconds left}; Lua writes keys 1..3 bare, then [0] = ..."""
    m = re.search(r'\["bands"\] = \{(.*?)\}', table, re.S)
    out, pos = {}, 1
    for line in (m.group(1) if m else "").split("\n"):
        line = line.strip().rstrip(",")
        if not line:
            continue
        keyed = re.match(r"\[(\d+)\] = (-?\d+)", line)
        if keyed:
            out[int(keyed.group(1))] = int(keyed.group(2))
        else:
            out[pos] = int(line)
            pos += 1
    return out


_SCANS = {}


class Scan(dict):
    """A scan: house, taken and bands at once; its items and versions read the first time
    either is asked for, so a tool pays only for the scans it reads."""

    def __init__(self, read, **known):
        super().__init__(known)
        self.read = read

    def __missing__(self, key):
        if key not in ("items", "versions") or not self.read:
            raise KeyError(key)
        self["items"], self["versions"] = self.read()
        self.read = None
        return self[key]


def scans(since=0):
    """Every scan, once each, by id: the game's (Market.lua's, archived), and Blizzard's
    snapshots (tools/auctions.py, ids `api:...`) where its client is set. With `since`
    (seconds), only the saves made after it (each is named by its time): every scan
    taken after it, and the ones before it those saves still held; and the snapshots
    from it on. Read once a run."""
    if since not in _SCANS:
        import auctions
        found = _read_scans(since)
        for sid, house, taken, bands, read in auctions.scans(since, AS_OF):
            found[sid] = Scan(read, house=house, taken=taken, bands=bands)
        _SCANS[since] = _once(found)
    return _SCANS[since]


def _once(found):
    """Each scan once: the archive holds some twice under ids from two naming schemes,
    taken seconds apart (such as 'Some Realm PvE Alliance@1700000001' and '...005'),
    which counted them twice in every median; a scan of the game's and a snapshot of
    Blizzard's can be as close. The later of two of a house within a minute is kept."""
    keep = {}
    for sid, s in sorted(found.items(), key=lambda kv: kv[1]["taken"]):
        twin = next((k for k, t in keep.items() if t["house"] == s["house"] and abs(t["taken"] - s["taken"]) <= 60), None)
        if twin:
            del keep[twin]
        keep[sid] = s
    return keep


def _read_scans(since):
    found = {}
    for path in sorted(glob.glob(os.path.join(MARKET, "*.lua"))):
        if int(os.path.basename(path)[:-4]) < since:
            continue
        for table in scan_tables(open(path, encoding="utf-8").read()):
            sid = re.search(r'\["id"\] = "([^"]+)"', table).group(1)
            if sid in found:
                continue
            taken = int(re.search(r'\["taken"\] = (\d+)', table).group(1))
            if AS_OF and taken > AS_OF:
                continue
            found[sid] = Scan(lambda table=table: _items(table), house=sid.split("@")[0].split(" ")[-1],
                              taken=taken, bands=bands_of(table))
    return found


def _items(table):
    """(items, versions) of a scan's table."""
    items, versions = {}, {}
    marked = re.search(r'\["versions"\] = 1', table)
    body = re.search(r'\["items"\] = \{(.*)\}', table, re.S)
    for m in re.finditer(r'\[(\d+)\] = "([^"]*)"', body.group(1) if body else ""):
        item = int(m.group(1))
        rows = [f for f in (r.split(",") for r in m.group(2).split(";")) if len(f) >= 3]
        items[item] = [(int(f[0]), float(f[1]), int(f[2])) for f in rows]
        if marked and any(len(f) > 3 for f in rows):
            for f in rows:
                versions.setdefault((item, f[3] if len(f) > 3 else ""), []).append(
                    (int(f[0]), float(f[1]), int(f[2])))
    return items, versions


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
    names = item_names()
    pairs, _ = last_two()
    for h, (a, b) in sorted(pairs.items()):
        if house and h.lower() != house.lower():
            continue
        left = gone(a, b)
        hours = (b["taken"] - a["taken"]) / 3600
        print(f"{h}: scans {hours:.1f} h apart, {len(left)} items gone, "
              f"{sum(u for u, _ in left.values())} units, {game.money(sum(c for _, c in left.values()))}")
        for item, (units, copper) in sorted(left.items(), key=lambda kv: -kv[1][1])[:n]:
            print(f"   {names.get(item, item)}: {units} gone, {game.money(copper)} ({game.money(copper / units)} each)")


def gaps(n=20):
    names = item_names()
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
        print(f"   {names.get(item, item)}: Horde {game.money(hp)} each x{hu}, Alliance {game.money(ap)} each x{au} ({way})")


# MED_H: the hours before the newest scan read scan by scan (medians, buyers), and so how
# long auctions.py keeps Blizzard's snapshots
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


def dips(house=None):
    """The dip rule of the trading research (player/research/research_notes/Auction
    house trading playbook/backtests.md): the cheapest listing at least DIP under
    the median floor of the scans in the MED_H hours before the newest (seen in
    MIN_SEEN of them), and at least RATE units a day leaving at the floor over the
    pairs of scans in those hours under PAIR_MAX apart (12 h of them at least).
    Every unit listed under the line, its cost, and what it brings at the median."""
    house = house or game.house()
    names = item_names()
    lst = sorted((s for s in scans().values() if s["house"].lower() == house.lower()), key=lambda s: s["taken"])
    if len(lst) < 2:
        print(f"{house}: fewer than two scans archived")
        return
    now = lst[-1]
    back = [s for s in lst[:-1] if now["taken"] - s["taken"] <= MED_H * 3600]
    floors = defaultdict(list)
    for s in back:
        for item, rows in s["items"].items():
            lv = levels(rows)
            if lv:
                floors[item].append(lv[0][0])
    pairs = [(a, b) for a, b in zip(back, back[1:] + [now]) if 600 < b["taken"] - a["taken"] <= PAIR_MAX]
    hours = sum(b["taken"] - a["taken"] for a, b in pairs) / 3600
    import time
    age = ((AS_OF or time.time()) - now["taken"]) / 3600
    print(f"{house}: newest scan {age:.1f} h old; {len(back)} scans in the {MED_H} h before it, "
          f"{len(pairs)} pairs covering {hours:.1f} h")
    if hours < 12:
        print("   under 12 h of scan pairs: no rate to trust; scan again under 2 h apart")
        return
    stack = {item for s in lst for item, rows in s["items"].items() if any(r[0] > 1 for r in rows)}
    cut = CUT.get(house, 0.05)
    found = []
    for item, rows in now["items"].items():
        if item not in stack or len(floors[item]) < MIN_SEEN:
            continue
        med = sorted(floors[item])[len(floors[item]) // 2]
        lv = levels(rows)
        if not lv or lv[0][0] > (1 - DIP) * med:
            continue
        rate = sum(buyers(a, b, item) or 0 for a, b in pairs) / hours * 24
        if rate < RATE:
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
        print(f"   {names.get(item, item)} ({item}): floor {m(low)}, median {m(med)} ({1 - low / med:.0%} under), "
              f"{rate:.0f} a day; {units} listed under {m(line)} ({units / rate:.1f} days of buyers) for {m(cost)} in all; "
              f"at the median {m(relist)}: {'+' if gain >= 0 else ''}{m(gain)} in all after the {cut:.0%} cut; {ahead} more "
              f"listed from {m(line)} to it ({ahead / rate:.1f} days)")
    print("   before the deposit, which the house names per item at posting: lost if it does not sell")


BOARD = ("item", "version", "name", "stacks", "floor_copper", "median48_copper", "min7_copper", "max7_copper", "listed",
         "under48", "buyers_day", "copper_day", "days_listed", "next_level", "scans7", "filled_day", "cheap_day",
         "dear_day", "alone_day", "bc_mean_copper", "bc_median_copper")


def board(house=None):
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
    house = house or game.house()
    names = item_names()
    lst = sorted((s for s in scans().values() if s["house"].lower() == house.lower()), key=lambda s: s["taken"])
    if len(lst) < 2:
        print(f"{house}: fewer than two scans archived")
        return
    last = lst[-1]
    week = [s for s in lst if last["taken"] - s["taken"] <= 7 * 86400]
    back = [s for s in week if last["taken"] - s["taken"] <= MED_H * 3600]
    pairs = [(a, b) for a, b in zip(back, back[1:]) if 600 < b["taken"] - a["taken"] <= PAIR_MAX]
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
    import auctions
    hid = auctions.house_of(house)
    api, api_hours = auctions.demand(hid, 24) if hid else ({}, 0)
    path = os.path.join(os.path.dirname(MARKET), f"board-{house.lower()}-{last['taken']}.tsv")
    with open(path, "w", encoding="utf-8", newline="\n") as f:
        f.write("\t".join(BOARD) + "\n")
        for item, rows in goods(last).items():
            lv = levels(rows)
            if not lv:
                continue
            f48 = sorted(floors48[item])
            med = f48[len(f48) // 2] if f48 else None
            rate = sum(buyers(a, b, item) or 0 for a, b in pairs) / hours * 24 if hours else None
            listed = sum(n for _, n in lv)
            row = (*(item if isinstance(item, tuple) else (item, "")), names.get(item[0] if isinstance(item, tuple) else item, ""), int(item in stack), lv[0][0], "" if med is None else med,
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
    print(f"{house}: newest scan {(now() - last['taken']) / 3600:.1f} h old; {len(week)} scans in 7 days, "
          f"{len(pairs)} pairs covering {hours:.1f} h of the last 48 h (the buyers come from those)")
    print(f"   {len(goods(last))} goods, one row each: {path}")
    print(f"   {', '.join(auctions.DEMAND_COLUMNS)}: Blizzard's data, {api_hours:.1f} h of the last 24 in pairs under 2 h")
    print("   columns: " + ", ".join(BOARD))


def history(wanted, house=None, last=30):
    """Each item's floor and units listed at the house's last `last` scans, the book
    now (each, units), and the buyers between scan pairs under PAIR_MAX apart;
    a weapon or armour with versions in the newest scan, every version, then each
    (`goods`)."""
    house = house or game.house()
    import time
    names = item_names()
    by_name = {v.lower(): k for k, v in names.items()}
    lst = sorted((s for s in scans().values() if s["house"].lower() == house.lower()), key=lambda s: s["taken"])
    if not lst:
        print(f"{house}: no scans archived")
        return
    now = lst[-1]
    day = lambda t: time.strftime("%d %H:%M", time.localtime(t))
    print(f"{house}: {len(lst)} scans from {day(lst[0]['taken'])}; newest {day(now['taken'])}")
    import auctions
    hid = auctions.house_of(house)
    api, api_hours = auctions.demand(hid, 24) if hid else ({}, 0)
    for w in wanted:
        item = int(w) if w.isdigit() else by_name.get(w.lower())
        if item is None:
            print(f"== {w}: no item by that name")
            continue
        versions = sorted(k for k in goods(now) if isinstance(k, tuple) and k[0] == item)
        for good in [item] + versions:
            print(f"== {names.get(item, item)} ({item})" + (f" version {good[1] or 'without bonuses'}" if good in versions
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
            pairs = [(a, b) for a, b in zip(window, window[1:]) if 600 < b["taken"] - a["taken"] <= PAIR_MAX]
            print("   buyers per pair:", " ".join(f"{(b['taken'] - a['taken']) / 3600:.1f}h:{buyers(a, b, good)}" for a, b in pairs))
        if hid:
            got = auctions.demand_row(api.get(item), api_hours)
            print(f"   Blizzard's data, last 24 h ({api_hours:.1f} h in pairs under 2 h): "
                  + ", ".join(f"{k[:-len('_copper')]} {game.money(v)} each" if k.endswith("_copper") and v is not None
                              else f"{k} {v}" for k, v in got.items()) + f" (python -I tools/auctions.py gone {item})")


def saved(addon):
    """The newest account's save of an addon (`<addon>.lua` in WTF), as text, or None."""
    client = game.client()
    if not client:
        return None
    paths = glob.glob(os.path.join(client, "WTF", "Account", "*", "SavedVariables", addon + ".lua"))
    if not paths:
        return None
    return open(max(paths, key=os.path.getmtime), encoding="utf-8").read()


# a Lua literal's tokens as the game writes a save: strings, numbers, keys, braces
LUA_TOKENS = re.compile(r'--[^\n]*|"([^"\\]*(?:\\.[^"\\]*)*)"|(-?\d+(?:\.\d+)?(?:e[-+]?\d+)?)|\[|\]|=|,|\{|\}|true|false|nil', re.I)


def lua_table(text, at):
    """The table literal whose `{` is at text[at], as Python (dicts; a list where the keys
    are 1..n), and where it ended."""
    toks = LUA_TOKENS.finditer(text, at)

    def value(m):
        t = m.group()
        if t == "{":
            return table()
        if m.group(1) is not None:
            return re.sub(r"\\(.)", lambda e: {"n": "\n", "t": "\t"}.get(e.group(1), e.group(1)), m.group(1))
        if m.group(2) is not None:
            return float(t) if any(c in t for c in ".eE") else int(t)
        return {"true": True, "false": False}.get(t)

    def table():
        out, n = {}, 0
        for m in toks:
            t = m.group()
            if t == "}":
                break
            if t == "," or t.startswith("--"):
                continue
            if t == "[":
                key = value(next(toks))
                next(toks)  # ]
                next(toks)  # =
                out[key] = value(next(toks))
            else:
                n += 1
                out[n] = value(m)
        if out and all(isinstance(k, int) for k in out) and sorted(out) == list(range(1, len(out) + 1)):
            return [out[k] for k in range(1, len(out) + 1)]
        return out

    next(toks)  # the opening brace
    return table()


def fund_record(text, who):
    """The trade record of `who` in the Market save: its events, oldest first."""
    start = text.find('["trades"] = {')
    if start < 0:
        return []
    key = text.find('["%s"] = {' % who, start)
    if key < 0:
        return []
    return lua_table(text, text.index("{", key))


LEDGER = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))),
                      "addon", "WowCompanion_Market", "Ledger.lua")


_LEDGER = []


def ledger_lua():
    """(the Lua runtime, Ledger.lua's WC.TradeLedger) under LuaJIT, so the ledger is worked
    out in one place; lupa is needed."""
    if not _LEDGER:
        from lupa import luajit21
        lua = luajit21.LuaRuntime(unpack_returned_tuples=True)
        lua.execute("WC = {} date = os.date")
        lua.execute(open(LEDGER, encoding="utf-8").read())
        _LEDGER.append((lua, lua.eval("WC.TradeLedger")))
    return _LEDGER[0]


def ledger_text(record, gold, scan_at, cut=0.05):
    """The fund's ledger as the game writes it (Ledger.lua), or why it cannot be."""
    try:
        lua, ledger = ledger_lua()
    except ImportError:
        return "(lupa is not installed here: read WC.Trade.Ledger through the strip)"
    names = item_names()
    rows = lua.table_from([lua.table_from(r) for r in record])
    o = lua.table_from({"name": lambda i: names.get(int(i), f"item {int(i)}"), "now": now(), "cut": cut, "gold": gold, "scanAt": scan_at})
    return ledger.Text(rows, o)


def visit(of=None, house=None):
    """What a visit opens from, for the trading conversation's wake: its predictions now
    due scored against the scans (tools/journal.py), the fund's ledger (the Market save's
    `fund`, its gold as Market last saw it), and the conversation's own journal. Nothing
    here picks what to look at next: the tools are there to run."""
    import journal
    of = of or os.environ.get("WOW_COMPANION_SLOT")
    if not of:
        sys.exit("visit whose journal? name the conversation (visit <conversation>), or run it in one")
    house = house or game.house()
    market = "" if AS_OF else (saved("WowCompanion_Market") or "")
    m = re.search(r'\["fund"\] = "([^"]+)"', market)
    if AS_OF:
        import time
        import paper
        print(f"A replay as of {time.strftime('%m-%d %H:%M', time.localtime(AS_OF))}: the paper fund's ledger "
              f"(tools/paper.py), and the scans up to then.")
        print(paper.ledger(of))
    elif not m:
        print('No fund named yet: WC.Trade.Fund("First Last") in a lua step names it.')
    else:
        who = m.group(1)
        # the fund's gold as Market last saw it (Trade.lua)
        gold = re.search(r'\["gold"\] = \{[^}]*?\["%s"\] = (\d+)' % re.escape(who), market, re.S)
        newest = max((s["taken"] for s in scans().values() if s["house"] == house), default=None)
        print(f"{who}'s ledger, as of the last reload:")
        print(ledger_text(fund_record(market, who), int(gold.group(1)) if gold else None, newest, CUT.get(house, 0.05)))
    print()
    journal.show(of)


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
        board(args[1] if len(args) > 1 else None)
    elif args[:1] == ["visit"]:
        visit(*args[1:2])
    elif args[:1] == ["history"] and len(args) > 1:
        rest = args[1:]
        house = rest[rest.index("--house") + 1] if "--house" in rest else None
        history([x for i, x in enumerate(rest) if x != "--house" and (i == 0 or rest[i - 1] != "--house")], house)
    else:
        print(__doc__)
