"""The Companion window's tabs, held to fit (python -I tools/test_tabs.py; needs lupa): Window.lua's
tabLay at each window size (Window.lua's SIZES) and at several pixel sizes (one physical pixel in
UI units: 1, the player's 0.7111 scale's, and others), for the tabs the window has and for more:
every place and width is whole pixels and the chosen art's three columns meet edge to edge (a half
unit left the Auction tab's chosen art a thin bright seam, 2026-12-04); the tabs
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
    """The window has no title bar (the header band says where each page is: the unity concepts, A,
    2026-12-04: "Companion" on every tab, a word the player already knows); and no tab's page heads
    itself with the tab's own name ("auction tab says auction beneath it"): its header names the place."""
    out = []
    if re.findall(r"SetTitle\(", window):
        out.append("Window.lua sets a title: the header band says where the page is")
    addon = os.path.join(ROOT, "addon")
    for dirpath, _, files in os.walk(addon):
        for f in files:
            if not f.endswith(".lua"):
                continue
            path = os.path.join(dirpath, f)
            src = open(path, encoding="utf-8").read()
            for name in re.findall(r'WC\.Companion\.AddTab\("([^"]+)"', src):
                for m in re.finditer(r'(?:header:SetText\(|title:SetText\(|drawRuns\(|"PAD2", |title = )\(?"%s(?:"|  )' % re.escape(name), src):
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


def legend_clear(src):
    """Blizzard's persistent controller legend stands at the screen's top left, 5 down and its three
    menu rows 106 tall (GamepadPersistentInputLegend); the window's tabs rise PLAQUE_UP over its top,
    so its home (frame.Home: the panel manager's yoffset) is that far lower again, at every scale the
    Window scale row offers, and set again at each scale (the player's screenshot, 2026-12-04: Next
    Frame drawn over the L1 glyph)."""
    out = []
    foot = re.search(r"local LEGEND_FOOT, TOP_OFFSET = ([\d +]+), (-?\d+)", src)
    plaque = re.search(r"local PLAQUE_W, PLAQUE_H, PLAQUE_UP = \d+, \d+, (\d+)", src)
    home = re.search(r"(?ms)function frame\.Home\(k\)\n(.*?)\n\tend\n", src)
    if not (foot and plaque and home):
        return ["frame.Home, LEGEND_FOOT or PLAQUE_UP not found"]
    if "local y = -(LEGEND_FOOT + PLAQUE_UP * k)" not in home.group(1):
        out.append("frame.Home does not lower the window by its tabs' rise at its scale")
    if eval(foot.group(1)) <= 5 + 106:
        out.append("LEGEND_FOOT is not under Blizzard's legend (5 + 106)")
    scale = re.search(r"(?ms)function frame\.SetWindowScale\(k\)\n(.*?)\n\tend\n", src)
    if not scale or "frame.Home(k)" not in scale.group(1):
        out.append("a new scale does not move the window's home")
    for k in [s / 100 for s in range(80, 201, 10)]:
        top = -(eval(foot.group(1)) + int(plaque.group(1)) * k)
        if top + int(plaque.group(1)) * k > -(5 + 106):
            out.append("at %d%% the tabs reach into Blizzard's legend" % (k * 100))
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
    relabel = re.search(r"(?ms)local function relabel\(\)\n(.*?)\n\tend\n", src)
    if not relabel or "tab.Text:SetText(text)" not in relabel.group(1) or "names[i]" not in relabel.group(1):
        out.append("relabel, every label from names (and its count), is missing")
    add = re.search(r"(?ms)addTab = function\(name, fill\)\n(.*?)\n\tend\n", src)
    if not add or "relabel()" not in add.group(1):
        out.append("addTab must write the labels again from names after moving Settings last")
    return out


def heads(src):
    """One page's header in the header band at a time: each page's header frame (p.host.head) shown
    exactly when its tab is chosen, by SelectTab, never by its page's OnShow/OnHide, which never fire
    for a tab chosen while the window is closed (2026-12-04: Setup's "companion connected" left shown
    under the Compendium's "8,288 known", the two drawn over each other). The band holds nothing but
    the page headers (made by header()) and the Chat's own (a chat part, shown by SelectTab too)."""
    out = []
    select = re.search(r"(?ms)function frame\.SelectTab\(id\)\n(.*?)\n\tend\n", src)
    if not select or "p.host.head:SetShown(i == id)" not in select.group(1):
        out.append("SelectTab does not show each page's header exactly when its tab is chosen")
    for m in re.finditer(r'(?m)^.*HookScript\("On(?:Show|Hide)", function\(\) head:(?:Show|Hide)\(\).*$', src):
        out.append("a page's header shown by its page's visibility: %s" % m.group(0).strip())
    for m in re.finditer(r"(?m)^.*CreateFrame\([^)]*frame\.head.*$", src):
        if "local h = CreateFrame(\"Frame\", nil, frame.head)" not in m.group(0):
            out.append("something besides a page's header made in the header band: %s" % m.group(0).strip())
    return out


