"""A builder's look at its own work in the running game, without a reload: the Companion window
opened on a tab with the worktree's changes that can be shown live, a screenshot cropped to the
window, then everything put back (docs/ui-style.md, "Seeing your work"). What changed is the worktree's
addon/ against the installed copy the game runs (game.addons()), never against a branch: what the
game shows is what it loaded.

    python -I tools/preview.py <tab> [--setup FILE.lua] [--wait S] [--out PNG] [--name WHO]

  <tab>     the tab to show: Chat, Compendium, Counter, Errands, Settings
  --setup   Lua run after the tab is shown, before the shot (see SETUP below)
  --wait    seconds from the setup to the shot (default 0.6)
  --out     where the shot goes (default target/preview/<tab>-<time>.png)
  --name    who holds the game while it runs (default: the checkout's folder name)

In order: the lock (LOCK: one builder drives the game at a time; a holder older than ten minutes is
taken over); one send that refuses, doing nothing, in a fight, under one of the game's restrictions,
with the Companion window open (the player is using it) or at the auction house, the mailbox or a
vendor; else applies the changes below, opens the window on the tab, runs the setup and answers the
window's place on the screen; the screenshot (tools/shot.ps1), cropped to the window and its tabs and
foot; one send that puts back every value it changed, hides what the preview showed, shows the tab the
window was on and closes it; the lock let go. It prints the shot's path and every Lua error the game
recorded while the preview ran. A preview the tool never put back puts itself back after RESTORE_S.

What is shown live, and what is not (the only Lua path into a running game is agent code, `strip
--send`: the sandbox, Sandbox.lua). Re-running an existing file of ours there is not a preview: the
sandbox refuses its first global function (`refusing to replace the global`), what it did define stays
agent code until a reload (Core's gate then refuses every press of the player's through it: Engine.lua),
and running the old version again repeats its load (frames, hooks, registrations) rather than undoing
it. So the preview never re-runs an existing file. It shows:
  - a changed literal value: a top-level `Path = <literal>` (a number, a string, a boolean, or a table
    of them) whose Path reaches a global table (`Style.NAME = { ... }` in Style.lua, where Style is
    WC.Style). Set in place (a table's fields changed in the table every page already holds) and put
    back exactly: the very values that were there. What read the value only at load (a font object's
    colour, a frame built once) keeps the old one: the shot then shows no change.
  - a new file (in the worktree, not installed): run as agent code, in .toc order, its frames and
    registrations staying until a reload (frames cannot be destroyed). It must fit one send
    (SEND_MOST): every send stays in the inbox for the rest of the session and is read again at every
    later message's load.
  - SETUP: Lua of the builder's, run as agent code with P, the preview: P.Root() a frame of the
    preview's own over the window (hidden at the end), P.window the Companion window, P.page the
    tab's page frame, P.Undo(fn) a function the putting back runs. It draws a new part from the live
    parts (Style.*) and the new files, or walks the page with its own pad functions (p.pad, never
    input to the game).
Everything else is listed as not shown, with its file and lines: a change inside a function or a
build (code that ran at load), a changed local, a .toc, an .xml, art (the game reads the installed
copy; a texture it loaded keeps its path for the session). Those need an install and a reload.
"""
import argparse
import datetime
import difflib
import os
import re
import subprocess
import sys
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import game  # noqa: E402 (contained, as every tool that imports it)

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
LOCK = r"S:\wc-worktrees\game-preview.lock"  # beside every builder's worktree
LOCK_STALE_S = 600  # a holder this old is gone: taken over
RESTORE_S = 120  # a preview left showing puts itself back after this
SEND_MOST = 30000  # characters of Lua a send carries: Windows' command line, with its escaping, holds 32,767
ASK_S = 30  # seconds a preview's ask is good for: one the game runs later (a fight held it) does nothing
OPEN_S = 0.3  # from the window's open to its tab (the window is shown by its state driver, a frame later)

# ---------------------------------------------------------------------------------------------------
# Lua's tokens, enough to find a file's top-level statements exactly

KEYWORDS = set("""and break do else elseif end false for function if in local nil not or repeat
return then true until while""".split())
_LEX = re.compile(r"""
    (?P<space>\s+)
  | (?P<comment>--\[(?P<cl>=*)\[.*?\](?P=cl)\]|--[^\n]*)
  | (?P<long>\[(?P<ll>=*)\[.*?\](?P=ll)\])
  | (?P<string>"(?:\\.|\\\n|[^"\\\n])*"|'(?:\\.|\\\n|[^'\\\n])*')
  | (?P<number>0[xX][0-9a-fA-F]+|(?:\d+\.?\d*|\.\d+)(?:[eE][-+]?\d+)?)
  | (?P<name>[A-Za-z_]\w*)
  | (?P<op>\.\.\.|\.\.|==|~=|<=|>=|[-+*/%^#<>=(){}\[\];:,.])
""", re.X | re.S)


