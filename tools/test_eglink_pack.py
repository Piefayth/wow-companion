"""The EG Link pack's rules that need no download (python -I tools/guard.py tools/test_eglink_pack.py).

A lesson's skill is the requirement EG Link recorded, by its name in the recorder's language: the one
skill line without a parent of exactly that name in the client's SkillLine table of one of the
pack's languages (Kaplak's Blind needs Poisons 1; the line its spell is of, Subtlety, is not it), and
the pack stops on a name no line or several lines have. A quest's area is listed on the map the
client's UiMapAssignment gives it (of a zone's, a dungeon's, a micro or orphan map's type), else its
parent area's, saying so; none for an area of none. Its race mask is the races whose ChrRaces
PlayableRaceBit it holds (a Skyborne's bit 32, never race ID - 1), "*" all of them; its experience
the client's QuestXP at its level and difficulty times its multiplier, none for a level that scales.
"""
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, "data"))
import eglink_pack  # noqa: E402

# a client's SkillLine rows by language: a profession, its tier (a child of the same name), Poisons,
# Subtlety, and two lines without a parent sharing a name
TABLES = {
    None: [{"ID": "165", "DisplayName_lang": "Leatherworking", "ParentSkillLineID": "0"},
           {"ID": "2945", "DisplayName_lang": "Leatherworking", "ParentSkillLineID": "165"},
           {"ID": "40", "DisplayName_lang": "Poisons", "ParentSkillLineID": "0"},
           {"ID": "39", "DisplayName_lang": "Subtlety", "ParentSkillLineID": "0"},
           {"ID": "1", "DisplayName_lang": "Survival", "ParentSkillLineID": "0"},
           {"ID": "2", "DisplayName_lang": "Survival", "ParentSkillLineID": "0"}],
    "koKR": [{"ID": "165", "DisplayName_lang": "가죽세공", "ParentSkillLineID": "0"},
             {"ID": "40", "DisplayName_lang": "독", "ParentSkillLineID": "0"}],
}
# maps: 1 a continent, 10 a zone, 20 a dungeon's, 21 its second floor; areas: 100 the zone's (its
# own assignment, and the continent's), 101 a subzone of it (no assignment), 102 a dungeon on two
# floors, 103 an area of none
GAME = {
    "UiMap": [{"ID": "1", "Type": "2"}, {"ID": "10", "Type": "3"}, {"ID": "20", "Type": "4"}, {"ID": "21", "Type": "4"}],
    "AreaTable": [{"ID": "100", "ParentAreaID": "0"}, {"ID": "101", "ParentAreaID": "100"}, {"ID": "102", "ParentAreaID": "0"},
                  {"ID": "103", "ParentAreaID": "0"}],
    "UiMapAssignment": [{"UiMapID": "10", "AreaID": "100"}, {"UiMapID": "1", "AreaID": "100"}, {"UiMapID": "20", "AreaID": "102"},
                        {"UiMapID": "21", "AreaID": "102"}],
    "ChrRaces": [{"ID": "1", "PlayableRaceBit": "0", "Alliance": "0"}, {"ID": "2", "PlayableRaceBit": "1", "Alliance": "1"},
                 {"ID": "95", "PlayableRaceBit": "32", "Alliance": "0"}, {"ID": "96", "PlayableRaceBit": "33", "Alliance": "1"},
                 {"ID": "15", "PlayableRaceBit": "-1", "Alliance": "0"}, {"ID": "24", "PlayableRaceBit": "23", "Alliance": "2"}],
    "CreatureType": [{"ID": "1", "Name_lang": "Beast"}, {"ID": "7", "Name_lang": "Humanoid"}, {"ID": "10", "Name_lang": "Not specified"}],
    "DungeonEncounter": [{"ID": "236", "Name_lang": "General Angerforge"}, {"ID": "237", "Name_lang": "Golem Lord Argelmach"}],
    "Map": [{"ID": "230", "MapName_lang": "Blackrock Depths"}],
    "SkillLine": [], "SkillLineAbility": [],
    "QuestXP": [{"ID": "10", **{"Difficulty_%d" % i: str(100 * (i + 1)) for i in range(10)}}],
    "QuestFactionReward": [
        {"ID": "1", "Difficulty_0": "0", "Difficulty_1": "10", "Difficulty_2": "25", "Difficulty_3": "50",
         "Difficulty_4": "75", "Difficulty_5": "100", "Difficulty_6": "150", "Difficulty_7": "200", "Difficulty_8": "1", "Difficulty_9": "5"},
        {"ID": "2", "Difficulty_0": "0", "Difficulty_1": "-50", "Difficulty_2": "-125", "Difficulty_3": "-250",
         "Difficulty_4": "-375", "Difficulty_5": "-500", "Difficulty_6": "-750", "Difficulty_7": "-1000", "Difficulty_8": "-1", "Difficulty_9": "-5"},
    ],
}


