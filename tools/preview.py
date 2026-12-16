"""Show a worktree's addon changes on a Companion tab and save a cropped screenshot.

    python -I tools/guard.py tools/preview.py Chat [--setup FILE.lua] [--wait S] [--out PNG]
        [--name WHO] [--hold RELEASE_FILE]

After the shot, --hold keeps the tab shown until the named file is created.
The running game owns the undo actions and installed code. The holder renews
its lease while waiting, capturing and holding. A dead holder stops renewing.

Setup runs as sandboxed Lua with P.window, P.page, P.Root() for an overlay and
P.Undo(fn) for cleanup. A wrapper can pass main(argv, after_shot=fn) to inspect
more pages during the same opening. The callback receives (rect, out, ask).
"""
from contextlib import contextmanager
import argparse
import datetime
import math
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import threading
import time
import uuid

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import game  # noqa: E402 (contained, as every tool that imports it)

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
LOCK = os.path.join(game.HOME, "game-preview.lock")  # shared by every worktree on this PC
LEASE_S = 120  # renewed halfway through; every strip ask has its own shorter deadline
SEND_MOST = 30000  # characters of Lua a send carries: Windows' command line, with its escaping, holds 32,767
ASK_S = 30  # seconds a preview's ask is good for: one the game runs later (a fight held it) does nothing
OPEN_S = 0.3  # from the window's open to its tab (the window is shown by its state driver, a frame later)


def run(*args):
    exe = os.environ.get("WOW_COMPANION_EXE") or game.companion()
    out = subprocess.run([exe, *args], capture_output=True, text=True, encoding="utf-8")
    return out.returncode, (out.stdout + out.stderr.removeprefix("error: ")).strip()


def send(lua, seconds):
    return run("strip", "--send", lua, str(seconds))[1]


def lua_string(text):
    return '"%s"' % text.replace("\\", "\\\\").replace('"', '\\"').replace("\n", "\\n")


OWNER = '''WowCompanion_Strip.Send(WC.Link.PreviewOwner and ("OWNER " .. WC.Link.PreviewOwner())
    or "the loaded Link addon lacks preview UI rollback")'''

# Each action answers its own strip ask. Only the opening that the tool
# actually showed can be measured or closed, even when the same frame reopens.
OPEN = r"""
local win, why = P.available()
if not win then return WowCompanion_Strip.Send("BUSY " .. (why or "window unavailable")) end
local tab = win:GetAttribute("tab")
local opening
function P.owns() return win and opening == win.opening and win:IsShown() end
P.Undo(function() if P.owns() then WC.HidePanel(win) end end)
P.Undo(function()
	if P.owns() then
		local previous = tab and win.Tabs and win.Tabs[tab]
		if previous and previous.Text then WC.Companion.ShowTab(previous.Text:GetText()) end
	end
end)
function P.Root()
	local parent = P.overlayParent()
	local f = CreateFrame("Frame", nil, parent)
	f:SetAllPoints(parent)
	return f
end
WC.Tap.Fire()
opening = win.opening
P.window = win
C_Timer.After(%(open_s)s, function()
	if not P.active() or not P.owns() then return WowCompanion_Strip.Send("BUSY preview window closed") end
	WC.Companion.ShowTab(%(tab)s)
	local selected = win.Tabs and win.Tabs[win:GetAttribute("tab")]
	if not selected or selected.Text:GetText() ~= %(tab)s then
		return WowCompanion_Strip.Send("window did not open on " .. %(tab)s)
	end
	P.page = win.pages and win.pages[win:GetAttribute("tab")]
	local ok, err = pcall(function()
%(setup)s
	end)
	WowCompanion_Strip.Send(ok and "OPENED" or ("setup failed: " .. tostring(err)))
end)
"""

