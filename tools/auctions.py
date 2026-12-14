"""Blizzard's auction data for the player's Forever houses (docs/proposals/auction-api.md):
each auction with its own ID and time-left band, fetched outside the game, so an auction
gone between two snapshots while its band says it still had time left was bought or
cancelled, never expired. `side` splits them as far as the house's rules prove: filled
(units bought out of an auction that stayed), cheap (gone at or under the cheapest
auction of its item that stayed through the pair: buy-consistent), dear (above it: a
commodity's was cancelled, the house filling the cheapest first; an item that is not a
commodity is bought by the buyer's pick, so this proves nothing for it), alone (none of
its item stayed). `demand` counts them for the market board, crafts and item tooltips.
Only filled units prove purchases and set the clearing price for farm estimates.

    python -I tools/guard.py tools/auctions.py fetch            each house of the ruleset: a snapshot kept
                                                 when its content is new, its departures
                                                 since the one before derived
    python -I tools/guard.py tools/auctions.py tick             the watcher's (src/auctions.rs), every
                                                 few minutes, game open or not: `fetch` for
                                                 the houses not fetched for FETCH_EVERY,
                                                 then the item tooltip's Sales.lua in the
                                                 game's AddOns
    python -I tools/guard.py tools/auctions.py gone <id|name> ... [--house H] [--hours N]
                                                 what left and what was filled, by side
                                                 and price, over the last N hours
                                                 (default 24)
    python -I tools/guard.py tools/auctions.py status           what is kept, and when each house changed
    python -I tools/guard.py tools/auctions.py last             one line: how long since each house was
                                                 fetched (doctor's)
    python -I tools/guard.py tools/auctions.py test             one snapshot of the player's house fetched
                                                 and counted, nothing kept (the setup
                                                 window's Test)

Settings, in %LOCALAPPDATA%\\wow-companion\\blizzard.toml (this PC only, never the repo;
the setup window writes it): client_id, client_secret (a client of develop.battle.net),
region ("us", "eu", "kr" or "tw": the game's Config.wtf `portal`) and ruleset (2 Normal,
1 PvP, 3 Roleplay, 15 Roleplay PvP: the player's realm's).

market.py reads the kept snapshots as scans (`scans` below), beside the game's own.
Sales.lua (gitignored) feeds Market's tooltip (filled and cheap) and loot valuations (filled).
The rule is tested by tools/test_auctions.py, the scans by tools/test_scans.py.

Kept under %LOCALAPPDATA%\\wow-companion\\api\\, nothing past 30 days (Blizzard's terms,
§2.18: "retain data pulled from Blizzard Developer APIs for no longer than 30 days"):
  fetches-<house>.log     every fetch: the time asked, the content's hash, auctions
  snap\\<house>\\<t>.tsv.gz   a snapshot (t: the first fetch that returned it), the fetch
                          before it on its first line; kept while within market.py's
                          MED_H of the house's newest, the window its tools read scan by
                          scan (the three Normal houses: about 5.8 MB an hour, 280 MB)
  left\\<house>\\<day>.tsv   per pair of snapshots, each auction that left: `early` when its
                          band at the first outlasts the most the pair can span (bought or
                          cancelled), `late` when it may have run out; `relisted` when a
                          new auction of the same item, version, size and price appeared
                          in the same pair (a cancel and repost, or another seller's twin);
                          `filled` for an auction that stayed with fewer units (the units
                          it lost, bought). Each line ends with the cheapest price each of
                          its item among the auctions that stayed through the pair (empty
                          when none did) and 1 when Blizzard serves the item as a
                          commodity; lines written before 2026-12-02 lack both, and have
                          no side

How long a pair spans is not given (the API sends no time with a snapshot): a snapshot is
taken as the house at some moment after the last fetch that returned an older one and at
or before the first fetch that returned it, so the most a pair spans is from the first's
previous fetch to the second's first fetch. A fetch more often narrows it.
"""
import base64
import glob
import gzip
import hashlib
import json
import os
import re
import sys
import time
import urllib.parse
import urllib.request
from collections import Counter, defaultdict

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import game  # noqa: E402
import itemdb  # noqa: E402
import saves  # noqa: E402
from auction_catalogue import catalogue, decode, pages  # noqa: E402
from scan_math import MED_H  # noqa: E402

BASE = os.path.join(os.environ.get("LOCALAPPDATA", ""), "wow-companion")
DIR = os.path.join(BASE, "api")
KEEP_DAYS = 30
FETCH_EVERY = 900
# each band's least time left, seconds (Blizzard's SHORT < 30 min, MEDIUM 30 min-2 h,
# LONG 2-12 h, VERY_LONG 12-48 h)
LEAST = {"SHORT": 0, "MEDIUM": 1800, "LONG": 7200, "VERY_LONG": 43200}
# each band's number in a scan (Market.lua: 1 short .. 4 very long, one above its key in
# the scan's bands table, whose least times the game gives as these same four)
BAND = {"SHORT": 1, "MEDIUM": 2, "LONG": 3, "VERY_LONG": 4}
FACTIONS = ("Alliance", "Horde", "Neutral")
# the houses of each ruleset, in FACTIONS' order (the same ids in every region)
HOUSES = {1: (110, 113, 116), 2: (111, 114, 117), 3: (119, 120, 121), 15: (123, 124, 125)}


