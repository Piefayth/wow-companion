"""A builder's look at its own work in the running game, without the player's reload: the worktree's
changed addon files run again in the game (`wow-companion dev-load`), the Companion window opened on a
tab, a screenshot cropped to the window, then everything put back (docs/ui-style.md, "Seeing your
work"). dev-load compares the worktree and installed files to their common Git base, using the
install's build stamp. A file changed on both sides is refused.

    python -I tools/guard.py tools/preview.py <tab> [--setup FILE.lua] [--wait S] [--out PNG] [--name WHO]

  <tab>     the tab to show: Chat, Compendium, Counter, Errands, Settings
  --setup   Lua run after the tab is shown, before the shot (see SETUP below)
  --wait    seconds from the setup to the shot (default 0.6)
  --out     where the shot goes (default target/preview/<tab>-<time>.png)
  --name    who holds the game while it runs (default: the checkout's folder name)

In order: the lock (LOCK: one builder drives the game at a time; a holder older than ten minutes is
taken over); one send that refuses, doing nothing, in a fight, under one of the game's restrictions,
with the Companion window open (the player is using it) or at the auction house, the mailbox or a
vendor; the worktree's changed files run in the game as the addons' own code (`wow-companion dev-load
<worktree>`: src/dev_load.rs, Link.lua's dev_load, which say what a file run again reaches); one send
that asks the same again, opens the window on the tab, runs the setup and answers the window's place on
the screen; the screenshot (tools/shot.ps1), cropped to the window and its tabs and foot; one send that
undoes the setup, shows the tab the window was on and closes it; the installed copies of the same files
run again (`dev-load <worktree> --restore`, tried until a fight lets it, RESTORE_S at most); the lock let
go. It prints the shot's path, what dev-load could not send (a .toc, an .xml, art, a new addon folder:
an install and a reload), and every Lua error the game recorded while the preview ran.

SETUP: Lua of the builder's, run as agent code (`strip --send`: the sandbox, Sandbox.lua) with P, the
preview: P.Root() a frame of the preview's own over the window (hidden at the end), P.window the
Companion window, P.page the tab's page frame, P.Undo(fn) a function the putting back runs. It draws a
new part from the live parts (Style.*), or walks the page with its own pad functions (p.pad, never
input to the game). A setup the tool never put back puts itself back after RESTORE_S; code dev-load ran
is put back only by the tool's restore or a reload.
"""
import argparse
import datetime
import os
import subprocess
import sys
import time
import uuid

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import game  # noqa: E402 (contained, as every tool that imports it)

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
LOCK = os.path.join(game.HOME, "game-preview.lock")  # shared by every worktree on this PC
LOCK_STALE_S = 600  # a holder this old is gone: taken over
RESTORE_S = 120  # a preview left showing puts itself back after this; the code's restore is tried this long
SEND_MOST = 30000  # characters of Lua a send carries: Windows' command line, with its escaping, holds 32,767
ASK_S = 30  # seconds a preview's ask is good for: one the game runs later (a fight held it) does nothing
OPEN_S = 0.3  # from the window's open to its tab (the window is shown by its state driver, a frame later)


def run(*args):
    exe = os.environ.get("WOW_COMPANION_EXE") or game.companion()
    out = subprocess.run([exe, *args], capture_output=True, text=True, encoding="utf-8")
    return out.returncode, (out.stdout + out.stderr).strip()


def send(lua, seconds):
    return run("strip", "--send", lua, str(seconds))[1]


def lua_string(text):
    return '"%s"' % text.replace("\\", "\\\\").replace('"', '\\"').replace("\n", "\\n")


# what the player is doing that a preview never runs over: nil, or why
BUSY = r"""
local function busy()
	local w = WC.Companion.built()
	return WC.Held() or (w and w:IsShown() and "the player has the Companion window open")
		or (((AuctionHouseFrame and AuctionHouseFrame:IsShown()) or (MailFrame and MailFrame:IsShown())
			or (MerchantFrame and MerchantFrame:IsShown())) and "the player is at the auction house, the mailbox or a vendor")
end
"""

# the first send: the player is not using the game, and the errors recorded from now on are the preview's
CHECK = BUSY + r"""
if time() > %(due)d then return end -- asked before a fight, run after it: nobody is looking
local why = busy()
if why then WowCompanion_Strip.Send("BUSY " .. why) return end
if WCPreview and WCPreview.restore then WCPreview.restore() end
WCPreview = { id = %(id)s }
WCPreview.errorsAt = ScriptErrorsFrame and ScriptErrorsFrame.errorData and #ScriptErrorsFrame.errorData or 0
WowCompanion_Strip.Send("FREE")
"""