def lex(source):
    """[(kind, text, line)]: kind "name", "keyword", "number", "string" or "op"; comments dropped."""
    out, at, line = [], 0, 1
    while at < len(source):
        m = _LEX.match(source, at)
        if not m:
            raise ValueError("line %d: no Lua token at %r" % (line, source[at:at + 20]))
        kind = next(k for k in ("space", "comment", "long", "string", "number", "name", "op") if m.group(k) is not None)
        text = m.group(0)
        if kind == "long":
            kind = "string"
        if kind == "name" and text in KEYWORDS:
            kind = "keyword"
        if kind not in ("space", "comment"):
            out.append((kind, text, line))
        line += text.count("\n")
        at = m.end()
    return out


# a token after which a name begins a new statement: nothing in Lua's grammar lets an expression go on
# with a name (a call's argument is in brackets, a table or a string)
_ENDS = {"end", "true", "false", "nil", ")", "]", "}", "...", ";"}


def _ends_statement(tok):
    return tok[0] in ("name", "number", "string") or tok[1] in _ENDS


def _literal(toks, i):
    """The end of a literal starting at toks[i] (a number, a string, true, false, nil, a minus before a
    number, or a table of them), or None when it is not one."""
    kind, text, _ = toks[i]
    if kind in ("number", "string") or text in ("true", "false", "nil"):
        return i + 1
    if text == "-" and i + 1 < len(toks) and toks[i + 1][0] == "number":
        return i + 2
    if text != "{":
        return None
    i += 1
    while toks[i][1] != "}":
        if toks[i][0] == "name" and toks[i + 1][1] == "=":
            i += 2
        elif toks[i][1] == "[":
            j = _literal(toks, i + 1)
            if j is None or toks[j][1] != "]" or toks[j + 1][1] != "=":
                return None
            i = j + 2
        j = _literal(toks, i)
        if j is None:
            return None
        i = j
        if toks[i][1] in (",", ";"):
            i += 1
        elif toks[i][1] != "}":
            return None
    return i + 1


def _path(toks, i):
    """A dotted name from toks[i] (a.b.c): its names and the index after it, or None."""
    if toks[i][0] != "name":
        return None
    names = [toks[i][1]]
    i += 1
    while i + 1 < len(toks) and toks[i][1] == "." and toks[i + 1][0] == "name":
        names.append(toks[i + 1][1])
        i += 2
    return names, i


def statements(source):
    """What a preview reads of a file's top level: (literals, aliases, locals, tokens, assigned: every
    top-level `a.b = ...`'s path). literals:
    [(path names, the literal's Lua, first token, end token)] for `a.b = <literal>`; aliases: a
    top-level local's name -> the dotted path it stands for (`local S = WC.Style`, or `local Style =
    {}` with `WC.Style = Style`); locals: every top-level local's name."""
    toks = lex(source)
    toks.append(("eof", "", toks[-1][2] if toks else 1))
    depth = loops = brackets = 0
    locals_, aliases, literals, published, assigned = set(), {}, [], [], []
    for i, (kind, text, _) in enumerate(toks[:-1]):
        top = depth == 0 and brackets == 0
        if top and kind == "keyword" and text == "local":
            if toks[i + 1][1] == "function":
                locals_.add(toks[i + 2][1])
            else:
                j = i + 1
                while toks[j][0] == "name":
                    locals_.add(toks[j][1])
                    if toks[j + 1][1] != ",":
                        break
                    j += 2
                # local NAME = a.b.c, and nothing after the path: NAME stands for it
                p = _path(toks, i + 3) if toks[i + 1][0] == "name" and toks[i + 2][1] == "=" else None
                if p and _starts(toks, p[1]):
                    aliases[toks[i + 1][1]] = p[0]
        elif top and kind == "name" and (i == 0 or _ends_statement(toks[i - 1])):
            p = _path(toks, i)
            if p and toks[p[1]][1] == "=":
                assigned.append(p[0])
                end = _literal(toks, p[1] + 1)
                if end is not None and _starts(toks, end):
                    literals.append((p[0], " ".join(t[1] for t in toks[p[1] + 1:end]), i, end))
                else:
                    # a.b = NAME: a top-level local NAME published at a.b
                    q = _path(toks, p[1] + 1)
                    if q and len(q[0]) == 1 and _starts(toks, q[1]):
                        published.append((q[0][0], p[0]))
        if kind == "keyword":
            if text in ("function", "if", "repeat"):
                depth += 1
            elif text in ("while", "for"):
                depth += 1
                loops += 1
            elif text == "do":
                if loops:
                    loops -= 1
                else:
                    depth += 1
            elif text in ("end", "until"):
                depth -= 1
        elif text in ("(", "[", "{"):
            brackets += 1
        elif text in (")", "]", "}"):
            brackets -= 1
    for name, path in published:
        if name in locals_ and name not in aliases:
            aliases[name] = path
    return literals, aliases, locals_, toks, assigned