def settings():
    """blizzard.toml's four settings, or None until all are set."""
    path = os.path.join(BASE, "blizzard.toml")
    try:
        text = open(path, encoding="utf-8").read()
    except FileNotFoundError:
        return None
    got = dict(re.findall(r'^\s*(\w+)\s*=\s*"?([^"\n]*)"?\s*$', text, re.M))
    if not all(got.get(key) for key in ("client_id", "client_secret", "region", "ruleset")):
        return None
    got["ruleset"] = int(got["ruleset"])
    return got


def houses(cfg):
    """[(house id, faction)] of the ruleset."""
    return list(zip(HOUSES[cfg["ruleset"]], FACTIONS))


def token(cfg):
    """A token of this client: one kept for another (the setup window changed it) is not."""
    path = os.path.join(DIR, "token.json")
    client = hashlib.sha256(f"{cfg['client_id']}:{cfg['client_secret']}".encode()).hexdigest()
    try:
        t = json.load(open(path, encoding="utf-8"))
        if t["client"] == client and t["expires"] > time.time() + 300:
            return t["token"]
    except (OSError, ValueError, KeyError):
        pass
    basic = base64.b64encode(f"{cfg['client_id']}:{cfg['client_secret']}".encode()).decode()
    req = urllib.request.Request("https://oauth.battle.net/token", data=b"grant_type=client_credentials",
                                 headers={"Authorization": "Basic " + basic,
                                          "Content-Type": "application/x-www-form-urlencoded"})
    got = json.load(urllib.request.urlopen(req, timeout=30))
    os.makedirs(DIR, exist_ok=True)
    write(path, json.dumps({"client": client, "token": got["access_token"], "expires": time.time() + got.get("expires_in", 3600)}))
    return got["access_token"]


def write(path, text):
    """Written beside, then renamed over: a reader never sees half."""
    with open(path + ".part", "w", encoding="utf-8", newline="\n") as f:
        f.write(text)
    os.replace(path + ".part", path)


def get(cfg, path, namespace="dynamic"):
    q = urllib.parse.urlencode({"namespace": f"{namespace}-forever-{cfg['region']}", "locale": "en_US"})
    req = urllib.request.Request(f"https://{cfg['region']}.api.blizzard.com{path}?{q}",
                                 headers={"Authorization": "Bearer " + token(cfg), "Accept-Encoding": "gzip"})
    raw = urllib.request.urlopen(req, timeout=180).read()
    return json.loads(gzip.decompress(raw) if raw[:2] == b"\x1f\x8b" else raw)


def rows_of(data):
    """[(id, item, bonuses, units, copper each, band)] from one answer's auctions."""
    out = []
    for a in data.get("auctions") or []:
        item = a.get("item") or {}
        units = a.get("quantity") or 1
        each = a.get("unit_price") or round((a.get("buyout") or 0) / units)
        bonuses = ":".join(str(b) for b in item.get("bonus_lists") or [])
        out.append((a["id"], item.get("id"), bonuses, units, each, a.get("time_left", "")))
    return out


def snapshot(cfg, house):
    """(every auction of the house now, the item IDs of its commodities): its items, then
    its commodities, which Blizzard serves apart (measured 2026-12-02: `commodities` in
    the answer is a link)."""
    path = f"/data/wow/ruleset/{cfg['ruleset']}/auctions/{house}"
    data = get(cfg, path)
    rows = rows_of(data)
    commodities = data.get("commodities")
    goods = rows_of({"auctions": commodities} if isinstance(commodities, list) else get(cfg, path + "/commodities"))
    return rows + goods, {r[1] for r in goods}


def digest(rows):
    return hashlib.sha1(",".join(str(r[0]) for r in sorted(rows)).encode()).hexdigest()[:16]


def snaps(house):
    """[(first seen, path)] of the house's kept snapshots, oldest first."""
    d = os.path.join(DIR, "snap", str(house))
    if not os.path.isdir(d):
        return []
    return sorted((int(n[:-7]), os.path.join(d, n)) for n in os.listdir(d) if n.endswith(".tsv.gz") and n[:-7].isdigit())


def load(path):
    """(the fetch before it, [rows])."""
    with gzip.open(path, "rt", encoding="utf-8") as f:
        before = int(f.readline().split("\t")[1])
        rows = []
        for line in f:
            i, item, bonuses, units, each, band = line.rstrip("\n").split("\t")
            rows.append((int(i), int(item), bonuses, int(units), int(each), band))
    return before, rows


