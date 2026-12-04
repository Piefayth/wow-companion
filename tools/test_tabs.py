"""The Companion window's tabs, held to fit (python -I tools/test_tabs.py; needs lupa): Window.lua's
tabFit at each window size (Window.lua's SIZES) for the tabs the window has, and for more: the tabs
share the window's width and stay inside it, each a gap from the next; every name, at its scale,
fits its tab with room at each side, never cut off (Blizzard's tab text truncates; the player,
2026-12-04: "Compendium" did not fit), and the window's own tabs at no less than 0.6 of their size. A name is measured at 7.5 units a letter, wider than the
game's tab font draws them.
"""
import os
import re
import sys

from lupa import lua51

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")
SRC = os.path.join(ROOT, "addon", "WowCompanion_Agent", "Window.lua")
LETTER = 7.5


def main():
    text = open(SRC, encoding="utf-8").read()
    consts = re.search(r"(?m)^local TABS_X = .*$", text).group(0)
    tab = re.search(r"(?m)^local TAB_GAP, TAB_PAD, TAB_MAX = .*$", text).group(0)
    fit = re.search(r"(?ms)^local function tabFit\(.*?^end$", text).group(0)
    sizes = [int(w) for w, _ in re.findall(r"\{ (\d+), (\d+) \}", re.search(r"local SIZES = \{(.*?)\n", text).group(1))]
    lua = lua51.LuaRuntime()
    lua.execute(consts + "\n" + tab + "\n" + fit + "\nTABFIT = tabFit\nGAP, PAD, X = TAB_GAP, TAB_PAD, TABS_X")
    tabfit, gap, pad, x = lua.eval("TABFIT"), lua.eval("GAP"), lua.eval("PAD"), lua.eval("X")
    sets = [["Chat", "Settings", "Compendium", "Auction", "Errands"],
            ["Chat", "Settings", "Compendium", "Auction", "Errands", "Something Longer"],
            ["Chat", "Settings", "Compendium"]]
    problems = []
    for names in sets:
        for w in sizes:
            widths = [len(n) * LETTER for n in names]
            out = list(tabfit(w, lua.table_from(widths)).values())
            total = sum(o.w for o in out) + gap * (len(out) - 1)
            if total > w - 2 * x + 1e-9:
                problems.append("%d wide, %d tabs: %.0f wide in all, room for %d" % (w, len(names), total, w - 2 * x))
            for n, tw, o in zip(names, widths, out):
                if tw * o.scale > o.w - 2 * pad + 1e-9:
                    problems.append("%d wide: %r drawn %.0f wide in a tab of %d" % (w, n, tw * o.scale, o.w))
                if o.scale < 1 and tw <= o.w - 2 * pad:
                    problems.append("%d wide: %r drawn smaller though it fits" % (w, n))
                if names is sets[0] and o.scale < 0.6:
                    problems.append("%d wide: %r drawn at %.2f of its size, too small to read" % (w, n, o.scale))
    for p in problems:
        print("FAIL", p)
    print("tabs: %s" % ("%d problems" % len(problems) if problems else "ok"))
    sys.exit(1 if problems else 0)


if __name__ == "__main__":
    main()
