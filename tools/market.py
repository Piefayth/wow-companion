"""The archived auction house scans, read offline (no game needed).

The Market addon's scans are kept for good by the companion in
%LOCALAPPDATA%\\wow-companion\\market\\<seconds>.lua (src/market.rs). This reads
every scan there and compares each house's last two:

  python -I tools/market.py sales [house] [n]   what left each house between its
                                                last two scans, the top n by gold
  python -I tools/market.py gaps [n]            stackable goods that sold on both
                                                faction houses at different prices

Gone is sold or cancelled: a listing missing from the next scan whose
time-left band says it could not have expired in between (the band's fewest
seconds left, the scan's `bands`, beyond the gap). A cancel to repost at
another price counts too, so these are upper bounds. Gaps compare stackable
goods only (an item listed in a stack over one at least once): gear shares an
item id across its random suffixes ("of the Bear"), so a gear gap is two items.
Names come from Polestar's Codex when it is installed.
"""
import glob
import os
import re
import sys
from collections import Counter, defaultdict

BS = chr(92)
MARKET = os.path.join(os.environ.get("LOCALAPPDATA", ""), "wow-companion", "market")
CODEX = r"S:\World of Warcraft\_forever_\Interface\AddOns\Polestar_Codex"


def item_names():
    names = {}
    for path in glob.glob(os.path.join(CODEX, "Items*.lua")):
        for rec in open(path, encoding="utf-8").read().split(BS + "n"):
            f = rec.split(BS + "t")
            if len(f) >= 3 and f[0].isdigit():
                names[int(f[0])] = f[2].strip('")\n ')
    return names


def scan_tables(text):
    """Each scan's table in a save, by brace depth under ["scans"]."""
    start = text.find('["scans"]')
    if start < 0:
        return []
    k, depth, cur, out = text.index("{", start), 0, None, []
    while k < len(text):
        c = text[k]
        if c == '"':
            m = k + 1
            while text[m] != '"':
                m += 2 if text[m] == BS else 1
            k = m + 1
            continue
        if c == "{":
            depth += 1
            if depth == 2:
                cur = k
        elif c == "}":
            if depth == 2:
                out.append(text[cur:k + 1])
            depth -= 1
            if depth == 0:
                break
        k += 1
    return out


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


def scans():
    """Every scan archived, once each, by id."""
    found = {}
    for path in sorted(glob.glob(os.path.join(MARKET, "*.lua"))):
        for table in scan_tables(open(path, encoding="utf-8").read()):
            sid = re.search(r'\["id"\] = "([^"]+)"', table).group(1)
            if sid in found:
                continue
            items = {}
            body = re.search(r'\["items"\] = \{(.*)\}', table, re.S)
            for m in re.finditer(r'\[(\d+)\] = "([^"]*)"', body.group(1) if body else ""):
                rows = [r.split(",") for r in m.group(2).split(";")]
                items[int(m.group(1))] = [(int(f[0]), float(f[1]), int(f[2])) for f in rows if len(f) >= 3]
            found[sid] = {
                "house": sid.split("@")[0].split(" ")[-1],
                "taken": int(re.search(r'\["taken"\] = (\d+)', table).group(1)),
                "bands": bands_of(table),
                "items": items,
            }
    return found


def gone(a, b):
    """{item: (units, gold)} that left between scan a and the later scan b."""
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
            out[item] = (units, copper / 1e4)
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
              f"{sum(u for u, _ in left.values())} units, {sum(g for _, g in left.values()):.0f} g")
        for item, (units, gold) in sorted(left.items(), key=lambda kv: -kv[1][1])[:n]:
            print(f"   {names.get(item, item)}: {units} gone, {gold:.0f} g ({gold / units:.2f} g each)")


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
        print(f"   {names.get(item, item)}: Horde {hp:.2f} g x{hu}, Alliance {ap:.2f} g x{au} ({way})")


if __name__ == "__main__":
    args = sys.argv[1:]
    if args[:1] == ["sales"]:
        rest = args[1:]
        num = [int(x) for x in rest if x.isdigit()]
        word = [x for x in rest if not x.isdigit()]
        sales(word[0] if word else None, num[0] if num else 12)
    elif args[:1] == ["gaps"]:
        gaps(int(args[1]) if len(args) > 1 else 20)
    else:
        print(__doc__)
