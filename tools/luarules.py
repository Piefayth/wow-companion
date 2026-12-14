"""Check our Lua against the game-code rules we learned the hard way.

docs/game-code-rules.md holds rules every agent must follow by hand;
on 2026-11-10 the Companion window broke one ("mark frames out of combat") and
the player got "Interface action failed" for most of a day. This reads our
files (it never runs in the game) and reports each place a rule is broken:

  error  open-blizzard   opening or closing Blizzard's windows from our code
                         (the chat box, bags, character sheet): taints the
                         gamepad focus, A and B stop working
  error  blizzard-write  setting a field of one of Blizzard's frames or tables
  error  blizzard-call   changing one of Blizzard's frames (Show, SetPoint,
                         SetScript, SetAttribute...)
  error  custom-nav      useCustomNavigation / FocusGamepad / UnfocusGamepad on
                         our frames: the focus manager reads them while
                         switching, so the switch runs tainted
  error  panel-event     firing the panel manager's or bags' events ourselves
  error  click-edge      a SecureActionButtonTemplate on "AnyUp" alone: the
                         wrapper runs and the macro does not ("AnyDown")
  error  chat-print     print() or AddMessage on Blizzard's chat frame outside
                         WC.Problem (Board.lua), the one writer of our lines
                         there (modules print into the sandbox's run record)
  error  module-window  a controller-managed window in player/modules/ (modules run
                         force-tainted; such windows live in the addon's files)
  error  engine-only     a call Blizzard refuses to an addon in a fight, outside
                         Engine.lua (whose helpers wait for the fight's end).
                         The list is read from Blizzard's source for this
                         build (locked_api): SecureHelper:SetSecureValue
                         setters, SecureHelper:WrapFunction methods, and
                         CheckProtectedFunctionsAllowed functions
  error  api-hook        hooksecurefunc on one of the game's C_ namespaces: the
                         hooked call from an addon goes through our wrapper,
                         and the game blocked it (StartCommoditiesPurchase) or
                         the server refused it ("internal auction error" on
                         ConfirmCommoditiesPurchase, 2026-11-25); read the
                         game's events instead
  error  game-read      a read of the game's API in Harvest_Checklist outside its
                         Game.lua (a C_ namespace but C_Timer, a Unit function,
                         GetPlayerFacing, issecretvalue): the game answers with
                         secret values in a battleground, an instance or a fight,
                         and comparing one throws (a creature's tooltip text,
                         2026-12-04); Game.lua turns them, and answers missing a
                         part, into unknown (nil) in one place

A trailing Lua comment starting with `-- rules: ok(rule-name)` accepts that
diagnostic on that line. `-- rules: ok` accepts the line. Explain why.

    python -I tools/guard.py tools/luarules.py                 # every addon and module file
    python -I tools/guard.py tools/luarules.py <file.lua> ...  # only these
    python -I tools/guard.py tools/luarules.py --self-test     # the positive control
The control, tools/luarules_control.lua, exercises the addon rules (and holds
lines that must pass): a checker that misses one of its own examples proves
nothing when it reports a file clean. Run it after changing a rule.
Exit status 1 when an error is found. Not a Lua parser: patterns over the code
with comments and strings blanked (tools/luacheck.py's strip), so code inside a
secure snippet is not checked.
"""

import glob
import os
import re
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from luacheck import game, strip  # noqa: E402

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))

# Blizzard's tables an addon is meant to write into: slash commands, popups,
# key binding names. Writing these is the documented way, not taint.
SANCTIONED_TABLES = {"SlashCmdList", "StaticPopupDialogs", "UISpecialFrames", "UIPanelWindows"}
# shared frames addons are meant to drive: the tooltips (SetOwner, Show, Hide)
SANCTIONED_FRAMES = {"GameTooltip", "ItemRefTooltip", "ShoppingTooltip1", "ShoppingTooltip2", "EmbeddedItemTooltip"}
FRAME_CHANGES = ("Show|Hide|SetShown|SetScript|SetPoint|ClearAllPoints|SetAllPoints|SetParent|"
                 "SetAlpha|SetAttribute|SetSize|SetWidth|SetHeight|EnableMouse|SetFrameStrata|"
                 "SetFrameLevel|RegisterForClicks|UnregisterAllEvents|UnregisterEvent|SetScale|"
                 "SetMovable|SetClampedToScreen|Raise|Lower")
OPEN_BLIZZARD = ("ChatFrame_OpenChat|ChatFrameUtil%.OpenChat|ChatFrameUtil%.ActivateChat|ChatEdit_ActivateChat|"
                 "CloseAllBags|OpenAllBags|ToggleAllBags|ToggleBackpack|ToggleBag|OpenBag|CloseBag|"
                 "ToggleBackpack_Combined|ToggleCharacter|ToggleSpellBook|ToggleFriendsFrame|"
                 "ToggleGameMenu|ToggleWorldMap|ToggleQuestLog|ToggleCollectionsJournal").replace("%.", r"\.")
