"""Every craft the client knows, priced at a house: facts in columns, for the reader to filter
and sort.

    python -I tools/crafts.py [house] [--skill NAME] [--rank LO-HI] [--min-demand N] [--known]
                              [--sort COLUMN]

Writes every craft to a file, one row each, tab-separated (its path printed), then prints
the rows the filters keep, all of them, sorted by --sort (numbers highest first, blanks
last; else by skill and rank). With no filter it prints only the file's path and columns.
  --skill      a profession (Leatherworking), or "item" for crafts made by using an item that
               needs no skill
  --rank       learn rank (else yellow) from LO to HI
  --min-demand the product's filled_day + cheap_day at least N
  --known      only what the character in game knows (a recipe) or holds in bags or bank (the
               item a craft uses, the Salt Shaker), read live through the data strip (the
               running companion, out of a fight); its professions' ranks are printed

The crafts are tools/gamedata.py's (`crafts`: every recipe of a profession that uses or makes
an item, and every item whose use makes one, the Salt Shaker). Per craft: spell, name, skill,
learn (the rank the item teaching it or the item used needs, else the lowest a trainer Harvest
saw asks; blank when neither says), yellow, grey, how (taught by an
item, a trainer Harvest saw, with the profession, or by using an item), cooldown_h and shared
(the category whose cooldown it shares: the transmutes), makes, qty (how many one craft makes).

Prices, copper each, from the house's newest scan (tools/market.py: the game's scans and
Blizzard's snapshots): out_floor (the product's cheapest listing), out_listed (units listed);
cost (one craft's reagents, each at the cheaper of the book walked for its count and a vendor
with unlimited stock: Harvest's lists, seen on Forever, else the Classic database's,
unverified on Forever; `inputs` names which, ? where neither has it and cost is blank);
margin = qty x out_floor x (1 - the house's cut) - cost, before the deposit; margin_bc the same
at bc_mean; margin_day = margin x 24 / cooldown_h, the most the cooldown lets one character make
a day, for a cooldown longer than the global cooldown (1.5 s, which every cast waits anyway).

The product's demand, units per 24 h of Blizzard's snapshot pairs (tools/auctions.py, which
gives each auction its ID):
  filled_day  bought out of auctions that stayed (a staying auction's quantity falls only by a
              purchase)
  cheap_day   auctions gone early at or under the cheapest auction of the item that stayed
              through the pair: buy-consistent (the house fills the cheapest first), though a
              cancel at the floor counts too
  dear_day    gone early above a cheaper one that stayed: cancelled, never bought
  alone_day   gone early with nothing of the item staying to compare: bought or cancelled
  bc_mean     the mean copper each of filled and cheap
A pair counts when it spans under LONG's least time left (2 h), so a long auction gone early is
proven gone early; a short or medium auction never is, so the counts leave out what sold from
those. The hours covered are printed.
"""
import os
import subprocess
import sys
import time
from collections import defaultdict

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import auctions  # noqa: E402
import farm  # noqa: E402
import game  # noqa: E402
import gamedata as gd  # noqa: E402
import harvest  # noqa: E402
import market  # noqa: E402

COLUMNS = ("spell", "name", "skill", "learn", "yellow", "grey", "how", "cooldown_h", "shared", "makes",
           "makes_name", "qty", "out_floor", "out_listed", "filled_day", "cheap_day", "dear_day", "alone_day",
           "bc_mean", "cost", "margin", "margin_bc", "margin_day", "known", "inputs")
HOURS = 48
GCD = 1500


# --- demand -----------------------------------------------------------------------------------------

def pair_demand(a, b, span, out):
    """Add one snapshot pair's departures to out {item: [filled, cheap, dear, alone, copper]}:
    a and b are {auction id: (id, item, bonuses, units, each, band)}, span the most the pair
    can cover (seconds)."""
    stayed = {}
    for i, r in a.items():
        if i in b:
            stayed[r[1]] = min(stayed.get(r[1], r[4]), r[4])
            fell = r[3] - b[i][3]
            if fell > 0:
                o = out[r[1]]
                o[0] += fell
                o[4] += fell * r[4]
    for i, r in a.items():
        if i in b or auctions.LEAST.get(r[5], 0) <= span:
            continue
        o = out[r[1]]
        floor = stayed.get(r[1])
        if floor is None:
            o[3] += r[3]
        elif r[4] <= floor:
            o[1] += r[3]
            o[4] += r[3] * r[4]
        else:
            o[2] += r[3]


