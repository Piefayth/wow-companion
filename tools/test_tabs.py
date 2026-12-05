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


def titles(window):
    """The window's title is set once, as it is built, never as a tab is chosen or a page draws (the
    player saw the title bar stutter, 2026-12-04); and no tab's page heads itself with the tab's own
    name ("auction tab says auction beneath it"): a heading or circle's word says where inside the tab."""
    out = []
    calls = re.findall(r"SetTitle\(", window)
    if len(calls) != 1:
        out.append("Window.lua sets the title %d times; once, as it is built" % len(calls))
    select = re.search(r"(?ms)^\tfunction frame\.SelectTab\(.*?^\tend$", window)
    if select and "SetTitle" in select.group(0):
        out.append("choosing a tab sets the title")
    addon = os.path.join(ROOT, "addon")
    for dirpath, _, files in os.walk(addon):
        for f in files:
            if not f.endswith(".lua"):
                continue
            path = os.path.join(dirpath, f)
            src = open(path, encoding="utf-8").read()
            for name in re.findall(r'WC\.Companion\.AddTab\("([^"]+)"', src):
                for m in re.finditer(r'(?:header:SetText\(|drawRuns\(|"PAD2", )\(?"%s(?:"|  )' % re.escape(name), src):
                    line = src.count("\n", 0, m.start()) + 1
                    out.append("%s:%d: the %s tab heads itself or names its way back with its own name" % (os.path.relpath(path, ROOT), line, name))
    return out


STAND_IN = r"""
local hooks = {}
local function obj()
  local o = { scripts = {}, v = 0, h = 100 }
  return setmetatable(o, { __index = function(t, k)
    if k == "HookScript" or k == "SetScript" then
      return function(self, ev, fn) self.scripts[ev] = self.scripts[ev] or {} table.insert(self.scripts[ev], fn) end
    elseif k == "GetVerticalScroll" then return function(self) return self.v end
    elseif k == "SetVerticalScroll" then return function(self, v) self.v = v end
    elseif k == "GetHeight" then return function(self) return self.h end
    elseif k == "GetVerticalScrollRange" then return function(self) return self.range or 0 end
    end
    return function() return obj() end
  end })
end
CreateFrame = function() return obj() end
WC = { Style = setmetatable({}, { __index = function() return function() return obj() end end }) }
SCROLL = obj()
"""


def scrolls():
    """A list that shrinks under its scroll: the scroll comes back to the new end (Errands went blank
    after reopening, 2026-12-04: 718 down a plan of 11 rows, then a shorter list, the view past its
    end). Every scroll of ours with a bar is ScrollBar.Build's, so the rule lives there; the window's
    other scroll, the Compendium's, keeps its own offset in range (UI.setScroll)."""
    lua = lua51.LuaRuntime()
    lua.execute(STAND_IN)
    lua.execute(open(os.path.join(ROOT, "addon", "WowCompanion", "ScrollBar.lua"), encoding="utf-8").read())
    lua.execute("WC.ScrollBar.Build(CreateFrame(), SCROLL, 0, 1)")
    out = []
    for start, yrange, want in ((718, 40, 40), (718, -1, 0), (20, 300, 20)):
        lua.execute("SCROLL.v = %d SCROLL.range = %d for _, f in ipairs(SCROLL.scripts.OnScrollRangeChanged or {}) do f(SCROLL, 0, %d) end" % (start, max(0, yrange), yrange))
        got = lua.eval("SCROLL.v")
        if got != want:
            out.append("a scroll at %d whose range became %d is at %s, not %d" % (start, yrange, got, want))
    return out


def labels(src):
    """Each tab has one label: its name's font string, moved up a level in makeTab and written only
    through relabel from names. A tab:SetText after that move makes the button a second font string
    of its own, drawn over the first: two names on one tab and a label that disagrees with the page
    shown (2026-12-04, 16ec288's swap)."""
    out = []
    make = re.search(r"(?ms)local function makeTab\(name\)\n(.*?)\n\tend\n", src)
    if not make:
        return ["makeTab not found"]
    body = make.group(1)
    if body.count("tab:SetText(") != 1 or body.index("tab:SetText(") > body.index("tab.Text:SetParent(words)"):
        out.append("makeTab must set the name once, before its font string moves to the words layer")
    rest = src.replace(make.group(0), "")
    for m in re.finditer(r"(?m)^.*\b(tab|tabs\[[^]]*\]|Tabs\[[^]]*\]):SetText\(.*$", rest):
        out.append("a tab's label set on the button after makeTab: %s" % m.group(0).strip())
    if not re.search(r"local function relabel\(\)\n\t\tfor i, tab in ipairs\(frame\.Tabs or \{\}\) do tab\.Text:SetText\(names\[i\]\) end", src):
        out.append("relabel, every label from names, is missing")
    add = re.search(r"(?ms)addTab = function\(name, fill\)\n(.*?)\n\tend\n", src)
    if not add or "relabel()" not in add.group(1):
        out.append("addTab must write the labels again from names after moving Settings last")
    return out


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
    problems += titles(text)
    problems += labels(text)
    problems += scrolls()
    for p in problems:
        print("FAIL", p)
    print("tabs: %s" % ("%d problems" % len(problems) if problems else "ok"))
    sys.exit(1 if problems else 0)


if __name__ == "__main__":
    main()
