"""farm.py's worth of a kill, from the player's corpses and other players' (EG Link) counted together.

    python -I tools/guard.py tools/test_farm.py

A stand-in of EG Link's combined pack: loot keys as EG Link writes them, a group's corpses and a
gathering spell's windows apart; the totals, the pooling, the worth a kill, who can be attacked,
what is a zone, and the vendors bought for gold alone. And the house prices come from: the
character's own, never one written into a shipped tool (no faction's name as a call's argument or a
module's constant in a tool docs/shipping.md lists; game.house() or the export's faction instead).
"""
import ast
import collections
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import game  # noqa: E402

game.need = lambda: os.path.dirname(os.path.abspath(__file__))  # farm reads the game's folder at import
import farm  # noqa: E402

problems = []


def check(cond, what):
    if not cond:
        problems.append(what)


class Pack:
    pass


pack = Pack()
pack.loot = {
    "npc:10": {"windows": 8, "empty": 2, "items": {100: [4, 6, 0, 0], 101: [1, 1, 0, 0], 102: [2, 9, 0, 1]}, "copper": 500},
    "npc:10|quest": {"windows": 2, "empty": 0, "items": {100: [1, 2, 0, 0]}, "copper": 100},
    "npc:10|group": {"windows": 50, "empty": 0, "items": {100: [50, 99, 0, 0]}, "copper": 9999},
    "npc:10|spell:8613|bountifulHarvest:2": {"windows": 4, "empty": 0, "items": {200: [4, 5, 0, 0]}, "copper": 0},
    "npc:10|spell:2366": {"windows": 3, "empty": 0, "items": {300: [3, 3, 0, 0]}, "copper": 0},
    "object:7": {"windows": 5, "empty": 0, "items": {400: [5, 10, 0, 0]}, "copper": 0},
    "fishing:1411": {"windows": 10, "empty": 0, "items": {500: [10, 10, 0, 0]}, "copper": 0},
    "item:21113": {"windows": 2, "empty": 0, "items": {600: [1, 1, 0, 0]}, "copper": 300},
}
pack.vendor = {
    1: {"rows": "i100,1,,,250/240/230/220/200,;i101,5,1,3,1000/950///,;i102,1,,,500/////,i9x2;c5,1,,,10/////,"},
}
names = {"8613": "Skinning", "2366": "Herbalism", "2575": "Mining"}

check(farm.parse_key("npc:10|quest|spell:10768|bountifulHarvest:2|group")
      == ("npc", 10, {"quest": True, "spell": "10768", "bountifulHarvest": "2", "group": True}), "parse_key")
check(farm.npc_method({"spell": "8613"}, names) == "skin" and
      all(farm.npc_method({"spell": k}, names) is None for k in ("2366", "2575", "921")), "ambiguous spell tags")

t = farm.their_totals(pack, names)[10]
check(t["drop"] == {"n": 10, "coin": 500, "items": collections.Counter({100: 6, 101: 1})}, "ordinary solo only: %r" % t)
check(t["skin"]["n"] == 4 and t["skin"]["items"] == collections.Counter({200: 5}), "skins: %r" % t["skin"])

mine = farm.my_totals({"n": 7, "e": 1, "c": 400, "i": {100: {"q": 4}}, "g": {
    "skin": {"n": 6, "i": {200: {"q": 6}}, "r": {1: {"n": 5, "i": {200: {"q": 6}}}}},
    "mine": {"n": 2, "i": {100: {"q": 3}}}, "herb": {"n": 4, "i": {200: {"q": 1}}},
    "pick": {"n": 1, "c": 9000}}})
p = farm.pooled(mine, t, None)
check(p["drop"]["n"] == 18 and p["drop"]["coin"] == 900 and p["drop"]["items"][100] == 10, "pooled: %r" % p)
check(p["skin"]["n"] == 10 and p["skin"]["items"][200] == 11, "pooled skins: %r" % p["skin"])


def item(i, cls, sub, quality):
    return farm.itemdb.Item(i, "live", None, quality, *(None,) * 9, cls, sub, None, "")


class Values:
    def item(self, i):
        return {100: item(100, 7, 5, 1), 101: item(101, 4, 1, 3), 200: item(200, 7, 8, 1)}.get(i)

    def each(self, item):
        return {100: 100, 101: 2000, 200: 50}.get(item, 0), "auction"