def demand(house_id, hours=HOURS):
    """({item: [filled, cheap, dear, alone, copper]}, hours covered) over the house's snapshot
    pairs of the last `hours` that span under LONG's least time left."""
    snaps = auctions.snaps(house_id)
    if not snaps:
        return {}, 0.0
    since = snaps[-1][0] - hours * 3600
    out, covered, prev = defaultdict(lambda: [0, 0, 0, 0, 0]), 0.0, None
    for first, path in snaps:
        if first < since:
            continue
        before, rows = auctions.load(path)
        cur = {r[0]: r for r in rows}
        if prev and prev[1] and first - prev[1] < auctions.LEAST["LONG"]:
            pair_demand(prev[2], cur, first - prev[1], out)
            covered += (first - prev[0]) / 3600
        prev = (first, before, cur)
    return out, covered


# --- prices -----------------------------------------------------------------------------------------

def walk(levels, n):
    """Copper for n off a book [(each, units)] cheapest first; None when it holds fewer."""
    total = 0
    for each, units in levels:
        take = min(n, units)
        total, n = total + take * each, n - take
        if n <= 0:
            return total
    return None


def vendors():
    """{item: (copper each, where)}: the cheapest unlimited offer for gold alone, Harvest's lists
    (seen on Forever) first, the Classic database's where Harvest saw none."""
    out = {}
    for npc, rows in harvest.vendors(harvest.read()).items():
        for item, r in rows.items():
            if r["stock"] == -1 and not r["items"] and not r["currencies"] and r["price"] > 0:
                each = r["price"] / max(1, r["stack"])
                if str(item) not in out or each < out[str(item)][0]:
                    out[str(item)] = (each, "vendor npc %d" % npc)
    sparse = gd.sparse()
    for npc, item, stock in farm.classic_db()["vendor"]:
        r = sparse.get(str(item))
        if stock == 0 and r and str(item) not in out and int(r["BuyPrice"]) > 0:
            out[str(item)] = (int(r["BuyPrice"]) / max(1, int(r["VendorStackCount"] or 1)), "vendor (Classic db)")
    return out


def reagent_cost(reagents, book, shops, names):
    """(copper for one craft or None, the inputs as text)."""
    total, parts = 0, []
    for item, n in reagents:
        ah = walk(book.get(int(item), []), n)
        shop = shops.get(item)
        if shop and (ah is None or shop[0] * n <= ah):
            price, where = shop[0] * n, shop[1]
        elif ah is not None:
            price, where = ah, "house"
        else:
            total, price, where = None, None, "?"
        if total is not None:
            total += price
        parts.append("%s x%g %s%s" % (names.get(item, item), n, "" if price is None else money(price) + " ", where))
    return total, "; ".join(parts)


def money(c):
    c = round(c)
    if abs(c) >= 10000:
        return "%.2fg" % (c / 1e4)
    if abs(c) >= 100:
        return "%.1fs" % (c / 100)
    return "%dc" % c


# --- the character ----------------------------------------------------------------------------------

KNOWN_LUA = """local o = {}
for _, i in pairs({GetProfessions()}) do
  local name, _, rank = GetProfessionInfo(i)
  o[#o+1] = 'skill ' .. rank .. ' ' .. name
end
local k = {}
for _, s in ipairs({%s}) do
  if (IsPlayerSpell and IsPlayerSpell(s)) or C_SpellBook.IsSpellKnown(s) then k[#k+1] = s end
end
for _, i in ipairs({%s}) do
  if C_Item.GetItemCount(i, true) > 0 then k[#k+1] = 'i' .. i end
end
o[#o+1] = 'known ' .. table.concat(k, ' ')
WowCompanion_Strip.Send(UnitName('player') .. '\\n' .. table.concat(o, '\\n'))
"""


