"""Read shipped Compendium records on the PC with the addon's own Claims decoder."""
from functools import lru_cache
from pathlib import Path

from lupa import lua51

ADDON = Path(__file__).resolve().parents[1] / "addon"


@lru_cache
def catalogue(*kinds):
    lua = lua51.LuaRuntime()
    pack = ADDON / "Compendium_EGLink"
    lua.execute((pack / "Data.lua").read_bytes())
    for kind in kinds:
        for part in sorted(pack.glob(f"Data_{kind}[0-9]*.lua")):
            lua.execute(part.read_bytes())
    lua.execute("HarvestChecklist = {Sources={EGLink=function() return CompendiumEGLink end, DropTables=function() end}}")
    lua.execute((ADDON / "Harvest_Checklist/Claims.lua").read_bytes())
    return lua.globals().HarvestChecklist


@lru_cache
def recipe_catalogue():
    lua = lua51.LuaRuntime()
    lua.execute((ADDON / "Harvest_Checklist/ProfessionSpells.lua").read_bytes())
    return lua.globals().HarvestChecklist
