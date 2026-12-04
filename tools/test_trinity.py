"""Tests of the Forever TrinityCore import: MySQL translated to SQLite, each row's last writer and
mark, the origin rules and the map placement, on small made-up files.

    python -I tools/test_trinity.py [runs]
"""
import os
import random
import sys

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "data"))
import trinity_sql as S  # noqa: E402
import trinity_pack as K  # noqa: E402

CREATE_CREATURE = """CREATE TABLE `creature` (
  `guid` bigint unsigned NOT NULL DEFAULT '0',
  `id` int unsigned NOT NULL DEFAULT '0',
  `map` smallint unsigned NOT NULL DEFAULT '0',
  `position_x` float NOT NULL DEFAULT '0',
  `position_y` float NOT NULL DEFAULT '0',
  `npcflag` bigint unsigned DEFAULT NULL,
  `ScriptName` varchar(64) CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci NOT NULL DEFAULT '',
  PRIMARY KEY (`guid`) USING BTREE,
  KEY `idx_id` (`id`)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COMMENT='Creature System'"""
CREATE_VENDOR = """CREATE TABLE `npc_vendor` (
  `entry` int unsigned NOT NULL DEFAULT '0',
  `item` int NOT NULL DEFAULT '0',
  `ExtendedCost` int unsigned NOT NULL DEFAULT '0',
  `type` tinyint unsigned NOT NULL DEFAULT '1',
  `maxcount` int unsigned NOT NULL DEFAULT '0',
  PRIMARY KEY (`entry`,`item`,`ExtendedCost`,`type`)
) ENGINE=InnoDB"""

problems = []


def check(ok, what):
    if not ok:
        problems.append(what)


def world():
    w = S.World()
    w.schema(CREATE_CREATURE)
    w.schema(CREATE_VENDOR)
    w.track()
    return w


def run(w, text, name="f.sql", taint=False):
    for line, body in S.statements(text):
        w.writer(f"{name}:{line}", taint)
        w.apply(body, (name, line))


def rows(w, t):
    return {tuple(r[:2]): r for r in w.db.execute(f'SELECT * FROM "{t}"')}


