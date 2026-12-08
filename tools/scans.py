"""Archived auction house scan reader (game scans + Blizzard hourly snapshots).

Separated from market.py's CLI reports/visit so journal.py can read scans without cycling
through market.py -> journal.py.
"""
import glob
import os
import re
import sys
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import auctions  # noqa: E402
import guard  # noqa: E402,F401

MARKET = os.path.join(os.environ.get("LOCALAPPDATA", ""), "wow-companion", "market")
# the market as it stood at a moment (seconds), for a replay of a past wake: no scan
# taken after it exists, and nothing of the live game is read
AS_OF = int(os.environ["WC_MARKET_AS_OF"]) if os.environ.get("WC_MARKET_AS_OF") else None


def now():
    return AS_OF or int(time.time())


# a string (its braces are not the table's) or a brace
TOKENS = re.compile(r'"[^"\\]*(?:\\.[^"\\]*)*"|[{}]')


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