each, by, drops, unpriced = farm.worth(p, Values(), {})
check(unpriced == {}, "every drop priced: %r" % unpriced)
check(abs(each - sum(d[0] for d in drops) - 50) < 1e-9, "coin a kill: %r" % by)
check([d[0] for d in drops] == [2000 / 18, 1000 / 18], "items a kill: %r" % drops)
check(abs(each - sum(by.values())) < 1e-9, "worth is the kinds' sum")
check(set(by) == {"drop"}, "no gathering for a non-gatherer")
for skills, extra in [({"skin": 300}, 55), ({"herb": 1}, 12.5), ({"mine": 300}, 150), ({"mine": 300, "skin": 300}, 205)]:
    total, parts, _, missing = farm.worth(p, Values(), skills)
    check(not missing and abs(total - each - extra) < 1e-9 and set(parts) == set(skills) | {"drop"}, str(parts))
check(farm.worth({"skin": p["skin"]}, Values(), {"skin": 300})[0] is None, "no corpse sample")


class Unpriced(Values):
    def each(self, item):
        return (None, "price unknown") if item == 101 else Values.each(self, item)


least, by_least, _, unpriced = farm.worth(p, Unpriced(), {"skin": 300})
check(unpriced == {101: 1} and abs(least - (each - 2000 / 18 + 55)) < 1e-9,
      "unpriced units are disclosed separately: %r %r" % (unpriced, by_least))
# Net of the house cut, compared with the vendor even when no listing remains.
farm.itemdb.every = lambda: {1: item(1, 7, 5, 1)._replace(sell=5), 2: item(2, 7, 5, 1)._replace(stack=20)}
asked = []
farm.house_scans = lambda days, house: asked.append(house) or [{"items": {2: [(1, 713, 2), (111, 111 * 1406, 2), (1, 713, 2), (7, 7 * 1405, 2)]}}]
farm.market.demand = lambda house: asked.append(house) or ({1: {"clearing_copper": 5}, 3: {"clearing_copper": 40}}, 24)
v = farm.Values("Alliance")
check(asked == ["Alliance", "Alliance"], "an Alliance character's values read the Alliance house: %r" % asked)
types = {4: "Elemental", 7: "Humanoid"}
assert farm.bleed({"ctype": 4}, types) == "elemental excluded"
assert farm.bleed({"ctype": 7, "bleedImmune": True}, types) == "bleed immune"
assert "unknown" in farm.bleed({"name": "Elemental"}, types)
check(v.each(1) == (5, "vendor") and v.each(2) == (1406 * .95, "stack") and v.each(3) == (38, "filled")
      and v.each(4) == (None, "price unknown"), "Values.each: %r" % [v.each(i) for i in (1, 2, 3, 4)])
v.scan["items"][2] = [(1, 50000, 2)]
assert v.each(2) == (None, "price unknown")
v.demand[2] = {"clearing_copper": 1450}
check(v.each(2) == (1450 * .95, "filled"), "purchases supersede stack depth")

check(farm.attackable({"react": {"H": 2}}, "Horde") and farm.attackable({"react": {"H": 4}}, "Horde"), "hostile, neutral")
check(not farm.attackable({"react": {"H": 5}}, "Horde"), "friendly cannot be attacked")
check(farm.attackable({"react": {"A": 5}}, "Horde"), "unknown to this side: kept")
check(farm.normal({"class": "normal"}) and not farm.normal({"class": "elite"}) and not farm.normal({"cls": 4}), "kinds")

maps = {1411: ("Durotar", "3"), 2437: ("Ragefire Chasm", "4")}
check(farm.where([(1411, 500, 500), (1411, 510, 505), (2437, 1, 1)], maps)[0] == "Durotar", "the zone of most points")
check(farm.where([(2437, 1, 1)], maps) is None, "an instance's map is no farm")

v = sorted(farm.vendors(pack))
check(v == [(1, 100, 0), (1, 101, 3)], "coin-only sources and stock: %r" % v)

FACTIONS = {"Horde", "Alliance", "Neutral"}
root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
with open(os.path.join(root, "docs", "shipping.md"), encoding="utf-8") as f:
    shipped = [line[2:].strip() for line in f if line.startswith("- tools/") and line.strip().endswith(".py")]
check(len(shipped) > 0, "docs/shipping.md lists no tool")
for rel in shipped:
    with open(os.path.join(root, rel), encoding="utf-8") as f:
        tree = ast.parse(f.read(), rel)
    named = [n.lineno for n in ast.walk(tree) if isinstance(n, ast.Call)
             for a in [*n.args, *(k.value for k in n.keywords)] if isinstance(a, ast.Constant) and a.value in FACTIONS]
    named += [n.lineno for n in tree.body if isinstance(n, (ast.Assign, ast.AnnAssign))
              and isinstance(n.value, ast.Constant) and n.value.value in FACTIONS]
    for line in named:
        check(False, "%s:%d names a faction where the player's own belongs" % (rel, line))

if problems:
    print("farm: %d problems" % len(problems))
    for p_ in problems:
        print("  " + p_)
    sys.exit(1)
print("farm: all checks pass")