def whole(v, p):
    return abs(v / p - round(v / p)) < 1e-6


def main():
    text = open(SRC, encoding="utf-8").read()
    consts = "\n".join(re.search(r"(?m)^%s.*$" % k, text).group(0) for k in (
        "local PLAQUE_W, PLAQUE_H, PLAQUE_UP = ", "local IDLE_HEAD = ", "local RISE, JOIN_SIDE, JOIN_INNER = ",
        "local TABS_X = ", "local TAB_GAP, TAB_PAD, TAB_MAX = "))
    lay = re.search(r"(?ms)^local function tabLay\(.*?^end$", text).group(0)
    sizes = [int(w) for w, _ in re.findall(r"\{ (\d+), (\d+) \}", re.search(r"local SIZES = \{(.*?)\n", text).group(1))]
    lua = lua51.LuaRuntime()
    lua.execute(consts + "\n" + lay + "\nTABLAY = tabLay\nGAP, PAD, X = TAB_GAP, TAB_PAD, TABS_X")
    tablay, pad, x = lua.eval("TABLAY"), lua.eval("PAD"), lua.eval("X")
    sets = [["Chat", "Settings", "Compendium", "Auction", "Errands"],
            ["Chat", "Settings", "Compendium", "Auction", "Errands", "Something Longer"],
            ["Chat", "Settings", "Compendium"]]
    problems = []
    for px in (1, 0.7111 / 0.6, 768 / 1440 / 0.64, 768 / 2160 / 0.5, 0.5):
        for names in sets:
            for w in sizes:
                widths = [len(n) * LETTER for n in names]
                lay_out = tablay(w, lua.table_from(widths), px)
                out = list(lay_out.tabs.values())
                gap = lay_out.gap
                total = sum(o.w for o in out) + gap * (len(out) - 1)
                if total > w - 2 * x + 1e-9:
                    problems.append("%d wide, %d tabs: %.0f wide in all, room for %d" % (w, len(names), total, w - 2 * x))
                # whole pixels: the first tab's left, the gap, each width, the plaque and its columns
                for what, v in [("first tab's left", lay_out.x), ("gap", gap), ("plaque's overhang", lay_out.half),
                                ("plaque", lay_out.plaque)] + [("tab width", o.w) for o in out] + \
                        [("chosen column %d %s" % (k, part), j[i]) for k, j in enumerate(lay_out.joins.values(), 1)
                         for i, part in ((1, "x"), (2, "width"))]:
                    if not whole(v, px):
                        problems.append("pixel %.4f, %d wide, %d tabs: the %s %.4f is not whole pixels" % (px, w, len(names), what, v))
                joins = list(lay_out.joins.values())
                for a, b in zip(joins, joins[1:]):
                    if abs(a[1] + a[2] - b[1]) > 1e-9:
                        problems.append("pixel %.4f, %d wide: the chosen columns do not meet (%.3f + %.3f vs %.3f)" % (px, w, a[1], a[2], b[1]))
                if any(j[2] <= 0 for j in joins):
                    problems.append("pixel %.4f, %d wide: a chosen column has no width" % (px, w))
                if abs(lay_out.plaque - (out[0].w + gap)) > 1e-9:
                    problems.append("pixel %.4f, %d wide: the plaques do not meet (plaque %.3f, tab and gap %.3f)" % (px, w, lay_out.plaque, out[0].w + gap))
                for n, tw, o in zip(names, widths, out):
                    if tw * o.scale > o.w - 2 * pad + 1e-9:
                        problems.append("%d wide: %r drawn %.0f wide in a tab of %d" % (w, n, tw * o.scale, o.w))
                    if o.scale < 1 and tw <= o.w - 2 * pad:
                        problems.append("%d wide: %r drawn smaller though it fits" % (w, n))
                    if px == 1 and names is sets[0] and o.scale < 0.6:
                        problems.append("%d wide: %r drawn at %.2f of its size, too small to read" % (w, n, o.scale))
    problems += titles(text)
    problems += labels(text)
    problems += legend_clear(text)
    problems += heads(text)
    problems += scrolls()
    for p in problems:
        print("FAIL", p)
    print("tabs: %s" % ("%d problems" % len(problems) if problems else "ok"))
    sys.exit(1 if problems else 0)


if __name__ == "__main__":
    main()