def main():
    problems = []
    graph = {str(q): {"before": parents} for q, parents in
             [(1, []), (2, [1]), (3, [2]), (4, [1, 3, 5, 95998]), (5, [])]}
    assert dict(eglink_pack.observed_before(graph))[4] == [3, 5]
    eglink_pack.gamedata.table = lambda name, locale=None: TABLES[locale] if name == "SkillLine" else []
    lines = eglink_pack.skill_lines()
    for name, want in (("Poisons", 40), ("Leatherworking", 165), ("가죽세공", 165), ("독", 40)):
        got = eglink_pack.skill_line(lines, name)
        if got != want:
            problems.append("skill %r: line %s, want %s" % (name, got, want))
    for name in ("Survival", "Lederverarbeitung", "poisons"):
        try:
            eglink_pack.skill_line(lines, name)
            problems.append("skill %r: a line given, want the pack stopped" % name)
        except SystemExit:
            pass
    eglink_pack.gamedata.table = lambda name, locale=None: GAME[name]
    maps = eglink_pack.area_maps()
    for area, want in ((100, ({10}, False)), (101, ({10}, True)), (102, ({20, 21}, False)), (103, (set(), False))):
        if maps(area) != want:
            problems.append("area %d: maps %s, want %s" % (area, maps(area), want))
    bits = eglink_pack.race_ids()
    for mask, want in (("0000000100000000", "95"), ("0000000300000002", "2;95;96"), ("0000000300800003", "*"), ("", "")):
        if eglink_pack.races_of(mask, bits) != want:
            problems.append("race mask %r: %r, want %r" % (mask, eglink_pack.races_of(mask, bits), want))
    xps = eglink_pack.quest_xp()
    for q, want in (({"level": 10, "xpDifficulty": 4, "xpMultiplier": 1.5}, "750"), ({"level": -1, "xpDifficulty": 4, "xpMultiplier": 1}, ""),
                    ({"level": 10, "xpDifficulty": 4}, "")):
        if eglink_pack.xp_of(q, xps) != want:
            problems.append("quest %s: xp %r, want %r" % (q, eglink_pack.xp_of(q, xps), want))
    # a quest's side is from its races (ChrRaces' Alliance: a neutral race no side), never which side's
    # scans the server answered: a quest both sides scanned, for the Alliance's races alone, is the
    # Alliance's (a race list as races_of gives it)
    sides = eglink_pack.race_sides()
    for races, want in (("1;95", "A"), ("2;96", "H"), ("1;2", ""), ("*", ""), ("1;24", "A"), ("24", ""), ("", "")):
        if eglink_pack.side_of(races, sides) != want:
            problems.append("races %r: side %r, want %r" % (races, eglink_pack.side_of(races, sides), want))
    datasets = {
        "quest_scan": {"described": {"500": {"title": "Alliance errand", "factions": {"Alliance": 3, "Horde": 2}}}},
        "quests.enUS": {"quests": {"500": {"title": "Alliance errand", "level": 10, "raceMask": "0000000100000001",
                                           "objectivesText": "Bring $1oa to Marin; then return.",
                                           "description": "Hello $n.$B$BGo\tupstairs.",
                                           "rewards": {"xpDifficulty": 4, "xpMultiplier": 1},
                                           "objectives": [{"type": "item", "objectId": 700, "amount": 2}]}}},
        # a |quest key: its loot over every quest the wolf was tied to, and per quest (500 asks for 700; 501
        # asks for nothing, so its counts are not carried); 701 in a slot several sources shared
        "loot": {"sources": {"npc:600|quest": {"windows": 5, "positions": [{"uiMap": 1413}], "items": {"700": {"drops": 3, "quantity": 3},
                                                                      "701": {"drops": 1, "quantity": 0, "shared": 1}},
                                               "quests": {"500": {"windows": 4, "items": {"700": {"drops": 3, "quantity": 6}}},
                                                          "501": {"windows": 1, "items": {"701": {"drops": 1, "quantity": 0}}}}}},
                 "kills": {"npc:600|quest": {"deaths": 6, "empty": 1, "unknown": 0,
                                             "quests": {"500": {"deaths": 5, "empty": 1, "unknown": 0},
                                                        "501": {"deaths": 1, "empty": 0, "unknown": 0}}}}},
        "vendors": {"vendors": {"600": {"entries": {"item:8#2": {"itemId": 8, "startsQuest": True,
                                        "bartered": {"?": {"5": 0}, "2": {"4": 23}}}}}}},
        "trainers": {"trainers": {"600": {"services": {"19": {"abilities": ["A+B, 2"], "step": True,
                                        "profession": False, "bartered": {"1": {"7": 5}}}}}}},
        "npcs": {"npcs": {"600": {"name": "Wolf"}}, "objects": {"800": {"takes": {"502": {}}}}},
        "creature_details.enUS": {"creatures": {"600": {"type": 1}}},
    }
    eglink_pack.eglink.dataset = lambda build, name: datasets.get(name)
    pack = eglink_pack.Pack()
    pack.add("1.60.1.1")
    recs = pack.records()
    assert dict(recs["vendor"])[600].split("\t")[0].split(",")[6:] == ["item:8#2", "2:4:23+?:5:0", "1"]
    assert dict(recs["trainer"])[600].split("\t")[0].split(",")[5:] == ["1:7:5", "A%2BB%2C%202", "0", "1", "1"]
    quest = dict(recs["quest"])[500].split("\t")
    assert dict(recs["questText"])[500] == "Bring [amount] to Marin; then return.\tHello [name].\n\nGo upstairs."
    assert not quest[14], "a name in text isn't a hand-in observation"
    assert dict(recs["quest"])[502].split("\t")[14] == "o800", "hand-in lost without cached quest"
    if quest[11] != "A":
        problems.append("a quest both sides scanned, for the Alliance's races: side %r" % quest[11])
    if quest[8] != "500":
        problems.append("a quest's experience %r, want 500" % quest[8])
    types = eglink_pack.creature_types()
    if eglink_pack.type_name(10, types) != "" or eglink_pack.type_name(1, types) != "Beast":
        problems.append("type 10 (Not specified) named %r, type 1 %r" % (eglink_pack.type_name(10, types), eglink_pack.type_name(1, types)))
    npc = dict(recs["npc"]).get(600, "").split("\t")
    if len(npc) < 7 or npc[6] != "Beast":
        problems.append("a creature's type %r, want the client's name Beast" % (npc[6] if len(npc) > 6 else None))
    loot = dict(recs["loot"]).get("npc:600|quest", "").split("\t")
    assert loot[4] == "1413"
    if loot[:2] != ["6,1,0,5", "700,3,3;701,1,0,1"]:
        problems.append("a |quest key's loot %r" % loot[:2])
    per = dict(recs["lootQuest"]).get("npc:600|quest")
    if per != "500:5,1,0,4:700,3,6":
        problems.append("a |quest key's counts per quest %r, want only the quest asking for an item it held" % per)
    # names only from the enUS files: a later build's records in a Korean client's words never stand over
    # them, and a thing only those other records name has no name (the game's client names it)
    by_build = {
        "1.60.1.1": {"npcs": {"npcs": {"600": {"name": "Wolf"}, "601": {"name": "Fox"}}, "objects": {"800": {"name": "Copper Vein"}}},
                     "creature_details.enUS": {"creatures": {"600": {"name": "Wolf", "type": 1}}},
                     "quests.enUS": {"quests": {"500": {"title": "Alliance errand"}}},
                     "object_details.enUS": {"objects": {"800": {"name": "Copper Vein"}}}},
        "1.60.1.2": {"npcs": {"npcs": {"600": {"name": "늑대"}}, "objects": {"800": {"name": "구리 광맥"}}},
                     "creatures": {"creatures": {"600": {"name": "늑대"}}},
                     "vendors": {"vendors": {"600": {"name": "늑대", "entries": {}}}},
                     "trainers": {"trainers": {"600": {"name": "늑대"}}},
                     "quest_scan": {"described": {"500": {"title": "얼라이언스 심부름"}}}},
    }
    eglink_pack.eglink.dataset = lambda build, name: by_build[build].get(name)
    pack = eglink_pack.Pack()
    pack.add("1.60.1.1")
    pack.add("1.60.1.2")
    recs = pack.records()
    names = {k: {i: s.split("\t")[0] for i, s in recs[k]} for k in ("npc", "object", "quest")}
    if names["npc"].get(600) != "Wolf" or names["npc"].get(601) != "":
        problems.append("creatures named %r, want Wolf and none for a record of another language's dataset" % names["npc"])
    if names["object"].get(800) != "Copper Vein":
        problems.append("an object named %r, want its enUS name" % names["object"].get(800))
    if pack.quest[500].get("title") != "Alliance errand":
        problems.append("a quest titled %r, want its enUS title" % pack.quest[500].get("title"))
    # Gap #4: objectives (quests, completed, failed, gossip), item_uses.quests, objective id, startItemId, itemDrops
    gap4_ds = {
        "quests.enUS": {"quests": {"29": {"title": "Trial of the Lake", "startItemId": 15877,
                                          "objectives": [{"type": "item", "objectId": 15883, "amount": 1, "id": 379945}],
                                          "itemDrops": [{"itemId": 15884, "count": 2}]}}},
        "objectives": {
            "quests": {"29": {"1": {"type": "item", "required": 1, "gains": 3, "sources": 2,
                                    "positions": [{"uiMap": 1450, "mapX": 0.3637, "mapY": 0.4199}]}}},
            "completed": {"29": {"times": 2, "sources": 2,
                                 "positions": [{"uiMap": 1450, "mapX": 0.364, "mapY": 0.42}]}},
            "failed": {"29": {"times": 1, "sources": 1}},
            "gossip": {"29": {"npc:10668|option:96232": {"soon": 2, "before": 1, "sources": 1}}},
        },
        "item_uses": {
            "quests": {"29": {"15877": {"spellId": 19719, "uses": 4, "progressed": 3, "sources": 2,
                                        "targets": {"npc:10668": 2, "other": 2},
                                        "objectives": {"1": 3},
                                        "positions": [{"uiMap": 1450, "mapX": 0.3636, "mapY": 0.4197}]}}},
        },
        "loot": {
            "sources": {"npc:600|quest": {"windows": 2, "items": {"15884": {"drops": 2, "quantity": 2}},
                                          "quests": {"29": {"windows": 2, "items": {"15884": {"drops": 2, "quantity": 2}}}}}},
            "kills": {"npc:600|quest": {"deaths": 2, "empty": 0, "unknown": 0,
                                        "quests": {"29": {"deaths": 2, "empty": 0, "unknown": 0}}}},
        },
    }
    eglink_pack.eglink.dataset = lambda build, name: gap4_ds.get(name)
    pack = eglink_pack.Pack()
    pack.add("1.60.1.1")
    recs = pack.records()
    q29 = dict(recs["quest"])[29].split("\t")
    if q29[6] != "item,15883,1,379945":
        problems.append("quest objective id %r, want item,15883,1,379945" % q29[6])
    qo29 = dict(recs["questObj"]).get(29, "").split("\t")
    want_qo = ["15877", "15884,2", "1,item,1,3,2", "1,1450,364,420", "2,2", "1450,364,420", "1,1",
               "n10668,96232,2,1,1", "15877,19719,4,3,2", "15877,n10668,2;15877,other,2", "15877,1,3",
               "15877,1450,364,420", "1"]
    if qo29 != want_qo:
        problems.append("questObj[29] = %r, want %r" % (qo29, want_qo))
    if "29:2,0,0,2:15884,2,2" not in dict(recs["lootQuest"]).get("npc:600|quest", ""):
        problems.append("lootQuest missed itemDrops item 15884: %r" % dict(recs["lootQuest"]).get("npc:600|quest"))
    # Gap #6: encounters (client DungeonEncounter names, map, pulls/kills/runs, difficulties, bosses, sameRun, positions),
    # loot.rolls by threshold, and npcs.hidden by instance
    gap6_ds = {
        "encounters": {"encounters": {
            "236": {"name": "Wrong Locale Name", "map": 230, "pulls": 5, "kills": 4, "runs": 4,
                    "difficulties": {"1": 5}, "bosses": [9033], "sameRun": {"237": 3},
                    "positions": [{"map": 230, "uiMap": 0, "x": 712.4, "y": -248.6}], "sources": 2},
            "237": {"name": "Golem", "map": 230, "pulls": 3, "kills": 3, "runs": 3,
                    "difficulties": {"1": 3}, "bosses": [8983], "sameRun": {"236": 3}, "sources": 1},
        }},
        "loot": {"rolls": {
            "encounter:236|threshold:2": {"kills": 2, "unconfirmed": 1, "sources": 2,
                                          "items": {"11816": {"drops": 1, "quantity": 1}}},
        }},
        "npcs": {"hidden": {
            "3802": {"takes": {"230": 2}, "sources": 2},
            "4001": {"offers": {"230": 3}, "sources": 1},
        }},
    }
    eglink_pack.eglink.dataset = lambda build, name: gap6_ds.get(name)
    pack = eglink_pack.Pack()
    pack.add("1.60.1.1")
    recs = pack.records()
    enc236 = dict(recs["encounter"]).get(236, "").split("\t")
    if enc236 != ["General Angerforge", "230", "5,4,4", "1,5", "9033", "237,3", "230,0,712,-249", "1", "2"]:
        problems.append("encounter[236] = %r" % enc236)
    roll236 = dict(recs["roll"]).get("encounter:236|threshold:2", "").split("\t")
    if roll236 != ["2,1", "11816,1,1", "1", "2"]:
        problems.append("roll[236|2] = %r" % roll236)
    inst230 = dict(recs["instance"]).get(230, "").split("\t")
    if inst230 != ["Blackrock Depths", "236;237", "4001,3", "3802,2", "1", "2"]:
        problems.append("instance[230] = %r" % inst230)
    # Gap #8: turn_ins (quests/withLegacy, race, level, standing/result, Diplomat, XP settings, faction, change,
    # bonus, repFrom), creatures.rep/xp, cache reward factions, and factionRep index
    gap8_ds = {
        "quests.enUS": {"quests": {"8467": {
            "title": "Feathers for Nafien", "level": 55,
            "rewards": {"reputation": [{"factionId": 576, "tier": 3}, {"factionId": 87, "tier": -5},
                                       {"factionId": 529, "tier": 0, "override": 7500}]},
        }}},
        "turn_ins": {
            "quests": {"8467": [{"faction": "Horde", "level": 55, "race": "Scourge", "xp": 566, "money": 0,
                                 "repFrom": "event", "sources": 2,
                                 "rep": [{"factionId": 576, "change": 50, "to": -2785, "bonus": 5}]}]},
            "withLegacy": {"8467": [{"faction": "Horde", "level": 60, "race": "Skyborne", "xp": 0, "money": 1200,
                                     "maxLevel": True, "xpDisabled": True, "diplomat": 5, "repFrom": "comparison", "sources": 1,
                                     "rep": [{"factionId": 576, "change": 55, "to": -2730}]}]},
        },
        "creatures": {"creatures": {"3381": {
            "name": "Southsea Brigand", "sources": 3,
            "rep": {"Scourge": {"470": {"5": 12}}, "Skyborne|diplomat:5": {"470": {"6": 4}}},
            "xp": {"22:20": {"119": 2}},
        }}},
    }
    eglink_pack.eglink.dataset = lambda build, name: gap8_ds.get(name)
    pack = eglink_pack.Pack()
    pack.add("1.60.1.1")
    recs = pack.records()
    ti8467 = dict(recs["turnIn"]).get(8467, "").split("\t")
    want_ti = [
        "1,0,H,Scourge,55,566,0,,,,e,2;2,1,H,Skyborne,60,0,1200,1,1,5,c,1",
        "1,576,50,-2785,5;2,576,55,-2730,",
        "576,3,,50;87,-5,,-500;529,0,7500,75",
        "1",
    ]
    if ti8467 != want_ti:
        problems.append("turnIn[8467] = %r, want %r" % (ti8467, want_ti))
    cp3381 = dict(recs["creaturePay"]).get(3381, "").split("\t")
    if cp3381 != ["Scourge,,470,5,12;Skyborne,5,470,6,4", "22,20,119,2", "1", "3"]:
        problems.append("creaturePay[3381] = %r" % cp3381)
    fr576 = dict(recs["factionRep"]).get(576)
    fr470 = dict(recs["factionRep"]).get(470)
    if fr576 != "8467\t" or fr470 != "\t3381":
        problems.append("factionRep 576=%r 470=%r" % (fr576, fr470))
    for p in problems:
        print("FAIL", ascii(p))
    print("eglink pack: %d problems" % len(problems))
    sys.exit(1 if problems else 0)


if __name__ == "__main__":
    main()
