"""Puts the in-game test run (tools/sc_bars_test.lua) into the installed Simple
Controller: Bars for a test session, or takes it out. A reload loads it.

    python -I tools/guard.py tools/sc_bars_test.py install|remove

Started and read from the companion: strip --send 'SCBarsTest.Start()' and
'WowCompanion_Strip.Send(SCBarsTest.Report())'. `wow-companion install` takes it out
too (it removes files the repo's addon does not have)."""
import os
import shutil
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import game  # noqa: E402

ADDON = os.path.join(game.need(), "Interface", "AddOns", "SimpleController_Bars")
HERE = os.path.dirname(os.path.abspath(__file__))
toc = os.path.join(ADDON, "SimpleController_Bars.toc")
lines = open(toc, encoding="utf-8").read().splitlines()
lines = [line for line in lines if line.strip() != "Test.lua"]
if sys.argv[1:] == ["install"]:
    shutil.copyfile(os.path.join(HERE, "sc_bars_test.lua"), os.path.join(ADDON, "Test.lua"))
    lines.append("Test.lua")
elif sys.argv[1:] == ["remove"]:
    if os.path.exists(os.path.join(ADDON, "Test.lua")):
        os.remove(os.path.join(ADDON, "Test.lua"))
else:
    sys.exit(__doc__)
open(toc, "w", encoding="utf-8").write("\n".join(lines) + "\n")
print(sys.argv[1], "done")
