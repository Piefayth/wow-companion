"""The Companion window's tabs, held to fit (python -I tools/test_tabs.py; needs lupa): Window.lua's
tabLay at each window size (Window.lua's SIZES) and at several pixel sizes (one physical pixel in
UI units: 1, the player's 0.7111 scale's, and others), for the tabs the window has and for more:
every place and width is whole pixels and the chosen art's three columns meet edge to edge (a half
unit left the Counter tab's chosen art a thin bright seam, 2026-12-04); the tabs
share the window's width and stay inside it, each a gap from the next; every name, at its scale,
fits its tab with room at each side, never cut off (Blizzard's tab text truncates; the player,
2026-12-04: "Compendium" did not fit), and the window's own tabs at no less than 0.6 of their size. A name is measured at 10 units a letter, wider than the
window's Body face draws them.
"""
import os
import re
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import guard  # noqa: E402,F401 (contained: a memory limit, below-normal priority)
import luagame  # noqa: E402

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")
SRC = os.path.join(ROOT, "addon", "WowCompanion_Agent", "Window.lua")
LETTER = 10


def foot(window):
    """Nothing spills, nothing touches (the player, 2026-12-05): what a container holds stands at
    least Style.CLEAR inside it, held here by the numbers for the containers whose content's drawn
    size is known: the legend's strip and a prompt's glyph, the header band and a conversation's
    chord, the band and its title, a row and its icon, a chip and its word, a top tab and its name.
    A glyph inside text is drawn by its face's size (measured, 26 asked beside 16 point words stood
    33 tall: asked x face / 12.6); a word's ink is its capitals', 0.69 of its size (measured:
    15 px of a 22 px box at 20)."""
    style = open(os.path.join(ROOT, "addon", "WowCompanion", "Style.lua"), encoding="utf-8").read()
    conv = open(os.path.join(ROOT, "addon", "WowCompanion_Agent", "ConvList.lua"), encoding="utf-8").read()
    book = open(os.path.join(ROOT, "addon", "Harvest_Checklist", "BookTab.lua"), encoding="utf-8").read()

    def num(pattern, text, group=1):
        return float(re.search(pattern, text).group(group))
    clear = num(r"Style\.CLEAR = ([\d.]+)", style)
    strip = num(r"local RULE_FOOT, FOOT = [\d.]+, ([\d.]+)", window)
    box, past = num(r"local LEGEND_BOX, LEGEND_PAST = ([\d.]+), ([\d.]+)", style), num(r"local LEGEND_BOX, LEGEND_PAST = ([\d.]+), ([\d.]+)", style, 2)
    scale_n, scale_d = num(r"scale = (\d+) / (\d+) \}", style), num(r"scale = (\d+) / (\d+) \}", style, 2)
    band = num(r"Style\.HEAD_H, Style\.HEAD_PAD, Style\.HEAD_END = ([\d.]+)", style)
    faces = dict((k, float(v)) for k, v in re.findall(r"(title|row|caption) = (\d+)", re.search(r"Style\.SIZE = \{(.*?)\}", style).group(1)))
    ink = lambda size: size * 0.69
    held = []

    def inside(what, content, container):
        if (container - content) / 2 < clear - 1e-9:
            held.append("%s: %.1f tall in %.1f, %.1f clear each side (at least %.0f)" % (what, content, container, (container - content) / 2, clear))
    # a padded glyph's ink is 0.64 of the size asked (measured on the window: asked 26, the ring and
    # its shade 18 px tall at 1.08 px a unit; asked 34, 23 px; the rest of the art is clear)
    inside("a prompt's glyph in the legend's strip", (box + 2 * past) * 0.64, strip)
    face = re.search(r'b\.mark = b:CreateFontString\(nil, "OVERLAY", S\.FONT\.(\w+)\)', conv).group(1)
    if "b.mark:SetFontObject" in conv:
        held.append("ConvList.lua changes a chord's face as it draws: the band's glyphs are held to one face here")
    chord = round(num(r"local CHORD = ([\d.]+)", conv) * scale_n / scale_d) * faces[face] / 12.6 * scale_d / scale_n
    inside("a conversation's chord in the band", chord, band)
    # a title's ink from its ascenders to its descenders: 20 px of a 22 px box at 20 (measured)
    inside("the band's title", faces["title"] * 20 / 22, band)
    pad, icon = num(r"local PAD, GAP, INSET = ([\d.]+)", style), num(r"local ICON = ([\d.]+)", style)
    inside("a row's icon", icon, 2 * pad + faces["row"])
    inside("a Compendium row's icon", 24, num(r"local ROW_H, HEAD_H = ([\d.]+)", book))
    inside("a chip's word", ink(faces["caption"]), num(r"Style\.CHIP_H = ([\d.]+)", style))
    up, head = num(r"local PLAQUE_W, PLAQUE_H, PLAQUE_UP = [\d.]+, [\d.]+, ([\d.]+)", window), num(r"local IDLE_HEAD = ([\d.]+)", window)
    inside("a top tab's name", ink(faces["row"]), up - head)
    # the header's frame is the band's slate itself (the rim's foot to the art's rule), so what is
    # centred in it is centred on the band (a frame 2 taller stood everything a unit high)
    rim, foot = num(r"local RIM, TOP = ([\d.]+)", window), num(r"local BAND = ([\d.]+)", window)
    if rim + band != foot:
        held.append("the header band: HEAD_H %.0f is not the slate, %.0f to %.0f" % (band, rim, foot))
    for line in ('band:SetPoint("TOPLEFT", RIM, -RIM)', "band:SetHeight(WC.Style.HEAD_H)"):
        if line not in window:
            held.append("Window.lua's header band is not the slate itself: no %s" % line)
    return held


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