ENGINE = "addon/WowCompanion/Engine.lua"
# WC.Problem's file: the one place our code writes Blizzard's chat frame
# the addons whose every read of the game passes one file, and that file
READS_THROUGH = {"addon/Harvest_Checklist/": "addon/Harvest_Checklist/Game.lua"}
GAME_READ = re.compile(r"(?<![\w.:])(C_(?!Timer\b)\w+\s*\.\s*\w+|Unit[A-Z]\w*|GetPlayerFacing|issecretvalue)\b")
CHAT_WRITERS = {"addon/WowCompanion/Board.lua", "addon/SimpleController/Core.lua"}
UI_SOURCE = game.UI_SOURCE and os.path.join(game.UI_SOURCE, "Interface", "AddOns")
C_API = set()  # c_api(), read in main


def locked_api():
    """The calls an addon may not make in a fight, read from Blizzard's own
    source for this build (docs/wow-ui-source), not listed by hand:
      - global functions whose body stores through SecureHelper:SetSecureValue
        (the SmartNavigation_Mark*/Set* family);
      - methods wrapped with SecureHelper:WrapFunction (FrameShown,
        HandlePanelOpen...), refused to an insecure caller in combat;
      - functions that check CheckProtectedFunctionsAllowed (ShowUIPanel...).
    Returns (global names, method names)."""
    if not UI_SOURCE:
        sys.exit(game.UI_SOURCE_MISSING)
    globals_, methods = set(), set()
    for path in glob.glob(os.path.join(UI_SOURCE, "**", "*.lua"), recursive=True):
        text = open(path, encoding="utf-8", errors="replace").read()
        for m in re.finditer(r"(?m)^\w+\.(\w+)\s*=\s*SecureHelper:WrapFunction\(", text):
            methods.add(m.group(1))
        # top-level functions, each up to the `end` that closes it at column 0
        for m in re.finditer(r"(?ms)^function ([A-Za-z_]\w*)\(.*?^end", text):
            body = m.group(0)
            if "SecureHelper:SetSecureValue" in body or "CheckProtectedFunctionsAllowed()" in body:
                globals_.add(m.group(1))
    return globals_, methods


def c_api():
    """The game's own functions (the client's, in C): every global name the client lists
    (docs/api-1.60.1.txt) that Blizzard's Lua does not define. A post-hook on one of these runs
    an addon's call through our wrapper (the api-hook rule); one on Blizzard's Lua is fine."""
    listed = set(open(os.path.join(ROOT, "docs", "api-1.60.1.txt"), encoding="utf-8", errors="replace").read().split())
    lua = set()
    for path in glob.glob(os.path.join(UI_SOURCE, "**", "*.lua"), recursive=True):
        lua.update(re.findall(r"(?m)^function ([A-Za-z_]\w*)\(", open(path, encoding="utf-8", errors="replace").read()))
    return listed - lua


def ours_globals(files):
    """Global names our own files define (assigned at the top level)."""
    names = {"WC"}
    # the saved-variable tables each .toc declares
    for toc in glob.glob(os.path.join(ROOT, "addon", "*", "*.toc")):
        for line in open(toc, encoding="utf-8", errors="replace"):
            m = re.match(r"##\s*SavedVariables(?:PerCharacter)?\s*:\s*(.+)", line)
            if m:
                names.update(name.strip() for name in m.group(1).split(",") if name.strip())
    for path in files:
        code, _ = strip(open(path, encoding="utf-8", errors="replace").read())
        for m in re.finditer(r"(?m)^([A-Za-z_]\w*)\s*=(?!=)", code):
            names.add(m.group(1))
        for m in re.finditer(r"(?m)^function\s+([A-Za-z_]\w*)\b", code):
            names.add(m.group(1))
        for m in re.finditer(r"CreateFrame\(\s*\"[^\"]*\"\s*,\s*\"([A-Za-z_]\w*)\"", open(path, encoding="utf-8", errors="replace").read()):
            names.add(m.group(1))
    return names


def is_ours(name, ours):
    return name in ours


# Match Lua literals and comments in source order, including arbitrary long
# brackets and escaped newlines. Only a short comment can carry a waiver.
LITERAL = re.compile(r"""(?:--)?\[(?P<eq>=*)\[.*?(?:\](?P=eq)\]|\Z)"""
                     r"""|"(?:\\.|[^"\\])*"|'(?:\\.|[^'\\])*'|(?P<comment>--[^\n]*)""", re.S)