BOUNDS = r"""
if not P.owns() then return WowCompanion_Strip.Send("BUSY preview window closed") end
local win = P.window
local l, t, r, b = win:GetLeft(), win:GetTop(), win:GetRight(), win:GetBottom()
for _, c in ipairs({ win:GetChildren() }) do
	if c:IsShown() and c:GetLeft() then
		l, t, r, b = math.min(l, c:GetLeft()), math.max(t, c:GetTop()), math.max(r, c:GetRight()), math.min(b, c:GetBottom())
	end
end
local pw, ph = GetPhysicalScreenSize()
local px = win:GetEffectiveScale() * ph / 768
WowCompanion_Strip.Send(("SHOWN %.1f %.1f %.1f %.1f %d %d"):format(l * px, ph - t * px, r * px, ph - b * px, pw, ph))
"""


def action(run_id, body, seconds=ASK_S):
    return ("local P = WCPreview\n"
            "if not P or P.id ~= %s or time() > %d or not (P.renew and P.renew(%d)) then "
            'return WowCompanion_Strip.Send("preview inactive") end\n' %
            (lua_string(run_id), int(time.time()) + math.ceil(seconds), math.ceil(seconds + ASK_S))) + body


def lock_file(handle, wait):
    """Locks belong to the open handle. The OS releases them even after a kill."""
    if os.name == "nt":
        import msvcrt
        handle.seek(0)
        msvcrt.locking(handle.fileno(), msvcrt.LK_LOCK if wait else msvcrt.LK_NBLCK, 1)
    else:
        import fcntl
        fcntl.flock(handle, fcntl.LOCK_EX | (0 if wait else fcntl.LOCK_NB))


@contextmanager
def launcher_lifetime():
    """The Windows command's PID belongs to guard.py. Killing it also ends its preview worker."""
    if os.name != "nt":
        yield
        return
    import _winapi
    from multiprocessing import Pipe
    from multiprocessing.connection import wait
    parent = _winapi.OpenProcess(_winapi.SYNCHRONIZE, False, os.getppid())
    try:
        reader, writer = Pipe(duplex=False)
        with reader, writer:
            def watch():
                if parent in wait([reader, parent]):
                    os._exit(1)

            watcher = threading.Thread(target=watch)
            watcher.start()
            try:
                yield
            finally:
                writer.close()
                watcher.join()
    finally:
        _winapi.CloseHandle(parent)


@contextmanager
def game_lock(name):
    # Publish the holder before another process can read it. Never unlink a lock
    # file: a contender could already have its old inode open.
    with open(LOCK, "a+b") as owner:
        with open(LOCK + ".gate", "a+b") as gate:
            lock_file(gate, True)
            try:
                lock_file(owner, False)
            except (PermissionError, BlockingIOError):
                owner.seek(1)
                sys.exit("game preview held by " + owner.read().decode("utf-8"))
            since = datetime.datetime.now().astimezone().isoformat(timespec="seconds")
            owner.truncate(0)
            owner.write(f" {name} (PID {os.getpid()}) since {since}".encode("utf-8"))
            owner.flush()
        yield


def shot(rect, out):
    """The WoW client cropped to rect (physical pixels: left, top, right,
    bottom, the screen's width and height) and saved at out."""
    from PIL import Image
    left, top, right, bottom, width, _ = rect
    with tempfile.TemporaryDirectory() as folder:
        full = os.path.join(folder, "screen.png")
        taken = subprocess.run(["powershell", "-NoProfile", "-File", os.path.join(ROOT, "tools", "shot.ps1"), full],
                               capture_output=True, text=True, encoding="utf-8")
        if taken.returncode:
            sys.exit("the screenshot failed: " + (taken.stderr or taken.stdout).strip())
        with Image.open(full) as image:
            k = image.width / width
            box = (max(0, int(left * k)), max(0, int(top * k)), min(image.width, int(right * k + 1)), min(image.height, int(bottom * k + 1)))
            Path(out).parent.mkdir(parents=True, exist_ok=True)
            image.crop(box).save(out)
    return out


