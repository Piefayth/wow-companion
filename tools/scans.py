"""Immutable batches of archived in-game auction house scans and read-only Blizzard snapshot reader."""
from collections import defaultdict
from collections.abc import Mapping
from functools import cache
import gzip
from pathlib import Path
import os
import re
import sys
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import game  # noqa: E402
import saves  # noqa: E402
from auction_catalogue import decode  # noqa: E402

MARKET = os.path.join(os.environ.get("LOCALAPPDATA", ""), "wow-companion", "market")
API_DIR = os.path.join(os.environ.get("LOCALAPPDATA", ""), "wow-companion", "api")
# the market as it stood at a moment (seconds), for a replay of a past wake: no scan
# taken after it exists, and nothing of the live game is read
AS_OF = int(os.environ["WC_MARKET_AS_OF"]) if os.environ.get("WC_MARKET_AS_OF") else None

BAND = {"SHORT": 1, "MEDIUM": 2, "LONG": 3, "VERY_LONG": 4}
LEAST = {"SHORT": 0, "MEDIUM": 1800, "LONG": 7200, "VERY_LONG": 43200}
RULESET = {1: (110, 113, 116), 2: (111, 114, 117), 3: (112, 115, 118), 4: (119, 120, 121)}
FACTIONS = ("Alliance", "Horde", "Neutral")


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


def archive(path):
    views = []
    # Some saves hold no scans; older copies wrote the house with a leading space.
    for s in saves.read(path).variables["WowCompanionMarketDB"].get("scans", []):
        house = (s.get("house") or s["id"].split("@")[0].split()[-1]).strip()
        s = {**s, "house": house}
        views.append((s, Scan(lambda s=s: archived_items(s), house, s["taken"], s["bands"])))
    return views


def game_listings(batches):
    """Fold each immutable batch once, without thinning nearby scans for research."""
    for path in Path(MARKET).glob("*.lua"):
        if path.name in batches:
            continue
        for _, view in archive(path):
            for item, rows in view["items"].items():
                if any(n > 0 for n, _, _ in rows):
                    yield view["house"], item, view["taken"]
        batches.add(path.name)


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


def blizzard_settings():
    """Read %LOCALAPPDATA%/wow-companion/blizzard.toml (None when unset)."""
    try:
        text = open(os.path.join(game.HOME, "blizzard.toml"), encoding="utf-8").read()
    except OSError:
        return None
    out = {}
    for line in text.splitlines():
        m = re.match(r'\s*(\w+)\s*=\s*"([^"]*)"', line)
        if m:
            out[m.group(1)] = m.group(2)
    if not all(out.get(k) for k in ("client_id", "client_secret", "ruleset")):
        return None
    if not out.get("region"):
        client = game.client()
        try:
            wtf = open(os.path.join(client, "WTF", "Config.wtf"), encoding="utf-8").read() if client else ""
        except OSError:
            wtf = ""
        m = re.search(r'SET\s+portal\s+"([^"]+)"', wtf, re.I)
        if m and m.group(1).lower() in ("us", "eu", "kr", "tw"):
            out["region"] = m.group(1).lower()
    if not out.get("region"):
        return None
    out["ruleset"] = int(out["ruleset"])
    return out


def blizzard_houses(cfg):
    ids = RULESET.get(cfg["ruleset"])
    if not ids:
        raise ValueError(f"unknown ruleset {cfg['ruleset']}")
    return list(zip(ids, FACTIONS))


def house_of(name):
    cfg = blizzard_settings()
    if not cfg:
        return None
    for house, faction in blizzard_houses(cfg):
        if faction.lower() == name.lower():
            return house
    return None


def snaps(house):
    d = os.path.join(API_DIR, "snap", str(house))
    if not os.path.isdir(d):
        return []
    out = []
    for f in os.listdir(d):
        if f.endswith(".tsv.gz") and f[:-7].isdigit():
            out.append((int(f[:-7]), os.path.join(d, f)))
    return sorted(out)


def hist_since(house, since):
    d = Path(API_DIR) / "hist" / str(house)
    if not d.is_dir():
        return []
    out = []
    for p in d.glob("*.tsv"):
        if p.stem.isdigit() and int(p.stem) >= since:
            out.append((int(p.stem), str(p)))
    return sorted(out)


def _load_snap(path):
    with gzip.open(path, "rt", encoding="utf-8") as f:
        before = int(f.readline().rstrip("\n").split("\t")[1])
        rows = []
        for line in f:
            i, item, bonuses, units, each, band = line.rstrip("\n").split("\t")
            rows.append((int(i), int(item), bonuses, int(units), int(each), band))
    return before, rows