def archived_items(scan):
    """Read the original listing tuples from the game's compressed item pages."""
    items, versions = {}, {}
    store = scan["items"]
    for data, directory in zip(store["pages"], store["directory"], strict=True):
        lines = decode(data).splitlines()
        for row, key in zip(lines, decode(directory).split(","), strict=True):
            name, raw = row.split("\t")
            item = int(name)
            if name != key or item in items:
                raise ValueError("invalid market page directory")
            listings = [s.split(",") for s in raw.split(";")]
            rows = items[item] = [(int(a), int(b), int(c)) for a, b, c, *_ in listings]
            if scan.get("versions") and any(len(f) > 3 for f in listings):
                for fields, listing in zip(listings, rows):
                    versions.setdefault((item, fields[3] if len(fields) > 3 else ""), []).append(listing)
    if sum(map(len, items.values())) != scan["n"]:
        raise ValueError("incomplete market scan")
    return items, versions


def archived_pages(since, until):
    """Packed snapshots use the same id as the archive header indexed by scans.scans."""
    from scans import MARKET
    for path in sorted(glob.glob(os.path.join(MARKET, "*.lua"))):
        if int(os.path.basename(path)[:-4]) < since:
            continue
        with open(path, encoding="utf-8-sig") as f:
            text = f.read()
        if '["pages"]' not in text:
            continue
        for scan in saves.variables(text)["WowCompanionMarketDB"]["scans"]:
            if "pages" not in scan["items"] or until is not None and scan["taken"] > until:
                continue
            yield scan["id"], scan["house"], scan["taken"], scan["bands"], lambda scan=scan: archived_items(scan)


def scans(since=0, until=None):
    """The kept snapshots of the ruleset's houses as market.py's archived scans:
    [(id, faction, taken, bands, read)], `read()` giving the scan's (items, versions)
    from the snapshot's file. Id `api:<house>@<first fetch>`, taken that fetch.

    A snapshot is the house at some moment after the fetch before it, so at `taken` each
    auction has up to that lag less time left than its band says: the bands table holds
    each band's least time left less the lag (none known for a house's first snapshot,
    which then proves nothing as the first of a pair). With that, market.py's rule (gone
    while its band outlasted the gap) is auctions.py's own (`derive`: the band outlasts
    the most the pair can span). Rows are `count,buyout,band`, buyout the units times
    their price each; a weapon or armour (an item with bonus lists in it) is also one
    entry per version, its bonus IDs joined by ":" as the scans' links give them
    (measured the same, 2026-12-01: 1,596 gear items, the same in both)."""
    cfg = settings()
    out = list(archived_pages(since, until))
    for house, faction in houses(cfg) if cfg else []:
        for first, path in snaps(house):
            if first < since or (until is not None and first > until):
                continue
            with gzip.open(path, "rt", encoding="utf-8") as f:
                before = int(f.readline().split("\t")[1])
            lag = first - before if before else None
            bands = {BAND[b] - 1: max(0, least - lag) if lag is not None else 0 for b, least in LEAST.items()}
            out.append((f"api:{house}@{first}", faction, first, bands, lambda path=path: scan_items(load(path)[1])))
    return out


def scan_items(rows):
    """(items, versions) of market.py's scan shape from a snapshot's rows; equal rows are
    one tuple (four rows in five repeat another's count, price and band, 2026-12-01)."""
    items, versions, same = {}, {}, {}
    gear = {r[1] for r in rows if r[2]}
    for _, item, bonuses, units, each, band in rows:
        row = (units, float(units * each), BAND[band])
        row = same.setdefault(row, row)
        items.setdefault(item, []).append(row)
        if item in gear:
            versions.setdefault((item, bonuses), []).append(row)
    return items, versions


def keep(house, first, before, rows):
    d = os.path.join(DIR, "snap", str(house))
    os.makedirs(d, exist_ok=True)
    path = os.path.join(d, f"{first}.tsv.gz")
    with gzip.open(path + ".part", "wt", encoding="utf-8", newline="\n") as f:
        f.write(f"before\t{before}\n")
        f.writelines("\t".join(str(x) for x in r) + "\n" for r in rows)
    os.replace(path + ".part", path)


def derive(a_rows, b_rows, span, commodities):
    """Each auction of a not in b, and each that stayed with fewer units:
    (kind, relisted, cheapest, commodity, row). Early when its band's least time left at
    a outlasts `span`, the most the pair can cover, else late; filled for one that stayed,
    its row's units the units it lost. `cheapest`: the lowest price each of the item among
    a's auctions still in b (None when none stayed); `commodity`: the item is one of
    `commodities` (bought cheapest first)."""
    b_units = {r[0]: r[3] for r in b_rows}
    a_ids = {r[0] for r in a_rows}
    fresh = Counter((r[1], r[2], r[3], r[4]) for r in b_rows if r[0] not in a_ids)
    cheapest = {}
    for r in a_rows:
        if r[0] in b_units and r[4] > 0 and r[4] < cheapest.get(r[1], r[4] + 1):
            cheapest[r[1]] = r[4]
    out = []
    for r in a_rows:
        low, commodity = cheapest.get(r[1]), r[1] in commodities
        if r[0] in b_units:
            if b_units[r[0]] < r[3]:
                out.append(("filled", False, low, commodity, r[:3] + (r[3] - b_units[r[0]],) + r[4:]))
            continue
        kind = "early" if span is not None and LEAST.get(r[5], 0) > span else "late"
        key = (r[1], r[2], r[3], r[4])
        relisted = fresh[key] > 0
        if relisted:
            fresh[key] -= 1
        out.append((kind, relisted, low, commodity, r))
    return out


