"""gamedata.py's craft reads (how many a craft makes, its cooldown, an item used up) and
crafts.py's demand and margin, on made-up tables, books and snapshots:
    python -I tools/test_crafts.py"""
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import crafts  # noqa: E402
import gamedata as gd  # noqa: E402


def reagents(spell, *pairs):
    r = {"SpellID": spell}
    for i in range(8):
        item, n = pairs[i] if i < len(pairs) else ("0", "0")
        r["Reagent_%d" % i], r["ReagentCount_%d" % i] = item, str(n)
    return r


def effect(spell, item, points):
    return {"SpellID": spell, "Effect": "24", "EffectItemType": item, "DifficultyID": "0", "EffectBasePointsF": points}


def sla(spell, line, yellow, grey, acquire="0"):
    return {"Spell": spell, "SkillLine": line, "TrivialSkillLineRankLow": str(yellow),
            "TrivialSkillLineRankHigh": str(grey), "AcquireMethod": acquire}


def item(i, name, skill="0", rank="0"):
    return {"ID": i, "Display_lang": name, "RequiredSkill": skill, "RequiredSkillRank": rank}


TABLES = {
    "SpellName": [{"ID": s, "Name_lang": n} for s, n in (("19047", "Cured Rugged Hide"), ("19566", "Salt Shaker"),
                                                            ("18560", "Mooncloth"), ("17187", "Transmute: Arcanite"),
                                                            ("20040", "Lesser Eternal Essence"))],
    "ItemSparse": [item("15846", "Salt Shaker", "165", "250"), item("16203", "Greater Eternal Essence"),
                   item("14526", "Pattern: Mooncloth", "197", "230"), item("15407", "Cured Rugged Hide"),
                   item("8171", "Rugged Hide"), item("15409", "Refined Deeprock Salt"), item("14256", "Felcloth"),
                   item("14342", "Mooncloth")],
    "SpellReagents": [reagents("19047", ("8171", 1), ("15409", 1)), reagents("19566", ("8150", 1)),
                      reagents("18560", ("14256", 2)), reagents("17187", ("12359", 1), ("12363", 1))],
    # the salt's count is written as nothing (one); the hide's as 2
    "SpellEffect": [effect("19047", "15407", "2"), effect("19566", "15409", ""), effect("18560", "14342", "1"),
                    effect("17187", "12360", "1"), effect("20040", "16202", "3")],
    "SpellCooldowns": [{"SpellID": "18560", "DifficultyID": "0", "RecoveryTime": "342000000", "CategoryRecoveryTime": "0"},
                       {"SpellID": "17187", "DifficultyID": "0", "RecoveryTime": "0", "CategoryRecoveryTime": "169200000"},
                       {"SpellID": "19566", "DifficultyID": "0", "RecoveryTime": "0", "CategoryRecoveryTime": "255600000"}],
    "SpellCategories": [{"SpellID": "17187", "Category": "310", "DifficultyID": "0"},
                        {"SpellID": "19566", "Category": "791", "DifficultyID": "0"}],
    "SpellCategory": [{"ID": "310", "Name_lang": "Transmute - Alchemy"}, {"ID": "791", "Name_lang": "Item - Salt Shaker"},
                      {"ID": "1951", "Name_lang": "Enchanting"}],
    "ItemEffect": [{"ID": "1", "TriggerType": "0", "SpellID": "19566", "Charges": "0", "CoolDownMSec": "0",
                    "CategoryCoolDownMSec": "255600000", "SpellCategoryID": "791"},
                   {"ID": "2", "TriggerType": "0", "SpellID": "20040", "Charges": "-1", "CoolDownMSec": "-1",
                    "CategoryCoolDownMSec": "500", "SpellCategoryID": "1951"},
                   {"ID": "3", "TriggerType": "6", "SpellID": "18560", "Charges": "0", "CoolDownMSec": "-1",
                    "CategoryCoolDownMSec": "-1", "SpellCategoryID": "0"}],
    "ItemXItemEffect": [{"ItemID": "15846", "ItemEffectID": "1"}, {"ItemID": "16203", "ItemEffectID": "2"},
                        {"ItemID": "14526", "ItemEffectID": "3"}],
    "SkillLineAbility": [sla("19047", "165", 225, 235), sla("18560", "197", 270, 300), sla("17187", "171", 275, 290)],
}


