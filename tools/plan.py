"""A profession plan, worked out from the game, the auction scans and the shop logs.

    python -I tools/guard.py tools/plan.py <skill line> <target skill> [craft ...] [--plan NAME] [--after PLAN]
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
  - ordered skill transitions, reserving material for each attempt. Yellow and green
    chances use (grey - skill) / (grey - yellow). The printed budget is conditional
    on that model and current stock. A goal earns advance credit only on orange.
  - the Favor for the patterns, less what is held, earned by the cheapest Waylaid crate per Favor
  - every material less what this character holds (bags, bank, mail), then what the same
    faction's other characters hold (a mail step), then bought
Then prints the plan and, with --errands, writes the Lua that replaces the plan's errands, one
per step, each step's place an NPC or the nearest service, never coordinates, each with what it
waits on (needs), and routes it (WC.Errands.Route): the order walked is the route's, every stop
at one place in one visit, learning and crafting right after what they wait on.
"""
import os
import math
from collections import Counter
import time
import re
import subprocess
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import crafts  # noqa: E402
import gamedata as gd  # noqa: E402
import game  # noqa: E402
import harvest  # noqa: E402
import itemdb  # noqa: E402
import market  # noqa: E402
import recipes  # noqa: E402

FAVOR = 3402
WAYLAID = range(248682, 248714)
SEALED = range(248765, 248780)  # a Waylaid crate filled
TIERS = ("Apprentice", "Journeyman", "Expert", "Artisan", "Elite")
# --- the game's tables -------------------------------------------------------------------------

class Data:
    def __init__(self, line):
        self.line = line
        self.spell_name = gd.spell_names()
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
        products = recipes.crafts()
        for spell, rec in self.recipes.items():
            outputs = products.get(spell, {}).get("makes", [])
            if len(outputs) == 1:
                rec["makes"], rec["yield"] = outputs[0]
        self.patterns = {}  # spell -> [pattern item]
        for item, e in itemdb.effects():
            if item is not None and e["TriggerType"] == "6" and e["SpellID"] in self.recipes:
                self.patterns.setdefault(e["SpellID"], []).append(str(item))

    def name(self, item):
        return itemdb.name(item) or "item " + item

    def sells(self, item):
        it = itemdb.get(item)
        return it.sell if it else None

    def need(self, item):
        """The skill rank the item needs (0: none); None when no source says."""
        it = itemdb.get(item)
        return it.skill_rank if it else None

    def find(self, what):
        if what in self.recipes:
            return what
        hits = [s for s, r in self.recipes.items() if r["name"].lower() == what.lower()]
        if len(hits) != 1:
            sys.exit("no single %s recipe named %r: %s" % (self.line, what, hits))
        return hits[0]


