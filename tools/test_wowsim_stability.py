"""Forced Lua 5.1 yield coverage and live Compendium/navigation/panel stability regressions."""
from __future__ import annotations

import sys
import unittest
from pathlib import Path

_TOOLS = str(Path(__file__).resolve().parent)
if _TOOLS not in sys.path:
    sys.path.insert(0, _TOOLS)

from wowsim.forced_yields import ForcedYields  # noqa: E402, F401
from wowsim.stability import Stability  # noqa: E402, F401


if __name__ == "__main__":
    unittest.main()