SIDES = ("filled", "cheap", "dear", "alone")


def side(kind, cheapest, row):
    """Which of SIDES a departure (a `derive` line) is, by the prices of the pair: "filled",
    units bought out of an auction that stayed (its quantity falls only by a purchase);
    "cheap", gone early at or under the cheapest auction of its item that stayed through the
    pair (buy-consistent: the house fills the cheapest first; a cancel at the floor looks the
    same); "dear", gone early above a cheaper one that stayed (a commodity's was cancelled,
    never bought; an item that is not a commodity is bought by the buyer's pick, so this
    proves nothing for it); "alone", gone early with none of its item staying to compare.
    None for one that may have run out (late), one with no buyout, and a line from before
    the cheapest was recorded (2026-12-02)."""
    if kind == "filled":
        return "filled"
    if kind != "early" or row[4] <= 0 or cheapest is False:
        return None
    if cheapest is None:
        return "alone"
    return "cheap" if row[4] <= cheapest else "dear"


def record(house, a_first, b_first, span, left):
    day = time.strftime("%Y-%m-%d", time.localtime(b_first))
    d = os.path.join(DIR, "left", str(house))
    os.makedirs(d, exist_ok=True)
    with open(os.path.join(d, day + ".tsv"), "a", encoding="utf-8", newline="\n") as f:
        f.writelines(f"{a_first}\t{b_first}\t{span}\t{kind}\t{int(relisted)}\t" + "\t".join(str(x) for x in r)
                     + f"\t{'' if low is None else low}\t{int(commodity)}\n"
                     for kind, relisted, low, commodity, r in left)


def fetched(house):
    """[(time asked, hash, auctions)] of every fetch of the house kept."""
    try:
        lines = open(os.path.join(DIR, f"fetches-{house}.log"), encoding="utf-8").read().split("\n")
    except FileNotFoundError:
        return []
    return [(int(t), h, int(n)) for t, h, n in (l.split("\t") for l in lines if l)]


def fetch_house(cfg, house):
    asked = int(time.time())
    rows, commodities = snapshot(cfg, house)
    h = digest(rows)
    history = fetched(house)
    with open(os.path.join(DIR, f"fetches-{house}.log"), "a", encoding="utf-8", newline="\n") as f:
        f.write(f"{asked}\t{h}\t{len(rows)}\n")
    if history and history[-1][1] == h:
        return f"{house}: unchanged since {time.strftime('%H:%M', time.localtime(history[-1][0]))}"
    before = history[-1][0] if history else 0
    kept = snaps(house)
    keep(house, asked, before, rows)
    if not kept:
        return f"{house}: first snapshot, {len(rows)} auctions"
    a_first, a_path = kept[-1]
    a_before, a_rows = load(a_path)
    # every new content is kept, so a is the content just before this one: a's moment is
    # after a_before and b's at or before `asked`, so the pair spans at most asked -
    # a_before; unknown when a was the first snapshot (no fetch before it)
    span = asked - a_before if a_before else None
    left = derive(a_rows, rows, span, commodities)
    record(house, a_first, asked, span, left)
    hist_record(house, asked, a_rows, rows, span, left)
    kinds = Counter(k for k, *_ in left)
    return (f"{house}: {len(rows)} auctions; since {time.strftime('%H:%M', time.localtime(a_first))} "
            f"(at most {span / 3600:.1f} h): {kinds['early'] + kinds['late']} left, {kinds['early']} early, "
            f"{kinds['filled']} filled" if span else
            f"{house}: {len(rows)} auctions; {kinds['early'] + kinds['late']} left since the last, the span unknown")


def discard(path):
    """Remove an expired file. One another process has open (a tool reading a snapshot as it
    is pruned: Windows refuses, WinError 32; crash.log 2026-12-04) is left for the next prune,
    never fatal to the tick: True when removed."""
    try:
        os.remove(path)
        return True
    except PermissionError:
        return False


def prune():
    """Every snapshot, history and left file past keeping removed; one still open elsewhere is
    removed by a later prune. Returns how many were left that way."""
    now = time.time()
    held = 0
    for house in os.listdir(os.path.join(DIR, "snap")) if os.path.isdir(os.path.join(DIR, "snap")) else []:
        kept = snaps(int(house))
        for first, path in kept:
            if kept[-1][0] - first > MED_H * 3600 or now - first > KEEP_DAYS * 86400:
                held += not discard(path)
    hist = os.path.join(DIR, "hist")
    for house in os.listdir(hist) if os.path.isdir(hist) else []:
        for first, path in hist_since(int(house), 0):
            if now - first > KEEP_DAYS * 86400:
                held += not discard(path)
    left = os.path.join(DIR, "left")
    for house in os.listdir(left) if os.path.isdir(left) else []:
        for name in os.listdir(os.path.join(left, house)):
            day = time.mktime(time.strptime(name[:10], "%Y-%m-%d"))
            if now - day > (KEEP_DAYS - 1) * 86400:
                held += not discard(os.path.join(left, house, name))
    return held
    for name in os.listdir(DIR):
        if name.startswith("fetches-") and name.endswith(".log"):
            path = os.path.join(DIR, name)
            lines = [l for l in open(path, encoding="utf-8").read().split("\n") if l and now - int(l.split("\t")[0]) <= KEEP_DAYS * 86400]
            write(path, "".join(l + "\n" for l in lines))