def fixed():
    st = S.statements("-- head; not a statement\nINSERT INTO `t` VALUES ('a;b -- c');\n\n/* x; */ DELETE FROM t;\n"
                      "/*!40101 SET @x = 1 */;\n")
    check([l for l, _ in st] == [2, 4], f"statement lines {st}")
    check(st[0][1].endswith("('a;b -- c')"), f"a string holding ; and -- {st[0][1]!r}")
    w = world()
    run(w, "INSERT INTO `creature` VALUES (1,10,0,1.5,2.5,NULL,'a\\'b'),(2,10,0,3,4,3,''),(3,11,1,5,6,0,'');", "a.sql")
    r = {k[0]: v for k, v in rows(w, "creature").items()}
    check(len(r) == 3 and r[1][6] == "a'b", "insert with a backslash-escaped quote")
    run(w, "INSERT INTO `creature` VALUES (1,99,0,0,0,NULL,'');", "dup.sql")
    check(w.refused and w.refused[-1][0] == "dup.sql", "INSERT of a present key is refused and recorded")
    run(w, "INSERT IGNORE INTO `creature` VALUES (1,98,0,0,0,NULL,'');")
    check(w.db.execute("SELECT id FROM creature WHERE guid=1").fetchone()[0] == 10, "INSERT IGNORE keeps the present row")
    run(w, "REPLACE INTO `creature` (`guid`,`id`) VALUES (1,97);", "rep.sql")
    row = w.db.execute("SELECT id, position_x, ScriptName FROM creature WHERE guid=1").fetchone()
    check(row == (97, 0, ""), f"REPLACE with a column list takes the defaults {row}")
    p = w.provenance("creature")
    check(p["1"] == ("rep.sql:1", 0) and p["2"] == ("a.sql:1", 0), f"writers {p}")
    run(w, "UPDATE `creature` c SET c.`npcflag` = c.`npcflag` | 2 WHERE c.`guid` IN (2,3) AND ABS(`position_y`-4)<0.5;", "flag.sql", True)
    check(w.db.execute("SELECT npcflag FROM creature WHERE guid=2").fetchone()[0] == 3 | 2, "UPDATE with an alias, | and ABS")
    check(w.provenance("creature")["2"] == ("a.sql:1", 0), "an UPDATE of a column we never pass on writes nothing of ours")
    run(w, "UPDATE `creature` c SET c.`position_x` = c.`position_x` + 1 WHERE c.`guid` IN (2,3) AND ABS(`position_y`-4)<0.5;", "upd.sql", True)
    p = w.provenance("creature")
    check(p["2"] == ("upd.sql:1", 1) and p["3"] == ("a.sql:1", 0), f"only matched rows written, marked {p}")
    run(w, "UPDATE `creature` SET `id` = 5 WHERE `guid` = 2;", "clean.sql")
    check(w.provenance("creature")["2"] == ("clean.sql:1", 1), "a mark stays through a later UPDATE")
    run(w, "REPLACE INTO `creature` VALUES (2,6,0,0,0,NULL,'');", "whole.sql")
    check(w.provenance("creature")["2"] == ("whole.sql:1", 0), "a REPLACE writes the row anew, unmarked")
    run(w, "UPDATE `creature` SET `guid` = 20 WHERE `guid` = 2;", "move.sql")
    p = w.provenance("creature")
    check("2" not in p and p.get("20", ("", 0))[0] == "move.sql:1", f"a key moved {p}")
    run(w, "CREATE TEMPORARY TABLE `tmp_s` (`g` int unsigned NOT NULL, PRIMARY KEY (`g`)) ENGINE=MEMORY;"
           "INSERT INTO `tmp_s` VALUES (3),(20);"
           "DELETE FROM `creature` WHERE `guid` IN (SELECT `g` FROM `tmp_s`);"
           "DROP TEMPORARY TABLE `tmp_s`;")
    check({k[0] for k in rows(w, "creature")} == {1}, "a temporary table, DELETE ... IN (SELECT)")
    run(w, "SET @G := (SELECT MAX(`guid`) FROM `creature`); INSERT INTO `creature` (`guid`,`id`) VALUES (@G+1, 7);", "var.sql")
    check((2, 7) in rows(w, "creature"), "a variable set by a query, used in VALUES")
    run(w, "INSERT INTO `creature` (`guid`,`id`) SELECT `guid` + 100, `id` FROM `creature` WHERE `id` = 7;", "sel.sql")
    check((102, 7) in rows(w, "creature") and w.provenance("creature")["102"][0] == "sel.sql:1", "INSERT ... SELECT")
    run(w, "INSERT INTO `npc_vendor` VALUES (7,100,0,1,0),(7,101,5,1,0),(8,100,0,1,0);"
           "DELETE FROM `npc_vendor` WHERE (`entry`,`item`,`ExtendedCost`,`type`) IN ((7,101,5,1),(9,1,1,1));"
           "INSERT INTO `npc_vendor` (`entry`,`item`,`ExtendedCost`,`type`,`maxcount`) VALUES (8,100,0,1,4) "
           "ON DUPLICATE KEY UPDATE `maxcount` = VALUES(`maxcount`);")
    v = {tuple(r[:4]): r[4] for r in w.db.execute("SELECT * FROM npc_vendor")}
    check(v == {(7, 100, 0, 1): 0, (8, 100, 0, 1): 4}, f"row IN, ON DUPLICATE KEY UPDATE {v}")
    run(w, "DELETE c FROM `creature` c JOIN `npc_vendor` v ON v.`entry` = c.`id` + 1 WHERE c.`guid` = 2;")
    check(2 not in {k[0] for k in rows(w, "creature")}, "a multi-table DELETE")
    run(w, "UPDATE `creature` SET `ScriptName` = 'x' WHERE `ScriptName` = 'A''B';")   # nothing, no error
    run(w, "INSERT INTO `creature` (`guid`,`id`) SELECT 50, 8 FROM DUAL;", "dual.sql")
    check((50, 8) in rows(w, "creature"), "SELECT ... FROM DUAL")
    run(w, "UPDATE `creature` c JOIN `npc_vendor` v ON v.`entry` = c.`id` SET c.`position_y` = v.`maxcount` WHERE v.`item` = 100;", "join.sql")
    nf = {g: (None if g == 1 else y) for g, y in w.db.execute("SELECT guid, position_y FROM creature")}
    check(nf == {1: None, 50: 4, 102: 0} and w.provenance("creature")["1"][0] == "rep.sql:1"
          and w.provenance("creature")["50"][0] == "join.sql:1", f"UPDATE with a join writes only the joined rows {nf}")
    run(w, "UPDATE `creature` c JOIN `npc_vendor` v ON v.`entry` = c.`id` + 1 SET c.`position_y` = 9 WHERE v.`item` = 100;", "join2.sql")
    check(dict(w.db.execute("SELECT guid, position_y FROM creature")).get(102) == 9, "UPDATE with a join")
    check(S.writes_tracked("DELETE c FROM `creature` c JOIN x ON 1") == "creature", "a multi-table DELETE's target")
    check(S.writes_tracked("UPDATE `smart_scripts` SET a = 1") is None, "an untracked target")
    # origins by name, first match wins; the header; the mark's words
    check(K.origin("2026_09_27_00_world_forever_baseline_01.sql") == "baseline", "baseline")
    check(K.origin("2026_11_10_60_world_forever_live_sniffs_1107_1110.sql") == "live", "live sniff")
    check(K.origin("2026_10_01_03_world_forever_sniff.sql") == "sniff", "beta sniff")
    check(K.origin("2026_11_02_29_world_forever_spawns_restore_anocore.sql") == "anocore", "anocore")
    check(K.origin("2026_10_25_00_world_classic_guessed_quest_loot_chances.sql") == "inferred", "guessed")
    check(K.origin("2026_10_20_00_world_forever_fix_thing.sql") == "fix", "other")
    check(K.header("-- one\n-- Wowhead two\nINSERT 1;\n-- three") == "-- one\n-- Wowhead two", "header")
    check(bool(K.TAINT.search("data from Wowhead pages")) and bool(K.TAINT.search("QuestieDB")), "mark words")