def _snap_items(rows):
    items, versions = defaultdict(list), defaultdict(list)
    gear = {r[1] for r in rows if r[2]}
    for _, item, bonuses, units, each, band in rows:
        listing = (units, float(units * each), BAND.get(band, 0))
        items[item].append(listing)
        if item in gear:
            versions[(item, bonuses)].append(listing)
    return dict(items), dict(versions)


def api_scans(since=0, until=None):
    """Blizzard snapshots as Scan views (same shifted-band rule as src/market/report.rs)."""
    cfg = blizzard_settings()
    if not cfg:
        return []
    out = []
    for house, faction in blizzard_houses(cfg):
        for first, path in snaps(house):
            if first < since or (until is not None and first > until):
                continue
            with gzip.open(path, "rt", encoding="utf-8") as f:
                before = int(f.readline().rstrip("\n").split("\t")[1])
            lag = first - before if before else None
            bands = {BAND[b] - 1: max(0, least - lag) if lag is not None else 0 for b, least in LEAST.items()}
            out.append((f"api:{house}@{first}", faction, first, bands, lambda p=path: _snap_items(_load_snap(p)[1])))
    return out


def research_series(found):
    """Keep the latest observation per house within 60 seconds."""
    keep, latest = {}, {}
    for sid, scan in sorted(found.items(), key=lambda kv: kv[1]["taken"]):
        house = scan["house"]
        previous = latest.get(house)
        if previous and scan["taken"] - keep[previous]["taken"] <= 60:
            del keep[previous]
        keep[sid] = scan
        latest[house] = sid
    return keep


@cache
def research_scans(since=0, until=AS_OF):
    """Combine game scans and Blizzard snapshots for research, thinning observations <=60s apart."""
    found = game_scans(since, until)
    for sid, house, taken, bands, read in api_scans(since, until):
        found[sid] = Scan(read, house, taken, bands)
    return research_series(found)


def api_demand(house_name, hours=24, at=None):
    """Read-only demand summary over Blizzard departure logs for `house_name` (used by farm.py)."""
    hid = house_of(house_name)
    if not hid:
        return {}, 0.0
    at = now() if at is None else at
    since = int(at - hours * 3600)
    d = os.path.join(API_DIR, "left", str(hid))
    if not os.path.isdir(d):
        return {}, 0.0
    first = time.strftime("%Y-%m-%d", time.localtime(since)) + ".tsv"
    last = time.strftime("%Y-%m-%d", time.localtime(at)) + ".tsv"
    pairs, bought, copper, prices = set(), defaultdict(int), defaultdict(float), defaultdict(list)
    units = defaultdict(lambda: {"filled": 0, "cheap": 0, "dear": 0, "alone": 0})
    for f in sorted(os.listdir(d)):
        if f < first or f > last:
            continue
        with open(os.path.join(d, f), encoding="utf-8") as fh:
            for line in fh:
                cols = line.rstrip("\n").split("\t")
                if len(cols) < 11:
                    continue
                b = int(cols[1])
                if b < since or b > at:
                    continue
                a = int(cols[0])
                span = None if cols[2] == "None" else int(cols[2])
                kind, item, qty, price = cols[3], int(cols[6]), int(cols[8]), int(cols[9])
                if kind == "filled" and qty > 0 and price > 0:
                    bought[item] += qty
                    copper[item] += qty * price
                if span is None or span >= LEAST["LONG"]:
                    continue
                pairs.add((a, b))
                kept = len(cols) > 11
                low = (int(cols[11]) if cols[11] else None) if kept else None
                if kind == "filled":
                    s = "filled"
                elif kind == "early" and price > 0 and kept:
                    s = "alone" if low is None else ("cheap" if price <= low else "dear")
                else:
                    s = None
                if s:
                    units[item][s] += qty
                    if s in ("filled", "cheap"):
                        prices[item].extend([price] * qty)
    covered = sum(b - max(a, since) for a, b in pairs) / 3600
    out = {}
    for item in set(units) | set(bought):
        each = sorted(prices[item])
        out[item] = {
            **units[item],
            "clearing_copper": copper[item] / bought[item] if bought[item] else None,
            "bc_mean_copper": round(sum(each) / len(each)) if each else None,
            "bc_median_copper": each[len(each) // 2] if each else None,
        }
    return out, covered
