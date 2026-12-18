"""The Compendium's reverse recipe indexes include item-use crafts and multi-line recipes."""
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))


def check_pack():
    """the Compendium's pack holds every craft crafts() knows: an item's use (the Salt Shaker) and a
    recipe on two lines (Mooncloth here) among them"""
    import make_profession_spells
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