OPEN = BUSY + r"""
if time() > %(due)d then return end
local P = WCPreview
if not P or P.id ~= %(id)s then return end
local why = busy()
if why then WowCompanion_Strip.Send("BUSY " .. why) return end
local after, problems = {}, {}
local win, opening
local function owns()
	return win and opening and opening == win.opening and win:IsShown()
end
P.tab = WC.Companion.built() and WC.Companion.built().currentTab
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
	if not P.restore then return end
	P.restore = nil
	for i = #after, 1, -1 do pcall(after[i]) end
	for _, f in ipairs(roots) do f:Hide() end
	if owns() then
		local tab = P.tab and win.Tabs and win.Tabs[P.tab]
		if tab and tab.Text then WC.Companion.ShowTab(tab.Text:GetText()) end
		WC.HidePanel(win)
	end
end
C_Timer.After(%(restore_s)d, function() if P.restore then P.restore() end end)
WC.Tap.Fire()
win = WC.Companion.built()
opening = win and win.opening
P.window = win
local function active()
	if not P.restore then return end
	if owns() then return true end
	WowCompanion_Strip.Send("BUSY preview window closed")
end
C_Timer.After(%(open_s)s, function()
	if not active() then return end
	WC.Companion.ShowTab(%(tab)s)
	if not (win and win:IsShown() and win.Tabs and win.Tabs[win.currentTab] and win.Tabs[win.currentTab].Text:GetText() == %(tab)s) then
		problems[#problems + 1] = "the window did not open on " .. %(tab)s
	end
	P.page = win and win.pages and win.pages[win.currentTab]
	local ok, err = pcall(function()
%(setup)s
	end)
	if not ok then problems[#problems + 1] = "setup: " .. tostring(err) end
	C_Timer.After(%(wait)s, function()
		if not active() then return end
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
if P and P.id == PREVIEW_ID and P.restore then P.restore() end
local out = { "RESTORED" }
for i = from + 1, #errors do
	local e = errors[i]
	out[#out + 1] = ("x%s %s"):format(tostring(e.count), tostring(e.message):sub(1, 600))
end
WowCompanion_Strip.Send(table.concat(out, "\n"):sub(1, 6000))
"""


def check_lua(run_id):
    return CHECK % {"id": lua_string(run_id), "due": int(time.time()) + ASK_S}


def open_lua(tab, setup, wait, run_id):
    return OPEN % {"id": lua_string(run_id), "due": int(time.time()) + ASK_S, "restore_s": RESTORE_S, "open_s": OPEN_S, "tab": lua_string(tab),
                   "setup": setup or "", "wait": wait}


def loaded(said):
    """dev-load's output: (what it did: "ran", "nothing" to load, "held" by a fight or the game's
    restriction, or "failed"), its lines."""
    lines = said.splitlines()
    if any(line.startswith("LOADED") for line in lines):
        return "ran", lines
    if "nothing to load" in lines:
        return "nothing", lines
    return ("held" if any("nothing run:" in line for line in lines) else "failed"), lines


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


def put_back():
    """The installed copies of the files dev-load ran, run again; tried until a fight lets it."""
    until = time.time() + RESTORE_S
    while True:
        did, lines = loaded(run("dev-load", ROOT, "--restore")[1])
        for line in lines:
            if not line.startswith("not sent"):
                print("restore: " + line)
        if did != "held":
            if did == "failed":
                print("NOT PUT BACK: the worktree's code stays live in the game until the player's next reload")
            return
        if time.time() > until:
            print("NOT PUT BACK: the worktree's code stays live in the game until the player's next reload")
            return
        time.sleep(5)


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    ap.add_argument("tab")
    ap.add_argument("--setup")
    ap.add_argument("--wait", type=float, default=0.6)
    ap.add_argument("--out")
    ap.add_argument("--name", default=os.path.basename(ROOT))
    args = ap.parse_args()

    setup = open(args.setup, encoding="utf-8").read() if args.setup else ""
    run_id = uuid.uuid4().hex
    if len(open_lua(args.tab, setup, args.wait, run_id)) > SEND_MOST:
        sys.exit("too much for one send (%d characters of %d): a smaller setup" % (len(open_lua(args.tab, setup, args.wait, run_id)), SEND_MOST))

    take_lock(args.name)
    try:
        answer = send(check_lua(run_id), ASK_S)
        if answer != "FREE":
            sys.exit("nothing shown: " + answer.replace("BUSY ", ""))
        did = None
        try:
            did, lines = loaded(run("dev-load", ROOT)[1])
            for line in lines:
                print(line)
            if did not in ("ran", "nothing"):
                sys.exit("nothing shown: the worktree's files did not run")
            answer = send(open_lua(args.tab, setup, args.wait, run_id), ASK_S)
            if answer.startswith(("BUSY", "WAITING")):
                sys.exit("nothing shown: " + answer.replace("BUSY ", ""))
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
            restored = send(RESTORE.replace("PREVIEW_ID", lua_string(run_id)), 20)
            if did == "ran":
                put_back()
            errors = restored.splitlines()[1:] if restored.startswith("RESTORED") else ["(not put back: %s)" % restored]
            for line in errors:
                print("LUA ERROR %s" % line)
    finally:
        drop_lock()


if __name__ == "__main__":
    main()