def known(spells, items):
    """(the character's name and professions as text, {spell known, "i<item>" held}) read live
    through the strip."""
    base = os.path.join(gd.HOME, "bin")
    exes = sorted(os.path.join(base, d, f) for d in os.listdir(base) if d.startswith("companion-")
                  for f in os.listdir(os.path.join(base, d)) if f.startswith("companion-") and f.endswith(".exe"))
    if not exes:
        sys.exit("--known reads the game through the running companion: none in " + base)
    lua = KNOWN_LUA % (",".join(sorted(spells, key=int)), ",".join(sorted(items, key=int)))
    out = subprocess.run([exes[-1], "strip", "--send", lua, "30"], capture_output=True, text=True,
                         encoding="utf-8", timeout=60).stdout
    lines = out.strip().splitlines()
    got = next((l.split()[1:] for l in lines if l.startswith("known")), None)
    if got is None:
        sys.exit("the game did not answer (is the companion running and the game out of a fight?):\n" + out)
    who = [l for l in lines if not l.startswith("known")]
    return ", ".join(who), set(got)


# --- the table --------------------------------------------------------------------------------------

def rows(house):
    names = gd.names("item")
    trainers = harvest.trainers(harvest.read())
    lst = sorted((s for s in market.scans(int(time.time()) - 3 * 86400).values()
                  if s["house"].lower() == house.lower()), key=lambda s: s["taken"])
    if not lst:
        sys.exit("%s: no scan in the last 3 days" % house)
    newest = lst[-1]
    book = {item: market.levels(r) for item, r in newest["items"].items()}
    hid = auctions.house_of(house)
    dem, covered = demand(hid) if hid else ({}, 0.0)
    shops = vendors()
    cut = market.CUT.get(house, 0.05)
    return [row_of(c, book, dem, covered, shops, names, trainers, cut) for c in gd.crafts().values()], newest, covered


def row_of(c, book, dem, covered, shops, names, trainers, cut):
    """A craft's row: gamedata's craft priced on book {item: [(each, units)]}, its product's
    demand from dem (`demand`) over `covered` hours, vendors' shops (`vendors`), the house's cut."""
    how = ["item %s (%s)" % (i, names.get(i, "?")) for i in c["taught"]]
    taught = [(npc, t[int(c["spell"])]["rank"]) for npc, t in sorted(trainers.items()) if int(c["spell"]) in t]
    how += ["trainer npc %d (rank %s)" % t for t in taught]
    ranks = [rank for _, rank in taught if rank is not None]
    if c["acquire"] == "1":
        how.append("with the profession")
    if c["used"]:
        how.append("using item %s (%s)" % (c["used"], names.get(c["used"], "?")))
    cost, inputs = reagent_cost(c["reagents"], book, shops, names)
    row = dict(spell=c["spell"], name=c["name"], skill=c["skill"] or ("item" if c["used"] else ""),
               used=c["used"], learn=c["learn"] if c["learn"] is not None else min(ranks, default=None), yellow=c["yellow"], grey=c["grey"], how="; ".join(how) or "none seen",
               cooldown_h=float("%.3g" % (c["cooldown"] / 3.6e6)) if c["cooldown"] else None, shared=c["shared"],
               cost=None if cost is None else round(cost), inputs=inputs)
    if c["makes"]:
        (item, qty), = c["makes"]
        lv = book.get(int(item), [])
        filled, cheap, dear, alone, copper = dem.get(int(item), (0, 0, 0, 0, 0))
        per = (lambda n: round(n * 24 / covered, 1)) if covered else (lambda n: None)
        row.update(makes=item, makes_name=names.get(item, "?"), qty=qty,
                   out_floor=lv[0][0] if lv else None, out_listed=sum(n for _, n in lv),
                   filled_day=per(filled), cheap_day=per(cheap), dear_day=per(dear), alone_day=per(alone),
                   bc_mean=round(copper / (filled + cheap)) if filled + cheap else None)
        if cost is not None and lv:
            row["margin"] = round(qty * lv[0][0] * (1 - cut) - cost)
            if c["cooldown"] > GCD:
                row["margin_day"] = round(row["margin"] * 86400000 / c["cooldown"])
        if cost is not None and row["bc_mean"]:
            row["margin_bc"] = round(qty * row["bc_mean"] * (1 - cut) - cost)
    return row