def random_runs(n):
    """Against a plain model: random inserts, replaces, deletes and updates; each row's writer."""
    rng = random.Random(7)
    for run_ in range(n):
        w = world()
        model, writer = {}, {}
        for step in range(60):
            g = rng.randrange(1, 12)
            op = rng.randrange(4)
            name = f"s{step}.sql"
            if op == 0:
                stmt = f"INSERT IGNORE INTO `creature` (`guid`,`id`) VALUES ({g},{step});"
                if g not in model:
                    model[g], writer[g] = step, name
            elif op == 1:
                stmt = f"REPLACE INTO `creature` (`guid`,`id`) VALUES ({g},{step});"
                model[g], writer[g] = step, name
            elif op == 2:
                lo = rng.randrange(1, 12)
                hi = lo + rng.randrange(0, 4)
                stmt = f"DELETE FROM `creature` WHERE `guid` BETWEEN {lo} AND {hi};"
                for k in [k for k in model if lo <= k <= hi]:
                    del model[k], writer[k]
            else:
                stmt = f"UPDATE `creature` SET `id`={step} WHERE `guid`={g} OR `id`={step - 1};"
                for k in list(model):
                    if k == g or model[k] == step - 1:
                        model[k], writer[k] = step, name
            run(w, stmt, name)
        got = {k[0]: k[1] for k in rows(w, "creature")}
        prov = {int(k): v[0].split(":")[0] for k, v in w.provenance("creature").items()}
        if got != model or prov != writer:
            problems.append(f"run {run_}: {got} != {model} or {prov} != {writer}")
            return


def packed():
    """The data addon as packed (when present): every record in its shape, every citation a file the
    addon lists (0: the release), every origin a word the addon defines."""
    import re
    d = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "addon", "Compendium_TrinityCore")
    if not os.path.exists(os.path.join(d, "Data.lua")):
        return
    head = open(os.path.join(d, "Data.lua"), encoding="utf-8").read()
    files = re.search(r"files = \{ (.*?) \},", head).group(1).count('"') // 2
    origins = set(re.findall(r'"(\w+)"', re.search(r"origins = \{ (.*?) \},", head).group(1)))
    words = set(re.findall(r"(\w+) = \"", re.search(r"words = \{ (.*?) \},", head).group(1)))
    check(origins <= words and "release" in words, f"origins {origins} without words {words}")
    shapes = {"npc": r"\d+,\d+\.\d\d,\d+\.\d\d,(\d+):\d+", "object": r"\d+,\d+\.\d\d,\d+\.\d\d,(\d+):\d+",
              "vendor": r"\d+,\d+,\d+,\d+,(\d+):\d+", "lessons": r"\d+,\d+,\d+,\d+,\d+,(\d+):\d+",
              "qstart": r"\d+,(\d+):\d+", "qend": r"\d+,(\d+):\d+"}
    bad = 0
    for name in os.listdir(d):
        m = re.match(r"Data_([a-z]+)\d+\.lua$", name)
        if not m:
            continue
        kind = m.group(1)
        for line in open(os.path.join(d, name), encoding="utf-8"):
            r = re.match(r'd\[("?[no]?\d+"?)\]="(.*)"$', line.strip())
            if not r:
                continue
            body = r.group(2)
            if kind == "trainer":
                if not re.fullmatch(r"\d+\\t-?\d+\\t(\d+):\d+", body):
                    bad += 1
                continue
            for part in body.split(";"):
                pm = re.fullmatch(shapes[kind], part)
                if not pm or int(pm.group(1)) > files:
                    bad += 1
    check(bad == 0, f"{bad} packed records out of shape or citing no file")


if __name__ == "__main__":
    fixed()
    packed()
    random_runs(int(sys.argv[1]) if len(sys.argv) > 1 else 200)
    for p in problems:
        print("FAIL", p)
    print("%d problems" % len(problems) if problems else "ok")
    sys.exit(1 if problems else 0)
