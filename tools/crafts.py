"""Every craft the client knows, priced at a house: facts in columns, for the reader to filter
and sort.

    python -I tools/guard.py tools/crafts.py [house] [--skill NAME] [--rank LO-HI] [--min-demand N] [--known]
                              [--sort COLUMN] [--stdout]

Unless --stdout, writes every craft to a tab-separated file (its path printed). Prints
the rows the filters keep, all of them, sorted by --sort (numbers highest first, blanks
last; else by skill and rank). With no filter, --stdout prints all rows.
  --skill      a profession by name or ID, or "item" for crafts made by using an item that
               needs no skill
  --rank       learn rank (else yellow) from LO to HI
  --min-demand the product's filled_day + cheap_day at least N
  --known      only what the character in game knows (a recipe) or holds in bags or bank (the
               item a craft uses, the Salt Shaker), read live through the data strip (the
               running companion, out of a fight); its professions' ranks are printed

The crafts are tools/recipes.py's (`crafts`: every recipe of a profession that uses or makes
an item, and every item whose use makes one, the Salt Shaker). Per craft: spell, name, skill,
learn (the rank the item teaching it or the item used needs, else the lowest a trainer Harvest
saw asks; blank when neither says), yellow, grey, how (taught by an
item, a trainer Harvest saw, with the profession, or by using an item), cooldown_h and shared
(the category whose cooldown it shares: the transmutes), makes, qty (how many one craft makes).

The file's prices are copper, each column saying so (`_copper`), and the printed rows say them
in coins (game.money), from the house's newest scan (tools/market.py: the game's scans and
Blizzard's snapshots): out_floor_copper (the product's cheapest listing), out_listed (units listed);
cost_copper is the complete historical replacement estimate, buying whole vendor bundles
or consuming the scan's depth. priced_copper and missing_units disclose incomplete plans.
No bag inventory, current stock or completed sale is inferred.
margin_copper = qty x out_floor_copper x (1 - the house's cut) - cost_copper, before the deposit; margin_bc_copper
the same at bc_mean_copper; margin_day_copper = margin_copper x 24 / cooldown_h, the most the cooldown lets one character make
a day, for a cooldown longer than the global cooldown (1.5 s, which every cast waits anyway).

The product's demand over the last HOURS, units a day by side, from Blizzard's snapshot pairs
(tools/auctions.py `demand`, the one count of it, whose `side` says what each proves):
filled_day, cheap_day (buy-consistent), dear_day (a commodity's cancelled), alone_day, and
bc_mean_copper, bc_median_copper, each unit of filled and cheap. A pair counts when it spans under
LONG's least time left (2 h), so a long auction gone early is proven gone early; a short or
medium auction never is, so those departures are excluded. The hours covered
are printed.
"""
import os
import subprocess
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import auctions  # noqa: E402
import game  # noqa: E402
import harvest  # noqa: E402
import itemdb  # noqa: E402
import market  # noqa: E402
import recipes  # noqa: E402

COLUMNS = ("spell", "name", "skill", "learn", "yellow", "grey", "how", "cooldown_h", "shared", "makes",
           "makes_name", "qty", "out_floor_copper", "out_listed", "filled_day", "cheap_day", "dear_day", "alone_day",
           "bc_mean_copper", "bc_median_copper", "cost_copper", "priced_copper", "missing_units", "net_if_sold_copper", "margin_copper", "margin_bc_copper", "margin_day_copper", "known", "inputs")
HOURS = 48
GCD = 1500


def vendors():
    """Unlimited, coin-only offers at witnessed standing, in whole purchase lots."""
    out = {}
    for npc, rows in harvest.vendors(harvest.read()).items():
        for item, r in rows.items():
            if r["stock"] == -1 and not r["items"] and not r["currencies"] and r["price"] > 0 and r["stack"] > 0:
                out.setdefault(str(item), []).append((r["price"], r["stack"], f"vendor npc {npc}"))
    return out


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
        # Ascending updates can reuse this lot. Descending updates spend it once.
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


