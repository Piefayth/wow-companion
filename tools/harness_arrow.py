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