def main(argv):
    flags, args, it = {}, [], iter(argv)
    for a in it:
        if a == "--known":
            flags["known"] = True
        elif a.startswith("--"):
            flags[a[2:]] = next(it, None)
        else:
            args.append(a)
    house = args[0] if args else game.house()
    table, newest, covered = rows(house)
    if "known" in flags:
        who, have = known([r["spell"] for r in table if not r["used"]], {r["used"] for r in table if r["used"]})
        print("in game: " + who)
        for r in table:
            r["known"] = int(("i" + r["used"] if r["used"] else r["spell"]) in have)
    path = os.path.join(os.path.dirname(market.MARKET), "crafts-%s-%d.tsv" % (house.lower(), newest["taken"]))
    with open(path, "w", encoding="utf-8", newline="\n") as f:
        f.write("\t".join(COLUMNS) + "\n")
        for r in table:
            f.write("\t".join("" if r.get(k) is None else str(r[k]) for k in COLUMNS) + "\n")
    print("%s: newest scan %.1f h old; demand from %.1f h of Blizzard's snapshot pairs (the last %d h); cut %d%%"
          % (house, (time.time() - newest["taken"]) / 3600, covered, HOURS, round(market.CUT.get(house, 0.05) * 100)))
    print("   %d crafts, one row each: %s" % (len(table), path))
    print("   columns: " + ", ".join(COLUMNS))
    keep = table
    if flags.get("skill"):
        keep = [r for r in keep if r["skill"].lower() == flags["skill"].lower()]
    if flags.get("rank"):
        lo, hi = (int(x) for x in flags["rank"].split("-"))
        keep = [r for r in keep if lo <= (r["learn"] or r["yellow"] or 0) <= hi]
    if flags.get("min-demand"):
        keep = [r for r in keep if (r.get("filled_day") or 0) + (r.get("cheap_day") or 0) >= float(flags["min-demand"])]
    if "known" in flags:
        keep = [r for r in keep if r["known"]]
    if keep is table and "sort" not in flags:
        return
    col = flags.get("sort")
    if col:
        if col not in COLUMNS:
            sys.exit("no column %s: %s" % (col, ", ".join(COLUMNS)))
        nums = [r for r in keep if isinstance(r.get(col), (int, float))]
        keep = sorted(nums, key=lambda r: -r[col]) + sorted((r for r in keep if r not in nums), key=lambda r: str(r.get(col) or "~"))
    else:
        keep = sorted(keep, key=lambda r: (r["skill"], r["learn"] or r["yellow"] or 0, r["name"]))
    print("%d rows; copper as g/s/c; demand units a day of the product:" % len(keep))
    for r in keep:
        print(line(r))


def line(r):
    def m(k):
        return "-" if r.get(k) is None else money(r[k])

    def n(k):
        return "-" if r.get(k) is None else "%g" % r[k]
    rank = "learn %s, yellow %s" % (n("learn"), n("yellow")) if r["yellow"] is not None else "learn %s" % n("learn")
    head = "%s %s (%s %s; %s)" % (r["spell"], r["name"], r["skill"] or "-", rank, r["how"])
    cd = "; cooldown %s h%s, margin a day %s" % (n("cooldown_h"), " (%s)" % r["shared"] if r["shared"] else "",
                                                  m("margin_day")) if r["cooldown_h"] else ""
    if not r.get("makes"):
        return "%s: makes nothing; cost %s [%s]%s" % (head, m("cost"), r["inputs"], cd)
    return ("%s: makes %d x %s, floor %s, %d listed; a day: filled %s, cheap %s, dear %s, alone %s, bc mean %s; "
            "cost %s [%s]; margin %s, at bc mean %s%s" % (head, r["qty"], r["makes_name"], m("out_floor"), r["out_listed"],
                                                          n("filled_day"), n("cheap_day"), n("dear_day"), n("alone_day"),
                                                          m("bc_mean"), m("cost"), r["inputs"], m("margin"), m("margin_bc"), cd))


if __name__ == "__main__":
    main(sys.argv[1:])