def reagent_cost(reagents, book, shops):
    counts = {}
    for item, n in reagents:
        counts[item] = counts.get(item, 0) + n
    total, missing, parts = 0, 0, []
    for item, n in counts.items():
        levels = book.get(int(item), [])
        cost, plan, short = purchase(int(n), levels, shops.get(item, []))
        missing += short
        total += cost
        detail = ", ".join(f"{seller} x{count}" for seller, count, _ in plan)
        if plan:
            detail += " " + game.money(cost)
        if short:
            detail += f" short {short}"
        parts.append(f"{itemdb.name(item) or item} x{n:g} {detail.strip()}")
    return total if any(counts.values()) and missing < sum(counts.values()) else None, missing, "; ".join(parts)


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
    base = os.path.join(game.HOME, "bin")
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

def rows(house, as_of):
    house = house.capitalize()
    trainers = harvest.trainers(harvest.read())
    since = as_of - 3 * 86400
    lst = [s for s in market.scans(since, as_of).values()
           if s["house"] == house and since <= s["taken"] <= as_of]
    if not lst:
        sys.exit("%s: no scan in the last 3 days" % house)
    newest = lst[-1]
    book = {item: market.levels(r) for item, r in newest["items"].items()}
    hid = auctions.house_of(house)
    dem, covered = auctions.demand(hid, HOURS, now=as_of) if hid else ({}, 0.0)
    shops = vendors()
    cut = market.CUT.get(house, 0.05)
    return [row_of(c, book, dem, covered, shops, trainers, cut) for c in recipes.crafts().values()], newest, covered


def row_of(c, book, dem, covered, shops, trainers, cut):
    """A craft's row: gamedata's craft priced on book {item: [(each, units)]}, its product's
    demand from dem (`demand`) over `covered` hours, vendors' shops (`vendors`), the house's cut."""
    how = ["item %s (%s)" % (i, itemdb.name(i) or "?") for i in c["taught"]]
    taught = [(npc, t[int(c["spell"])]["rank"]) for npc, t in sorted(trainers.items()) if int(c["spell"]) in t]
    how += ["trainer npc %d (rank %s)" % t for t in taught]
    ranks = [rank for _, rank in taught if rank is not None]
    if c["acquire"] == "1":
        how.append("with the profession")
    if c["used"]:
        how.append("using item %s (%s)" % (c["used"], itemdb.name(c["used"]) or "?"))
    priced, missing, inputs = reagent_cost(c["reagents"], book, shops)
    cost = None if missing else priced
    row = dict(missing_units=missing, priced_copper=priced, spell=c["spell"], name=c["name"], skill=c["skill"] or ("item" if c["used"] else ""),
               used=c["used"], learn=c["learn"] if c["learn"] is not None else min(ranks, default=None), yellow=c["yellow"], grey=c["grey"], how="; ".join(how) or "none seen",
               cooldown_h=float("%.3g" % (c["cooldown"] / 3.6e6)) if c["cooldown"] else None, shared=c["shared"],
               cost_copper=None if cost is None else round(cost), inputs=inputs)
    if len(c["makes"]) == 1 and c["makes"][0][1] > 0:
        (item, qty), = c["makes"]
        lv = book.get(int(item), [])
        row.update(makes=item, makes_name=itemdb.name(item) or "?", qty=qty,
                   out_floor_copper=lv[0][0] if lv else None, out_listed=sum(n for _, n in lv),
                   **auctions.demand_row(dem.get(int(item)), covered))
        if lv:
            row["net_if_sold_copper"] = int(qty * lv[0][0] * (1 - cut))
        if cost is not None and lv:
            row["margin_copper"] = row["net_if_sold_copper"] - cost
            if c["cooldown"] > GCD:
                row["margin_day_copper"] = round(row["margin_copper"] * 86400000 / c["cooldown"])
        if cost is not None and row["bc_mean_copper"]:
            row["margin_bc_copper"] = round(qty * row["bc_mean_copper"] * (1 - cut) - cost)
    return row


