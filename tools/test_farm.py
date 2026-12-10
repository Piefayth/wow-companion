"""farm.py's worth of a kill, from the player's corpses and other players' (EG Link) counted together.

    python -I tools/guard.py tools/test_farm.py

A stand-in of EG Link's combined pack: loot keys as EG Link writes them, a group's corpses and a
gathering spell's windows apart; the totals, the pooling, the worth a kill, who can be attacked,
what is a zone, and the vendors bought for gold alone.
"""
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
    "npc:10": {"windows": 8, "empty": 2, "items": {100: [4, 6], 101: [1, 1]}, "copper": 500},
    "npc:10|quest": {"windows": 2, "empty": 0, "items": {100: [1, 2]}, "copper": 100},
    "npc:10|group": {"windows": 50, "empty": 0, "items": {100: [50, 99]}, "copper": 9999},
    "npc:10|spell:8613|bountifulHarvest:2": {"windows": 4, "empty": 0, "items": {200: [4, 5]}, "copper": 0},
    "npc:10|spell:2366": {"windows": 3, "empty": 0, "items": {300: [3, 3]}, "copper": 0},
    "object:7": {"windows": 5, "empty": 0, "items": {400: [5, 10]}, "copper": 0},
    "fishing:1411": {"windows": 10, "empty": 0, "items": {500: [10, 10]}, "copper": 0},
    "item:21113": {"windows": 2, "empty": 0, "items": {600: [1, 1]}, "copper": 300},
}
pack.vendor = {
    1: {"rows": "i100,1,,,250/240/230/220/200,;i101,5,1,3,1000/950///,;i102,1,,,500/////,i9x2;c5,1,,,10/////,"},
}
names = {"8613": "Skinning", "2366": "Herbalism"}

check(farm.parse_key("npc:10|quest|spell:10768|bountifulHarvest:2|group")
      == ("npc", 10, {"quest": True, "spell": "10768", "bountifulHarvest": "2", "group": True}), "parse_key")
check(farm.gather_line("8613", names) == "skin" and farm.gather_line("2366", names) == "herb", "gather_line")

t = farm.their_totals(pack, names)[10]
check(t["corpses"] == 12, "a solo kill's corpses (the quest's too, never a group's): %r" % t["corpses"])
check(t["coin"] == 600, "coin, a group's left out: %r" % t["coin"])
check(t["items"] == collections.Counter({100: 8, 101: 1}), "items: %r" % t["items"])
check(t["skin"]["n"] == 4 and t["skin"]["i"] == collections.Counter({200: 5}), "skins by the spell's name: %r" % t["skin"])

mine = farm.my_totals({"n": 7, "e": 1, "c": 400, "i": {100: {"q": 4}}, "g": {"skin": {"n": 6, "i": {200: {"q": 6}}}}})
p = farm.pooled(mine, t, None)
check(p["corpses"] == 20 and p["coin"] == 1000 and p["items"][100] == 12, "pooled: %r" % p)
check(p["skin"]["n"] == 10 and p["skin"]["i"][200] == 11, "pooled skins: %r" % p["skin"])


def item(i, cls, sub, quality):
    return farm.itemdb.Item(i, "live", None, quality, *(None,) * 9, cls, sub, None, "")


class Values:
    def item(self, i):
        return {100: item(100, 7, 5, 1), 101: item(101, 4, 1, 3), 200: item(200, 7, 8, 1)}.get(i)

    def each(self, item):
        return {100: 100, 101: 2000, 200: 50}.get(item, 0), "auction"


each, by, drops, unpriced = farm.worth(p, Values(), skins=True)
check(unpriced == [], "every drop priced: %r" % unpriced)
check(abs(by["coin"] - 50) < 1e-9, "coin a kill: %r" % by)
check(abs(by["cloth"] - 12 * 100 / 20) < 1e-9 and abs(by["gear"] - 1 * 2000 / 20) < 1e-9, "items a kill: %r" % by)
check(abs(by["skin"] - 11 * 50 / 10) < 1e-9, "skins a skin taken: %r" % by)
check(abs(each - sum(by.values())) < 1e-9, "worth is the kinds' sum")
no_skin = farm.worth(p, Values(), skins=False)[1]
check("skin" not in no_skin, "no skins without the Skinning")
check(farm.worth(farm.pooled(), Values(), True)[0] == 0, "no corpse: nothing")


# a price no source says: the house never saw it sell and no source gives its vendor price; it counts
# nothing and is named, so the worth is a least
class Unpriced(Values):
    def each(self, item):
        return (None, "price unknown") if item == 101 else Values.each(self, item)


least, by_least, _, unpriced = farm.worth(p, Unpriced(), skins=True)
check(unpriced == [101] and "gear" in by_least and by_least["gear"] == 0 and abs(least - (each - 100)) < 1e-9,
      "an unpriced drop counts nothing and is named: %r %r" % (unpriced, by_least))
# Values.each: the house's price, else the vendor's, else None (never 0 for unknown)
farm.itemdb.every = lambda: {1: item(1, 7, 5, 1)._replace(sell=5), 2: item(2, 7, 5, 1)}
v = farm.Values.__new__(farm.Values)
v.auction = {3: (40,)}
check(v.each(1) == (5, "vendor") and v.each(2) == (None, "price unknown") and v.each(3) == (40, "auction")
      and v.each(4) == (None, "price unknown"), "Values.each: %r" % [v.each(i) for i in (1, 2, 3, 4)])

check(farm.attackable({"react": {"H": 2}}, "Horde") and farm.attackable({"react": {"H": 4}}, "Horde"), "hostile, neutral")
check(not farm.attackable({"react": {"H": 5}}, "Horde"), "friendly cannot be attacked")
check(farm.attackable({"react": {"A": 5}}, "Horde"), "unknown to this side: kept")
check(farm.normal({"class": "normal"}) and not farm.normal({"class": "elite"}) and not farm.normal({"cls": 4}), "kinds")

maps = {1411: ("Durotar", "3"), 2437: ("Ragefire Chasm", "4")}
check(farm.where([(1411, 500, 500), (1411, 510, 505), (2437, 1, 1)], maps)[0] == "Durotar", "the zone of most points")
check(farm.where([(2437, 1, 1)], maps) is None, "an instance's map is no farm")

v = sorted(farm.vendors(pack))
check(v == [(1, 100, 0, 250.0, 1), (1, 101, 3, 200.0, 5)], "gold-only wares at a neutral standing: %r" % v)

if problems:
    print("farm: %d problems" % len(problems))
    for p_ in problems:
        print("  " + p_)
    sys.exit(1)
print("farm: all checks pass")
