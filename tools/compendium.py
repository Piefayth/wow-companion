"""Read shipped Compendium records on the PC with the addon's own Claims decoder."""
from functools import lru_cache
from pathlib import Path

from lupa import lua51

ADDON = Path(__file__).resolve().parents[1] / "addon"


@lru_cache
def catalogue(*kinds):
    lua = lua51.LuaRuntime()
    pack = ADDON / "Compendium_EGLink"
    # Read the published generation, never unrelated or retired chunks.
    wanted = {"Init", *kinds}
    for name in (pack / "Compendium_EGLink.toc").read_text(encoding="utf-8").splitlines():
        if name.endswith(".lua") and name.removeprefix("Data_").rsplit("_", 1)[0] in wanted:
            lua.execute((pack / name).read_bytes())
    lua.execute("HarvestChecklist = {Sources={EGLink=function() return CompendiumEGLink end, DropTables=function() end, Baseline=function() end}}")
    lua.execute((ADDON / "Harvest_Checklist/Claims.lua").read_bytes())
    return lua.globals().HarvestChecklist


def lessons():
    cl = catalogue("trainer").Claims
    for npc in cl.Ids("trainer").values():
        for row in cl.Trainer(npc).rows.values():
            yield npc, row


@lru_cache
def recipe_catalogue():
    lua = lua51.LuaRuntime()
    lua.execute((ADDON / "Harvest_Checklist/ProfessionSpells.lua").read_bytes())
    return lua.globals().HarvestChecklist