def _starts(toks, i):
    """Whether toks[i] can only begin a new statement (or end the file) after a literal or a name:
    a name, a statement's keyword, `;`; never what goes on an expression (an operator, a call)."""
    kind, text, _ = toks[i]
    return kind in ("eof", "name") or text in (";", "local", "function", "if", "for", "while", "do",
                                                "repeat", "return", "break")


def resolve(names, aliases, locals_, seen=()):
    """The global path a statement's target stands for, or None (a local no global path reaches)."""
    root = names[0]
    if root in aliases and root not in seen:
        base = resolve(aliases[root], aliases, locals_, seen + (root,))
        return base + names[1:] if base else None
    if root in locals_:
        return None
    return names


def changes(base, new):
    """What a file's change is, against its base: (patches, not shown). patches: [(global path,
    literal Lua or None to remove)]; not shown: [(first line, last line)] in the new file of what
    changed outside them (inside a function, a local, a call...)."""
    def read(source):
        lits, aliases, locals_, toks, assigned = statements(source)
        set_by_code = {".".join(p) for p in (resolve(n, aliases, locals_) for n in assigned) if p}
        by = {}
        taken = set()
        for names, rhs, first, end in lits:
            path = resolve(names, aliases, locals_)
            if not path:
                continue
            key = ".".join(path)
            if key in by:  # set twice at the top: which one a page holds is not the file's to say
                by[key] = None
                continue
            by[key] = (rhs, first, end)
        for key, v in by.items():
            if v:
                taken.update(range(v[1], v[2]))
        # what is left, a line at a time (its tokens' words): what changed in it is said by line
        rest = []
        for k, t in enumerate(toks):
            if k in taken or t[0] == "eof":
                continue
            if rest and rest[-1][1] == t[2]:
                rest[-1] = (rest[-1][0] + " " + t[1], t[2])
            else:
                rest.append((t[1], t[2]))
        values = {k: v[0] for k, v in by.items() if v}
        return values, rest, {k for k, v in by.items() if v is None}, set_by_code - set(values)
    old, old_rest, old_twice, _ = read(base)
    now, now_rest, now_twice, now_code = read(new)
    # a value no longer set is taken away; one now set by code is code (said below, by its line)
    patches = [(k, now.get(k)) for k in sorted(set(old) | set(now)) if old.get(k) != now.get(k) and k not in now_code]
    not_shown = []
    if [t for t, _ in old_rest] == [t for t, _ in now_rest]:
        return patches, [(0, 0)] if old_twice != now_twice else []
    matcher = difflib.SequenceMatcher(None, [t for t, _ in old_rest], [t for t, _ in now_rest], autojunk=False)
    for op, a1, a2, b1, b2 in matcher.get_opcodes():
        if op == "equal":
            continue
        lines = [ln for _, ln in now_rest[b1:b2]] or [now_rest[min(b1, len(now_rest) - 1)][1]]
        not_shown.append((min(lines), max(lines)))
    if old_twice != now_twice:
        not_shown.append((0, 0))
    return patches, not_shown


# ---------------------------------------------------------------------------------------------------
# the worktree against the installed copy

def read_text(path):
    """A file's bytes, its line ends as Lua reads them (the installed copy may end its lines in CR LF);
    None when there is none."""
    try:
        with open(path, "rb") as f:
            return f.read().replace(b"\r\n", b"\n")
    except OSError:
        return None