def check_gamedata():
    gd.table = TABLES.__getitem__
    gd.CRAFTS = gd.SPARSE = None
    c = gd.crafts()
    assert c["19047"]["makes"] == [("15407", 2)], c["19047"]
    assert c["19047"]["skill"] == "Leatherworking" and c["19047"]["learn"] is None
    # an item's use is a craft: the Salt Shaker, not used up, its category's 71 h
    salt = c["19566"]
    assert salt["makes"] == [("15409", 1)] and salt["reagents"] == [("8150", 1)], salt
    assert salt["used"] == "15846" and salt["skill"] == "Leatherworking" and salt["learn"] == 250
    assert (salt["cooldown"], salt["shared"]) == (255600000, "Item - Salt Shaker"), salt
    # a spell's own cooldown; a category's, named
    assert (c["18560"]["cooldown"], c["18560"]["shared"]) == (342000000, None)
    assert c["18560"]["learn"] == 230 and c["18560"]["taught"] == ["14526"]
    assert (c["17187"]["cooldown"], c["17187"]["shared"]) == (169200000, "Transmute - Alchemy")
    # an item used up by its use is a reagent
    assert c["20040"]["reagents"] == [("16203", 1.0)] and c["20040"]["makes"] == [("16202", 3)], c["20040"]
    assert gd.hours(255600000) == "71 h" and gd.hours(500) == "0.5 s" and gd.hours(600000) == "10 min"


def check_demand():
    def r(i, item, units, each, band):
        return (i, item, "", units, each, band)
    a = {1: r(1, 5, 10, 100, "LONG"), 2: r(2, 5, 3, 90, "VERY_LONG"), 3: r(3, 5, 2, 150, "LONG"),
         4: r(4, 6, 1, 50, "LONG"), 5: r(5, 5, 1, 80, "SHORT")}
    b = {1: r(1, 5, 7, 100, "LONG")}
    out = crafts.defaultdict(lambda: [0, 0, 0, 0, 0])
    crafts.pair_demand(a, b, 3600, out)
    # 3 bought out of auction 1; auction 2 gone under the cheapest that stayed; 3 above it;
    # item 6 gone with nothing staying; the short auction proves nothing
    assert out[5] == [3, 3, 2, 0, 3 * 100 + 3 * 90], out[5]
    assert out[6] == [0, 0, 0, 1, 0], out[6]
    # a span the long band does not outlast proves only the very long
    out = crafts.defaultdict(lambda: [0, 0, 0, 0, 0])
    crafts.pair_demand(a, b, 7200, out)
    assert out[5] == [3, 3, 0, 0, 570] and 6 not in out, dict(out)


def check_margin():
    names = {}
    book = {8171: [(500, 10)], 15409: [(399900, 1), (400000, 5)], 15407: [(213500, 117)],
            14256: [(8000, 1), (9000, 5)], 14342: [(630000, 80)]}
    dem = {15407: [10, 20, 5, 1, 10 * 210000 + 20 * 212000]}
    c = gd.crafts()
    row = crafts.row_of(c["19047"], book, dem, 24, {}, names, {}, 0.05)
    # two hides at the floor after the cut, less a hide and a salt
    assert row["cost"] == 500 + 399900 and row["margin"] == round(2 * 213500 * 0.95 - 400400), row
    assert row["filled_day"] == 10 and row["cheap_day"] == 20 and row["bc_mean"] == 211333, row
    assert row["margin_bc"] == round(2 * 211333 * 0.95 - 400400) and "margin_day" not in row
    # the book walked for two Felcloth; a day of Mooncloth's 95 h cooldown
    moon = crafts.row_of(c["18560"], book, {}, 24, {}, names, {}, 0.05)
    assert moon["cost"] == 17000 and moon["margin"] == round(630000 * 0.95 - 17000), moon
    assert moon["margin_day"] == round(moon["margin"] * 24 / 95) and moon["cheap_day"] == 0, moon
    # a vendor cheaper than the book is the price; a reagent nowhere leaves the cost blank
    cheap = crafts.row_of(c["18560"], book, {}, 24, {"14256": (100, "vendor npc 1")}, names, {}, 0.05)
    assert cheap["cost"] == 200 and "vendor npc 1" in cheap["inputs"], cheap
    none = crafts.row_of(c["18560"], {}, {}, 0, {}, names, {}, 0.05)
    assert none["cost"] is None and "margin" not in none and none["cheap_day"] is None, none


if __name__ == "__main__":
    check_gamedata()
    check_demand()
    check_margin()
    print("crafts: all checks pass")
