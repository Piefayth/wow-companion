"""A profession plan, worked out from the game, the auction scans and the shop logs.

    python -I tools/plan.py <skill line> <target skill> [craft ...] [--plan NAME] [--after PLAN]
                            [--errands FILE]

    skill line   165 (or a name: Leatherworking)
    target       the skill to reach; raised to what the goal crafts need to be learned
    craft        a goal craft, its spell id or name (Prowler's Leather Gloves), made once each

What it reads, every time (nothing remembered):
  - the character, live through the data strip (the running companion): skill, the recipes
    known, bags and bank (and every character's mail and bags with an alts addon offering
    WC.Alts, when installed), Merchant's Favor, gold,
    each recipe's station (GetRecipeRequirements), the Waylaid crates' bundles (their tooltips),
    the names of the vendors below (the game's, else other players' records: itemSource.npcName)
  - Harvest's journal (tools/harvest.py): every vendor opened and what it sells for gold or
    Merchant's Favor, and the Favor each Sealed crate's hand-in gives
  - the game's tables (tools/gamedata.py): colour ranks, reagents, products, the patterns
    that teach a craft and the skill they need, vendor sell prices
  - the newest scan of the house played (tools/market.py): every buy is the order book walked for its count

What it works out:
  - levelling: at each skill point the known recipe with the least expected net cost per point
    (materials at the price the whole plan's buying walks the book to, less the product's vendor
    price; a goal craft's product is kept), its chance (grey - skill) / (grey - yellow) on yellow
    and green, 1 on orange; materials bought for the count that covers 9 runs in 10 (simulated)
  - the goal crafts in learn order, each made as soon as its pattern and skill allow (their
    points counted by the same chance)
  - the Favor for the patterns, less what is held, earned by the cheapest Waylaid crate per Favor
  - every material less what this character holds (bags, bank, mail), then what the same
    faction's other characters hold (a mail step), then bought
Then prints the plan and, with --errands, writes the Lua that replaces the plan's errands, one
per step, each step's place an NPC or the nearest service, never coordinates, each with what it
waits on (needs), and routes it (WC.Errands.Route): the order walked is the route's, every stop
at one place in one visit, learning and crafting right after what they wait on.
"""
import os
import random
import time
import re
import subprocess
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import gamedata as gd  # noqa: E402
import game  # noqa: E402
import harvest  # noqa: E402
import market  # noqa: E402

FAVOR = 3402
WAYLAID = range(248682, 248714)
SEALED = range(248765, 248780)  # a Waylaid crate filled
# Favor a turn-in gives: Harvest's hand-in records per Sealed crate (248765 + 5 x
# (colour - 1) + tier); until one is recorded, the beta fan sites' numbers, said as such.
TIERS = ("Apprentice", "Journeyman", "Expert", "Artisan", "Elite")
FAVOR_PER_CRATE = {("Apprentice", 1): 5, ("Journeyman", 1): 10, ("Expert", 1): 15,
                   ("Apprentice", 2): 10, ("Journeyman", 2): 20, ("Expert", 2): 30}
RUNS = 4000