def toc_order():
    """Every addon file of ours in the order the game loads it: addons by their dependencies, then by
    name; each addon's files in its .toc's order. -> {path: rank}"""
    tocs = {}
    for folder in sorted(os.listdir(os.path.join(ROOT, "addon"))):
        toc = os.path.join(ROOT, "addon", folder, folder + ".toc")
        if os.path.isfile(toc):
            tocs[folder] = open(toc, encoding="utf-8-sig").read().splitlines()
    deps = {}
    for name, lines in tocs.items():
        want = []
        for line in lines:
            m = re.match(r"##\s*(?:Dependencies|RequiredDeps|OptionalDeps|Dep\w*)\s*:\s*(.*)", line)
            if m:
                want += [d.strip() for d in m.group(1).split(",") if d.strip() in tocs]
        deps[name] = want
    order, done = [], set()

    def visit(name, path=()):
        if name in done or name in path:
            return
        for d in deps[name]:
            visit(d, path + (name,))
        done.add(name)
        order.append(name)
    for name in sorted(tocs):
        visit(name)
    rank = {}
    for name in order:
        for line in tocs[name]:
            line = line.strip()
            if line and not line.startswith("#"):
                rank["addon/%s/%s" % (name, line.replace("\\", "/"))] = len(rank)
    return rank


def worktree_changes(installed):
    """(patches [(file, path, lua)], new files [path], not shown [(file, words)]) of addon/ against the
    installed AddOns folder."""
    changed = []
    for folder, _, names in os.walk(os.path.join(ROOT, "addon")):
        for name in names:
            path = os.path.relpath(os.path.join(folder, name), ROOT).replace("\\", "/")
            there = os.path.join(installed, path[len("addon/"):])
            if read_text(there) != read_text(os.path.join(ROOT, path)):
                changed.append(path)
    rank = toc_order()
    patches, new, not_shown = [], [], []
    for path in sorted(set(changed), key=lambda p: (rank.get(p, len(rank)), p)):
        full = os.path.join(ROOT, path)
        if not os.path.exists(full):
            not_shown.append((path, "removed: needs a reload"))
            continue
        if path.endswith(".toc"):
            not_shown.append((path, "a .toc is read at the game's start (a new file in it: at a reload; a new addon folder: a restart)"))
            continue
        if not path.endswith(".lua"):
            not_shown.append((path, "the game reads the installed copy of this at its load: needs an install and a reload"
                              + (" (a changed texture also a new name)" if path.lower().endswith((".tga", ".blp", ".png")) else "")))
            continue
        old, now = read_text(os.path.join(installed, path[len("addon/"):])), read_text(full)
        old, now = old and old.decode("utf-8"), now.decode("utf-8")
        if old is None:
            if path not in rank:
                not_shown.append((path, "a new file no .toc names: the game would never load it"))
            else:
                new.append(path)
            continue
        found, outside = changes(old, now)
        patches += [(path, p, lua) for p, lua in found]
        for first, last in outside:
            where = "line %d" % first if first == last else "lines %d-%d" % (first, last)
            not_shown.append((path, "%s: code, a local or a value set twice: needs an install and a reload"
                              % (where if first else "a value set twice")))
    return patches, new, not_shown


# ---------------------------------------------------------------------------------------------------
# the game

def send(lua, seconds):
    out = subprocess.run([game.companion(), "strip", "--send", lua, str(seconds)], capture_output=True,
                         text=True, encoding="utf-8")
    return (out.stdout + out.stderr).strip()


def lua_string(text):
    return '"%s"' % text.replace("\\", "\\\\").replace('"', '\\"').replace("\n", "\\n")