def aims(window):
    """Every tab change, a shoulder's or WC.Companion.ShowTab's, moves Blizzard's cursor onto the new
    page: left on a button the change hid, any QUEST_LOG_UPDATE focuses the world map (QuestMapFrame.lua's
    full update), a Lua error and the controller's cursor suspended (2026-12-05)."""
    select = re.search(r"(?ms)^\tfunction frame\.SelectTab\(.*?^\tend$", window)
    if not (select and "WC.Window.AimPage(" in select.group(0)):
        return ["choosing a tab leaves Blizzard's cursor where it was, on a page now hidden"]
    # the window's own switch hands itself over: SelectTab runs while the window is built, and asking
    # window() there built it again, without end (the game stopped the addon at every load, 2026-12-05)
    if "WC.Window.AimPage(frame)" not in select.group(0):
        return ["the window's tab switch asks window() for itself: it runs while the window is built, a loop"]
    return []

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
WC = { Style = setmetatable({}, { __index = function() return function() return obj() end end }), MarkIgnored = function() end }
SCROLL = obj()
"""


def scrolls():
    """A list that shrinks under its scroll: the scroll comes back to the new end (Errands went blank
    after reopening, 2026-12-04: 718 down a plan of 11 rows, then a shorter list, the view past its
    end). Every scroll of ours with a bar is ScrollBar.Build's, so the rule lives there; the window's
    other scroll, the Compendium's, keeps its own offset in range (UI.setScroll)."""
    lua = luagame.runtime(unpack_returned_tuples=False)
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


def whole(v, p):
    return abs(v / p - round(v / p)) < 1e-6


def main():
    text = open(SRC, encoding="utf-8").read()
    consts = "\n".join(re.search(r"(?m)^%s.*$" % k, text).group(0) for k in (
        "local PLAQUE_W, PLAQUE_H, PLAQUE_UP = ", "local IDLE_HEAD = ", "local RISE, JOIN_SIDE, JOIN_INNER = ",
        "local TABS_X = ", "local TAB_GAP, TAB_PAD, TAB_MAX = "))
    lay = re.search(r"(?ms)^local function tabLay\(.*?^end$", text).group(0)
    sizes = [int(w) for w, _ in re.findall(r"\{ (\d+), (\d+) \}", re.search(r"local SIZES = \{(.*?)\n", text).group(1))]
    lua = luagame.runtime(unpack_returned_tuples=False)
    lua.execute(consts + "\n" + lay + "\nTABLAY = tabLay\nGAP, PAD, X = TAB_GAP, TAB_PAD, TABS_X")
    tablay, pad, x = lua.eval("TABLAY"), lua.eval("PAD"), lua.eval("X")
    sets = [["Chat", "Settings", "Compendium", "Counter", "Errands"],
            ["Chat", "Settings", "Compendium", "Counter", "Errands", "Something Longer"],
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
    problems += aims(text)
    problems += foot(text)
    problems += labels(text)
    problems += scrolls()
    for p in problems:
        print("FAIL", p)
    print("tabs: %s" % ("%d problems" % len(problems) if problems else "ok"))
    sys.exit(1 if problems else 0)


if __name__ == "__main__":
    main()