def gold(c):
    c = int(round(c))
    return "%dg%02ds" % (c // 10000, c // 100 % 100)


# --- the game's tables -------------------------------------------------------------------------

class Data:
    def __init__(self, line):
        self.line = line
        self.spell_name = gd.names("spell")
        self.item_name = gd.names("item")
        self.sparse = {r["ID"]: r for r in gd.table("ItemSparse")}
        self.recipes = {}
        for r in gd.table("SkillLineAbility"):
            if r["SkillLine"] == line:
                self.recipes[r["Spell"]] = {"spell": r["Spell"], "name": self.spell_name.get(r["Spell"], "?"),
                                            "yellow": int(r["TrivialSkillLineRankLow"]),
                                            "grey": int(r["TrivialSkillLineRankHigh"]),
                                            "learn": int(r["MinSkillLineRank"]), "reagents": {}, "makes": None}
        for r in gd.table("SpellReagents"):
            rec = self.recipes.get(r["SpellID"])
            if rec:
                for i in range(8):
                    item = r.get("Reagent_%d" % i, "0")
                    if item not in ("0", ""):
                        rec["reagents"][item] = rec["reagents"].get(item, 0) + int(r["ReagentCount_%d" % i])
        for r in gd.table("SpellEffect"):
            rec = self.recipes.get(r["SpellID"])
            if rec and r["Effect"] == "24" and r["EffectItemType"] != "0":
                rec["makes"] = r["EffectItemType"]
        self.patterns = {}  # spell -> [pattern item]
        effects = {r["ID"]: r["SpellID"] for r in gd.table("ItemEffect") if r["TriggerType"] == "6"}
        for r in gd.table("ItemXItemEffect"):
            spell = effects.get(r["ItemEffectID"])
            if spell in self.recipes:
                self.patterns.setdefault(spell, []).append(r["ItemID"])

    def name(self, item):
        return self.item_name.get(item, "item " + item)

    def sells(self, item):
        r = self.sparse.get(item)
        return int(r["SellPrice"]) if r else 0

    def need(self, item):
        r = self.sparse.get(item)
        return int(r["RequiredSkillRank"] or 0) if r else 0

    def find(self, what):
        if what in self.recipes:
            return what
        hits = [s for s, r in self.recipes.items() if r["name"].lower() == what.lower()]
        if len(hits) != 1:
            sys.exit("no single %s recipe named %r: %s" % (self.line, what, hits))
        return hits[0]


# --- the character, live ------------------------------------------------------------------------

def companion():
    base = os.path.join(gd.HOME, "bin")
    exes = sorted(os.path.join(base, d, f) for d in os.listdir(base) if d.startswith("companion-")
                  for f in os.listdir(os.path.join(base, d)) if f.startswith("companion-") and f.endswith(".exe"))
    if not exes:
        sys.exit("no companion in " + base)
    return exes[-1]


STATE_LUA = r"""
local L, spells, items, crates, npcs = %s, {%s}, {%s}, {%s}, {%s}
local o = {}
for _, i in pairs({GetProfessions()}) do
  local _, _, rank, _, _, _, line = GetProfessionInfo(i)
  if line == L then o[#o+1] = 'skill ' .. rank end
end
local k = {}
for _, s in ipairs(spells) do
  if (IsPlayerSpell and IsPlayerSpell(s)) or C_SpellBook.IsSpellKnown(s) then
    k[#k+1] = s
    local ok, req = pcall(C_TradeSkillUI.GetRecipeRequirements, s)
    for _, r in ipairs(ok and req or {}) do o[#o+1] = 'station ' .. s .. ' ' .. tostring(r.name) end
  end
end
o[#o+1] = 'known ' .. table.concat(k, ' ')
for _, i in ipairs(items) do
  -- this character's bags and bank; with an alts addon (WC.Alts) installed, its mail and
  -- the other characters' too (to mail over)
  local b = C_Item.GetItemCount(i)
  local k, m = C_Item.GetItemCount(i, true) - b, 0
  if WC.Alts then
    local _, rows = WC.Alts.Count(i)
    for _, r in ipairs(rows or {}) do
      if r.me then m = r.mail
      elseif r.total > 0 and r.faction == UnitFactionGroup('player') then
        o[#o+1] = 'alt ' .. i .. ' ' .. r.total .. ' ' .. r.name
      end
    end
  end
  if C_Item.IsEquippedItem(i) then b = b + 1 end
  if b + k + m > 0 then o[#o+1] = 'have ' .. i .. ' ' .. b .. ' ' .. k .. ' ' .. m end
end
local src = WC.Use('itemSource')
for _, id in ipairs(npcs) do
  local name = src and src.npcName and src.npcName(id)
  if name then o[#o+1] = 'npcname ' .. id .. ' ' .. name end
end
for _, c in ipairs(crates) do
  local d = C_TooltipInfo.GetItemByID(c)
  for _, l in ipairs(d and d.lines or {}) do
    for n, what in tostring(l.leftText):gmatch('%%- (%%d+) ([^\n|]+)') do o[#o+1] = 'bundle ' .. c .. ' ' .. n .. ' ' .. what end
  end
end
-- Harvest's own name for this character: whom its journal's vendor lists were shown to
o[#o+1] = 'character ' .. (HarvestCharacterDB and HarvestCharacterDB.id or '')
local ci = C_CurrencyInfo.GetCurrencyInfo(3402)
o[#o+1] = 'favor ' .. (ci and ci.quantity or 0)
o[#o+1] = 'gold ' .. GetMoney()
WowCompanion_Strip.Send(table.concat(o, '\n'))
"""


def read_state(data, spells, items, crates):
    st = {"skill": None, "known": set(), "have": {}, "held": {}, "bank": {}, "mail": {}, "alts": {}, "vendor": {}, "bundles": {}, "station": {},
          "favor": 0, "gold": 0, "favorlog": {}, "npcname": {}, "character": None}
    # the journal: each vendor's offers of these items for gold or Favor alone (one asking any
    # other item or currency cannot be priced here), and the Favor per Sealed crate handed in
    recs = harvest.read()
    want = set(items)
    offers = []
    for npc, rows in harvest.vendors(recs).items():
        for item, r in rows.items():
            others = r["items"] or set(r["currencies"]) - {FAVOR}
            if str(item) in want and not others:
                offer = {"npc": str(npc), "favor": r["currencies"].get(FAVOR, 0)}
                offers.append((offer, r))
                st["vendor"].setdefault(str(item), []).append(offer)
    for item, h in harvest.handins(recs).items():
        if item in SEALED and FAVOR in h["currencies"]:
            st["favorlog"][item] = h["currencies"][FAVOR] / h["n"]
    npcs = sorted({v["npc"] for offers in st["vendor"].values() for v in offers}, key=int)
    lua = STATE_LUA % (data.line, ",".join(spells), ",".join(items), ",".join(str(c) for c in crates), ",".join(npcs))
    out = None
    for _ in range(2):  # tooltips come back empty the first time they are asked
        out = subprocess.run([companion(), "strip", "--send", lua, "30"], capture_output=True, text=True,
                             encoding="utf-8", timeout=60).stdout
    for line in out.splitlines():
        f = line.split(" ")
        if f[0] == "skill":
            st["skill"] = int(f[1])
        elif f[0] == "known":
            st["known"] = set(f[1:])
        elif f[0] == "have":
            st["have"][f[1]], st["bank"][f[1]], st["mail"][f[1]] = int(f[2]), int(f[3]), int(f[4])
            st["held"][f[1]] = int(f[2]) + int(f[3]) + int(f[4])
        elif f[0] == "alt":
            st["alts"].setdefault(f[1], []).append([" ".join(f[3:]), int(f[2])])
        elif f[0] == "npcname":
            st["npcname"][f[1]] = " ".join(f[2:])
        elif f[0] == "bundle":
            st["bundles"].setdefault(int(f[1]), []).append((int(f[2]), " ".join(f[3:]).strip()))
        elif f[0] == "station":
            st["station"].setdefault(f[1], []).append(" ".join(f[2:]))
        elif f[0] in ("favor", "gold"):
            st[f[0]] = int(f[1])
        elif f[0] == "character":
            st["character"] = f[1] if len(f) > 1 else None
    if st["skill"] is None:
        sys.exit("the game did not answer (is the companion running and the game out of a fight?):\n" + out)
    # a price is the buyer's standing's (harvest.lists): the one this character was shown, when
    # the journal holds its reaction to the NPC and a list at it; else the least discounted seen
    react = harvest.reactions(recs)
    for offer, r in offers:
        price = r["prices"].get(react.get((st["character"], int(offer["npc"]))), r["price"])
        offer["each"] = price / max(1, r["stack"])
    return st


# --- prices ---------------------------------------------------------------------------------------

class Book:
    """The newest scan of the house: each item's listings, cheapest each first."""

    def __init__(self):
        lst = sorted((s for s in market.scans().values() if s["house"] == game.house()), key=lambda s: s["taken"])
        if not lst:
            sys.exit("no %s scan archived" % game.house())
        self.scan = lst[-1]
        self.rows = {str(i): sorted(((b / n, n) for n, b, _ in rows if n > 0 and b > 0))
                     for i, rows in self.scan["items"].items()}

    def cost(self, item, n):
        """Copper for n, the book walked; None when it holds fewer."""
        left, total = n, 0.0
        for each, count in self.rows.get(item, []):
            take = min(left, count)
            total, left = total + take * each, left - take
            if left == 0:
                return total
        return None if n > 0 else 0.0

    def held(self, item):
        return sum(c for _, c in self.rows.get(item, []))


# --- the plan -------------------------------------------------------------------------------------

def chance(rec, skill):
    if skill >= rec["grey"]:
        return 0.0
    if skill < rec["yellow"]:
        return 1.0
    return (rec["grey"] - skill) / (rec["grey"] - rec["yellow"])


def main(argv):
    flags = {}
    args = []
    it = iter(argv)
    for a in it:
        if a.startswith("--"):
            flags[a[2:]] = next(it)
        else:
            args.append(a)
    if len(args) < 2:
        sys.exit(__doc__)
    line = args[0] if args[0].isdigit() else {v: k for k, v in gd.SKILLS.items()}[args[0]]
    target = int(args[1])
    data = Data(line)
    goals = [data.find(g) for g in args[2:]]
    book = Book()

    every_item = set()
    for rec in data.recipes.values():
        every_item.update(rec["reagents"])
    for g in goals:
        every_item.update(data.patterns.get(g, []))
        every_item.add(data.recipes[g]["makes"] or "0")
    crate_ids = [c for c in WAYLAID if str(c) in data.sparse]
    every_item.update(str(c) for c in crate_ids)
    every_item.update(str(c) for c in SEALED)
    st = read_state(data, list(data.recipes), sorted(every_item - {"0"}), crate_ids)
    skill = st["skill"]
    notes = []

    # each bundle's item by its name
    by_name = {}
    for i, n in data.item_name.items():
        by_name.setdefault(n.lower(), i)

    # the goals: how each is learned, and the skill it needs
    learn = []
    favor_need = 0
    for g in goals:
        rec = data.recipes[g]
        entry = {"spell": g, "rec": rec, "need": rec["learn"], "pattern": None, "from": None}
        if g not in st["known"]:
            pats = data.patterns.get(g, [])
            if not pats:
                sys.exit("%s: no item teaches it and it is not known: a trainer's: python -I tools/harvest.py trainers"
                         " %s names those opened" % (rec["name"], g))
            best = None
            for p in pats:
                for v in st["vendor"].get(p, []):
                    cand = (v["favor"] * 1e9 + v["each"], p, v)
                    best = min(best, cand) if best else cand
                if book.cost(p, 1) is not None:
                    cand = (book.cost(p, 1), p, {"npc": None, "each": book.cost(p, 1), "favor": 0})
                    best = min(best, cand) if best else cand
            if not best:
                sys.exit("%s: its pattern (%s) is in no vendor list the journal holds and not on the %s house: open the"
                         " vendor that sells it once" % (rec["name"], ", ".join(pats), game.house()))
            _, p, v = best
            entry.update(pattern=p, src=v, need=max(rec["learn"], data.need(p)))
            if st["held"].get(p, 0):
                entry["src"] = {"npc": None, "each": 0, "favor": 0, "held": True}
            favor_need += entry["src"]["favor"]
        learn.append(entry)
    # one goal per slot: a set's lower piece for a slot it also makes higher is left out
    def item_of(e):
        return data.sparse.get(e["rec"]["makes"] or "", {})

    for e in list(learn):
        slot, level = item_of(e).get("InventoryType", "0"), int(item_of(e).get("ItemLevel", 0) or 0)
        higher = [x for x in learn if slot != "0" and item_of(x).get("InventoryType") == slot
                  and int(item_of(x).get("ItemLevel", 0) or 0) > level]
        if higher:
            learn.remove(e)
            notes.append("%s: left out, %s goes in the same slot at a higher item level"
                         % (e["rec"]["name"], higher[0]["rec"]["name"]))
    for e in list(learn):
        if st["held"].get(e["rec"]["makes"], 0):
            learn.remove(e)
            notes.append("%s: already owned, left out" % e["rec"]["name"])
    favor_need = sum(e["src"]["favor"] for e in learn if e["pattern"])
    learn.sort(key=lambda e: e["need"])
    target = max([target] + [e["need"] for e in learn])

    # Favor: what is short, from the cheapest crate per Favor
    crates = None
    short = max(0, favor_need - st["favor"])
    if short:
        best = None
        for c in crate_ids:
            r = data.sparse[str(c)]
            tier = next((t for t in TIERS if t in r["Display_lang"]), None)
            colour = int(r["OverallQualityID"])
            sealed = tier and 248765 + 5 * (colour - 1) + TIERS.index(tier)
            per = st["favorlog"].get(sealed)
            measured = per is not None
            per = per if measured else FAVOR_PER_CRATE.get((tier, colour))
            if not per:
                continue
            count = -(-short // per)  # each crate and its fill priced for the whole count, the book walked
            price = book.cost(str(c), count)
            if price is None:
                continue
            for n, what in st["bundles"].get(c, []):
                item = by_name.get(what.lower())
                fill = item and book.cost(item, n * count)
                if fill is None or not item:
                    continue
                cand = ((price + fill) / (per * count), c, item, n, per, measured)
                best = min(best, cand) if best else cand
        if not best:
            sys.exit("%d Favor short and no Waylaid crate is priceable on the %s house" % (short, game.house()))
        _, c, item, n, per, measured = best
        count = -(-short // per)
        r = data.sparse[str(c)]
        sealed = str(248765 + 5 * (int(r["OverallQualityID"]) - 1)
                     + TIERS.index(next(t for t in TIERS if t in r["Display_lang"])))
        # crates already filled count, then crates already held
        filled = min(count, st["have"].get(sealed, 0))
        crates = {"crate": str(c), "bundle": item, "per": n, "count": count, "favor": per, "sealed": sealed,
                  "filled": filled, "held": st["have"].get(str(c), 0), "need": favor_need}
        if not measured:
            notes.append("Favor per crate (%d) is the beta fan sites' number: Harvest records it at the"
                         " first hand-in" % per)

    # levelling: the recipes known, chosen per point at the plan's own prices
    fillers = [data.recipes[s] for s in st["known"] if s in data.recipes and data.recipes[s]["reagents"]
               and s not in st["station"]]
    unit = {}

    def net(rec):
        mats = 0.0
        for item, n in rec["reagents"].items():
            each = unit.get(item)
            if each is None:
                return None
            mats += each * n
        keep = rec["spell"] in goals
        return mats - (0 if keep else data.sells(rec["makes"] or "0"))

    def pick(s):
        best = None
        for rec in fillers:
            p = chance(rec, s)
            cost = net(rec) if p > 0 and rec["learn"] <= s else None
            if cost is not None:
                cand = (cost / p, rec["spell"])
                best = min(best, cand) if best else cand
        return best and data.recipes[best[1]]

    def vendor_each(item):
        offers = [v["each"] for v in st["vendor"].get(item, []) if not v["favor"]]
        return min(offers) if offers else None

    def price_all(counts):
        for item, n in counts.items():
            vend = vendor_each(item)
            ah = book.cost(item, max(1, n))
            options = [x for x in (vend, ah / max(1, n) if ah is not None else None) if x is not None]
            unit[item] = min(options) if options else None

    def simulate(rng):
        s, crafts, goals_at = skill, {}, []
        pending = list(learn)
        while s < target or pending:
            ready = [e for e in pending if e["need"] <= s]
            for e in ready:
                pending.remove(e)
                goals_at.append((s, e))
                if rng.random() < chance(e["rec"], s):
                    s += 1
            if s >= target and not pending:
                break
            rec = pick(s)
            if not rec:
                return None, s
            crafts.setdefault(rec["spell"], []).append(s)
            if rng.random() < chance(rec, s):
                s += 1
        return crafts, goals_at

    counts = {}
    for item in every_item:
        counts[item] = 1
    for _ in range(4):  # prices depend on how much is bought, and that on the recipes chosen
        price_all(counts)
        runs = []
        rng = random.Random(1)
        for _ in range(RUNS):
            crafts, goals_at = simulate(rng)
            if crafts is None:
                sys.exit("no known recipe gives a point at %d with every material priced: learn one at a trainer"
                         " (python -I tools/harvest.py trainers lists what each opened offers)" % goals_at)
            runs.append(crafts)
        need, at = {}, {}
        for r in runs:
            for spell, skills in r.items():
                at.setdefault(spell, set()).update(skills)
        for spell in at:
            sizes = sorted(len(r.get(spell, [])) for r in runs)
            need[spell] = (sum(sizes) / RUNS, sizes[int(RUNS * 0.9)])
        new = {}
        for spell, (_, p90) in need.items():
            for item, n in data.recipes[spell]["reagents"].items():
                new[item] = new.get(item, 0) + n * p90
        for e in learn:
            for item, n in e["rec"]["reagents"].items():
                new[item] = new.get(item, 0) + n
        if crates:
            new[crates["bundle"]] = new.get(crates["bundle"], 0) + crates["per"] * crates["count"]
        if new == counts:
            break
        counts = new

    # what the plan uses: from the bags, then this character's bank and mailbox, then the alts', then bought;
    # every step's done is the count carried in the bags once it is done
    order = sorted(need, key=lambda s: data.recipes[s]["yellow"])
    steps = []
    total = 0.0
    wanted = {}
    carried = {}

    def buy_step(item, n, why):
        wanted[item] = wanted.get(item, 0) + n

    def emit(item, n, why):
        nonlocal total
        have = carried.setdefault(item, st["have"].get(item, 0))
        short_n = max(0, n - have)
        for kind, pool in (("bank", st["bank"]), ("mailbox", st["mail"])):
            take = min(short_n, pool.get(item, 0))
            if take:
                pool[item] -= take
                have += take
                short_n -= take
                steps.append({"kind": kind, "item": item, "n": take, "have": have, "why": why})
        for alt in st["alts"].get(item, []):
            take = min(short_n, alt[1])
            if take:
                alt[1] -= take
                have += take
                short_n -= take
                steps.append({"kind": "mail", "item": item, "n": take, "from": alt[0], "have": have, "why": why})
        carried[item] = have + short_n
        if not short_n:
            return
        vend = vendor_each(item)
        ah = book.cost(item, short_n)
        if vend is not None and (ah is None or vend * short_n <= ah):
            # which vendor is the route's to choose (WC.Errands.Route, place {sells=}): any that
            # sells it, on the way, never the cheapest alone
            steps.append({"kind": "vendor", "item": item, "n": short_n, "have": have + short_n,
                          "cost": vend * short_n, "why": why})
            total += vend * short_n
        elif ah is None:
            steps.append({"kind": "missing", "item": item, "n": short_n, "why": why})
        else:
            steps.append({"kind": "ah", "item": item, "n": short_n, "cost": ah, "why": why})
            total += ah

    if crates:
        to_fill = crates["count"] - crates["filled"]
        to_buy = max(0, to_fill - crates["held"])
        if to_buy:
            ah = book.cost(crates["crate"], to_buy)
            steps.append({"kind": "ah", "item": crates["crate"], "n": to_buy, "cost": ah or 0, "why": "crates"})
            total += ah or 0
        if to_fill:
            emit(crates["bundle"], crates["per"] * to_fill, "the crates")
            steps.append({"kind": "fill", "crates": crates, "n": to_fill})
    pats = [e for e in learn if e["pattern"] and not e["src"].get("held")]
    if pats:
        favor_pats = [e for e in pats if e["src"]["favor"]]
        if favor_pats and crates:
            steps.append({"kind": "handin", "npc": favor_pats[0]["src"]["npc"], "crates": crates})
        for e in pats:
            if e["src"]["favor"]:
                steps.append({"kind": "vendor", "item": e["pattern"], "n": 1, "have": 1, "npc": e["src"]["npc"],
                              "favor": e["src"]["favor"], "cost": 0, "why": "pattern"})
            else:
                if e["src"]["npc"]:
                    steps.append({"kind": "vendor", "item": e["pattern"], "n": 1, "have": 1, "npc": e["src"]["npc"],
                                  "cost": e["src"]["each"], "why": "pattern"})
                else:
                    steps.append({"kind": "ah", "item": e["pattern"], "n": 1, "cost": e["src"]["each"],
                                  "why": "pattern"})
                total += e["src"]["each"]
    for spell in order:
        for item, n in data.recipes[spell]["reagents"].items():
            buy_step(item, n * need[spell][1], data.recipes[spell]["name"])
    for e in learn:
        for item, n in e["rec"]["reagents"].items():
            buy_step(item, n, e["rec"]["name"])
    for item, n in wanted.items():
        emit(item, n, "")
    # crafting, in skill order: each goal as soon as its skill allows, levelling between
    made = set()

    def goals_upto(level):
        for e in learn:
            if e["spell"] not in made and e["need"] <= level:
                made.add(e["spell"])
                if e["pattern"]:
                    steps.append({"kind": "learn", "spell": e["spell"], "pattern": e["pattern"]})
                steps.append({"kind": "craft", "spell": e["spell"], "makes": e["rec"]["makes"],
                              "have": st["have"].get(e["rec"]["makes"], 0) + 1})

    lo = skill
    for mark in sorted({e["need"] for e in learn if e["need"] > skill} | {target}):
        goals_upto(lo)
        # one step per recipe, in the order it is used, each to the skill where the next takes over
        runs = sorted((min(x for x in at[sp] if lo <= x < mark), sp) for sp in at
                      if any(lo <= x < mark for x in at[sp]))
        for j, (start, sp) in enumerate(runs):
            stop = runs[j + 1][0] if j + 1 < len(runs) else mark
            steps.append({"kind": "level", "to": stop, "from": start, "spell": sp})
        lo = mark
    goals_upto(lo)

    # --- the words ---
    out = []
    out.append("skill %d -> %d; gold %s; Favor %d held, %d needed; %s scan %.1f h old"
               % (skill, target, gold(st["gold"]), st["favor"], favor_need, game.house(),
                  (time.time() - book.scan["taken"]) / 3600))
    for spell in order:
        rec = data.recipes[spell]
        mean, p90 = need[spell]
        n = net(rec)
        out.append("level with %s (yellow %d, grey %d): %.1f crafts typically, %d covers 9 in 10; net %s a craft"
                   % (rec["name"], rec["yellow"], rec["grey"], mean, p90, gold(n)))
    others = []
    for rec in fillers:
        if rec["spell"] not in need and chance(rec, skill) > 0 and net(rec) is not None:
            others.append((net(rec) / chance(rec, skill), rec["name"]))
    for c, n in sorted(others)[:3]:
        out.append("  runner-up at %d: %s, %s per expected point" % (skill, n, gold(c)))
    for i, s in enumerate(steps, 1):
        k = s["kind"]
        if k == "ah":
            out.append("%d. buy %d %s at the auction house, %s" % (i, s["n"], data.name(s["item"]), gold(s["cost"])))
        elif k == "vendor":
            at = st["npcname"].get(s["npc"], s["npc"]) if "npc" in s else "a vendor on the way (the route picks)"
            price = "%d Merchant's Favor" % s["favor"] if s.get("favor") else gold(s["cost"])
            out.append("%d. buy %d %s from %s, %s" % (i, s["n"], data.name(s["item"]), at, price))
        elif k == "fill":
            c = s["crates"]
            out.append("%d. fill %d %s with %d %s each" % (i, s["n"], data.name(c["crate"]), c["per"],
                                                          data.name(c["bundle"])))
        elif k == "handin":
            out.append("%d. hand the crates in to %s, until %d Merchant's Favor"
                       % (i, st["npcname"].get(s["npc"], s["npc"]), s["crates"]["need"]))
        elif k == "bank":
            out.append("%d. take %d %s out of the bank" % (i, s["n"], data.name(s["item"])))
        elif k == "mailbox":
            out.append("%d. take %d %s from the mailbox" % (i, s["n"], data.name(s["item"])))
        elif k == "mail":
            out.append("%d. mail %d %s from %s (on that character), then take them from the mailbox"
                       % (i, s["n"], data.name(s["item"]), s["from"]))
        elif k == "missing":
            out.append("%d. %d %s: not on the house and no vendor list the journal holds sells it" % (i, s["n"], data.name(s["item"])))
        elif k == "level":
            out.append("%d. %s" % (i, level_text(s, data)))
        elif k == "learn":
            out.append("%d. learn %s" % (i, data.name(s["pattern"])))
        elif k == "craft":
            out.append("%d. craft %s" % (i, data.recipes[s["spell"]]["name"]))
    out.append("total to spend: %s of %s held" % (gold(total), gold(st["gold"])))
    for n in notes:
        out.append("note: " + n)
    print("\n".join(out))
    if "errands" in flags:
        write_errands(flags["errands"], steps, data, flags.get("plan", "Plan"), flags.get("after"), line)


def level_text(s, data, skill_name="skill"):
    return "Craft %s from %d until %s %d" % (data.recipes[s["spell"]]["name"], s["from"], skill_name, s["to"])


def lua_str(s):
    return '"' + s.replace("\\", "\\\\").replace('"', '\\"') + '"'


def step_needs(steps, data):
    """What each step truly waits on, by step number, and nothing else: filling the crates on the
    crates and what fills them; the hand-in on the filling; a pattern bought with Favor on the
    hand-in; a learn on its pattern and the levelling that reaches its skill; a craft on
    its learn (or that levelling) and the steps that bring its materials; a levelling on the one
    before and its materials. A buy, a take or a mail waits on nothing. The order walked is the
    route's (WC.Errands.Route), never this list's."""
    source, needs, learned, level = {}, {}, {}, None
    fill = [i for i, s in enumerate(steps, 1) if s["kind"] == "fill"]
    handin = [i for i, s in enumerate(steps, 1) if s["kind"] == "handin"]
    for i, s in enumerate(steps, 1):
        if s["kind"] in ("ah", "vendor", "bank", "mailbox", "mail"):
            source.setdefault(s["item"], []).append(i)
    for i, s in enumerate(steps, 1):
        k, n = s["kind"], set()
        if k == "fill":
            c = s["crates"]
            n.update(source.get(c["crate"], []) + source.get(c["bundle"], []))
        elif k == "handin":
            n.update(fill)
        elif k == "vendor" and s.get("favor"):
            n.update(handin)
        elif k == "learn":
            n.update(source.get(s["pattern"], []))
            learned[s["spell"]] = i
        elif k in ("craft", "level"):
            for item in data.recipes[s["spell"]]["reagents"]:
                n.update(source.get(item, []))
            if k == "craft" and s["spell"] in learned:
                n.add(learned[s["spell"]])
        if k in ("learn", "craft", "level") and level and not (k == "craft" and s["spell"] in learned):
            n.add(level)
        if k == "level":
            level = i
        needs[i] = sorted(n)
    return needs


def write_errands(path, steps, data, plan, after, line):
    skill_name = gd.SKILLS[line]
    needs = step_needs(steps, data)
    adds = []
    for i, s in enumerate(steps, 1):
        k, f = s["kind"], {"plan": lua_str(plan), "step": str(i)}
        if needs[i]:
            f["wait"] = "{" + ",".join(str(x) for x in needs[i]) + "}"
        if after:
            f["after"] = lua_str(after)
        if k == "ah":
            name = data.name(s["item"])
            f["text"] = lua_str("Buy %d %s" % (s["n"], name))
            f["place"] = "{nearest='auction'}"
            f["done"] = "{bought={item=%s,count=%d}}" % (s["item"], s["n"])
            f["press"] = "{label=%s,macro=%s}" % (lua_str("Buy %d %s" % (s["n"], name)[:40]),
                                                  lua_str("/run WCAHBuy(%s, %d)" % (s["item"], s["n"])))
        elif k == "vendor":
            f["text"] = lua_str("Buy %d %s" % (s["n"], data.name(s["item"])) +
                                (" (%d Favor)" % s["favor"] if s.get("favor") else ""))
            f["place"] = "{npc=%s}" % s["npc"] if "npc" in s else "{sells=%s}" % s["item"]
            f["done"] = "{have={item=%s,count=%d}}" % (s["item"], s["have"])
        elif k in ("bank", "mailbox"):
            f["text"] = lua_str("Take %d %s %s" % (s["n"], data.name(s["item"]),
                                                  "out of the bank" if k == "bank" else "from the mailbox"))
            f["place"] = "{nearest='%s'}" % k
            f["done"] = "{have={item=%s,count=%d}}" % (s["item"], s["have"])
        elif k == "mail":
            f["text"] = lua_str("Mail %d %s over from %s" % (s["n"], data.name(s["item"]), s["from"]))
            f["note"] = lua_str("Log in on %s at a mailbox and mail them to this character, then take them"
                                " from the mailbox here" % s["from"])
            f["place"] = "{nearest='mailbox'}"
            f["done"] = "{have={item=%s,count=%d}}" % (s["item"], s["have"])
        elif k == "fill":
            c = s["crates"]
            f["text"] = lua_str("Fill %d %s with %d %s each" % (s["n"], data.name(c["crate"]), c["per"],
                                                                data.name(c["bundle"])))
            f["done"] = "{have={item=%s,count=%d}}" % (c["sealed"], c["count"])
        elif k == "handin":
            f["text"] = lua_str("Hand in %d %s" % (s["crates"]["count"], data.name(s["crates"]["sealed"])))
            f["place"] = "{npc=%s}" % s["npc"]
            f["done"] = "{currency={id=%d,count=%d}}" % (FAVOR, s["crates"]["need"])
        elif k == "level":
            f["text"] = lua_str(level_text(s, data, skill_name))
            f["done"] = "{skill={name=%s,rank=%d}}" % (lua_str(skill_name), s["to"])
        elif k == "learn":
            f["text"] = lua_str("Learn " + data.name(s["pattern"]).replace("Pattern: ", ""))
            f["done"] = "{known={spell=%s}}" % s["spell"]
            f["press"] = "{label='Learn it',macro=%s}" % lua_str("/use item:" + s["pattern"])
        elif k == "craft":
            f["text"] = lua_str("Craft " + data.recipes[s["spell"]]["name"])
            f["done"] = "{have={item=%s,count=%d}}" % (s["makes"], s["have"])
        else:
            continue
        adds.append("{" + ",".join("%s=%s" % kv for kv in f.items()) + "}")
    # the plan's old errands go, the new ones come in with what each waits on, then the route orders them
    lua = ("local rm = {}\nfor _, e in ipairs(WC.Errands.Store().items) do if e.plan == %s then rm[#rm+1] = e.id end end\n"
           "for _, id in ipairs(rm) do WC.Errands.Remove(id) end\n" % lua_str(plan) +
           "local o, ids = {}, {}\nfor i, e in ipairs({\n" + ",\n".join(adds) + "\n}) do\n"
           "  if e.wait then e.needs = {} for _, k in ipairs(e.wait) do e.needs[#e.needs+1] = ids[k] end e.wait = nil end\n"
           "  local id, why = WC.Errands.Add(e)\n  ids[i] = id\n"
           "  o[#o+1] = i .. ' ' .. e.text .. ': ' .. tostring(id or why)\nend\n"
           "local ok, why = WC.Errands.Route(%s)\n" % lua_str(plan) +
           "o[#o+1] = 'route: ' .. tostring(ok or why)\n"
           "WowCompanion_Strip.Send(table.concat(o, '\\n'))\n")
    open(path, "w", encoding="utf-8").write(lua)
    print("errands: " + path)


if __name__ == "__main__":
    main(sys.argv[1:])
