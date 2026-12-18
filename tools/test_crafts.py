"""Profession pack inputs and reverse recipe indexes."""
import os
import sys
import tempfile
from pathlib import Path

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import make_profession_spells


def check_pack():
    with tempfile.TemporaryDirectory() as tmp:
        log = Path(tmp) / "log"
        head = "t  COMBAT_LOG_VERSION,22,ADVANCED_LOG_ENABLED,0,BUILD_VERSION,1.60.1,PROJECT_ID,"
        cast = 't  SPELL_CAST_SUCCESS,Player-1,"Test",0,0,0,nil,0,0,'
        log.write_text("\n".join([cast+"1,x", head+"18", cast+"2,x", cast.replace("Player-", "Creature-")+"3,x",
                                  cast.replace("SUCCESS","FAILED")+"4,x",head+"1",cast+"5,x"])+"\n")
        assert make_profession_spells.player_casts([log]) == {2}

    c = {
        "19047": {"name": "Cured Rugged Hide", "makes": [("15407", 2)], "reagents": [("8171", 1), ("15409", 1)]},
        "19566": {"name": "Salt Shaker", "makes": [("15409", 1)], "reagents": [("8150", 1)]},
        "18560": {"name": "Mooncloth", "makes": [("14342", 1)], "reagents": [("14256", 2)]},
        "20040": {"name": "Lesser Eternal Essence", "makes": [("16202", 3)], "reagents": [("16203", 1)]},
    }
    _, ix = make_profession_spells.recipe_tables(c, {19047: {165}, 18560: {197, 165}})
    for key, craft in c.items():
        for side, index in (("makes", "RecipesMaking"), ("reagents", "RecipesUsing")):
            for i, _ in craft[side]:
                assert int(key) in ix[index].get(int(i), ()), (key, side, i)
    assert ix["RecipesMaking"][15409] == [19566] and ix["RecipesUsing"][16203] == [20040], ix
    assert ix["LineRecipes"] == {165: [19047, 18560], 197: [18560]}, ix["LineRecipes"]


if __name__ == "__main__":
    check_pack()
    print("crafts: all checks pass")