@contextmanager
def renewing(run_id):
    channel = threading.Lock()
    stopped = threading.Event()
    failed = threading.Event()
    problem = []

    def ask(body, seconds=ASK_S):
        with channel:
            return send(action(run_id, body, seconds), seconds)

    def heartbeat():
        while not stopped.wait(LEASE_S / 2):
            try:
                # The companion serves one ask at a time. A long observation
                # renews for its declared duration before it occupies the strip.
                with channel:
                    if stopped.is_set():
                        return
                    _, reply = run("dev-load", "--renew", run_id)
                if reply == "RENEWED":
                    continue
                problem.append(reply)
            except Exception as err:
                problem.append(str(err))
            failed.set()
            return

    def wait(seconds):
        if failed.wait(seconds):
            sys.exit("preview lease lost: " + problem[0])

    worker = threading.Thread(target=heartbeat)
    worker.start()
    try:
        yield ask, wait
        wait(0)
    finally:
        stopped.set()
        worker.join()


def release(run_id):
    pending = "restore pending until the game is free"
    _, reply = run("dev-load", "--release", run_id)
    if reply == pending:
        print(pending, flush=True)
        while reply == pending:
            time.sleep(ASK_S)  # one status read per strip deadline while combat defers cleanup
            _, reply = run("dev-load", "--release", run_id)
    if reply.startswith("RESTORED: "):
        status, *errors = reply.splitlines()
        print(status)
        for line in errors:
            print("LUA ERROR " + line)
    elif reply != "no matching preview":
        message = reply if reply.startswith(("RELOAD REQUIRED", "RESTORE UNVERIFIED")) else "restore unconfirmed: " + reply
        if sys.exc_info()[0] is None:
            sys.exit(message)
        print(message, file=sys.stderr)


def main(argv=None, *, after_shot=None):
    ap = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    ap.add_argument("tab")
    ap.add_argument("--setup", type=Path)
    ap.add_argument("--wait", type=float, default=0.6, help="seconds to settle after setup, before capture")
    ap.add_argument("--out")
    ap.add_argument("--hold", type=Path, metavar="RELEASE_FILE", help="keep showing the page until this file is created")
    ap.add_argument("--name", default=os.path.basename(ROOT))
    args = ap.parse_args(argv)
    if not math.isfinite(args.wait) or args.wait < 0:
        ap.error("--wait needs a finite, nonnegative number of seconds")
    setup = args.setup.read_text(encoding="utf-8") if args.setup else ""
    run_id = uuid.uuid4().hex
    opening = OPEN % {"open_s": OPEN_S, "tab": lua_string(args.tab), "setup": setup}
    if len(action(run_id, opening)) > SEND_MOST:
        sys.exit("setup is too large for one send")

    with launcher_lifetime(), game_lock(args.name):
        if args.hold and (args.hold.exists() or not args.hold.parent.is_dir()):
            sys.exit("use a fresh release file in an existing directory: " + str(args.hold))
        owner = send(OWNER, ASK_S)
        if not owner.startswith("OWNER "):
            sys.exit("could not read the game's preview owner: " + owner)
        try:
            # A previous holder's last send can arrive after our read. Only
            # the process holding game_lock can claim the new revision.
            while True:
                code, reply = run("dev-load", ROOT, "--preview", run_id, owner[6:], str(LEASE_S))
                if not reply.startswith("OWNER "):
                    break
                owner = reply
            if code or reply.partition("\n")[0].partition(" ")[0] != "PREVIEW":
                sys.exit("nothing shown: " + reply)
            for line in reply.splitlines()[1:]:
                print(line, file=sys.stderr)
            with renewing(run_id) as (ask, wait):
                reply = ask(opening)
                if reply != "OPENED":
                    sys.exit("nothing shown: " + reply)
                wait(args.wait)
                reply = ask(BOUNDS)
                if not reply.startswith("SHOWN "):
                    sys.exit("nothing captured: " + reply)
                rect = [float(x) for x in reply.split()[1:]]
                out = args.out or os.path.join(ROOT, "target", "preview", "%s-%s.png" % (args.tab, time.strftime("%H%M%S")))
                print("shot: %s" % shot(rect, out), flush=True)
                if after_shot:
                    after_shot(rect, out, ask)
                if args.hold:
                    print("holding; create %s to release" % args.hold.resolve(), flush=True)
                    while not args.hold.is_file():
                        wait(0.25)
        finally:
            release(run_id)


if __name__ == "__main__":
    main()