OPEN = r"""
if time() > %(due)d then return end -- asked before a fight, run after it: nobody is looking
local P = WCPreview or {}
WCPreview = P
if P.restore then P.restore() end
local w = WC.Companion.built()
local why
if InCombatLockdown() then why = "the player is in a fight" end
local active, kinds = C_RestrictedActions and C_RestrictedActions.IsAddOnRestrictionActive, Enum.AddOnRestrictionType
if not why and active and kinds then
	for name, value in pairs(kinds) do if name ~= "Chat" and active(value) then why = "the game's " .. name .. " restriction is on" end end
end
if not why and w and w:IsShown() then why = "the player has the Companion window open" end
if not why and ((AuctionHouseFrame and AuctionHouseFrame:IsShown()) or (MailFrame and MailFrame:IsShown())
	or (MerchantFrame and MerchantFrame:IsShown())) then why = "the player is at the auction house, the mailbox or a vendor" end
if why then WowCompanion_Strip.Send("BUSY " .. why) return end
local undo, after, problems = {}, {}, {}
local token = {}
P.token = token
local errors = ScriptErrorsFrame and ScriptErrorsFrame.errorData
P.errorsAt = errors and #errors or 0
P.tab = w and w.currentTab
local function set(t, k, v) undo[#undo + 1] = { t, k, t[k] } t[k] = v end
local function into(t, k, v)
	local old = t[k]
	if type(old) == "table" and type(v) == "table" then
		for kk in pairs(old) do if v[kk] == nil then set(old, kk, nil) end end
		for kk, vv in pairs(v) do into(old, kk, vv) end
	elseif old ~= v then set(t, k, v) end
end
function P.Patch(path, v)
	local t, key = _G, nil
	for name in path:gmatch("[^.]+") do
		if key then t = type(t) == "table" and t[key] or nil end
		key = name
	end
	if type(t) ~= "table" then problems[#problems + 1] = path .. ": nothing there to change" return end
	into(t, key, v)
end
local roots = {}
function P.Root()
	local f = CreateFrame("Frame", nil, UIParent)
	f:SetFrameStrata("FULLSCREEN")
	f:SetAllPoints(P.window)
	roots[#roots + 1] = f
	return f
end
function P.Undo(fn) after[#after + 1] = fn end
function P.restore()
	if P.token ~= token then return end
	P.token, P.restore = nil, nil
	for i = #after, 1, -1 do pcall(after[i]) end
	for i = #undo, 1, -1 do local u = undo[i] u[1][u[2]] = u[3] end
	for _, f in ipairs(roots) do f:Hide() end
	local win = WC.Companion.built()
	if win and win:IsShown() then
		local tab = P.tab and win.Tabs and win.Tabs[P.tab]
		if tab and tab.Text then WC.Companion.ShowTab(tab.Text:GetText()) end
		WC.Tap.Fire()
	end
end
C_Timer.After(%(restore_s)d, function() if P.token == token and P.restore then P.restore() end end)
local function run(what, fn) local ok, err = pcall(fn) if not ok then problems[#problems + 1] = what .. ": " .. tostring(err) end end
%(patches)s
%(files)s
WC.Tap.Fire()
C_Timer.After(%(open_s)s, function()
	P.window = WC.Companion.built()
	WC.Companion.ShowTab(%(tab)s)
	local win = P.window
	if not (win and win:IsShown() and win.Tabs and win.Tabs[win.currentTab] and win.Tabs[win.currentTab].Text:GetText() == %(tab)s) then
		problems[#problems + 1] = "the window did not open on " .. %(tab)s
	end
	P.page = win and win.pages and win.pages[win.currentTab]
	run("setup", function()
%(setup)s
	end)
	C_Timer.After(%(wait)s, function()
		local l, t, r, b = win:GetLeft(), win:GetTop(), win:GetRight(), win:GetBottom()
		for _, c in ipairs({ win:GetChildren() }) do
			if c:IsShown() and c:GetLeft() then
				l, t, r, b = math.min(l, c:GetLeft()), math.max(t, c:GetTop()), math.max(r, c:GetRight()), math.min(b, c:GetBottom())
			end
		end
		local s = win:GetEffectiveScale()
		local pw, ph = GetPhysicalScreenSize()
		local px = s * ph / 768
		WowCompanion_Strip.Send(("SHOWN %%.1f %%.1f %%.1f %%.1f %%d %%d\n%%s"):format(l * px, ph - t * px, r * px, ph - b * px, pw, ph,
			table.concat(problems, "\n")))
	end)
end)
"""

RESTORE = r"""
local P = WCPreview
local errors = ScriptErrorsFrame and ScriptErrorsFrame.errorData or {}
local from = P and P.errorsAt or #errors
if P and P.restore then P.restore() end
local out = { "RESTORED" }
for i = from + 1, #errors do
	local e = errors[i]
	out[#out + 1] = ("x%s %s"):format(tostring(e.count), tostring(e.message):sub(1, 600))
end
WowCompanion_Strip.Send(table.concat(out, "\n"):sub(1, 6000))
"""


def open_lua(tab, patches, files, setup, wait):
    patch_lua = "\n".join('run(%s, function() P.Patch(%s, %s) end)' % (lua_string(f + ": " + p), lua_string(p), lua or "nil")
                          for f, p, lua in patches)
    file_lua = []
    for path in files:
        folder = path.split("/")[1]
        body = open(os.path.join(ROOT, path), encoding="utf-8").read()
        file_lua.append("run(%s, function()\n(function(...)\n%s\nend)(%s, {})\nend)" % (lua_string(path), body, lua_string(folder)))
    return OPEN % {"due": int(time.time()) + ASK_S, "restore_s": RESTORE_S, "patches": patch_lua, "files": "\n".join(file_lua), "open_s": OPEN_S,
                   "tab": lua_string(tab), "setup": setup or "", "wait": wait}