WAIVER = re.compile(r"--\s*rules: ok(?:\(([a-z-]+)\))?(?=\s|$)")


def waivers(raw):
    if "rules: ok" not in raw:
        return {}
    accepted = {}
    for token in LITERAL.finditer(raw):
        if token["comment"] and (match := WAIVER.match(token["comment"])):
            accepted[raw.count("\n", 0, token.start())] = match[1]
    return accepted


def check(path, ours, locked, reads=None, raw=None):
    if raw is None:
        raw = open(path, encoding="utf-8", errors="replace").read()
    accepted = waivers(raw)
    code, _ = strip(raw)
    raw_lines, lines = raw.split("\n"), code.split("\n")
    rel = game.rel(path, ROOT).replace(os.sep, "/")
    if reads is None:
        reads = any(rel.startswith(d) and rel != f for d, f in READS_THROUGH.items())
    in_module = os.path.normcase(os.path.dirname(os.path.abspath(path))) == os.path.normcase(os.path.join(game.DATA, "modules"))
    found = []

    def report(index, severity, rule, text):
        if accepted.get(index, "") not in (None, rule):
            found.append((rel, index + 1, severity, rule, text))

    # names given to buttons made from SecureActionButtonTemplate in this file
    # (asked only of a file naming the template: over the walking maps' megabytes of tiles it was
    # a third of the check's time)
    secure_buttons = set(re.findall(
        r"\b([A-Za-z_]\w*)\s*=\s*[^\n]*CreateFrame\(\s*\"Button\"[^\n]*SecureActionButtonTemplate", raw)
        if "SecureActionButtonTemplate" in raw else ())

    for index, line in enumerate(lines):
        rawline = raw_lines[index] if index < len(raw_lines) else ""
        for m in re.finditer(r"\b(" + OPEN_BLIZZARD + r")\s*\(", line):
            report(index, "error", "open-blizzard", f"{m.group(1)}() opens or closes Blizzard's window from our code")
        for m in re.finditer(r"(?<![\w.:])([A-Z][A-Za-z0-9_]*)\s*\.\s*([A-Za-z_]\w*)\s*=(?!=)", line):
            name = m.group(1)
            if not is_ours(name, ours) and name not in SANCTIONED_TABLES:
                report(index, "error", "blizzard-write", f"sets {name}.{m.group(2)}: a table our files don't define (Blizzard's, or left from an old version)")
        for m in re.finditer(r"(?<![\w.:])([A-Z][A-Za-z0-9_]*)\s*:\s*(" + FRAME_CHANGES + r")\s*\(", line):
            name = m.group(1)
            if not is_ours(name, ours) and name not in SANCTIONED_FRAMES:
                report(index, "error", "blizzard-call", f"{name}:{m.group(2)}(): a frame our files don't define (Blizzard's, or left from an old version)")
        if re.search(r"\.\s*useCustomNavigation\s*=(?!=)", line) or re.search(r"[.:]\s*(FocusGamepad|UnfocusGamepad)\s*=(?!=)", line) \
                or re.search(r"\bfunction\s+[\w.:]*[.:](FocusGamepad|UnfocusGamepad)\b", line):
            report(index, "error", "custom-nav", "useCustomNavigation/FocusGamepad/UnfocusGamepad on our frame taints the focus switch")
        if re.search(r"TriggerEvent\s*\(", line) and re.search(r"TriggerEvent\s*\(\s*[\"'](UIParentPanelManager|ContainerFrame)\.", rawline):
            report(index, "error", "panel-event", "fires the panel manager's or bags' event from our code")
        # the measured trap (2026-11-09): a secure action button on "AnyUp" alone
        # runs PreClick and PostClick but not its macro. Two edges on purpose
        # (a snippet reading down and up) and plain buttons are fine.
        click = re.search(r"\b([A-Za-z_]\w*)\s*:\s*RegisterForClicks\s*\(", line)
        if click and click.group(1) in secure_buttons and re.search(r"RegisterForClicks\s*\(\s*[\"']AnyUp[\"']\s*\)", rawline):
            report(index, "error", "click-edge", "a secure action button on \"AnyUp\" alone: its macro never runs; register \"AnyDown\"")
        if not in_module and (re.search(r"(?<![\w.:])print\s*\(", line)
                              or rel not in CHAT_WRITERS and re.search(r"\b(DEFAULT_CHAT_FRAME|SELECTED_CHAT_FRAME|ChatFrame\d+)\s*:\s*AddMessage\s*\(", line)):
            report(index, "error", "chat-print", "writes Blizzard's chat frame outside WC.Say/WC.Problem (Board.lua) and SimpleController.Say")
        if in_module and re.search(r"\b(SmartNavigation_MarkFrameFocusable|ShowUIPanel)\s*\(|UIPanelWindows\s*\[", line):
            report(index, "error", "module-window", "a controller-managed window in a module (modules run force-tainted)")
        m = re.search(r"\bhooksecurefunc\s*\(\s*(C_\w+)\s*,", line)
        if m:
            report(index, "error", "api-hook", f"hooks a function of {m.group(1)}: an addon's call then goes through our wrapper (blocked or refused); read the game's events")
        m = re.search(r"\bhooksecurefunc\s*\(\s*[\"']([A-Za-z_]\w*)[\"']", rawline)
        if m and m.group(1) in C_API:
            report(index, "error", "api-hook", f"hooks the game's own {m.group(1)}: an addon's call then goes through our wrapper; read the game's events")
        m = re.search(r"(?<![\w.:])(EditMacro|SetMacroSpell|SetMacroItem)\s*\(", line)
        if m:
            report(index, "error", "macro-edit", f"{m.group(1)}() at runtime: Blizzard's bars update inside the call, which runs as ours (game-code-rules: nothing of ours in Blizzard's shared state)")
        m = re.search(r"CreateFrame\s*\([^\n]*[\"'][^\"']*(ActionBarButton\w*Template|(?<!Secure)ActionButtonTemplate)[^\"']*[\"']", rawline)
        if m and "SimpleController" not in rel:
            report(index, "error", "bar-template", f"a frame from {m.group(1)}: it joins Blizzard's button lists (game-code-rules), use the suite's ActionButton")
        m = reads and GAME_READ.search(line)
        if m:
            report(index, "error", "game-read", f"{m.group(1)}: a read of the game outside the addon's Game.lua, which turns hidden (secret) answers into unknown")
        m = locked.search(line)
        if m and rel != ENGINE and "hooksecurefunc" not in line:
            report(index, "error", "engine-only", f"{m.group(1) or m.group(2)}() is refused to addons in a fight; outside Engine.lua: use its helpers")
    return found


