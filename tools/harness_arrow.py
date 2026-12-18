"""Shared Arrow.lua game stand-in harness."""
from pathlib import Path
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import luagame  # noqa: E402

ARROW = os.path.join(os.path.dirname(HERE), "addon", "WowCompanion_Nav", "Arrow.lua")
STAND_IN = (Path(__file__).resolve().parents[1] / "crates/wowsim-core/tests/addons/arrow/stand_in.lua").read_text(encoding="utf8")


def game(lua):
    """The game as the arrow asks it, stood in for in lua (crates/wc-nav/tests/walk.rs runs the arrow on it too)."""
    luagame.strict(lua)
    lua.execute(STAND_IN)
    lua.execute(luagame.SAVED)


def shipped_mesh(addon_root=None):
    import base64
    import zlib
    lua = luagame.runtime()
    game(lua)
    addon = Path(addon_root) if addon_root is not None else Path(os.path.dirname(os.path.dirname(ARROW)))
    travel = addon / "WowCompanion_Travel"
    for name in ("TravelData.lua", "Travel.lua", "Plan.lua", "Walk.lua"):
        luagame.execute_file(lua, travel / name, name)
    luagame.execute_file(lua, addon / "WowCompanion_Nav" / "Arrow.lua", "Arrow.lua")
    g = lua.globals()
    loaded = {"loads": 0, "inflates": 0, "ms": 0.0}

    def load(name):
        t = luagame.cpu_ms()
        file = "Tiles.lua" if "_" in name[len("WowCompanion_Walk"):] else "Map.lua"
        luagame.execute_file(lua, addon / name / file, f"{name}/{file}")
        loaded["loads"] += 1
        loaded["ms"] += luagame.cpu_ms() - t

    def inflate(s):
        t = luagame.cpu_ms()
        b = zlib.decompress(base64.b64decode(s))
        loaded["inflates"] += 1
        loaded["ms"] += luagame.cpu_ms() - t
        return b

    g.WC.Travel.Game = lua.table(CanLoad=lambda name: (addon / name).is_dir(),
                                 LoadAddOn=load, Inflate=inflate)
    return lua, loaded
