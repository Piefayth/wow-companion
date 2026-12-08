"""Verify the actual PC and in-game projections. Optional argv[1]: frozen audit control directory."""
import json
import os
from pathlib import Path
import sys
from time import perf_counter
from tempfile import TemporaryDirectory

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import itemdb
import luagame
from make_profession_spells import player_casts


def main():
    pack = Path(itemdb.PACK)
    lua = luagame.runtime()
    def run(p):
        lua.execute(p.read_text(encoding="utf-8-sig"))
    run(pack / "Items.lua")
    reader = lua.globals().WowCompanionItems
    assert reader.Availability(1) == (None, None, "Evidence not loaded")
    run(pack / "Availability.lua")
    rows, stamp = itemdb._status()
    for i, evidence in rows.items():
        facts, date, label = reader.Availability(int(i))
        assert date == stamp
        assert facts.split("\t") == [v for _, v in sorted(evidence.items())], i
        assert "observed:eglink-quest" not in evidence
        direct = {k for k in evidence if k.startswith("observed:")}
        assert label == ("Recorded in play" if direct - {"observed:ah"} else
                         "Seen at auction" if direct else "Game data only"), i
    assert len(rows) == reader.evidence.count("\n") - 1
    # Absence from the definition census does not erase a witnessed item.
    # Exercise the command itself, not just the shared database accessor.
    import items
    from contextlib import redirect_stdout
    from io import StringIO
    from unittest.mock import patch
    output = StringIO()
    with patch.object(items, "every", return_value={}), patch.object(items, "availability",
            return_value=({"observed:test": "Seen in loot"}, "witness date")), redirect_stdout(output):
        items.main(["1000000"])
    assert "definition unknown" in output.getvalue() and "Seen in loot" in output.getvalue()
    assert reader.Availability(1_000_000)[2] == "Unconfirmed"
    reader.evidence = "\n1000000\tRecorded in play\tobserved:test=New observation\n"
    assert reader.Availability(1_000_000)[0] == "New observation"
    assert reader.Availability(int(next(iter(rows))))[2] == "Unconfirmed"
    with TemporaryDirectory() as tmp:
        p = Path(tmp) / "status"
        original = itemdb.STATUS_PATH
        try:
            itemdb.STATUS_PATH = str(p)
            assert itemdb.availability(1)[1] == "not baked"
            for n in ("a", "b"):
                from item_availability import publish
                publish({1: {"observed:test": n}}, "test / now", p)
                assert itemdb.availability(1)[0] == {"observed:test": n}
        finally:
            itemdb.STATUS_PATH = original
        import gamedata
        (Path(tmp)/".build.info").write_text("Active!DEC:1|Product!STRING:0|Version!STRING:0\n1|wowf|1.60.1.71309\n1|wowt|1.60.1.99999")
        export = Path(tmp)/"character.txt"
        with patch.object(gamedata, "HOME", tmp), patch.object(gamedata, "BUILD", None), patch.object(gamedata.game,"need",return_value=str(Path(tmp)/"_forever_")):
            export.write_text("client 1.60.1 build 71309")
            assert gamedata.bake_build() == "1.60.1.71309"
            export.write_text("client 1.60.1 build 99999")
            try:
                gamedata.bake_build()
            except ValueError:
                pass
            else:
                raise AssertionError("published with a mismatched game build")
        log = Path(tmp) / "log"
        head = "t  COMBAT_LOG_VERSION,22,ADVANCED_LOG_ENABLED,0,BUILD_VERSION,1.60.1,PROJECT_ID,"
        cast = 't  SPELL_CAST_SUCCESS,Player-1,"Test",0,0,0,nil,0,0,'
        log.write_text("\n".join([cast+"1,x", head+"18", cast+"2,x", cast.replace("Player-", "Creature-")+"3,x",
                                  cast.replace("SUCCESS","FAILED")+"4,x",head+"1",cast+"5,x"])+"\n")
        assert player_casts([log]) == {2}
    run(pack.parent / "Harvest_Checklist" / "ProfessionSpells.lua")
    recipes = lua.globals().HarvestChecklist.Recipes
    witnessed = {s for s, row in recipes.items() if row[4]}
    print(f"{len(rows)} item projections agree; {len(witnessed)}/{sum(1 for _ in recipes.keys())} recipes witnessed")
    # Search is a different consumer from the item page. Compare it against the
    # independent PC evidence, including items absent from the drop/vendor indexes.
    for folder in ("Compendium_EGLink", "Compendium_DropTables", "WowCompanion_Items"):
        root = pack.parent / folder
        for line in (root / (folder + ".toc")).read_text(encoding="utf-8-sig").splitlines():
            if line.endswith(".lua"):
                run(root / line)
    for name in ("Sources", "Claims", "Find"):
        run(pack.parent / "Harvest_Checklist" / (name + ".lua"))
    build = lua.eval("""function()
        local c=HarvestChecklist
        return c.Find.Catalogue(c.Claims.ItemIds(), c.Recipes, c.Sources.ItemNames())
    end""")
    mem = lua.eval('function() collectgarbage();return collectgarbage("count") end')
    base = mem()
    t = perf_counter()
    ix = build()
    cold = perf_counter() - t
    kb = mem() - base
    live = lua.globals().WowCompanionItems
    direct = [int(i) for i, facts in rows.items() if any(k.startswith("observed:") for k in facts)]
    named = {i: v[0] for i in direct if (v := live.Get(i))}
    assert all(ix.entries[f"item:{i}"].texts[1].text == name for i, name in named.items())
    assert all(ix.entries[f"item:{i}"].texts[1].text == f"Item {i}" for i in direct if i not in named)
    print(f"search: {len(named)} witnessed names, {len(direct)-len(named)} without a packed name; "
          f"offline first build {cold*1000:.0f} ms, retained {kb:.0f} KiB")
    c = lua.globals().HarvestChecklist
    assert 7994 in c.RecipePatterns[9957].values() and 274491 not in c.RecipePatterns[9957].values()
    assert 274491 in c.RecipePatterns[1294289].values()
    assert c.RecipeNotices[13240][2] and not c.RecipeNotices[3372]  # product buff, not a lesson
    assert c.RecipeNoticeSource.endswith("/24315281")
    # A fresh live lesson is usable before the next bake; neither a shipped pattern
    # nor a publisher statement on its own changes the gameplay default.
    import test_checklist_window as window
    w, _ = window.setup(71309, plant=True, claims=True)
    w.execute("""local c=HarvestChecklist;local b=c.BookStores().book;local m=c.BookM
        local s=987654;c.Recipes[s]={"Test",{},{}}
        c.RecipePatterns[s]={1};c.RecipeNotices[s]={"test date"}
        assert(not m.recipeAnswer(s).witness and not next(m.recipeAnswer(s).listedBy))
        c.Book.Add(b,{kind="trainer",npc=22,map=7,rows={{spell=s}}},1000,"test")
        assert(m.recipeAnswer(s).witness=="Trainer offered" and m.recipeAnswer(s).listedBy[22])
        c.Book.Add(b,{kind="recipes",rows={{spell=s}}},1001,"test")
        assert(m.recipeAnswer(s).witness=="Known by a player")
        c.Game.Recipe=function()return nil end;assert(not m.recipe(s))
        c.Game.Recipe=function()return {name="now loaded"} end;assert(m.recipe(s).name=="now loaded")
    """)
    if len(sys.argv) > 1:
        d = Path(sys.argv[1])
        casts = {int(s) for s in json.loads((d/"casts.json").read_bytes())["hits"]}
        assert casts and all(recipes[s] and "Cast by a player" in (recipes[s][4] or "") for s in casts)
        uses = {i for p in d.glob("uses-*.json") for q in json.loads(p.read_bytes())["quests"].values()
                for i, v in q.items() if v["uses"] > 0}
        assert uses and all("observed:eglink-use" in rows[i] for i in uses)
        official = json.loads((d/"controls.json").read_bytes())["publisher_control_notes_day_spell_teacher_seenTeacher_default"]
        print(f"{len(casts)} historical casts, {len(uses)} historical uses retained; "
              f"{sum(v[1] in witnessed for v in official.values())}/{len(official)} publisher controls directly witnessed")


if __name__ == "__main__":
    main()
