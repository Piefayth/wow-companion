"""Archived auction house scan reader (game scans + Blizzard hourly snapshots).

The market reports and research journal read the same archive.
"""
from collections.abc import Mapping
from functools import cache
from pathlib import Path
import os
import sys
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import auctions  # noqa: E402
import saves  # noqa: E402
from auction_catalogue import decode  # noqa: E402

MARKET = os.path.join(os.environ.get("LOCALAPPDATA", ""), "wow-companion", "market")
# the market as it stood at a moment (seconds), for a replay of a past wake: no scan
# taken after it exists, and nothing of the live game is read
AS_OF = int(os.environ["WC_MARKET_AS_OF"]) if os.environ.get("WC_MARKET_AS_OF") else None


def now():
    return AS_OF if AS_OF is not None else int(time.time())


class Scan(Mapping):
    """Header reads do not inflate pages. The two listing projections share one decode."""

    def __init__(self, read, house, taken, bands):
        self.read = read
        self.data = dict(house=house, taken=taken, bands=bands)

    def __getitem__(self, key):
        if key in ("items", "versions") and self.read:
            self.data["items"], self.data["versions"] = self.read()
            self.read = None
        return self.data[key]

    def __iter__(self):
        return iter(("house", "taken", "bands", "items", "versions"))

    def __len__(self):
        return 5


def listing_rows(store):
    if isinstance(store, list):
        yield from enumerate(store, 1)
    elif "pages" not in store:
        yield from store.items()
    else:
        for page, directory in zip(store["pages"], store["directory"], strict=True):
            for row, key in zip(decode(page).splitlines(), decode(directory).split(","), strict=True):
                name, raw = row.split("\t")
                if name != key:
                    raise ValueError("invalid market page directory")
                yield int(name), raw


def archived_items(scan):
    items, versions, unlinked = {}, {}, 0
    for item, raw in listing_rows(scan["items"]):
        if item == 0 and "unlinked" in scan:
            # Listings the client could not tie to an item: counted in n, not a good.
            unlinked = raw.count(";") + 1
            continue
        if item in items or item <= 0:
            raise ValueError("invalid market item ID")
        listings = [s.split(",") for s in raw.split(";")]
        rows = items[item] = [(int(a), int(b), int(c)) for a, b, c, *_ in listings]
        if scan.get("versions") and any(len(f) > 3 for f in listings):
            for fields, listing in zip(listings, rows):
                versions.setdefault((item, fields[3] if len(fields) > 3 else ""), []).append(listing)
    if "pages" in scan["items"] or "n" in scan:
        if sum(map(len, items.values())) + unlinked != scan["n"]:
            raise ValueError("incomplete market scan")
    return items, versions


@cache
def archive(path):
    views = []
    # Some saves hold no scans; older copies wrote the house with a leading space.
    for s in saves.read(path).variables["WowCompanionMarketDB"].get("scans", []):
        house = (s.get("house") or s["id"].split("@")[0].split()[-1]).strip()
        s = {**s, "house": house}
        views.append((s, Scan(lambda s=s: archived_items(s), house, s["taken"], s["bands"])))
    return views


def game_scans(since=0, until=None):
    """All distinct game observations before statistical sampling. since bounds the save date."""
    found = {}
    for path in sorted(Path(MARKET).glob("*.lua")):
        if int(path.stem) < since:
            continue
        for scan, view in archive(path):
            if until is not None and scan["taken"] > until:
                continue
            sid = scan["id"]
            if sid in found and found[sid][0] != scan and found[sid][1] != view:
                raise ValueError(f"conflicting market scan {sid}")
            found[sid] = scan, view
    return {sid: view for sid, (_, view) in found.items()}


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