def fetch():
    cfg = settings()
    if not cfg:
        print("no client in %s: client_id and client_secret" % os.path.join(BASE, "blizzard.toml"))
        return 1
    os.makedirs(DIR, exist_ok=True)
    failed = 0
    for house, faction in houses(cfg):
        try:
            print(f"{faction} " + fetch_house(cfg, house))
        except Exception as e:  # one house failing never stops the others
            print(f"{faction} {house}: {type(e).__name__}: {e}")
            failed += 1
    prune()
    return 1 if failed else 0


def demand(house, hours=24, now=None):
    """Per-item departures over the last `hours` and hours covered. A partial fill proves
    a purchase even across a long gap. Side counts and filled + cheap statistics use only
    pairs spanning under LONG's least time left, since longer gaps hide early departures."""
    now = int(time.time()) if now is None else now
    since = now - hours * 3600
    pairs, bought, copper = set(), Counter(), Counter()
    prices, units = defaultdict(list), defaultdict(Counter)
    for a, b, span, kind, _, r, low, _ in departures(house, since, now):
        item, qty, price = r[1], r[3], r[4]
        if kind == "filled" and qty > 0 and price > 0:
            bought[item] += qty
            copper[item] += qty * price
        if span is None or span >= LEAST["LONG"]:
            continue
        pairs.add((a, b))
        got = side(kind, low, r)
        if got:
            units[item][got] += qty
            if got in ("filled", "cheap"):
                prices[item] += [price] * qty
    covered = sum(b - max(a, since) for a, b in pairs) / 3600
    out = {}
    for item in sorted(units.keys() | bought.keys()):
        n = units[item]
        each = prices[item]
        each.sort()
        out[item] = {**{s: n[s] for s in SIDES}, "clearing_copper": copper[item] / bought[item] if bought[item] else None,
                     "bc_mean_copper": round(sum(each) / len(each)) if each else None,
                     "bc_median_copper": each[len(each) // 2] if each else None}
    return out, covered


DEMAND_COLUMNS = ("filled_day", "cheap_day", "dear_day", "alone_day", "bc_mean_copper", "bc_median_copper")


def demand_row(cell, covered):
    """DEMAND_COLUMNS of one item's `demand` cell (None with none) over `covered` hours: each
    side's units a day, and the mean and median copper each of filled and cheap."""
    cell = cell or {}
    rate = lambda s: round(cell.get(s, 0) / covered * 24, 1) if covered else None  # noqa: E731
    return {"filled_day": rate("filled"), "cheap_day": rate("cheap"), "dear_day": rate("dear"),
            "alone_day": rate("alone"), "bc_mean_copper": cell.get("bc_mean_copper"), "bc_median_copper": cell.get("bc_median_copper")}


def demand_lua(cfg, now):
    """Last day's confirmed clearing price and the tooltip's wider filled + cheap sample."""
    out = ["-- written by tools/auctions.py from Blizzard's auction data; never edited by hand",
           f"WowCompanionMarketDemand = {{ at = {int(now)},"]
    items = set()
    for house, faction in houses(cfg):
        got, _ = demand(house, now=now)
        out.append(f"{faction} = {{")
        for item, cell in got.items():
            n = cell["filled"] + cell["cheap"]
            clearing = cell["clearing_copper"]
            if n or clearing:
                items.add(item)
                out.append(f"[{item}] = {{ units={n}, median={cell['bc_median_copper'] or 'nil'}, clearing={clearing or 'nil'} }},")
        out.append("},")
    out.append("}")
    return "\n".join(out) + "\n", len(items)


def sales_lua(cfg, now=None):
    """Write demand and house reads to Market's Sales.lua for reload."""
    now = int(time.time()) if now is None else now
    folder = game.addons()
    if not folder or not os.path.isdir(os.path.join(folder, "WowCompanion_Market")):
        return None
    path = os.path.join(folder, "WowCompanion_Market", "Sales.lua")
    summary, count = demand_lua(cfg, now)
    save = saves.saved("WowCompanion_Market")
    history = save.variables.get("WowCompanionMarketDB", {}).get("history", {}) if save else {}
    api = api_lua(cfg, now, history)
    cat = catalogue(api, history, folder)
    write(path, summary + api + cat)
    return path, count


HIST_DAYS = 2  # days of history records written for the game (Market's MIN_DAYS is 1)


def hist_path(house, first):
    return os.path.join(DIR, "hist", str(house), f"{first}.tsv")


def hist_record(house, first, a_rows, b_rows, span, left):
    """api/hist/<house>/<first>.tsv: the snapshot as one record of Market.lua's history
    per item (WowCompanionMarketDB.history), so the game reads Blizzard's snapshots as
    it reads its own scans. A line: item, low (its lowest price each, 0 with none
    listed), the units gone early and not relisted by price each ("each:units ...", the
    auction IDs proving them where a scan's band rule estimates), eligible (the units of
    the snapshot before whose band outlasted the span, those that could prove a
    departure), stock (all it listed), gap (the span; 0 when none was eligible). Kept
    KEEP_DAYS, as the departures are."""
    low, stock, eligible, gone = {}, Counter(), Counter(), defaultdict(Counter)
    for _, item, _, units, each, _ in b_rows:
        if each > 0 and (item not in low or each < low[item]):
            low[item] = each
    for _, item, _, units, each, band in a_rows:
        stock[item] += units
        if span is not None and LEAST.get(band, 0) > span:
            eligible[item] += units
    for kind, relisted, _, _, r in left:
        if kind == "early" and not relisted and r[4] > 0:
            gone[r[1]][r[4]] += r[3]
    lines = []
    for item in sorted(set(low) | set(eligible)):
        el = eligible[item]
        pairs = " ".join(f"{each}:{n}" for each, n in sorted(gone[item].items()))
        lines.append(f"{item}\t{low.get(item, 0)}\t{pairs}\t{el}\t{stock[item]}\t{span if el else 0}\n")
    path = hist_path(house, first)
    os.makedirs(os.path.dirname(path), exist_ok=True)
    write(path, "".join(lines))


def hist_backfill(house):
    """The history records of every kept snapshot pair that has none yet."""
    kept = snaps(house)
    pending = [(a, b) for a, b in zip(kept, kept[1:]) if not os.path.exists(hist_path(house, b[0]))]
    if not pending:
        return 0
    by_pair = defaultdict(list)
    for a, b, span, kind, relisted, r, low, commodity in departures(house, pending[0][1][0]):
        by_pair[b].append((kind, relisted, low, commodity, r))
    for (a_first, a_path), (b_first, b_path) in pending:
        a_before, a_rows = load(a_path)
        _, b_rows = load(b_path)
        span = b_first - a_before if a_before else None
        hist_record(house, b_first, a_rows, b_rows, span, by_pair.get(b_first, []))
    return len(pending)


def hist_since(house, since):
    """[(first, path)] of the house's history records from `since` on, oldest first."""
    d = os.path.join(DIR, "hist", str(house))
    if not os.path.isdir(d):
        return []
    return sorted((int(n[:-4]), os.path.join(d, n)) for n in os.listdir(d)
                  if n.endswith(".tsv") and n[:-4].isdigit() and int(n[:-4]) >= since)


def hist_counts(house):
    """{first: how many items that snapshot listed} for every history record kept of the house (a
    line with a price is an item listed). Counted once a record and kept beside them
    (hist/<house>/counts.tsv): the game is told every kept read's time and size at every tick, and
    reading a month of records for that each time would take the tick's whole time."""
    path = os.path.join(DIR, "hist", str(house), "counts.tsv")
    known = {}
    if os.path.exists(path):
        for line in open(path, encoding="utf-8"):
            first, n = line.split("\t")
            known[int(first)] = int(n)
    kept = dict(hist_since(house, 0))
    out = {first: known[first] for first in kept if first in known}
    for first, p in kept.items():
        if first not in out:
            out[first] = sum(1 for line in open(p, encoding="utf-8") if line.split("\t")[1] != "0")
    if out != known:
        os.makedirs(os.path.dirname(path), exist_ok=True)
        write(path, "".join(f"{first}\t{n}\n" for first, n in sorted(out.items())))
    return out


def api_lua(cfg, now, history):
    """WowCompanionMarketAPI, Lua for the game (written into Sales.lua, which the toc
    already loads): per faction house, Blizzard's newest snapshot as a scan of Market's
    shape (`scan`, id `api:<house>@<first>`) and the history records after the game's
    own newest and within HIST_DAYS (`history`, Market's { times, items }), and every kept
    snapshot's time with how many items it listed (`reads`, no prices: megabytes less), so the
    Prices tab and every reader of WC.Market sees the houses as they were within the
    hour with no scan in the game (Market.lua reads the game's and these together)."""
    newest = {house: max(row["times"]) for house, row in history.items() if row.get("times")}
    out = [f"WowCompanionMarketAPI = {{ at = {int(now)}, houses = {{"]
    # the houses played: the neutral one, the faction played last, and any the game
    # scanned within a week (another faction's alone is megabytes no one reads)
    played = {"Neutral", game.faction()} | {f for f, t in newest.items() if now - t < 7 * 86400}
    for house, faction in houses(cfg):
        kept = snaps(house)
        if not kept or faction not in played:
            continue
        hist_backfill(house)
        first, path = kept[-1]
        before, rows = load(path)
        lag = first - before if before else None
        bands = ", ".join(f"[{BAND[b] - 1}] = {max(0, least - lag) if lag is not None else 0}" for b, least in LEAST.items())
        gear = {r[1] for r in rows if r[2]}
        items = defaultdict(list)
        for _, item, bonuses, units, each, band in rows:
            row = f"{units},{units * each},{BAND.get(band, 0)}"
            if item in gear and bonuses:
                row += "," + bonuses
            items[item].append(row)
        out.append(f'{faction} = {{ scan = {{ id = "api:{house}@{first}", house = "{faction}", taken = {first}, '
                   f"n = {len(rows)}, versions = 1, api = true, bands = {{ {bands} }}, items = {{")
        out.append(pages((item, ";".join(r)) for item, r in sorted(items.items())))
        out.append("} },")
        since = max(int(now) - HIST_DAYS * 86400, newest.get(faction, 0) + 1)
        recs = hist_since(house, since)
        per = defaultdict(list)
        for taken, p in recs:
            for line in open(p, encoding="utf-8"):
                item, low, pairs, el, stock, gap = line.rstrip("\n").split("\t")
                per[int(item)].append(f"{taken},{low},{pairs},{el},{stock},{gap}")
        # every kept read's time and how many items it listed, with no prices: a list of the
        # house's reads that left out the ones before the game's newest scan would be untrue
        counts = hist_counts(house)
        out.append("reads = { " + ", ".join(f"[{t}] = {n}" for t, n in sorted(counts.items())) + " },")
        out.append("history = { times = { " + ", ".join(str(t) for t, _ in recs) + " }, items = {")
        out.append(pages((item, ";".join(r)) for item, r in sorted(per.items())))
        out.append("} } },")
    out.append("} }")
    return "\n".join(out) + "\n"


def tick():
    """The watcher's call every few minutes: fetch the houses when due, then the
    tooltip's file. One at a time (a tick outlives a watcher that quits mid-fetch)."""
    cfg = settings()
    if not cfg:
        return 0
    os.makedirs(DIR, exist_ok=True)
    lock = os.path.join(DIR, "tick.lock")
    try:
        fd = os.open(lock, os.O_CREAT | os.O_EXCL | os.O_WRONLY)
    except FileExistsError:
        if time.time() - os.path.getmtime(lock) < 1800:
            return 0
        os.remove(lock)
        fd = os.open(lock, os.O_CREAT | os.O_EXCL | os.O_WRONLY)
    try:
        os.close(fd)
        due = [h for h, _ in houses(cfg) if not fetched(h) or time.time() - fetched(h)[-1][0] >= FETCH_EVERY - 30]
        if not due:
            return 0
        failed = 0
        for house, faction in houses(cfg):
            if house in due:
                try:
                    said = fetch_house(cfg, house)
                    print(f"{faction} " + said)
                    # new content of the faction played's house: the watcher wakes the
                    # scan_watch conversation with it while the game runs (src/auctions.rs)
                    if "unchanged" not in said and faction == game.faction():
                        print(f"WAKE api:{house}@{snaps(house)[-1][0]}")
                except Exception as e:
                    print(f"{faction} {house}: {type(e).__name__}: {e}")
                    failed += 1
        held = prune()
        if held:
            print(f"prune: {held} expired files still open elsewhere, left for the next tick")
        made = sales_lua(cfg)
        if made:
            print(f"tooltips: {made[1]} items in {made[0]}")
        return 1 if failed else 0
    finally:
        os.remove(lock)


def departures(house, since, until=None):
    """Yield (a, b, span, kind, relisted, row, cheapest, commodity) by observation time b.
    cheapest is None with no survivor, False when it was not recorded."""
    d = os.path.join(DIR, "left", str(house))
    first = time.strftime("%Y-%m-%d.tsv", time.localtime(since))
    last = time.strftime("%Y-%m-%d.tsv", time.localtime(until)) if until is not None else None
    for name in sorted(os.listdir(d)) if os.path.isdir(d) else []:
        if name < first or last and name > last:
            continue
        for line in open(os.path.join(d, name), encoding="utf-8"):
            f = line.rstrip("\n").split("\t")
            b = int(f[1])
            if b < since or until is not None and b > until:
                continue
            kept = len(f) > 11
            yield (int(f[0]), b, None if f[2] == "None" else int(f[2]), f[3], f[4] == "1",
                   (int(f[5]), int(f[6]), f[7], int(f[8]), int(f[9]), f[10]),
                   (int(f[11]) if f[11] else None) if kept else False, f[12] == "1" if kept else None)


def house_of(name):
    """The house id of a faction's house in the ruleset set, None with none set."""
    cfg = settings()
    return dict((f.lower(), h) for h, f in houses(cfg)).get(name.lower()) if cfg else None


LABELS = (("filled", "filled: bought out of an auction that stayed"),
          ("cheap", "cheap: gone early at or under the cheapest that stayed (buy-consistent; a cancel at the floor looks the same)"),
          ("dear", "dear: gone early above a cheaper one that stayed (a commodity's: cancelled)"),
          ("alone", "alone: gone early with none of it staying to compare"),
          (None, "late, no buyout, or recorded before the split"))


def gone(wanted, house=None, hours=24):
    house = house or game.house()
    hid = house_of(house)
    rows = list(departures(hid, time.time() - hours * 3600))
    rates, covered = demand(hid, hours)
    print(f"{house} ({hid}): the last {hours} h; a day = over the {covered:.1f} h of snapshot pairs spanning under "
          f"{LEAST['LONG'] // 3600} h (`demand`); the units below are of every pair")
    for w in wanted:
        item = int(w) if w.isdigit() else (itemdb.named(w) or [None])[0]
        if item is None:
            print(f"== {w}: no item by that name")
            continue
        mine = [x for x in rows if x[5][1] == item]
        commodity = next((x[7] for x in mine if x[7] is not None), None)
        print(f"== {itemdb.name(item) or item} ({item})" + {True: ", a commodity", False: ", not a commodity (bought by pick)",
                                                       None: ""}[commodity])
        if not mine:
            print("   nothing left")
            continue
        r = rates.get(item)
        if r and covered:
            print("   a day: " + ", ".join(f"{s} {r[s] / covered * 24:.0f}" for s in SIDES)
                  + "; filled and cheap, each: mean %s, median %s" % tuple(
                      "-" if r[k] is None else game.money(r[k]) for k in ("bc_mean_copper", "bc_median_copper")))
        by_side = defaultdict(list)
        for x in mine:
            by_side[side(x[3], x[6], x[5])].append(x)
        for key, label in LABELS:
            k = by_side[key]
            if not k:
                continue
            by_price = Counter()
            for x in k:
                by_price[x[5][4]] += x[5][3]
            print(f"   {label}: {sum(x[5][3] for x in k)} units in {len(k)} auctions; "
                  f"each x units: " + ", ".join(f"{game.money(p)} x{n}" for p, n in sorted(by_price.items())[:12]))


def status():
    cfg = settings()
    if not cfg:
        print("client: none (the setup window's Auction data)")
        return
    print(f"client: set; region {cfg['region']}, ruleset {cfg['ruleset']}")
    for house, faction in houses(cfg):
        f = fetched(house)
        changes = [t for (t, h, _), prev in zip(f, [None] + f[:-1]) if not prev or prev[1] != h]
        kept = snaps(house)
        print(f"{faction} {house}: {len(f)} fetches, {len(changes)} with new content, last "
              f"{time.strftime('%m-%d %H:%M', time.localtime(f[-1][0])) if f else 'never'}; {len(kept)} snapshots kept")
        if len(changes) > 1:
            gaps = [(b - a) / 60 for a, b in zip(changes, changes[1:])]
            print("   minutes between new content: " + " ".join(f"{g:.0f}" for g in gaps[-12:]))
            print("   new content first seen at minute: " + " ".join(time.strftime("%M", time.localtime(t)) for t in changes[-12:]))


def last():
    cfg = settings()
    if not cfg:
        print("no client set (the setup window's Auction data)")
        return
    ages = []
    for house, faction in houses(cfg):
        f = fetched(house)
        ages.append(f"{faction} {(time.time() - f[-1][0]) / 60:.0f} min ago" if f else f"{faction} never")
    print(", ".join(ages))


def test():
    """The setup window's Test: one snapshot of the house of the faction played (the
    neutral one before the game's first export names it), counted and not kept."""
    import urllib.error
    cfg = settings()
    if not cfg:
        print(f"Not set: {os.path.join(BASE, 'blizzard.toml')} needs the client ID and secret, the region and the ruleset.")
        return 1
    played = game.faction()
    house, faction = next((h, f) for h, f in houses(cfg) if f == (played or "Neutral"))
    try:
        rows, _ = snapshot(cfg, house)
    except urllib.error.HTTPError as e:
        if e.url.startswith("https://oauth."):
            print(f"Blizzard refused the client ID and secret ({e.code}): check them at develop.battle.net.")
        elif e.code == 404:
            print(f"Blizzard has no house {house} for region {cfg['region']} and ruleset {cfg['ruleset']} (404).")
        else:
            print(f"Blizzard answered {e.code} {e.reason}.")
        return 1
    except (urllib.error.URLError, OSError) as e:
        print(f"Could not reach Blizzard: {getattr(e, 'reason', e)}.")
        return 1
    print(f"Works: the {faction} house ({house}) of ruleset {cfg['ruleset']} in {cfg['region'].upper()} has "
          f"{len(rows):,} auctions of {len({r[1] for r in rows}):,} items, {sum(r[3] for r in rows):,} units."
          + ("" if played else " (The game has not said your faction yet, so this was the neutral house.)"))
    return 0


if __name__ == "__main__":
    args = sys.argv[1:]
    if args[:1] == ["fetch"]:
        sys.exit(fetch())
    elif args[:1] == ["test"]:
        sys.exit(test())
    elif args[:1] == ["tick"]:
        sys.exit(tick())
    elif args[:1] == ["status"]:
        status()
    elif args[:1] == ["last"]:
        last()
    elif args[:1] == ["gone"] and len(args) > 1:
        rest, house, hours = args[1:], None, 24
        if "--house" in rest:
            i = rest.index("--house")
            house = rest[i + 1]
            del rest[i:i + 2]
        if "--hours" in rest:
            i = rest.index("--hours")
            hours = float(rest[i + 1])
            del rest[i:i + 2]
        gone(rest, house, hours)
    else:
        print(__doc__)