# --- the character, live ------------------------------------------------------------------------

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
    assert(ok, 'recipe requirements unavailable')
    for _, r in ipairs(req or {}) do o[#o+1] = 'station ' .. s .. ' ' .. tostring(r.name) end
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
  if C_Item.IsEquippedItem(i) then o[#o+1] = 'equipped ' .. i end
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
o[#o+1] = 'favor ' .. assert(ci and ci.quantity, 'Favor unavailable')
o[#o+1] = 'gold ' .. GetMoney()
o[#o+1] = 'complete'
WowCompanion_Strip.Send(table.concat(o, '\n'))
"""


def read_state(data, spells, items, crates):
    st = {"skill": None, "known": set(), "have": {}, "held": {}, "bank": {}, "mail": {}, "alts": {}, "vendor": {}, "bundles": {}, "station": {},
          "equipped": set(), "favor": None, "gold": None, "favorlog": {}, "npcname": {}, "character": None}
    # The journal lists offers for coin and Favor. A vendor asking for any
    # other item or currency cannot be priced here.
    recs = harvest.read()
    want = set(items)
    offers = []
    for npc, rows in harvest.vendors(recs).items():
        for item, r in rows.items():
            others = r["items"] or set(r["currencies"]) - {FAVOR}
            if str(item) in want and not others and r["stack"] > 0 and (r["stock"] == -1 or r["stock"] >= r["stack"]):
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
        out = subprocess.run([game.companion(), "strip", "--send", lua, "30"], capture_output=True, text=True,
                             encoding="utf-8", timeout=60).stdout
    if not {"known", "skill", "gold", "favor", "character", "complete"} <= {s.partition(" ")[0] for s in out.splitlines()}:
        sys.exit("Incomplete character data. Refresh before planning.")
    for line in out.splitlines():
        f = line.split(" ")
        if f[0] == "skill":
            st["skill"] = int(f[1])
        elif f[0] == "known":
            st["known"] = set(f[1:])
        elif f[0] == "have":
            st["have"][f[1]], st["bank"][f[1]], st["mail"][f[1]] = int(f[2]), int(f[3]), int(f[4])
            st["held"][f[1]] = int(f[2]) + int(f[3]) + int(f[4])
        elif f[0] == "equipped":
            st["equipped"].add(f[1])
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
    if st["skill"] is None or not st["character"]:
        sys.exit("the game did not answer (is the companion running and the game out of a fight?):\n" + out)
    # a price is the buyer's standing's (harvest.lists): the one this character was shown, when
    # the journal holds its reaction to the NPC and a list at it; else the least discounted seen
    react = harvest.reactions(recs)
    for offer, r in offers:
        price = r["prices"].get(react.get((st["character"], int(offer["npc"]))), r["price"])
        offer.update(price=price, stack=r["stack"], stock=r["stock"])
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

    def quote(self, st, item, n):
        stock = st["held"].get(item, 0) + sum(q for _, q in st["alts"].get(item, []))
        offers = sorted((v["price"], v["stack"], v["npc"], v["stock"])
                        for v in st["vendor"].get(item, []) if not v["favor"])
        return crafts.purchase(max(0, n - stock), self.rows.get(item, []), offers)


def acquire(wanted, st, book):
    """Reserve each item once across every consumer, including patterns and fills."""
    steps = []
    for item, n in wanted.items():
        have = st["have"].get(item, 0)
        sources = [("bank", st["bank"].get(item, 0), None), ("mailbox", st["mail"].get(item, 0), None)]
        sources.extend(("mail", count, who) for who, count in st["alts"].get(item, []))
        for kind, available, who in sources:
            take = min(n - have, available)
            if take > 0:
                have += take
                steps.append({"kind": kind, "item": item, "n": take, "from": who, "have": have})
        _, lots, short = book.quote(st, item, n)
        purchases = {}
        for seller, count, price in lots:
            row = purchases.setdefault(seller, {"kind": "ah" if seller == "house" else "vendor",
                                                "item": item, "n": 0, "cost": 0})
            row["n"] += count
            row["cost"] += price
        for seller, step in purchases.items():
            have += step["n"]
            if seller == "house":
                step["house"] = book.scan["house"]
                steps.append(step)
                steps.append({"kind": "mailbox", "item": item, "n": step["n"], "have": have})
            else:
                step.update(npc=seller, have=have)
                steps.append(step)
        if short:
            steps.append({"kind": "missing", "item": item, "n": short})
    return steps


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
    line = args[0] if args[0].isdigit() else {v: k for k, v in recipes.SKILLS.items()}[args[0]]
    target = int(args[1])
    data = Data(line)
    goals = list(dict.fromkeys(data.find(g) for g in args[2:]))
    book = Book()

    every_item = set()
    for rec in data.recipes.values():
        every_item.update(rec["reagents"])
    for g in goals:
        every_item.update(data.patterns.get(g, []))
        every_item.add(data.recipes[g]["makes"] or "0")
    crate_ids = [c for c in WAYLAID if itemdb.name(c)]
    every_item.update(str(c) for c in crate_ids)
    every_item.update(str(c) for c in SEALED)
    st = read_state(data, list(data.recipes), sorted(every_item - {"0"}), crate_ids)
    skill = st["skill"]
    notes = []

    learn = []
    for g in goals:
        rec = data.recipes[g]
        if not rec["makes"]:
            sys.exit("No single output for " + rec["name"])
        if st["held"].get(rec["makes"], 0) or rec["makes"] in st["equipped"]:
            notes.append(rec["name"] + " already owned")
            continue
        entry = {"spell": g, "rec": rec, "need": rec["learn"], "pattern": None}
        if g not in st["known"]:
            pats = data.patterns.get(g, [])
            if not pats:
                sys.exit("%s: no item teaches it and it is not known. Check harvest_query trainers for spell %s."
                         % (rec["name"], g))
            options = []
            for p in pats:
                cost, _, short = book.quote(st, p, 1)
                if not short:
                    options.append((p, {"price": cost, "favor": 0}))
                for v in st["vendor"].get(p, []):
                    if v["favor"]:
                        options.append((p, v))
            if not options:
                sys.exit("No source for the pattern for " + rec["name"])
            p, v = min(options, key=lambda x: (x[1]["favor"], x[1]["price"], x[0], x[1].get("npc", "")))
            need = data.need(p)
            if need is None:
                notes.append("%s: what its pattern %s needs is unknown (no source names the item): planned at the"
                             " recipe's own rank, %d" % (rec["name"], p, rec["learn"]))
            entry.update(pattern=p, src=v, need=max(rec["learn"], need or 0))
        learn.append(entry)
    favor_need = sum(e["src"]["favor"] for e in learn if e["pattern"])
    learn.sort(key=lambda e: e["need"])
    target = max([target] + [e["need"] for e in learn])

    # Compare the whole purchase needed for the remaining Favor.
    crates = None
    short = max(0, favor_need - st["favor"])
    if short:
        best = None
        for c in crate_ids:
            r = itemdb.get(c)
            tier = next((t for t in TIERS if t in r.name), None)
            colour = r.quality
            sealed = tier and 248765 + 5 * (colour - 1) + TIERS.index(tier)
            per = st["favorlog"].get(sealed)
            if not per or per != int(per):
                continue
            count = -(-short // int(per))
            remaining = max(0, count - st["held"].get(str(sealed), 0))
            for n, what in st["bundles"].get(c, []) if remaining else [(0, "")]:
                matches = list(itemdb.named(what)) if remaining else [c]
                if len(matches) != 1:
                    continue
                item = str(matches[0])
                price, _, missing = book.quote(st, str(c), remaining)
                fill, _, absent = book.quote(st, item, n * remaining)
                if missing or absent:
                    continue
                cand = (price + fill, c, item, n, count, str(sealed), remaining)
                best = min(best, cand) if best else cand
        if not best:
            sys.exit("No complete crate source with measured Favor rewards")
        _, c, item, n, count, sealed, remaining = best
        crates = {"crate": str(c), "bundle": item, "per": n, "count": count, "sealed": sealed, "need": favor_need}

    wanted, actions = Counter(), []
    if crates:
        wanted[sealed] += count - remaining
        if remaining:
            wanted[str(c)] += remaining
            wanted[item] += n * remaining
            actions.append({"kind": "fill", "crates": crates, "n": remaining})
        npc = next(e["src"]["npc"] for e in learn if e["pattern"] and e["src"]["favor"])
        actions.append({"kind": "handin", "npc": npc, "crates": crates})
    for e in learn:
        wanted.update(e["rec"]["reagents"])
        if e["pattern"]:
            src = e["src"]
            if src["favor"]:
                actions.append({"kind": "vendor", "item": e["pattern"], "n": src["stack"], "have": src["stack"],
                                "npc": src["npc"], "favor": src["favor"], "cost": src["price"]})
            else:
                wanted[e["pattern"]] += 1

    fillers = [r for s, r in data.recipes.items() if s in st["known"] and s not in st["station"]
               and r["reagents"] and r["makes"] and s not in goals]
    rank = skill
    attempts = Counter()
    # The sum of the conditional failure budgets bounds the chance of any
    # short run under the stated skill model. No independent-route assumption.
    risk = 0.1 / max(1, target - skill)
    for goal in learn + [None]:
        mark = goal["need"] if goal else target
        while rank < mark:
            choices = []
            for rec in fillers:
                p = chance(rec, rank)
                if rec["learn"] > rank or not 0 < p <= 1:
                    continue
                tries = 1 if p == 1 else math.ceil(math.log(risk) / math.log1p(-p))
                delta = 0
                for item, n in rec["reagents"].items():
                    cost, _, missing = book.quote(st, item, wanted[item] + n * tries)
                    if missing:
                        break
                    delta += cost - book.quote(st, item, wanted[item])[0]
                else:
                    credit = data.sells(rec["makes"])
                    if credit is not None:
                        choices.append((delta - credit * rec["yield"] * tries, rec["spell"], tries))
            if not choices:
                sys.exit("No completely sourced levelling recipe at skill %d" % rank)
            _, spell, tries = min(choices)
            attempts[spell] += tries
            for item, n in data.recipes[spell]["reagents"].items():
                wanted[item] += n * tries
            if not actions or actions[-1]["kind"] != "level" or actions[-1]["spell"] != spell:
                actions.append({"kind": "level", "from": rank, "spell": spell, "n": 0})
            rank += 1
            actions[-1]["n"] += tries
            actions[-1]["to"] = rank
        if goal:
            rec = goal["rec"]
            if goal["pattern"]:
                actions.append({"kind": "learn", "spell": goal["spell"], "pattern": goal["pattern"]})
            actions.append({"kind": "craft", "spell": goal["spell"], "makes": rec["makes"], "have": rec["yield"]})
            if chance(rec, rank) == 1:
                rank += 1

    steps = acquire(wanted, st, book) + actions
    total = sum(s.get("cost", 0) for s in steps)
    incomplete = any(s["kind"] == "missing" for s in steps)

    out = []
    out.append("skill %d -> %d; gold %s; Favor %d held, %d needed; %s scan %.1f h old"
               % (skill, target, game.money(st["gold"]), st["favor"], favor_need, game.house(),
                  (time.time() - book.scan["taken"]) / 3600))
    for spell, count in attempts.items():
        out.append("reserve up to %d attempts with %s under the skill chance model" % (count, data.recipes[spell]["name"]))
    for i, s in enumerate(steps, 1):
        k = s["kind"]
        if k == "ah":
            out.append("%d. buy %d %s at the auction house, %s" % (i, s["n"], data.name(s["item"]), game.money(s["cost"])))
        elif k == "vendor":
            at = st["npcname"].get(s["npc"], s["npc"])
            price = game.money(s["cost"])
            if s.get("favor"):
                price += " plus %d Favor" % s["favor"]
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
            out.append("%d. Short %d %s after available stock" % (i, s["n"], data.name(s["item"])))
        elif k == "level":
            out.append("%d. %s" % (i, level_text(s, data)))
        elif k == "learn":
            out.append("%d. learn %s" % (i, data.name(s["pattern"])))
        elif k == "craft":
            out.append("%d. craft %s" % (i, data.recipes[s["spell"]]["name"]))
    label = "incomplete, known subtotal" if incomplete else "estimated spend"
    out.append("%s %s of %s held" % (label, game.money(total), game.money(st["gold"])))
    for n in notes:
        out.append("note: " + n)
    print("\n".join(out))
    if "errands" in flags:
        if incomplete or total > st["gold"]:
            sys.exit("Missing supplies or insufficient gold. Errands unchanged.")
        write_errands(flags["errands"], steps, data, flags.get("plan", "Plan"), flags.get("after"), line, st)


def level_text(s, data, skill_name="skill"):
    return "Craft %s from %d until %s %d" % (data.recipes[s["spell"]]["name"], s["from"], skill_name, s["to"])


def lua_str(s):
    return '"' + s.replace("\\", "\\\\").replace('"', '\\"') + '"'


def step_needs(steps, data, st):
    """Validate the same ordered inventory and step numbers that will be exported."""
    held = Counter(st["have"])
    last, needs = {}, {}
    known = set(st["known"])
    gold, favor = st["gold"], st["favor"]
    rank = st["skill"]
    action = None
    pending = Counter()
    for i, s in enumerate(steps, 1):
        kind, parents = s["kind"], set()
        gold -= s.get("cost", 0)
        if gold < 0:
            raise ValueError("insufficient gold")

        def use(item, n):
            if item in last:
                parents.add(last[item])
            held[item] -= n
            if held[item] < 0:
                raise ValueError(f"missing {item} at step {i}")

        if kind in ("bank", "mailbox", "mail", "vendor", "ah"):
            item = s["item"]
            if item in last:
                parents.add(last[item])
            if kind == "ah":
                pending[item] += s["n"]
            else:
                if kind == "mailbox" and pending[item]:
                    pending[item] -= s["n"]
                if s.get("favor"):
                    if action:
                        parents.add(action)
                    favor -= s["favor"]
                    if favor < 0:
                        raise ValueError("insufficient Favor")
                held[item] += s["n"]
                if held[item] != s["have"]:
                    raise ValueError("inconsistent acquisition quantity")
            last[item] = i
        else:
            if action:
                parents.add(action)
            action = i
            if kind == "fill":
                c = s["crates"]
                use(c["crate"], s["n"])
                use(c["bundle"], s["n"] * c["per"])
                held[c["sealed"]] += s["n"]
            elif kind == "handin":
                c = s["crates"]
                use(c["sealed"], c["count"])
                favor += c["count"] * st["favorlog"][int(c["sealed"])]
            elif kind == "learn":
                use(s["pattern"], 1)
                known.add(s["spell"])
            elif kind in ("craft", "level"):
                rec = data.recipes[s["spell"]]
                if s["spell"] not in known or rank < rec["learn"]:
                    raise ValueError("unreachable recipe")
                for item, n in rec["reagents"].items():
                    use(item, n * s.get("n", 1))
                if kind == "level":
                    if rank != s["from"] or s["to"] > rec["grey"]:
                        raise ValueError("unreachable skill")
                    rank = s["to"]
                elif chance(rec, rank) == 1:
                    rank += 1
            else:
                raise ValueError(f"cannot export step {i} ({kind})")
        needs[i] = sorted(parents)
    if any(pending.values()):
        raise ValueError("auction items still in transit")
    return needs


def write_errands(path, steps, data, plan, after, line, st):
    skill_name = recipes.SKILLS[line]
    needs = step_needs(steps, data, st)
    if not steps or not plan or after == plan:
        raise ValueError("empty or circular plan")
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
            f["note"] = lua_str("%s quote %s. Review live terms before buying." % (s["house"], game.money(s["cost"])))
            f["done"] = "{bought={item=%s,count=%d,house=%s}}" % (s["item"], s["n"], lua_str(s["house"]))
        elif k == "vendor":
            f["text"] = lua_str("Buy %d %s" % (s["n"], data.name(s["item"])) +
                                (" (%d Favor)" % s["favor"] if s.get("favor") else ""))
            f["place"] = "{npc=%s}" % s["npc"]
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
        elif k == "craft":
            f["text"] = lua_str("Craft " + data.recipes[s["spell"]]["name"])
            f["done"] = "{have={item=%s,count=%d}}" % (s["makes"], s["have"])
        adds.append("{" + ",".join("%s=%s" % kv for kv in f.items()) + "}")
    lua = """local E, name = WC.Errands, %s
local old, ids = E.Plan(name), {}
local ok, why = pcall(function()
  for i, e in ipairs({
%s
  }) do
    if e.wait then
      e.needs = {}
      for j, k in ipairs(e.wait) do e.needs[j] = assert(ids[k], "missing prerequisite") end
      e.wait = nil
    end
    ids[i] = assert(E.Add(e))
  end
end)
if not ok then
  for i = #ids, 1, -1 do E.Remove(ids[i]) end
  WowCompanion_Strip.Send(tostring(why))
  return
end
for _, e in ipairs(old) do if not e.everyone then E.Remove(e.id) end end
local routed, reason = E.Route(name)
WowCompanion_Strip.Send(tostring(routed or reason))
""" % (lua_str(plan), ",\n".join(adds))
    with open(path, "w", encoding="utf-8") as output:
        output.write(lua)
    print("errands:", path)


if __name__ == "__main__":
    main(sys.argv[1:])