def self_test(ours, locked):
    """Every `-- <rule>` comment in the control must be reported on its line,
    and nothing else."""
    control = os.path.join(ROOT, "tools", "luarules_control.lua")
    rules = {"open-blizzard", "blizzard-write", "blizzard-call", "custom-nav", "panel-event",
             "click-edge", "chat-print", "module-window", "engine-only", "api-hook", "game-read",
             "macro-edit", "bar-template"}
    want = set()
    for number, line in enumerate(open(control, encoding="utf-8").read().split("\n"), 1):
        for rule in re.findall(r"--\s*([a-z-]+)", line):
            if rule in rules:
                want.add((number, rule))
    # the control is read as a file of an addon whose reads pass one file (game-read)
    got = {(line, rule) for _, line, _, rule, _ in check(control, ours | ours_globals([control]), locked, reads=True)}
    module = os.path.join(game.DATA, "modules", "control.lua")
    probe = "UIPanelWindows['Control'] = {}\nprint('module record')"
    module_rules = [(line, rule) for _, line, _, rule, _ in check(module, ours, locked, raw=probe)]
    if module_rules != [(1, "module-window")]:
        print("module control failed", module_rules)
        return 1
    missing = rules - {"module-window"} - {rule for _, rule in want}
    if missing:
        print("no positive control for", sorted(missing))
        return 1
    for line, rule in sorted(want - got):
        print(f"MISSED  line {line}: {rule}")
    for line, rule in sorted(got - want):
        print(f"EXTRA   line {line}: {rule}")
    print(f"self-test: {len(want & got)}/{len(want)} caught, {len(got - want)} extra")
    return 0 if want == got else 1


def main(argv):
    every = sorted(glob.glob(os.path.join(ROOT, "addon", "**", "*.lua"), recursive=True)
                   + glob.glob(os.path.join(game.DATA, "modules", "*.lua")))
    every = [p for p in every if os.path.basename(p) != "Modules.lua"]
    ours = ours_globals(every)
    global C_API
    C_API = c_api()
    names, methods = locked_api()
    # a method on WC is one of Engine's helpers (WC.FrameHidden), never Blizzard's
    locked = re.compile(r"(?<![\w.:])(" + "|".join(sorted(names)) + r")\s*\(|(?<!\bWC)[:.]\s*(" + "|".join(sorted(methods)) + r")\s*\(")
    if argv == ["--self-test"]:
        return self_test(ours, locked)
    targets = [os.path.abspath(a) for a in argv] or every
    found = []
    for path in targets:
        found += check(path, ours, locked)
    for rel, line, severity, rule, text in found:
        print(f"{rel}:{line}: {severity} {rule}: {text}")
    errors = sum(1 for f in found if f[2] == "error")
    warns = len(found) - errors
    print(f"{errors} error(s), {warns} warning(s)" if found else "no rule broken")
    return 1 if errors else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