# ---------------------------------------------------------------------------------------------------
# the lock

def take_lock(name):
    said = False
    while True:
        try:
            fd = os.open(LOCK, os.O_CREAT | os.O_EXCL | os.O_WRONLY)
        except FileExistsError:
            try:
                holder = open(LOCK, encoding="utf-8").read().strip()
                age = time.time() - os.path.getmtime(LOCK)
            except OSError:
                continue
            if age > LOCK_STALE_S:
                print("taking the game over from %s (held %d s)" % (holder, age))
                try:
                    os.remove(LOCK)
                except OSError:
                    pass
                continue
            if not said:
                print("waiting for %s to finish with the game" % holder)
                said = True
            time.sleep(2)
            continue
        with os.fdopen(fd, "w", encoding="utf-8") as f:
            f.write("%s since %s\n" % (name, datetime.datetime.now().strftime("%H:%M:%S")))
        return


def drop_lock():
    try:
        os.remove(LOCK)
    except OSError:
        pass


# ---------------------------------------------------------------------------------------------------

def shot(rect, out):
    """The screen, tools/shot.ps1's (halved), cropped to rect (physical pixels: left, top, right,
    bottom, the screen's width and height) and saved at out."""
    from PIL import Image
    taken = subprocess.run(["powershell", "-NoProfile", "-File", os.path.join(ROOT, "tools", "shot.ps1")],
                           capture_output=True, text=True, encoding="utf-8").stdout.strip().splitlines()
    if not taken or taken[-1].startswith("error"):
        sys.exit("the screenshot failed: %s" % (taken[-1] if taken else "nothing said"))
    image = Image.open(taken[-1])
    left, top, right, bottom, width, _ = rect
    k = image.width / width
    box = (max(0, int(left * k)), max(0, int(top * k)), min(image.width, int(right * k + 1)), min(image.height, int(bottom * k + 1)))
    os.makedirs(os.path.dirname(out), exist_ok=True)
    image.crop(box).save(out)
    return out


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    ap.add_argument("tab")
    ap.add_argument("--setup")
    ap.add_argument("--wait", type=float, default=0.6)
    ap.add_argument("--out")
    ap.add_argument("--name", default=os.path.basename(ROOT))
    args = ap.parse_args()

    installed = game.addons()
    if not installed or not os.path.isdir(installed):
        sys.exit("the game's AddOns folder is not set: choose it in the setup window")
    patches, files, not_shown = worktree_changes(installed)
    setup = open(args.setup, encoding="utf-8").read() if args.setup else ""
    lua = open_lua(args.tab, patches, files, setup, args.wait)
    for path, words in not_shown:
        print("NOT SHOWN %s: %s" % (path, words))
    if len(lua) > SEND_MOST:
        sys.exit("too much for one send (%d characters of %d): preview fewer new files, or a smaller setup" % (len(lua), SEND_MOST))
    for f, p, v in patches:
        print("live: %s %s" % (p, "removed" if v is None else "= " + v))
    for path in files:
        print("live: %s (new: run as agent code; what it made stays until a reload)" % path)

    take_lock(args.name)
    try:
        answer = send(lua, ASK_S)
        if answer.startswith(("BUSY", "WAITING")):
            sys.exit("nothing shown: " + answer.replace("BUSY ", ""))
        try:
            head, _, problems = answer.partition("\n")
            if not head.startswith("SHOWN"):
                sys.exit("not shown: " + answer)
            rect = [float(x) for x in head.split()[1:]]
            out = args.out or os.path.join(ROOT, "target", "preview", "%s-%s.png" % (args.tab, time.strftime("%H%M%S")))
            print("shot: %s" % shot(rect, out))
            for line in problems.splitlines():
                print("PROBLEM %s" % line)
        finally:
            # whatever the answer was, the game may be showing it: put back
            restored = send(RESTORE, 20)
            errors = restored.splitlines()[1:] if restored.startswith("RESTORED") else ["(not put back: %s)" % restored]
            for line in errors:
                print("LUA ERROR %s" % line)
    finally:
        drop_lock()


if __name__ == "__main__":
    main()