def main(argv):
    flags, args, it = {}, [], iter(argv)
    for a in it:
        if a in ("--known", "--stdout"):
            flags[a[2:]] = True
        elif a.startswith("--"):
            flags[a[2:]] = next(it, None)
        else:
            args.append(a)
    house = (args[0] if args else game.house()).capitalize()
    as_of = market.now()
    table, newest, covered = rows(house, as_of)
    if "known" in flags:
        who, have = known([r["spell"] for r in table if not r["used"]], {r["used"] for r in table if r["used"]})
        print("in game: " + who)
        for r in table:
            r["known"] = int(("i" + r["used"] if r["used"] else r["spell"]) in have)
    print("%s: newest scan %.1f h old; demand from %.1f h of Blizzard's snapshot pairs (the last %d h); cut %d%%"
          % (house, (as_of - newest["taken"]) / 3600, covered, HOURS, round(market.CUT.get(house, 0.05) * 100)))
    print("Historical replacement costs. Projected margins assume all output sells, before deposit losses.")
    if "stdout" not in flags:
        path = os.path.join(os.path.dirname(market.MARKET), "crafts-%s-%d.tsv" % (house.lower(), newest["taken"]))
        with open(path, "w", encoding="utf-8", newline="\n") as f:
            f.write("\t".join(COLUMNS) + "\n")
            for r in table:
                f.write("\t".join("" if r.get(k) is None else str(r[k]) for k in COLUMNS) + "\n")
        print("   %d crafts, one row each: %s" % (len(table), path))
        print("   columns: " + ", ".join(COLUMNS))
    keep = table
    if flags.get("skill"):
        skill = recipes.SKILLS.get(flags["skill"], flags["skill"]).lower()
        keep = [r for r in keep if r["skill"].lower() == skill]
    if flags.get("rank"):
        lo, hi = (int(x) for x in flags["rank"].split("-"))
        keep = [r for r in keep if lo <= (r["learn"] or r["yellow"] or 0) <= hi]
    if flags.get("min-demand"):
        keep = [r for r in keep if r.get("filled_day") is not None and r.get("cheap_day") is not None
                and r["filled_day"] + r["cheap_day"] >= float(flags["min-demand"])]
    if "known" in flags:
        keep = [r for r in keep if r["known"]]
    if keep is table and "sort" not in flags and "stdout" not in flags:
        return
    col = flags.get("sort")
    if col:
        if col not in COLUMNS:
            sys.exit("no column %s: %s" % (col, ", ".join(COLUMNS)))
        nums = [r for r in keep if isinstance(r.get(col), (int, float))]
        keep = sorted(nums, key=lambda r: -r[col]) + sorted((r for r in keep if r not in nums), key=lambda r: str(r.get(col) or "~"))
    else:
        keep = sorted(keep, key=lambda r: (r["skill"], r["learn"] or r["yellow"] or 0, r["name"]))
    print("%d rows; demand units a day of the product:" % len(keep))
    for r in keep:
        print(line(r))


def line(r):
    def m(k):
        return "-" if r.get(k) is None else game.money(r[k])

    def n(k):
        return "-" if r.get(k) is None else "%g" % r[k]
    rank = "learn %s, yellow %s" % (n("learn"), n("yellow")) if r["yellow"] is not None else "learn %s" % n("learn")
    head = "%s %s (%s %s; %s)" % (r["spell"], r["name"], r["skill"] or "-", rank, r["how"])
    cd = "; cooldown %s h%s, margin a day %s" % (n("cooldown_h"), " (%s)" % r["shared"] if r["shared"] else "",
                                                  m("margin_day_copper")) if r["cooldown_h"] else ""
    if not r.get("makes"):
        return "%s: makes nothing; cost %s [%s]%s" % (head, m("cost_copper"), r["inputs"], cd)
    return ("%s: makes %d x %s, floor %s, %d listed; a day: filled %s, cheap %s, dear %s, alone %s, bc mean %s; "
            "estimated cost %s [%s]; projected margin %s, at bc mean %s%s" % (head, r["qty"], r["makes_name"], m("out_floor_copper"), r["out_listed"],
                                                          n("filled_day"), n("cheap_day"), n("dear_day"), n("alone_day"),
                                                          m("bc_mean_copper"), m("cost_copper"), r["inputs"], m("margin_copper"), m("margin_bc_copper"), cd))


if __name__ == "__main__":
    main(sys.argv[1:])
